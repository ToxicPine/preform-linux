#include <QtCore/QCoreApplication>
#include <QtCore/QEvent>
#include <QtCore/QEventLoop>
#include <QtCore/QMetaObject>
#include <QtCore/QThread>
#include <QtCore/private/qobject_p.h>
#include <cstddef>
#include <memory>
#include <utility>

namespace {
// Started private writers whose TaskHandle has neither returned nor died.
// Only the Qt thread starts, observes and awaits them.
std::size_t unfinishedWriters = 0;
} // namespace

// TaskHandle releases the underlying task before emitting returning(). Its
// returnStatus getter then reports Canceled; consume the actual signal value.
// The owner's callback is bound to its context. False means the writer never
// started and will not report.
extern "C" bool preform_start_writer(QObject *task, QObject *context, void (*returned)(void *, int),
                                     void *data) noexcept {
    try {
        if (!task || !context || !returned || task->thread() != QThread::currentThread() ||
            context->thread() != QThread::currentThread())
            return false;
        const auto signal =
            task->metaObject()->indexOfSignal("returning(PreForm::Task::I_Task::ReturnStatus)");
        if (signal < 0)
            return false;
        // Count each writer once, whether its handle returns or is destroyed.
        const auto pending = std::make_shared<bool>(false);
        const auto finish = [pending] {
            if (std::exchange(*pending, false))
                --unfinishedWriters;
        };
        auto *counted = QtPrivate::makeCallableObject<void (*)()>(finish);
        if (!QObjectPrivate::connect(task, signal, task, counted, Qt::AutoConnection))
            return false;
        QObject::connect(task, &QObject::destroyed, finish);
        auto *notified = QtPrivate::makeCallableObject<void (*)(int)>(
            [returned, data](int status) { returned(data, status); });
        if (!QObjectPrivate::connect(task, signal, context, notified, Qt::AutoConnection))
            return false;
        *pending = true;
        ++unfinishedWriters;
        bool started = false;
        try {
            started = QMetaObject::invokeMethod(task, "start", Qt::DirectConnection);
        } catch (...) {
        }
        // A writer that did not start never returns; stop awaiting it.
        if (!started)
            finish();
        return started;
    } catch (...) {
        return false;
    }
}

// TaskHandle::cancel drops its owner without joining the native worker, which
// borrows the SDK API. Keep Qt dispatch alive until every started writer has
// returned, then run the deletions their owners deferred beyond exec().
extern "C" void preform_await_writers() noexcept {
    try {
        if (!unfinishedWriters || !QCoreApplication::instance())
            return;
        QEventLoop events;
        while (unfinishedWriters)
            events.processEvents(QEventLoop::ExcludeUserInputEvents |
                                 QEventLoop::WaitForMoreEvents);
        QCoreApplication::sendPostedEvents(nullptr, QEvent::DeferredDelete);
    } catch (...) {
    }
}
