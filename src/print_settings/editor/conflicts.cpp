#include "print_settings/editor/profile.hpp"
#include <QtCore/QMetaType>
#include <QtCore/QStringList>
#include <QtCore/QVariant>
#include <vector>

extern "C" int preform_editor_profile_with_capabilities(uintptr_t base, const void *sceneManager,
                                                        const QObject *profile,
                                                        const QStringList *capabilities,
                                                        size_t providerSize,
                                                        QObject **result) noexcept {
    if (!base || !sceneManager || !profile || !capabilities || !result ||
        !profile->inherits("PreForm::PrintSettings::QmlPrintSetting"))
        return -1;
    *result = nullptr;
    try {
        const auto type = QMetaType::fromName("knobs::MaterialProvider");
        if (!type.isValid() || type.sizeOf() != static_cast<qsizetype>(providerSize) ||
            !type.isCopyConstructible())
            return -1;
        const auto *value = reinterpret_cast<const std::byte *>(profile) + sizeof(QObject);
        using Get = const void *(*)(const void *);
        const auto *material =
            reinterpret_cast<Get>(base + preform::offsets::print_setting_base_material)(value);
        // The native Qt copy owns its knob groups; setters detach their COW data.
        // Never mutate the provider borrowed from a cached/imported profile.
        QVariant provider{type, material};
        auto *object = static_cast<QObject *>(provider.data());
        if (!object || !object->inherits("knobs::MaterialProvider"))
            return -1;
        const auto scene = object->property("material_Scene");
        if (scene.metaType() != QMetaType::fromName("const knobs::Material_Scene*"))
            return -1;
        auto *knobs = *static_cast<QObject *const *>(scene.constData());
        if (!knobs || !knobs->inherits("knobs::Material_Scene"))
            return -1;
        using SetCapabilities = bool (*)(void *, std::vector<QString>);
        reinterpret_cast<SetCapabilities>(base +
                                          preform::offsets::editor_set_required_capabilities)(
            knobs, std::vector<QString>{capabilities->cbegin(), capabilities->cend()});
        auto copy = preform::editor::copyProfile(base, sceneManager, value);
        if (!copy)
            return -1;
        // The desktop's setBaseMaterial resets public fields, which can hide
        // real FPS content changes. Normalize capabilities without discarding
        // those overrides. ResetPublicFields is the SDK's one-byte StrongBool.
        using UpdateBase = void (*)(void *, const void *, bool);
        reinterpret_cast<UpdateBase>(base + preform::offsets::editor_update_base_material)(
            reinterpret_cast<std::byte *>(copy.get()) + sizeof(QObject), provider.constData(),
            false);
        *result = copy.release();
        return 1;
    } catch (...) {
        return -1;
    }
}
