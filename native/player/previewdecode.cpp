#include "previewdecode.h"
#include <QElapsedTimer>
#include <QFile>
#include <QFileInfo>
#include <QRegularExpression>
#include <QTransform>
#include <gst/app/gstappsink.h>
extern "C" {
#include <libavcodec/avcodec.h>
#include <libavutil/pixdesc.h>
}
#include <algorithm>
#include <cmath>
#include <limits>

namespace {
constexpr int longSide = 360;
constexpr int framePixels = 56000; // Bound even square pictures to about 6.6 MiB per two-second sequence.
constexpr int targetFps = 30;
constexpr int maxFrames = 60;
constexpr int maxPacket = 8 * 1024 * 1024;

bool localRelay(const QUrl &url) {
    static const QRegularExpression path(QStringLiteral("^/[A-Za-z0-9_-]{20,128}\\.mp4$"));
    return url.scheme() == QStringLiteral("http") && url.host() == QStringLiteral("127.0.0.1") &&
           url.port() > 0 && url.userInfo().isEmpty() && !url.hasQuery() && !url.hasFragment() &&
           path.match(url.path()).hasMatch();
}

// qtdemux supplies encoded access units with codec configuration and presentation
// times. Only connect the video track. The preview never opens an audio device.
void connectVideo(GstElement *, GstPad *pad, gpointer data) {
    auto *sink = GST_ELEMENT(data);
    GstCaps *caps = gst_pad_get_current_caps(pad);
    if (!caps) return;
    const char *name = gst_structure_get_name(gst_caps_get_structure(caps, 0));
    if (g_str_equal(name, "video/x-h264") || g_str_equal(name, "video/x-h265")) {
        GstPad *target = gst_element_get_static_pad(sink, "sink");
        if (!gst_pad_is_linked(target)) gst_pad_link(pad, target);
        gst_object_unref(target);
    }
    gst_caps_unref(caps);
}

struct Demux {
    GstElement *pipeline = nullptr;
    GstElement *sink = nullptr;
    GstBus *bus = nullptr;
    ~Demux() {
        if (pipeline) gst_element_set_state(pipeline, GST_STATE_NULL);
        if (bus) gst_object_unref(bus);
        if (pipeline) gst_object_unref(pipeline);
    }
    bool open(const QUrl &url) {
        const bool local = url.isLocalFile() && url.host().isEmpty() && QFileInfo(url.toLocalFile()).isFile();
        if (!local && !localRelay(url)) return false;
        if (!gst_init_check(nullptr, nullptr, nullptr)) return false;
        pipeline = gst_pipeline_new(nullptr);
        if (!pipeline) return false;
        GstElement *source = gst_element_factory_make(local ? "filesrc" : "souphttpsrc", nullptr);
        GstElement *demux = gst_element_factory_make("qtdemux", nullptr);
        sink = gst_element_factory_make("appsink", nullptr);
        if (!source || !demux || !sink) {
            if (source) gst_object_unref(source);
            if (demux) gst_object_unref(demux);
            if (sink) gst_object_unref(sink);
            return false;
        }
        gst_bin_add_many(GST_BIN(pipeline), source, demux, sink, nullptr);
        if (local) g_object_set(source, "location", QFile::encodeName(url.toLocalFile()).constData(), nullptr);
        else g_object_set(source, "location", url.toEncoded().constData(), "automatic-redirect", FALSE,
                          "timeout", 2u, "retries", 0, nullptr);
        g_object_set(sink, "sync", FALSE, "async", FALSE, "max-buffers", 2u,
                     "enable-last-sample", FALSE, "wait-on-eos", FALSE, nullptr);
        g_signal_connect(demux, "pad-added", G_CALLBACK(connectVideo), sink);
        bus = gst_element_get_bus(pipeline);
        return gst_element_link(source, demux) &&
               gst_element_set_state(pipeline, GST_STATE_PLAYING) != GST_STATE_CHANGE_FAILURE;
    }
    QString orientation() const {
        QString value;
        GstPad *pad = gst_element_get_static_pad(sink, "sink");
        for (guint i = 0; GstEvent *ev = gst_pad_get_sticky_event(pad, GST_EVENT_TAG, i); ++i) {
            GstTagList *tags = nullptr;
            gst_event_parse_tag(ev, &tags);
            gchar *tag = nullptr;
            if (gst_tag_list_get_string(tags, GST_TAG_IMAGE_ORIENTATION, &tag)) {
                value = QString::fromLatin1(tag);
                g_free(tag);
            }
            gst_event_unref(ev);
        }
        gst_object_unref(pad);
        return value;
    }
};

// libavcodec returns planar YUV. Convert just the display-sized preview. The
// full-size video and audio are played by the platform media service.
int component(const uint8_t *line, int x, const AVComponentDescriptor &c) {
    const uint8_t *p = line + x * c.step + c.offset;
    const int v = c.depth > 8 ? p[0] | (int(p[1]) << 8) : p[0];
    return (v >> c.shift) >> (c.depth - 8);
}

QImage smallFrame(const AVFrame *f, const QString &orientation) {
    const auto *desc = av_pix_fmt_desc_get(static_cast<AVPixelFormat>(f->format));
    if (!desc || desc->nb_components < 3 || !(desc->flags & AV_PIX_FMT_FLAG_PLANAR) ||
            (desc->flags & (AV_PIX_FMT_FLAG_BE | AV_PIX_FMT_FLAG_RGB | AV_PIX_FMT_FLAG_HWACCEL)) ||
            f->width <= 0 || f->height <= 0 || f->width > 4096 || f->height > 4096) return {};
    for (int i = 0; i < 3; ++i)
        if (!f->data[desc->comp[i].plane] || desc->comp[i].depth < 8 || desc->comp[i].depth > 16) return {};
    const AVRational sar = f->sample_aspect_ratio;
    const double aspect = sar.num > 0 && sar.den > 0 ? double(sar.num) / sar.den : 1.;
    const double displayWidth = f->width * aspect;
    const double scale = std::min({1., longSide / std::max(displayWidth, double(f->height)),
                                   std::sqrt(framePixels / (displayWidth * f->height))});
    QImage rgb(std::max(1, qRound(displayWidth * scale)), std::max(1, qRound(f->height * scale)), QImage::Format_RGB16);
    if (rgb.isNull()) return {};
    const bool full = f->color_range == AVCOL_RANGE_JPEG || QByteArray(desc->name).startsWith("yuvj");
    const bool hd = f->colorspace == AVCOL_SPC_BT709 ||
                    (f->colorspace == AVCOL_SPC_UNSPECIFIED && qMax(f->width, f->height) >= 1280);
    const bool uhd = f->colorspace == AVCOL_SPC_BT2020_NCL;
    const double kr = uhd ? .2627 : hd ? .2126 : .299;
    const double kb = uhd ? .0593 : hd ? .0722 : .114;
    const double cscale = full ? 1. : 255./224.;
    const int cy = full ? 256 : 298, y0 = full ? 0 : 16;
    const int rv = qRound(512 * cscale * (1.-kr)), bu = qRound(512 * cscale * (1.-kb));
    const int gu = qRound(512 * cscale * kb * (1.-kb)/(1.-kr-kb));
    const int gv = qRound(512 * cscale * kr * (1.-kr)/(1.-kr-kb));
    QVector<int> columns(rgb.width());
    for (int i = 0; i < rgb.width(); ++i) columns[i] = (2*i+1)*f->width/(2*rgb.width());
    for (int row = 0; row < rgb.height(); ++row) {
        const int y = (2*row+1)*f->height/(2*rgb.height());
        const uint8_t *lines[3];
        for (int i = 0; i < 3; ++i) {
            const int plane = desc->comp[i].plane;
            lines[i] = f->data[plane] + (i ? y >> desc->log2_chroma_h : y) * f->linesize[plane];
        }
        auto *out = reinterpret_cast<quint16 *>(rgb.scanLine(row));
        for (int i = 0; i < rgb.width(); ++i) {
            const int x = columns[i], cx = x >> desc->log2_chroma_w;
            const int l = cy * (component(lines[0], x, desc->comp[0]) - y0) + 128;
            const int u = component(lines[1], cx, desc->comp[1]) - 128, v = component(lines[2], cx, desc->comp[2]) - 128;
            const int r = qBound(0, (l + rv*v) >> 8, 255), g = qBound(0, (l - gu*u - gv*v) >> 8, 255);
            const int b = qBound(0, (l + bu*u) >> 8, 255);
            out[i] = quint16(((r >> 3) << 11) | ((g >> 2) << 5) | (b >> 3));
        }
    }
    if (orientation.startsWith("flip-")) rgb = rgb.mirrored(true, false);
    const int degrees = orientation.section('-', -1).toInt();
    if (degrees == 90 || degrees == 180 || degrees == 270) rgb = rgb.transformed(QTransform().rotate(degrees));
    return rgb;
}

struct Decoder {
    AVCodecContext *ctx = nullptr;
    AVFrame *frame = av_frame_alloc();
    AVPacket *packet = av_packet_alloc();
    ~Decoder() { av_packet_free(&packet); av_frame_free(&frame); avcodec_free_context(&ctx); }
    bool open(GstCaps *caps) {
        if (!caps || !frame || !packet) return false;
        const GstStructure *s = gst_caps_get_structure(caps, 0);
        const char *name = gst_structure_get_name(s);
        const AVCodecID id = g_str_equal(name, "video/x-h264") ? AV_CODEC_ID_H264 : AV_CODEC_ID_HEVC;
        const AVCodec *codec = avcodec_find_decoder(id);
        ctx = codec ? avcodec_alloc_context3(codec) : nullptr;
        if (!ctx) return false;
        ctx->max_pixels = 4096LL * 2160;
        ctx->thread_count = 1;
        ctx->pkt_timebase = {1, 1000};
        const GValue *value = gst_structure_get_value(s, "codec_data");
        if (!value || !GST_VALUE_HOLDS_BUFFER(value)) return false;
        GstBuffer *extra = gst_value_get_buffer(value);
        if (!extra) return false;
        const gsize size = gst_buffer_get_size(extra);
        if (!size || size > 1024*1024) return false;
        ctx->extradata = static_cast<uint8_t *>(av_mallocz(size + AV_INPUT_BUFFER_PADDING_SIZE));
        if (!ctx->extradata || gst_buffer_extract(extra, 0, ctx->extradata, size) != size) return false;
        ctx->extradata_size = int(size);
        return avcodec_open2(ctx, codec, nullptr) >= 0;
    }
    bool submit(GstBuffer *buffer) {
        const auto size = gst_buffer_get_size(buffer);
        av_packet_unref(packet);
        if (!size || size > maxPacket || av_new_packet(packet, int(size)) < 0 ||
                gst_buffer_extract(buffer, 0, packet->data, size) != size) return false;
        packet->pts = GST_BUFFER_PTS_IS_VALID(buffer) ? int64_t(GST_BUFFER_PTS(buffer)/GST_MSECOND) : AV_NOPTS_VALUE;
        packet->dts = GST_BUFFER_DTS_IS_VALID(buffer) ? int64_t(GST_BUFFER_DTS(buffer)/GST_MSECOND) : AV_NOPTS_VALUE;
        return avcodec_send_packet(ctx, packet) >= 0;
    }
};
} // namespace

