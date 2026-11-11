#include "task/task.hpp"
#include <QtCore/QCoreApplication>
#include <QtCore/QMetaObject>
#include <QtCore/QObject>
#include <QtCore/QPointer>
#include <QtCore/QSemaphore>
#include <QtCore/QString>
#include <QtCore/QThread>
#include <QtCore/QUrl>
#include <QtCore/QVariant>
#include <array>
#include <atomic>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <functional>
#include <memory>
#include <mutex>
#include <new>
#include <string>
#include <thread>
#include <utility>

using Callback = bool (*)(QObject *, const char *, QString *);

using namespace preform::task;

namespace {
struct DispatchState {
    std::mutex gate;
    bool closed = false;

    void close() {
        const std::lock_guard lock(gate);
        closed = true;
    }
    bool isClosed() {
        const std::lock_guard lock(gate);
        return closed;
    }
};

struct Request {
    QPointer<QObject> target;
    QByteArray method;
    Callback callback;
    QString diagnostic;
    QSemaphore finished;
    std::atomic_bool abandoned = false;
    bool succeeded = false;
};
} // namespace

QObject *preform::task::makeRegular(uintptr_t sdkBase, const QString &label,
                                    NativeCallback function, std::unique_ptr<QObject> context) {
    const auto functions = callbackTaskFunctions(sdkBase);
    using Construct = void (*)(void *);
    auto *memory = static_cast<std::byte *>(::operator new(0xb8));
    try {
        reinterpret_cast<Construct>(const_cast<void *>(functions.constructBase))(memory);
    } catch (...) {
        ::operator delete(memory);
        throw;
    }
    std::memcpy(memory, &functions.baseVtable, sizeof(void *));
    memory[0x59] = std::byte{0};
    memory[0x98] = std::byte{0};
    std::unique_ptr<void, DestroyBase> base{
        memory, {reinterpret_cast<Construct>(const_cast<void *>(functions.destroyBase))}};
    QString name = label;
    const int priority = 0x3ffffffe;
    auto thread = std::this_thread::get_id();
    std::shared_ptr<void> state;
    using MakeState =
        void (*)(void *, void *, QString *, NativeCallback *, const int *, std::thread::id *);
    reinterpret_cast<MakeState>(const_cast<void *>(functions.makeState))(
        &state, memory, &name, &function, &priority, &thread);
    new (memory + 0xa8) std::shared_ptr<void>(std::move(state));
    auto *contextPointer = context.release();
    std::memcpy(memory + 0xa0, &contextPointer, sizeof(contextPointer));
    std::memcpy(memory, &functions.taskVtable, sizeof(void *));
    std::unique_ptr<QObject> task{static_cast<QObject *>(base.release())};
    using MakeHandle = std::unique_ptr<QObject> (*)(std::shared_ptr<QObject>);
    return reinterpret_cast<MakeHandle>(const_cast<void *>(functions.makeHandle))(
               std::shared_ptr<QObject>{std::move(task)})
        .release();
}

extern "C" QObject *preform_make_callback_task(uintptr_t base, const QString *label,
                                               QObject *receiver, const QString *signature,
                                               Callback callback, QString *message) noexcept {
    if (!base || !label || !signature || !callback || !message)
        return nullptr;
    const auto table = callbackTaskFunctions(base);
    const auto *functions = &table;
    message->clear();
    try {
        auto *application = QCoreApplication::instance();
        if (!application || application->thread() != QThread::currentThread() || !receiver ||
            receiver->thread() != QThread::currentThread() || signature->contains(QChar(u'\0')) ||
            signature->isEmpty()) {
            *message = QStringLiteral("Expected a callback on the current Qt thread");
            return nullptr;
        }
        const auto method = signature->toUtf8();
        if (receiver->metaObject()->indexOfMethod(method.constData()) < 0) {
            *message = QStringLiteral("The task callback method does not exist");
            return nullptr;
        }
        auto context = std::make_unique<QObject>();
        const auto dispatch = std::make_shared<DispatchState>();
        QObject::connect(context.get(), &QObject::destroyed, [dispatch] { dispatch->close(); });
        QObject::connect(application, &QCoreApplication::aboutToQuit, context.get(),
                         [dispatch] { dispatch->close(); });
        const QPointer<QObject> target{receiver};
        const auto failed = reinterpret_cast<MakeError>(const_cast<void *>(functions->failed));
        const auto aborted = reinterpret_cast<MakeError>(const_cast<void *>(functions->aborted));
        NativeCallback function = [application, dispatch, target, method, callback, failed,
                                   aborted](const std::shared_ptr<void> &, const StopFlag &stop) {
            const auto canceled = [&] { return (stop && stop->load()) || dispatch->isClosed(); };
            if (canceled())
                return NativeResult::error(aborted);
            const auto request = std::make_shared<Request>();
            request->target = target;
            request->method = method;
            request->callback = callback;
            const auto invoke = [request, dispatch, stop] {
                if (request->abandoned || dispatch->isClosed() || (stop && stop->load()) ||
                    !request->target)
                    request->abandoned = true;
                else
                    request->succeeded = request->callback(
                        request->target.data(), request->method.constData(), &request->diagnostic);
                request->finished.release();
            };
            bool inlineCall;
            {
                // Closing and posting share a gate: the application is alive
                // while this gate is open. Never block its thread under it.
                const std::lock_guard lock(dispatch->gate);
                if (dispatch->closed)
                    return NativeResult::error(aborted);
                inlineCall = application->thread() == QThread::currentThread();
                if (!inlineCall &&
                    !QMetaObject::invokeMethod(application, invoke, Qt::QueuedConnection))
                    return NativeResult::error(aborted);
            }
            if (inlineCall)
                invoke();
            // A queued event owns its request even if cancellation lets the
            // worker return early. No queued functor borrows a worker's stack,
            // and shutdown cannot leave it waiting for a stopped event loop.
            while (!request->finished.tryAcquire(1, 10)) {
                if (canceled()) {
                    request->abandoned = true;
                    return NativeResult::error(aborted);
                }
            }
            if (request->abandoned || canceled())
                return NativeResult::error(aborted);
            return request->succeeded ? NativeResult{}
                                      : NativeResult::error(failed, request->diagnostic);
        };
        return makeRegular(base, *label, std::move(function), std::move(context));
    } catch (const std::exception &error) {
        *message = QString::fromUtf8(error.what());
    } catch (...) {
        *message = QStringLiteral("UnknownNativeException");
    }
    return nullptr;
}
