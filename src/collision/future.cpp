#include "native/sdk.hpp"
#include "server_registry.hpp"
#include "task/task.hpp"
#include <QtCore/QCoreApplication>
#include <QtCore/QMetaObject>
#include <QtCore/QPointer>
#include <QtCore/QSet>
#include <QtCore/QThread>
#include <QtCore/QUuid>
#include <QtCore/QVariant>
#include <mutex>

namespace {
using namespace preform::task;
struct State {
    std::mutex mutex;
    QVariantList ids;
    uint64_t revision = 0;
};
using Shared = std::shared_ptr<State>;
struct Delivery {
    std::mutex mutex;
    bool closed = false;
};

using preform::sdk::function;
} // namespace

extern "C" void *preform_collision_state() noexcept {
    try {
        return new Shared{std::make_shared<State>()};
    } catch (...) {
        return nullptr;
    }
}
extern "C" void preform_collision_release(void *handle) noexcept {
    delete static_cast<Shared *>(handle);
}
extern "C" int preform_collision_read(void *handle, uint64_t *revision,
                                      QVariantList *ids) noexcept {
    try {
        const auto &state = *static_cast<Shared *>(handle);
        const std::lock_guard lock(state->mutex);
        if (state->revision == *revision)
            return 0;
        *ids = state->ids;
        *revision = state->revision;
        return 1;
    } catch (...) {
        return -1;
    }
}
extern "C" int preform_collision_assign(void *handle, const QVariantList *ids) noexcept {
    try {
        const auto &state = *static_cast<Shared *>(handle);
        const std::lock_guard lock(state->mutex);
        state->ids = *ids;
        ++state->revision;
        return 1;
    } catch (...) {
        return -1;
    }
}

extern "C" QObject *preform_collision_task(uintptr_t base, const void *scene, void *handle,
                                           QObject *receiver) noexcept {
    try {
        auto *application = QCoreApplication::instance();
        if (!application || !receiver || receiver->thread() != QThread::currentThread() ||
            application->thread() != QThread::currentThread())
            return nullptr;
        const auto &state = *static_cast<Shared *>(handle);
        using Construct = void (*)(void *);
        using Copy = void (*)(void *, const void *);
        // Core::Scene's pinned size is 0x218; constructors own all inner state.
        auto *memory = ::operator new(0x218);
        try {
            if (scene)
                function<Copy>(base, preform::offsets::copy_core_scene)(memory, scene);
            else
                function<Construct>(base, preform::offsets::construct_empty_scene)(memory);
        } catch (...) {
            ::operator delete(memory);
            throw;
        }
        const std::shared_ptr<void> snapshot{
            memory, DestroyBase{function<Construct>(base, preform::offsets::destroy_core_scene)}};
        auto context = std::make_unique<QObject>();
        const auto delivery = std::make_shared<Delivery>();
        const auto close = [delivery] {
            const std::lock_guard lock(delivery->mutex);
            delivery->closed = true;
        };
        QObject::connect(context.get(), &QObject::destroyed, close);
        QObject::connect(application, &QCoreApplication::aboutToQuit, context.get(), close);
        // QPointer is inspected only on the GUI thread. The worker owns the
        // independent result state even when QML discards its future mid-task.
        const auto notify = [state, target = QPointer<QObject>{receiver}] {
            if (target)
                QMetaObject::invokeMethod(target.data(), "publish", Qt::DirectConnection);
        };
        const auto failed = function<MakeError>(base, preform::offsets::lambda_task_failed);
        const auto aborted = function<MakeError>(base, preform::offsets::lambda_task_aborted);
        NativeCallback callback = [base, snapshot, state, delivery, application, notify, failed,
                                   aborted](const std::shared_ptr<void> &progress,
                                            const StopFlag &stop) {
            try {
                if (stop && stop->load())
                    return NativeResult::error(aborted);
                // The SDK returns QSet<ModelId>, with ModelId a QUuid alias.
                // The nontrivial return preserves GCC's hidden result argument.
                static_assert(sizeof(QSet<QUuid>) == sizeof(void *));
                using Calculate = QSet<QUuid> (*)(const void *, void *, const StopFlag &);
                const auto ids = function<Calculate>(base, preform::offsets::collision_model_ids)(
                    snapshot.get(), progress.get(), stop);
                if (stop && stop->load())
                    return NativeResult::error(aborted);
                QVariantList result;
                result.reserve(ids.size());
                for (const auto &id : ids)
                    result.append(QVariant::fromValue(id));
                const std::lock_guard deliveryLock(delivery->mutex);
                if (delivery->closed || (stop && stop->load()))
                    return NativeResult::error(aborted);
                {
                    const std::lock_guard resultLock(state->mutex);
                    state->ids = std::move(result);
                    ++state->revision;
                }
                if (!QMetaObject::invokeMethod(application, notify, Qt::QueuedConnection))
                    return NativeResult::error(aborted);
                return NativeResult{};
            } catch (...) {
                return NativeResult::error(stop && stop->load() ? aborted : failed);
            }
        };
        return makeRegular(base, QStringLiteral("CollisionDetectionTask"), std::move(callback),
                           std::move(context));
    } catch (...) {
        return nullptr;
    }
}