PreviewResult decodePreview(const QUrl &url, const std::atomic_bool &cancelled,
                            const std::atomic_int &yieldAfter,
                            const std::function<void(PreviewSequence)> &progress) {
    QElapsedTimer clock;
    clock.start();
    Demux demux;
    Decoder decoder;
    if (cancelled || !demux.open(url)) return {};
    auto result = std::make_shared<PreviewFrames>();
    int64_t start = AV_NOPTS_VALUE, last = AV_NOPTS_VALUE;
    QString orientation;
    int packets = 0, lastSlot = -1;
    while (!cancelled && clock.elapsed() < 4500 && result->times.size() < maxFrames && packets < 144) {
        if (result->times.size() >= yieldAfter.load()) return {result, true};
        GstSample *sample = gst_app_sink_try_pull_sample(GST_APP_SINK(demux.sink), 70 * GST_MSECOND);
        if (sample) {
            if (!decoder.ctx) orientation = demux.orientation();
            bool ok = decoder.ctx || decoder.open(gst_sample_get_caps(sample));
            if (ok) ok = decoder.submit(gst_sample_get_buffer(sample));
            gst_sample_unref(sample);
            if (!ok) break;
            ++packets;
        } else {
            GstMessage *end = gst_bus_pop_filtered(demux.bus, GstMessageType(GST_MESSAGE_ERROR | GST_MESSAGE_EOS));
            const bool done = end || gst_app_sink_is_eos(GST_APP_SINK(demux.sink));
            if (end) gst_message_unref(end);
            if (!done) continue;
            if (!decoder.ctx) break;
            avcodec_send_packet(decoder.ctx, nullptr);
        }
        while (!cancelled && result->times.size() < maxFrames && avcodec_receive_frame(decoder.ctx, decoder.frame) == 0) {
            int64_t pts = decoder.frame->best_effort_timestamp;
            if (pts == AV_NOPTS_VALUE) pts = last == AV_NOPTS_VALUE ? 0 : last + 33;
            last = pts;
            if (start == AV_NOPTS_VALUE) start = pts;
            const int64_t relative = pts - start;
            if (relative >= 2000) return {result, false};
            if (relative < 0) continue;
            // Preserve source PTS. The small tolerance keeps 33/34 ms and
            // 41/42 ms source intervals from slipping an entire frame.
            const int slot = int((relative + 3) * targetFps / 1000);
            if (slot <= lastSlot) continue;
            lastSlot = slot;
            QImage frame = smallFrame(decoder.frame, orientation);
            if (frame.isNull()) return {};
            result->codec.append(frame);
            result->times.append(int(relative));
            const int count = result->times.size();
            if (count == 1 || count == 4 || count == 9 || (count >= 16 && count % 8 == 0))
                progress(std::make_shared<PreviewFrames>(*result));
            if (count >= yieldAfter.load()) return {result, true};
        }
        if (!sample) break;
    }
    return {cancelled || result->times.isEmpty() ? PreviewSequence() : result, false};
}
