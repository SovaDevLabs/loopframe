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

// Publishes a first image while the rest of the prefix is still being decoded.
PreviewSequence decodePreview(const QUrl &url, const std::atomic_bool &cancelled,
                              const std::function<void(PreviewSequence)> &first);
