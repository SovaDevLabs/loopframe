#pragma once
#include "previewcodec.h"
#include <QUrl>
#include <atomic>
#include <functional>
#include <memory>

struct PreviewFrames {
    PreviewCodec codec;
    QVector<int> times;
};
using PreviewSequence = std::shared_ptr<const PreviewFrames>;

struct PreviewResult {
    PreviewSequence sequence;
    bool yielded = false;
};

// A more urgent card can take the decoder after a few real frames. No paused
// codec or demux pipeline survives a yield.
PreviewResult decodePreview(const QUrl &url, const std::atomic_bool &cancelled,
                            const std::atomic_int &yieldAfter,
                            const std::function<void(PreviewSequence)> &progress);
