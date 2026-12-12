#include "motionpreview.h"
#include <QHash>
#include <QPointer>
#include <QQuickWindow>
#include <QRunnable>
#include <QSGImageNode>
#include <QThreadPool>
#include <algorithm>
#include <limits>
#include <tuple>
#ifdef Q_OS_LINUX
#include <sys/resource.h>
#endif

// A source can move from a neighboring card to the center without decoding
// it twice. Only this object's GUI thread changes entries and subscriptions.
class PreviewBank : public QObject {
    static constexpr int primer = 4;
    static constexpr int unlimited = std::numeric_limits<int>::max();
    struct Entry {
        QUrl url;
        QList<QPointer<MotionPreview>> users;
        PreviewSequence sequence;
        std::atomic_bool cancelled{false};
        std::atomic_int yieldAfter{unlimited};
        quint64 used = 0;
        bool finished = false;
        int count() const { return sequence ? sequence->times.size() : 0; }
        int priority() const {
            int value = std::numeric_limits<int>::min();
            for (const auto &user : users) if (user) value = std::max(value, user->priority());
            return value;
        }
        auto rank() const { return std::make_tuple(count() < primer, priority(), count() == 0, used); }
    };
    using Handle = std::shared_ptr<Entry>;
    QHash<QUrl, Handle> entries_;
    QThreadPool pool_;
    Handle active_;
    quint64 serial_ = 0;
    bool scheduled_ = false;
    bool makeRoom() {
        if (entries_.size() < 4) return true;
        auto oldest = entries_.end();
        for (auto it = entries_.begin(); it != entries_.end(); ++it) {
            if (it.value()->users.isEmpty() && (oldest == entries_.end() || it.value()->used < oldest.value()->used))
                oldest = it;
        }
        if (oldest == entries_.end()) return false;
        oldest.value()->cancelled = true;
        entries_.erase(oldest);
        return true;
    }
    void deliver(const Handle &entry, PreviewSequence sequence) {
        // A preempted job reopens at its keyframe. Keep the existing preview
        // visible until it has actually decoded past the previous prefix.
        if (entry->cancelled || !sequence || sequence->times.size() <= entry->count()) return;
        entry->sequence = sequence;
        const auto users = entry->users;
        for (const auto &user : users)
            if (user && entry->users.contains(user)) user->receive(sequence);
    }
    void dispatch() {
        scheduled_ = false;
        Handle next;
        for (const auto &entry : entries_) {
            if (entry == active_ || entry->finished || entry->users.isEmpty()) continue;
            if (!next || entry->rank() > next->rank()) next = entry;
        }
        if (active_) {
            int budget = unlimited;
            if (next && next->count() < primer) {
                // A just-revealed card waits at most for the running card's
                // first image. Other neighbors share one short moving primer.
                budget = next->priority() > active_->priority() ? 1 : primer;
            } else if (next && next->priority() > active_->priority() && active_->count() >= primer) {
                budget = primer;
            }
            active_->yieldAfter = budget;
            return;
        }
        if (!next) return;
        active_ = next;
        active_->yieldAfter = unlimited;
        pool_.start(QRunnable::create([this, entry = active_] {
#ifdef Q_OS_LINUX
            // Linux keeps nice values per thread. The UI and main decoder
            // retain their normal priority when the CPU is under load.
            setpriority(PRIO_PROCESS, 0, 7);
#endif
            auto progress = [this, entry](PreviewSequence frames) {
                QMetaObject::invokeMethod(this, [this, entry, frames] {
                    deliver(entry, frames);
                    reschedule();
                }, Qt::QueuedConnection);
            };
            auto result = decodePreview(entry->url, entry->cancelled, entry->yieldAfter, progress);
            QMetaObject::invokeMethod(this, [this, entry, result] {
                entry->finished = !result.yielded;
                deliver(entry, result.sequence);
                active_.reset();
                reschedule();
            }, Qt::QueuedConnection);
        }));
        // Sources can have arrived in the same QML update; factor them into
        // this job's budget without queuing a second heavy decoder.
        reschedule();
    }
public:
    static PreviewBank &instance() {
        static PreviewBank bank;
        return bank;
    }
    PreviewBank() { pool_.setMaxThreadCount(1); pool_.setExpiryTimeout(5000); }
    ~PreviewBank() override {
        if (active_) active_->cancelled = true;
        for (const auto &entry : entries_) entry->cancelled = true;
        pool_.clear();
        pool_.waitForDone();
    }
    void reschedule() {
        if (scheduled_) return;
        scheduled_ = true;
        QMetaObject::invokeMethod(this, [this] { dispatch(); }, Qt::QueuedConnection);
    }
    void attach(const QUrl &url, MotionPreview *item) {
        if (url.isEmpty()) return;
        auto it = entries_.find(url);
        if (it == entries_.end()) {
            if (!makeRoom()) return;
            auto entry = std::make_shared<Entry>();
            entry->url = url;
            it = entries_.insert(url, entry);
        }
        const Handle entry = it.value();
        if (entry->users.contains(item)) return;
        entry->used = ++serial_;
        entry->users.append(item);
        if (entry->sequence) item->receive(entry->sequence);
        reschedule();
    }
    void detach(const QUrl &url, MotionPreview *item) {
        auto it = entries_.find(url);
        if (it == entries_.end()) return;
        const Handle found = it.value();
        found->users.removeAll(item);
        if (found->users.isEmpty() && (!found->finished || !found->sequence)) {
            found->cancelled = true;
            entries_.erase(it);
        }
        reschedule();
    }
};

