#include "native/sdk.hpp"
#include "scene/object.hpp"
#include <QtCore/QObject>
#include <QtCore/QPointer>
#include <QtCore/QSet>
#include <QtCore/QString>
#include <QtCore/QUuid>
#include <array>
#include <cstddef>
#include <memory>
#include <stdexcept>

struct ReplaceFunctions {
    const void *makeFactory;
    const void *makeTask;
    const void *makeHandle;
    const void *errorMessage;
    const void *constructScene;
    const void *destroyScene;
    const void *constructCow;
    const void *destroyCow;
    const void *constructQmlScene;
};
static_assert(sizeof(QUuid) == 16);
namespace {
ReplaceFunctions replaceFunctions(uintptr_t base) {
    ReplaceFunctions f{};
    f.makeFactory = preform::sdk::address(base, preform::offsets::make_support_task_factory);
    f.makeTask = preform::sdk::address(base, preform::offsets::make_model_replace_task);
    f.makeHandle = preform::sdk::address(base, preform::offsets::make_task_handle);
    f.errorMessage = preform::sdk::address(base, preform::offsets::task_error_message);
    f.constructScene = preform::sdk::address(base, preform::offsets::construct_empty_scene);
    f.destroyScene = preform::sdk::address(base, preform::offsets::destroy_core_scene);
    f.constructCow = preform::sdk::address(base, preform::offsets::construct_scene_cow);
    f.destroyCow = preform::sdk::address(base, preform::offsets::destroy_scene_cow);
    f.constructQmlScene = preform::sdk::address(base, preform::offsets::construct_qml_scene);
    return f;
}

// The SDK factory interface has a virtual destructor but is not a QObject.
// Its create() returns one owning pointer; shared_ptr retains that native
// destructor through the by-value factory argument consumed by the SDK task.
struct NativeFactory {
    virtual ~NativeFactory() = default;
};
template <typename Function> Function function(const void *address) {
    return reinterpret_cast<Function>(const_cast<void *>(address));
}
using Destroy = void (*)(void *);
struct Operation {
    ReplaceFunctions functions;
    std::shared_ptr<QObject> task;
    QPointer<QObject> handle;

    const std::byte *result(int status) const {
        const auto *bytes = reinterpret_cast<const std::byte *>(task.get());
        // Audited I_TaskT<ModelReplaceResult>::succeeded/destructor: flags
        // at 0x58/0x59, Scene at 0x60, optional engagement at 0x278.
        return status == 0 && bytes[0x278] == std::byte{1} ? bytes + 0x58 : nullptr;
    }
};
} // namespace

extern "C" void *preform_create_model_replace(uintptr_t base, const QObject *oldScene,
                                              const QObject *importedScene, const QUuid *ids,
                                              size_t count, const QObject *knobs, QObject **handle,
                                              QString *message) noexcept {
    const ReplaceFunctions resolved = replaceFunctions(base);
    const ReplaceFunctions *functions = &resolved;
    *handle = nullptr;
    message->clear();
    try {
        const auto *oldCore = preform::scene::core(oldScene);
        const auto *importedCore = preform::scene::core(importedScene);
        if (!oldCore || !importedCore || !knobs)
            throw std::invalid_argument("Expected native scenes and support settings");
        QSet<QUuid> selected;
        for (size_t index = 0; index < count; ++index)
            selected.insert(ids[index]);
        using Factory = std::unique_ptr<NativeFactory> (*)();
        std::shared_ptr<NativeFactory> factory = function<Factory>(functions->makeFactory)();
        if (!factory)
            throw std::runtime_error("The native support task factory is unavailable");
        using Task = std::unique_ptr<QObject> (*)(const void *, const void *, const QSet<QUuid> &,
                                                  const void *, std::shared_ptr<NativeFactory>);
        std::shared_ptr<QObject> task = function<Task>(functions->makeTask)(
            oldCore, importedCore, selected, knobs, std::move(factory));
        if (!task)
            throw std::runtime_error("The native replacement task is unavailable");
        using Handle = std::unique_ptr<QObject> (*)(std::shared_ptr<QObject>);
        auto taskHandle = function<Handle>(functions->makeHandle)(task);
        if (!taskHandle)
            throw std::runtime_error("The native replacement task handle is unavailable");
        auto operation = std::make_unique<Operation>();
        operation->functions = *functions;
        operation->task = std::move(task);
        operation->handle = taskHandle.get();
        *handle = taskHandle.release();
        return operation.release();
    } catch (const std::exception &error) {
        *message = QString::fromUtf8(error.what());
    } catch (...) {
        *message = QStringLiteral("UnknownNativeException");
    }
    return nullptr;
}

extern "C" void preform_destroy_model_replace(void *operation) noexcept {
    delete static_cast<Operation *>(operation);
}
extern "C" QObject *preform_model_replace_handle(const void *operation) noexcept {
    return static_cast<const Operation *>(operation)->handle;
}
extern "C" void preform_model_replace_error(const void *operation, int status,
                                            QString *message) noexcept {
    try {
        const auto &state = *static_cast<const Operation *>(operation);
        const auto *bytes = reinterpret_cast<const std::byte *>(state.task.get());
        if (state.result(status))
            message->clear();
        else if (status == 1 && bytes[0x2b8] == std::byte{1}) {
            // I_TaskT<ModelReplaceResult>::failed stores Task::Error at 0x280.
            using Message = QString (*)(const void *);
            *message = function<Message>(state.functions.errorMessage)(bytes + 0x280);
        }
    } catch (...) {
        *message = QStringLiteral("Cannot read the native replacement result");
    }
}
extern "C" int preform_model_replace_warning(const void *operation, int status) noexcept {
    const auto *result = static_cast<const Operation *>(operation)->result(status);
    if (!result)
        return 0;
    if (result[1] == std::byte{0})
        return 1;
    return result[0] == std::byte{0} ? 2 : 0;
}
extern "C" QObject *preform_model_replace_scene(uintptr_t base, const void *operation, int status,
                                                size_t objectSize, QString *message) noexcept {
    const ReplaceFunctions resolved = replaceFunctions(base);
    const ReplaceFunctions *functions = &resolved;
    message->clear();
    try {
        alignas(8) std::array<std::byte, 0x218> empty;
        const auto *result =
            operation ? static_cast<const Operation *>(operation)->result(status) : nullptr;
        const void *scene = result ? result + 8 : empty.data();
        if (!result)
            function<void (*)(void *)>(functions->constructScene)(empty.data());
        const std::unique_ptr<void, Destroy> emptyOwner{result ? nullptr : empty.data(),
                                                        function<Destroy>(functions->destroyScene)};
        alignas(8) std::array<std::byte, 2 * sizeof(void *)> cow;
        function<void (*)(void *, const void *)>(functions->constructCow)(cow.data(), scene);
        const std::unique_ptr<void, Destroy> cowOwner{cow.data(),
                                                      function<Destroy>(functions->destroyCow)};
        std::unique_ptr<void, Destroy> storage{::operator new(objectSize),
                                               [](void *p) { ::operator delete(p); }};
        function<void (*)(void *, void *, QObject *)>(functions->constructQmlScene)(
            storage.get(), cow.data(), nullptr);
        return static_cast<QObject *>(storage.release());
    } catch (const std::exception &error) {
        *message = QString::fromUtf8(error.what());
    } catch (...) {
        *message = QStringLiteral("Cannot create the native replacement scene");
    }
    return nullptr;
}
