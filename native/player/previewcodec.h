#pragma once

#include <QByteArray>
#include <QImage>
#include <QVector>
#include <cstring>

// An in-memory RGB565 codec for the opening frames of nearby feed items.
// The worker builds a sequence, then hands it to the player for read-only access.
class PreviewCodec {
public:
    void append(const QImage &image) {
        if (image.isNull()) return;
        const QImage next = image.format() == QImage::Format_RGB16
                            ? image : image.convertToFormat(QImage::Format_RGB16);
        if (next.isNull()) return;

        Packet packet;
        if (last_.size() == next.size() && count() % keyInterval != 0)
            encodeDelta(last_, next, packet);
        else
            packet.key = next;
        storedBytes_ += packet.key.sizeInBytes() + packet.pixels.size()
                        + qsizetype(packet.tiles.size()) * qsizetype(sizeof(quint32));
        packets_.append(packet);
        last_ = next;
    }

    int count() const { return packets_.size(); }
    qsizetype bytes() const {
        // The encoder retains the final image for the next comparison. A key
        // packet already shares that storage through QImage's copy-on-write.
        return storedBytes_ + (!packets_.isEmpty() && packets_.last().key.isNull()
                               ? last_.sizeInBytes() : 0);
    }

    QImage frame(int index) const {
        if (index < 0 || index >= count()) return {};
        if (index == count() - 1) return last_;
        int start = index;
        while (packets_.at(start).key.isNull()) --start;
        QImage result = packets_.at(start).key;
        for (int i = start + 1; i <= index; ++i) {
            const Packet &delta = packets_.at(i);
            const char *pixels = delta.pixels.constData();
            for (quint32 tile : delta.tiles) {
                const QRect area = tileRect(tile, result);
                const int n = area.width() * pixelSize;
                for (int y = area.top(); y <= area.bottom(); ++y) {
                    std::memcpy(result.scanLine(y) + area.left() * pixelSize, pixels, n);
                    pixels += n;
                }
            }
        }
        return result;
    }

private:
    struct Packet {
        QImage key;
        QVector<quint32> tiles;
        QByteArray pixels;
    };
    static constexpr int tileSize = 16;
    static constexpr int pixelSize = 2;
    static constexpr int keyInterval = 5;

    static QRect tileRect(quint32 tile, const QImage &frame) {
        const int columns = (frame.width() + tileSize - 1) / tileSize;
        const int x = int(tile % columns) * tileSize, y = int(tile / columns) * tileSize;
        return {x, y, qMin(tileSize, frame.width() - x), qMin(tileSize, frame.height() - y)};
    }

    static void encodeDelta(const QImage &before, const QImage &after, Packet &packet) {
        const int columns = (after.width() + tileSize - 1) / tileSize;
        const int rows = (after.height() + tileSize - 1) / tileSize;
        const qsizetype fullBytes = after.sizeInBytes();
        qsizetype bytesNeeded = 0;
        for (int tile = 0; tile < columns * rows; ++tile) {
            const QRect area = tileRect(tile, after);
            const int offset = area.left() * pixelSize;
            const int n = area.width() * pixelSize;
            for (int y = area.top(); y <= area.bottom(); ++y) {
                if (std::memcmp(before.constScanLine(y) + offset,
                                after.constScanLine(y) + offset, n) == 0) continue;
                packet.tiles.append(quint32(tile));
                bytesNeeded += n * area.height();
                break;
            }
        }
        if (bytesNeeded + qsizetype(packet.tiles.size()) * qsizetype(sizeof(quint32)) >= fullBytes) {
            packet.tiles = {};
            packet.key = after;
            return;
        }
        packet.pixels.reserve(int(bytesNeeded));
        for (quint32 tile : packet.tiles) {
            const QRect area = tileRect(tile, after);
            for (int y = area.top(); y <= area.bottom(); ++y)
                packet.pixels.append(reinterpret_cast<const char *>(after.constScanLine(y))
                                     + area.left() * pixelSize, area.width() * pixelSize);
        }
    }

    QVector<Packet> packets_;
    QImage last_;
    qsizetype storedBytes_ = 0;
};