MotionPreview::MotionPreview(QQuickItem *parent) : QQuickItem(parent), bank_(&PreviewBank::instance()) {
    setFlag(ItemHasContents, true);
    setClip(true);
    timer_.setSingleShot(true);
    timer_.setTimerType(Qt::PreciseTimer);
    connect(&timer_, &QTimer::timeout, this, &MotionPreview::advance);
}
MotionPreview::~MotionPreview() { bank_->detach(url_, this); }
void MotionPreview::componentComplete() { QQuickItem::componentComplete(); bank_->attach(url_, this); }
void MotionPreview::setSource(const QUrl &source) {
    if (source == url_) return;
    bank_->detach(url_, this);
    timer_.stop();
    url_ = source;
    frames_.reset();
    waitingForFrames_ = false;
    index_ = -1;
    baseTime_ = 0;
    image_ = QImage();
    ++revision_;
    update();
    emit sourceChanged();
    emit progressChanged();
    if (isComponentComplete() && source == url_) bank_->attach(source, this);
}
void MotionPreview::setRunning(bool running) {
    if (running == running_) return;
    running_ = running;
    baseTime_ = position();
    clock_.start();
    if (running_) advance(); else timer_.stop();
    emit runningChanged();
}
void MotionPreview::setPriority(int priority) {
    if (priority_ == priority) return;
    priority_ = priority;
    bank_->reschedule();
    emit priorityChanged();
}
void MotionPreview::setCrop(bool crop) {
    if (crop_ == crop) return;
    crop_ = crop;
    update();
    emit cropChanged();
}
void MotionPreview::rewind() {
    timer_.stop();
    baseTime_ = 0;
    clock_.start();
    if (ready()) { show(0); advance(); }
}
void MotionPreview::receive(PreviewSequence frames) {
    const bool first = !ready();
    frames_ = std::move(frames);
    if (first) {
        baseTime_ = 0;
        clock_.start();
        show(0);
    } else {
        if (waitingForFrames_ && running_) {
            baseTime_ = position();
            clock_.start();
        }
        emit progressChanged();
    }
    advance();
}
void MotionPreview::advance() {
    if (!running_ || !ready()) return;
    // show() notifies QML and a handler may change source or pause immediately.
    const auto sequence = frames_;
    const auto &times = sequence->times;
    const qint64 now = baseTime_ + clock_.elapsed();
    const int next = int(std::upper_bound(times.cbegin(), times.cend(), now) - times.cbegin());
    waitingForFrames_ = next == times.size();
    show(std::max(0, next - 1));
    if (running_ && frames_ == sequence && next < times.size()) timer_.start(int(times[next] - now));
}
void MotionPreview::show(int index) {
    if (index_ == index) return;
    index_ = index;
    image_ = frames_->codec.frame(index);
    ++revision_;
    update();
    emit progressChanged();
}
void MotionPreview::geometryChanged(const QRectF &bounds, const QRectF &previous) {
    QQuickItem::geometryChanged(bounds, previous);
    if (bounds.size() != previous.size()) update();
}
QSGNode *MotionPreview::updatePaintNode(QSGNode *old, UpdatePaintNodeData *) {
    auto *node = static_cast<QSGImageNode *>(old);
    if (image_.isNull() || !window()) { delete node; return nullptr; }
    if (!node || uploaded_ != revision_) {
        delete node;
        auto *texture = window()->createTextureFromImage(image_);
        if (!texture) return nullptr;
        node = window()->createImageNode();
        node->setOwnsTexture(true);
        node->setTexture(texture);
        node->setFiltering(QSGTexture::Linear);
        uploaded_ = revision_;
    }
    const QSizeF size = QSizeF(image_.size()).scaled(width(), height(), crop_ ? Qt::KeepAspectRatioByExpanding : Qt::KeepAspectRatio);
    node->setRect(QRectF((width()-size.width())/2., (height()-size.height())/2., size.width(), size.height()));
    return node;
}
