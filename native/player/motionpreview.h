#pragma once
#include "previewdecode.h"
#include <QElapsedTimer>
#include <QQuickItem>
#include <QTimer>

class PreviewBank;

class MotionPreview : public QQuickItem {
    Q_OBJECT
    Q_PROPERTY(QUrl source READ source WRITE setSource NOTIFY sourceChanged)
    Q_PROPERTY(bool running READ running WRITE setRunning NOTIFY runningChanged)
    Q_PROPERTY(bool crop READ crop WRITE setCrop NOTIFY cropChanged)
    Q_PROPERTY(int priority READ priority WRITE setPriority NOTIFY priorityChanged)
    Q_PROPERTY(bool ready READ ready NOTIFY progressChanged)
    Q_PROPERTY(int position READ position NOTIFY progressChanged)
    Q_PROPERTY(int frameIndex READ frameIndex NOTIFY progressChanged)
    Q_PROPERTY(int bufferedFrames READ bufferedFrames NOTIFY progressChanged)
public:
    explicit MotionPreview(QQuickItem *parent = nullptr);
    ~MotionPreview() override;
    QUrl source() const { return url_; }
    bool running() const { return running_; }
    bool crop() const { return crop_; }
    int priority() const { return priority_; }
    bool ready() const { return frames_ && !frames_->times.isEmpty(); }
    int position() const { return index_ < 0 ? 0 : frames_->times[index_]; }
    int frameIndex() const { return index_; }
    int bufferedFrames() const { return frames_ ? frames_->times.size() : 0; }
    void setSource(const QUrl &source);
    void setRunning(bool running);
    void setCrop(bool crop);
    void setPriority(int priority);
    Q_INVOKABLE void rewind();
signals:
    void sourceChanged();
    void runningChanged();
    void cropChanged();
    void priorityChanged();
    void progressChanged();
protected:
    void componentComplete() override;
    QSGNode *updatePaintNode(QSGNode *node, UpdatePaintNodeData *) override;
    void geometryChanged(const QRectF &bounds, const QRectF &previous) override;
private:
    friend class PreviewBank;
    void receive(PreviewSequence frames);
    void advance();
    void show(int index);
    PreviewBank *bank_;
    QUrl url_;
    PreviewSequence frames_;
    QImage image_;
    QElapsedTimer clock_;
    QTimer timer_;
    int baseTime_ = 0;
    int index_ = -1;
    int priority_ = 0;
    quint64 revision_ = 0, uploaded_ = 0;
    bool running_ = false, crop_ = false, waitingForFrames_ = false;
};
