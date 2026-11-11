#include "native/sdk.hpp"
#include "scene/object.hpp"
#include "viewport.hpp"
#include <QtCore/QList>
#include <QtCore/QObject>
#include <QtCore/QSet>
#include <QtCore/QUuid>
#include <QtCore/QVariant>
#include <QtGui/QMatrix4x4>
#include <array>
#include <cstdint>
#include <cstring>
#include <memory>
#include <typeinfo>

class QQmlEngine;
class QJSEngine;

namespace {
namespace offsets = preform::viewport;
using preform::sdk::function;

QObject *minima(uintptr_t base) {
    return function<QObject *(*)()>(base, offsets::minima_cache)();
}
QObject *neediness(uintptr_t base) {
    return function<QObject *(*)()>(base, offsets::neediness_cache)();
}
QObject *support(uintptr_t base) {
    return function<QObject *(*)()>(base, offsets::support_cache)();
}
QObject *voxel(uintptr_t base) {
    return function<QObject *(*)(QQmlEngine *, QJSEngine *)>(base, offsets::voxel_cache)(nullptr,
                                                                                         nullptr);
}
const void *core(const QObject *scene) {
    const auto *result = preform::scene::core(scene);
    if (!result)
        throw std::bad_cast{};
    return result;
}
QUuid modelId(const QVariant *value) {
    if (!value)
        throw std::bad_cast{};
    const auto result = value->toUuid();
    if (result.isNull())
        throw std::bad_cast{};
    return result;
}
const void *model(uintptr_t base, const void *scene, QUuid id) {
    return function<const void *(*)(const void *, QUuid)>(base, offsets::model)(scene, id);
}
QObject *knobGroup(QObject *provider, const char *name) {
    if (!provider || !provider->inherits("knobs::MaterialProvider"))
        throw std::bad_cast{};
    auto *result = provider->property(name).value<QObject *>();
    if (!result)
        throw std::bad_cast{};
    return result;
}
const void *manualProvider(uintptr_t base, const QObject *manager) {
    if (!manager || !manager->inherits("PreForm::ManualSupportMode::Manager"))
        throw std::bad_cast{};
    // The SDK manager implements I_ManualSupportSnapshotProvider as its
    // secondary base, immediately after its 16-byte QObject prefix.
    const auto *provider = reinterpret_cast<const std::byte *>(manager) + sizeof(QObject);
    const uintptr_t *table;
    std::memcpy(&table, provider, sizeof(table));
    if (!table || table[2] != base + offsets::manual_has_edits ||
        table[3] != base + offsets::manual_contacts)
        throw std::bad_cast{};
    return provider;
}

// Audited GNU optional<ContactLocationGenerationResult>: 320-byte value,
// engaged byte at320. The real SDK destructor owns its nested containers.
struct ManualSnapshot {
    uintptr_t base;
    alignas(16) std::array<std::byte, 328> data{};
    explicit ManualSnapshot(uintptr_t image) : base(image) {}
    ManualSnapshot(const ManualSnapshot &) = delete;
    ManualSnapshot &operator=(const ManualSnapshot &) = delete;
    ~ManualSnapshot() {
        if (present())
            function<void (*)(void *)>(base, offsets::destroy_contact_generation)(data.data());
    }
    bool present() const {
        return data[320] == std::byte{1};
    }
    void capture(const QObject *manager, QUuid id) {
        const auto *provider = manualProvider(base, manager);
        const uintptr_t *table;
        std::memcpy(&table, provider, sizeof(table));
        reinterpret_cast<void (*)(void *, const void *, QUuid)>(table[3])(data.data(), provider,
                                                                          id);
    }
};

// Minima takes optional<vector<ContactLocation>> by value. Move a vector out
// of an SDK-constructed COPY, never from the manager's owning snapshot.
struct ContactOverrides {
    uintptr_t base;
    alignas(8) std::array<std::byte, 32> data{};
    explicit ContactOverrides(uintptr_t image) : base(image) {}
    ContactOverrides(const ContactOverrides &) = delete;
    ContactOverrides &operator=(const ContactOverrides &) = delete;
    ~ContactOverrides() {
        if (data[24] == std::byte{1})
            function<void (*)(void *)>(base, offsets::destroy_contacts)(data.data());
    }
    void copy(const ManualSnapshot &source) {
        if (!source.present())
            return;
        ManualSnapshot copied(base);
        function<void (*)(void *, const void *)>(base, offsets::copy_contact_generation)(
            copied.data.data(), source.data.data());
        copied.data[320] = std::byte{1};
        std::memcpy(data.data(), copied.data.data(), 24);
        std::memset(copied.data.data(), 0, 24);
        // Engaged empty is an explicit override, not a fallback to supports.
        data[24] = std::byte{1};
    }
};

// Diagnostics contains two vectors with nested native allocations. SDK copy
// helpers construct their elements; the SDK optional reset destroys them.
struct SupportDiagnostics {
    uintptr_t base;
    alignas(8) std::array<std::byte, 136> data{};
    explicit SupportDiagnostics(uintptr_t image) : base(image) {
        data[128] = std::byte{1};
    }
    SupportDiagnostics(const SupportDiagnostics &) = delete;
    SupportDiagnostics &operator=(const SupportDiagnostics &) = delete;
    ~SupportDiagnostics() {
        function<void (*)(void *)>(base, offsets::reset_diagnostics)(data.data());
    }
    void copy(const std::byte *source) {
        for (const auto offset : {size_t{0}, size_t{24}}) {
            std::array<uintptr_t, 3> original;
            std::memcpy(original.data(), source + offset, sizeof(original));
            const auto stride = offset == 0 ? size_t{64} : size_t{56};
            if (original[1] < original[0] || original[2] < original[1] ||
                (original[1] - original[0]) % stride)
                throw std::bad_cast{};
            const auto bytes = original[1] - original[0];
            if (!bytes)
                continue;
            auto *destination = ::operator new(bytes);
            try {
                using Copy = void *(*)(const void *, const void *, void *);
                function<Copy>(base, offset == 0 ? offsets::copy_noodle_diagnostics
                                                 : offsets::copy_flat_wall_diagnostics)(
                    reinterpret_cast<const void *>(original[0]),
                    reinterpret_cast<const void *>(original[1]), destination);
            } catch (...) {
                ::operator delete(destination);
                throw;
            }
            const auto begin = reinterpret_cast<uintptr_t>(destination);
            const std::array<uintptr_t, 3> copied{begin, begin + bytes, begin + bytes};
            std::memcpy(data.data() + offset, copied.data(), sizeof(copied));
        }
        std::memcpy(data.data() + 48, source + 48, 80);
    }
};
} // namespace

