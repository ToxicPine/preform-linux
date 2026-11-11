#include "server_registry.hpp"
#include <QtCore/QObject>
#include <QtCore/QString>
#include <cstdint>
#include <memory>
#include <new>

extern "C" int preform_copy_material_scene(uintptr_t base, const QObject *source, size_t size,
                                           QObject **result) noexcept {
    if (!base || !source || !result || size < sizeof(QObject) ||
        !source->inherits("knobs::Material_Scene"))
        return -1;
    *result = nullptr;
    try {
        const auto release = [](void *storage) { ::operator delete(storage); };
        std::unique_ptr<void, decltype(release)> storage{::operator new(size), release};
        using Copy = void (*)(void *, const void *);
        reinterpret_cast<Copy>(base + preform::offsets::copy_material_scene)(storage.get(), source);
        *result = static_cast<QObject *>(storage.release());
        return 1;
    } catch (...) {
        return -1;
    }
}

extern "C" int preform_material_scene_profile(uintptr_t base, const QObject *registry,
                                              const QObject *scene, QObject **result) noexcept {
    if (!base || !registry || !scene || !result ||
        !registry->inherits("PreForm::PrintSettings::PrintSettingsRegistry") ||
        !scene->inherits("knobs::Material_Scene"))
        return -1;
    *result = nullptr;
    try {
        using Find = QObject *(*)(const QObject *, const QObject *);
        *result = reinterpret_cast<Find>(base + preform::offsets::resolve_material_scene)(registry,
                                                                                          scene);
        return 1;
    } catch (...) {
        return -1;
    }
}

extern "C" int preform_job_setup_knobs_equal(uintptr_t base, const QObject *left,
                                             const QObject *right, bool supports,
                                             bool *result) noexcept {
    const char *name = supports ? "knobs::SupportSettingsProvider" : "knobs::Material_Scene";
    if (!base || !left || !right || !result || !left->inherits(name) || !right->inherits(name))
        return -1;
    try {
        using Equal = bool (*)(const QObject *, const QObject *);
        const auto offset = supports ? preform::offsets::support_knobs_equal
                                     : preform::offsets::material_scene_equal;
        *result = reinterpret_cast<Equal>(base + offset)(left, right);
        return 1;
    } catch (...) {
        return -1;
    }
}

extern "C" int preform_upstream_short_version(uintptr_t base, QString *result) noexcept {
    if (!base || !result)
        return -1;
    try {
        using Version = QString (*)();
        *result = reinterpret_cast<Version>(base + preform::offsets::upstream_short_version)();
        return 1;
    } catch (...) {
        return -1;
    }
}
