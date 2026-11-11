#include "native/bridge.hpp"
#include "native/sdk.hpp"
#include "scene/object.hpp"
#include <QtCore/QSet>
#include <QtCore/QUrl>
#include <QtCore/QUuid>
#include <QtCore/QVariantMap>
#include <QtGui/QImage>
#include <array>
#include <limits>
#include <string>

extern "C" int preform_capture_archive_scene(uintptr_t base, const QObject *source,
                                             const QObject *knobs, QObject **result,
                                             QObject **copiedKnobs) noexcept {
    if (!base || !source || !knobs || !result || !copiedKnobs)
        return -1;
    *result = nullptr;
    *copiedKnobs = nullptr;
    try {
        if (!knobs->inherits("knobs::MaterialProvider"))
            return -1;
        auto scene = preform::scene::copy(base, source);
        if (!scene)
            return -1;
        auto provider =
            preform::bridge::nativeObject(preform::sizes::material_provider, [&](void *storage) {
                preform::sdk::function<void (*)(void *, const void *)>(
                    base, preform::offsets::copy_material_provider)(storage, knobs);
            });
        provider->setParent(scene.get());
        *copiedKnobs = provider.get();
        (void)provider.release();
        *result = scene.release();
        return 1;
    } catch (...) {
        return -1;
    }
}

extern "C" QObject *preform_make_archive_save_task(uintptr_t base, void *api,
                                                   const QObject *qmlScene, const QObject *knobs,
                                                   const QUrl *destination,
                                                   const QImage *thumbnail) noexcept {
    if (!base || !api || !qmlScene || !knobs || !destination || !thumbnail)
        return nullptr;
    try {
        const auto *scene = preform::scene::core(qmlScene);
        if (!scene || !knobs->inherits("knobs::MaterialProvider") || !destination->isLocalFile())
            return nullptr;
        const auto path = destination->toLocalFile();
        if (path.isEmpty() || path.contains(QChar(u'\0')))
            return nullptr;
        // Native SceneAndKnobsOld: an owning Core::Scene followed by shared
        // MaterialProvider. The SDK factory snapshots both before returning.
        struct Input {
            alignas(8) std::array<std::byte, 0x218> scene;
            std::shared_ptr<QObject> knobs;
        } input;
        static_assert(sizeof(Input) == 0x228 && offsetof(Input, knobs) == 0x218);
        using preform::sdk::function;
        input.knobs =
            preform::bridge::nativeObject(preform::sizes::material_provider, [&](void *storage) {
                function<void (*)(void *, const void *)>(
                    base, preform::offsets::copy_material_provider)(storage, knobs);
            });
        function<void (*)(void *, const void *)>(base, preform::offsets::copy_core_scene)(
            input.scene.data(), scene);
        const std::unique_ptr<void, void (*)(void *)> owner{
            input.scene.data(),
            function<void (*)(void *)>(base, preform::offsets::destroy_core_scene)};
        using MakeSave =
            std::unique_ptr<QObject> (*)(void *, const void *, std::string, const QImage &);
        auto task = function<MakeSave>(base, preform::offsets::make_save_form_file)(
            api, &input, path.toStdString(), *thumbnail);
        if (!task)
            return nullptr;
        using MakeHandle = std::unique_ptr<QObject> (*)(std::shared_ptr<QObject>);
        return function<MakeHandle>(base, preform::offsets::make_task_handle)(
                   std::shared_ptr<QObject>{std::move(task)})
            .release();
    } catch (...) {
        return nullptr;
    }
}
