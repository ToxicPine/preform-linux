#include "task/task.hpp"
#include <QtCore/QCoreApplication>
#include <QtCore/QMetaObject>
#include <QtCore/QSemaphore>
#include <QtCore/QThread>
#include <QtCore/QVariant>
#include <mutex>

namespace {
using StartOperation = void (*)(void *, void *);
using DisposeOperation = void (*)(void *);

// Only the Qt thread accesses operation. The gate protects the application
// lifetime and worker result; no callback or Qt signal is invoked under it.
struct QtOperationState : std::enable_shared_from_this<QtOperationState> {
    std::mutex gate;
    QSemaphore finished;
    QCoreApplication *application;
    void *operation;
    StartOperation start;
    DisposeOperation dispose;
    bool closed = false;
    bool completed = false;
    bool succeeded = false;
    QString diagnostic;
    std::shared_ptr<void> progress;
    preform::task::StopFlag stop;
    QMetaObject::Connection quitting;

    ~QtOperationState() {
        QObject::disconnect(quitting);
    }

    void close() {
        {
            const std::lock_guard lock(gate);
            closed = true;
        }
        finished.release();
        if (auto *owned = std::exchange(operation, nullptr))
            dispose(owned);
    }

    bool isClosed() {
        const std::lock_guard lock(gate);
        return closed;
    }
};
} // namespace

// Consumes operation on every path, including construction failure. Context
// destruction may originate on a worker; its receiver marshals disposal to Qt.
extern "C" QObject *preform_make_qt_operation_task(uintptr_t base, const QString *label,
                                                   void *operation, StartOperation start,
                                                   DisposeOperation dispose) noexcept {
    if (!operation || !dispose)
        return nullptr;
    std::shared_ptr<QtOperationState> state;
    try {
        auto *app = QCoreApplication::instance();
        if (!base || !label || !start || !app || app->thread() != QThread::currentThread()) {
            dispose(operation);
            return nullptr;
        }
        state = std::make_shared<QtOperationState>();
        state->application = app;
        state->operation = operation;
        state->start = start;
        state->dispose = dispose;
        auto context = std::make_unique<QObject>();
        QObject::connect(context.get(), &QObject::destroyed, app, [state] { state->close(); });
        state->quitting = QObject::connect(app, &QCoreApplication::aboutToQuit, app,
                                           [weak = std::weak_ptr(state)] {
                                               if (const auto active = weak.lock())
                                                   active->close();
                                           });
        const auto functions = preform::task::callbackTaskFunctions(base);
        const auto failed = reinterpret_cast<preform::task::MakeError>(functions.failed);
        const auto aborted = reinterpret_cast<preform::task::MakeError>(functions.aborted);
        preform::task::NativeCallback run = [state, failed,
                                             aborted](const std::shared_ptr<void> &progress,
                                                      const preform::task::StopFlag &stop) {
            const auto canceled = [&] { return (stop && stop->load()) || state->isClosed(); };
            if (canceled())
                return preform::task::NativeResult::error(aborted);
            {
                const std::lock_guard lock(state->gate);
                if (state->closed)
                    return preform::task::NativeResult::error(aborted);
                state->progress = progress;
                state->stop = stop;
                if (state->application->thread() == QThread::currentThread() ||
                    !QMetaObject::invokeMethod(
                        state->application,
                        [state, stop] {
                            if (!state->isClosed() && !(stop && stop->load()))
                                state->start(state->operation, state.get());
                        },
                        Qt::QueuedConnection))
                    return preform::task::NativeResult::error(failed);
            }
            while (!state->finished.tryAcquire(1, 10)) {
                if (canceled()) {
                    const std::lock_guard lock(state->gate);
                    if (!state->closed)
                        QMetaObject::invokeMethod(
                            state->application, [state] { state->close(); }, Qt::QueuedConnection);
                    return preform::task::NativeResult::error(aborted);
                }
            }
            const std::lock_guard lock(state->gate);
            if (state->closed || (stop && stop->load()))
                return preform::task::NativeResult::error(aborted);
            return state->succeeded ? preform::task::NativeResult{}
                                    : preform::task::NativeResult::error(failed, state->diagnostic);
        };
        return preform::task::makeRegular(base, *label, std::move(run), std::move(context));
    } catch (...) {
        if (state)
            state->close();
        else
            dispose(operation);
        return nullptr;
    }
}

// A future notification may synchronously cancel/destroy its task. Keep the
// broker alive across that notification, independently of the native context.
extern "C" void *preform_hold_qt_operation(void *pointer) noexcept {
    try {
        return new std::shared_ptr<QtOperationState>(
            static_cast<QtOperationState *>(pointer)->shared_from_this());
    } catch (...) {
        return nullptr;
    }
}

// Qt notifications may synchronously request cancellation. Consult the native
// stop flag before launching another stage, without waiting for the worker poll.
extern "C" bool preform_qt_operation_active(void *pointer) noexcept {
    auto &state = *static_cast<QtOperationState *>(pointer);
    const std::lock_guard lock(state.gate);
    return !state.closed && !state.completed && !(state.stop && state.stop->load());
}

// Consumes the hold even if cancellation already closed the operation.
extern "C" void preform_finish_qt_operation(void *pointer, bool succeeded,
                                            const QString *diagnostic) noexcept {
    const std::unique_ptr<std::shared_ptr<QtOperationState>> hold{
        static_cast<std::shared_ptr<QtOperationState> *>(pointer)};
    auto &state = **hold;
    {
        const std::lock_guard lock(state.gate);
        if (state.closed || state.completed)
            return;
        state.completed = true;
        state.succeeded = succeeded;
        if (diagnostic)
            state.diagnostic = *diagnostic;
    }
    state.finished.release();
}

extern "C" void preform_qt_operation_progress(uintptr_t base, void *pointer,
                                              double fraction) noexcept {
    auto &state = *static_cast<QtOperationState *>(pointer);
    std::shared_ptr<void> progress;
    {
        const std::lock_guard lock(state.gate);
        if (!state.closed && !state.completed)
            progress = state.progress;
    }
    if (progress) {
        using SetProgress = void (*)(void *, double, double);
        preform::sdk::function<SetProgress>(base, preform::offsets::set_progress)(progress.get(),
                                                                                  fraction, 1.0);
    }
}
