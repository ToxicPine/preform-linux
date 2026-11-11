#pragma once
#include "server_registry.hpp"
#include <QtCore/QObject>
#include <array>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <memory>

namespace preform::scene {
// The single C++ statement of the pinned QmlScene layout (native_abi.zig's
// coreScene mirrors it for Zig). Its QObject prefix is followed by the owning
// COW<Core::Scene>: control pointer at +16, cached Scene pointer at +24. The
// pinned getters and constructor establish both offsets.
static_assert(sizeof(QObject) == 16);
inline constexpr std::ptrdiff_t cow_offset = sizeof(QObject);

// Borrowed owning COW of a validated QmlScene. SDK APIs that take it by const
// reference retain their own snapshot.
inline const void *cow(const QObject *object) noexcept {
    if (!object || !object->inherits("PreForm::Core::QmlScene"))
        return nullptr;
    return reinterpret_cast<const std::byte *>(object) + cow_offset;
}
// Borrowed Core::Scene of a validated QmlScene, valid while the object lives.
inline const void *core(const QObject *object) noexcept {
    const auto *pair = static_cast<const std::byte *>(cow(object));
    if (!pair)
        return nullptr;
    const void *result;
    std::memcpy(&result, pair + sizeof(void *), sizeof(result));
    return result;
}
// Retain an existing COW; copying the Core::Scene value would lose its identity.
inline std::unique_ptr<QObject> copy(uintptr_t base, const QObject *source) {
    const auto *original = cow(source);
    if (!original)
        return nullptr;
    using Destroy = void (*)(void *);
    using Copy = void (*)(void *, const void *);
    alignas(8) std::array<std::byte, 16> snapshot;
    reinterpret_cast<Copy>(base + offsets::copy_scene_cow)(snapshot.data(), original);
    const std::unique_ptr<void, Destroy> owner{
        snapshot.data(), reinterpret_cast<Destroy>(base + offsets::destroy_scene_cow)};
    std::unique_ptr<void, Destroy> storage{::operator new(sizes::qml_scene),
                                           [](void *p) { ::operator delete(p); }};
    using Construct = void (*)(void *, void *, QObject *);
    reinterpret_cast<Construct>(base + offsets::construct_qml_scene)(storage.get(), snapshot.data(),
                                                                     nullptr);
    return std::unique_ptr<QObject>{static_cast<QObject *>(storage.release())};
}
// A native QmlScene owns its COW snapshot independently of the source project.
inline std::unique_ptr<QObject> object(uintptr_t base, const void *scene) {
    using Destroy = void (*)(void *);
    using Copy = void (*)(void *, const void *);
    alignas(8) std::array<std::byte, 16> cow;
    reinterpret_cast<Copy>(base + offsets::construct_scene_cow)(cow.data(), scene);
    const std::unique_ptr<void, Destroy> cowOwner{
        cow.data(), reinterpret_cast<Destroy>(base + offsets::destroy_scene_cow)};
    std::unique_ptr<void, Destroy> storage{::operator new(sizes::qml_scene),
                                           [](void *p) { ::operator delete(p); }};
    // GCC passes the nontrivial by-value COW indirectly. Its caller destroys
    // the temporary after QmlScene has moved its owning reference.
    using Construct = void (*)(void *, void *, QObject *);
    reinterpret_cast<Construct>(base + offsets::construct_qml_scene)(storage.get(), cow.data(),
                                                                     nullptr);
    return std::unique_ptr<QObject>{static_cast<QObject *>(storage.release())};
}
} // namespace preform::scene