extern "C" int preform_viewport_caches(uintptr_t base, QObject **minimaResult,
                                       QObject **needinessResult) noexcept {
    try {
        if (!base || !minimaResult || !needinessResult)
            return -1;
        auto *first = minima(base);
        auto *second = neediness(base);
        if (!first || !first->inherits("PreForm::Printability::MinimaCache") || !second ||
            !second->inherits("PreForm::Neediness::NeedinessCache"))
            return -1;
        *minimaResult = first;
        *needinessResult = second;
        return 1;
    } catch (...) {
        return -1;
    }
}
extern "C" QObject *preform_viewport_copy_scene(uintptr_t base, const QObject *scene) noexcept {
    try {
        return base ? preform::scene::copy(base, scene).release() : nullptr;
    } catch (...) {
        return nullptr;
    }
}
extern "C" int preform_viewport_uses_neediness(uintptr_t base, const QObject *scene) noexcept {
    try {
        return function<bool (*)(const void *)>(base, offsets::uses_neediness)(core(scene)) ? 1 : 0;
    } catch (...) {
        return -1;
    }
}
extern "C" int preform_viewport_model_ids(uintptr_t base, const QObject *scene,
                                          QVariant *result) noexcept {
    try {
        if (!result)
            return -1;
        QSet<QUuid> identifiers;
        function<void (*)(QSet<QUuid> *, const void *)>(
            base, preform::offsets::scene_all_model_ids)(&identifiers, core(scene));
        QVariantList values;
        values.reserve(identifiers.size());
        for (const auto &id : identifiers)
            values.append(QVariant::fromValue(id));
        *result = values;
        return 1;
    } catch (...) {
        return -1;
    }
}
extern "C" int preform_viewport_voxelize(uintptr_t base, const QObject *scene,
                                         const QVariant *identifier, QObject *knobs) noexcept {
    try {
        const auto *snapshot = core(scene);
        const auto id = modelId(identifier);
        const auto *source = model(base, snapshot, id);
        if (!source)
            return 0;
        function<void (*)(QObject *, const void *, const QUuid &, const void *, const void *)>(
            base, offsets::voxelize)(voxel(base), snapshot, id, source, knobGroup(knobs, "voxels"));
        return 1;
    } catch (...) {
        return -1;
    }
}
extern "C" int preform_viewport_minima(uintptr_t base, const QObject *scene,
                                       const QVariant *identifier, QObject *knobs,
                                       const QObject *manager) noexcept {
    try {
        const auto *snapshot = core(scene);
        const auto id = modelId(identifier);
        if (!model(base, snapshot, id))
            return 0;
        ContactOverrides contacts(base);
        if (manager) {
            ManualSnapshot manual(base);
            manual.capture(manager, id);
            contacts.copy(manual);
        }
        const auto accepted =
            function<bool (*)(QObject *, const void *, const QUuid &, const void *, void *)>(
                base, offsets::minima_add)(minima(base), snapshot, id,
                                           knobGroup(knobs, "material_Supports"),
                                           contacts.data.data());
        return accepted ? 1 : 0;
    } catch (...) {
        return -1;
    }
}
extern "C" int preform_viewport_neediness(uintptr_t base, const QObject *scene,
                                          const QVariant *identifier, bool shadePlatform) noexcept {
    try {
        const auto *snapshot = core(scene);
        const auto id = modelId(identifier);
        const auto *source = model(base, snapshot, id);
        if (!source || !function<bool (*)(QObject *, const void *, bool)>(
                           base, offsets::should_shade)(minima(base), source, shadePlatform))
            return 0;
        function<void (*)(QObject *, const void *, QUuid)>(base, offsets::neediness_add)(
            neediness(base), snapshot, id);
        return 1;
    } catch (...) {
        return -1;
    }
}
extern "C" int preform_viewport_manual_neediness(uintptr_t base, const QObject *scene,
                                                 const QVariant *identifier,
                                                 const QObject *manager) noexcept {
    try {
        ManualSnapshot contacts(base);
        const auto id = modelId(identifier);
        contacts.capture(manager, id);
        function<void (*)(QObject *, const void *, QUuid, void *)>(base, offsets::neediness_manual)(
            neediness(base), core(scene), id, contacts.data.data());
        return 1;
    } catch (...) {
        return -1;
    }
}
extern "C" int preform_viewport_manual_edited(uintptr_t base, const QObject *manager,
                                              const QVariant *identifier) noexcept {
    try {
        const auto *provider = manualProvider(base, manager);
        const uintptr_t *table;
        std::memcpy(&table, provider, sizeof(table));
        return reinterpret_cast<bool (*)(const void *, QUuid)>(table[2])(provider,
                                                                         modelId(identifier))
                   ? 1
                   : 0;
    } catch (...) {
        return -1;
    }
}
extern "C" int preform_viewport_evict(uintptr_t base, const QVariant *identifier,
                                      bool geometry) noexcept {
    try {
        const auto id = modelId(identifier);
        if (geometry)
            function<void (*)(QObject *, const QUuid &)>(base, offsets::voxel_delete)(voxel(base),
                                                                                      id);
        function<void (*)(QObject *, QUuid, bool)>(base, offsets::neediness_delete)(neediness(base),
                                                                                    id, true);
        function<void (*)(QObject *, const QUuid &)>(base, offsets::minima_delete)(minima(base),
                                                                                   id);
        function<void (*)(QObject *, const QUuid &)>(base, offsets::support_clear_model)(
            support(base), id);
        return 1;
    } catch (...) {
        return -1;
    }
}
extern "C" int preform_viewport_reset_analysis(uintptr_t base, const QVariant *identifier,
                                               bool manual) noexcept {
    try {
        const auto id = modelId(identifier);
        function<void (*)(QObject *, QUuid, bool)>(base, offsets::neediness_delete)(neediness(base),
                                                                                    id, !manual);
        function<void (*)(QObject *, const QUuid &)>(base, offsets::minima_delete)(minima(base),
                                                                                   id);
        return 1;
    } catch (...) {
        return -1;
    }
}
extern "C" int preform_viewport_stop(uintptr_t base, const QVariant *identifiers) noexcept {
    try {
        if (!identifiers)
            return -1;
        QList<QUuid> ids;
        for (const auto &value : identifiers->toList())
            ids.append(value.toUuid());
        function<void (*)(QObject *, const QList<QUuid> &)>(base, offsets::neediness_stop)(
            neediness(base), ids);
        return 1;
    } catch (...) {
        return -1;
    }
}
extern "C" int preform_viewport_refresh(uintptr_t base, const QObject *scene) noexcept {
    try {
        const auto *snapshot = preform::scene::cow(scene);
        if (!snapshot)
            return -1;
        function<void (*)(QObject *, const void *)>(base, offsets::neediness_refresh)(
            neediness(base), snapshot);
        function<void (*)(QObject *, const void *)>(base, offsets::refresh_support_scene)(
            support(base), snapshot);
        return 1;
    } catch (...) {
        return -1;
    }
}
extern "C" int preform_viewport_support_diagnostics(uintptr_t base, const QObject *scene,
                                                    const QVariant *identifier) noexcept {
    try {
        const auto id = modelId(identifier);
        const auto *source = model(base, core(scene), id);
        if (!source)
            return 0;
        // Core::Model embeds GeneratedGeometry at0x100 in the pinned SDK.
        const auto &generated = function<const std::shared_ptr<const void> &(*)(const void *)>(
            base, offsets::generated_supports)(static_cast<const std::byte *>(source) + 0x100);
        const auto *diagnostics = generated
                                      ? function<const std::byte *(*)(const void *)>(
                                            base, offsets::support_diagnostics)(generated.get())
                                      : nullptr;
        if (!diagnostics || diagnostics[128] != std::byte{1}) {
            function<void (*)(QObject *, const QUuid &)>(base, offsets::support_clear_model)(
                support(base), id);
            return 1;
        }
        SupportDiagnostics copied(base);
        copied.copy(diagnostics);
        static_assert(sizeof(QMatrix4x4) == 68);
        const auto *pose =
            function<const void *(*)(const void *)>(base, offsets::model_pose)(source);
        const auto inverse =
            function<QMatrix4x4 (*)(const void *)>(base, offsets::inverse_pose)(pose);
        function<void (*)(QObject *, const QUuid &, void *, const QMatrix4x4 &)>(
            base, offsets::support_set)(support(base), id, copied.data.data(), inverse);
        return 1;
    } catch (...) {
        return -1;
    }
}
