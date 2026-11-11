#pragma once
#include "server_registry.hpp"
#include <QtCore/QObject>
#include <QtCore/QUuid>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <cxxabi.h>
#include <utility>

namespace preform::mesh_edit {
struct Cow {
    const void *owner;
    const void *data;
};
static_assert(sizeof(Cow) == 16);
using Selection = std::pair<QUuid, QUuid>;
using Get = const void *(*)(const void *);
template <typename T> T read(const void *pointer, size_t offset = 0) {
    T result;
    std::memcpy(&result, static_cast<const std::byte *>(pointer) + offset, sizeof(result));
    return result;
}
template <typename T> T function(uintptr_t base, size_t offset) {
    return reinterpret_cast<T>(base + offset);
}
inline const void *controller(uintptr_t base, QObject *object) {
    if (!object || !object->inherits("PreForm::MeshEditMode::UI::MeshEditModeController") ||
        !function<bool (*)(const void *)>(base, offsets::models_edit_active)(object))
        return nullptr;
    // The active optional core shared_ptr starts at +0x28; isActive and native
    // canUndo/Redo independently establish its lifetime and address.
    return read<const void *>(object, 0x28);
}
inline const void *castEdit(uintptr_t base, const void *edit, size_t target) {
    if (!edit)
        return nullptr;
    using Info = __cxxabiv1::__class_type_info;
    return __cxxabiv1::__dynamic_cast(
        edit, reinterpret_cast<const Info *>(base + offsets::models_interactive_rtti),
        reinterpret_cast<const Info *>(base + target), -1);
}
inline const void *underlying(const void *modifier) {
    const auto *erased = read<const void *>(modifier);
    if (!erased)
        return nullptr;
    // Modifier's AnyDerived const dereference is vtable slot 6.
    const auto *table = read<const uintptr_t *>(erased);
    return reinterpret_cast<Get>(table[6])(erased);
}
inline const void *stateModifier(uintptr_t base, const void *state, const Selection &id) {
    return read<Cow>(function<const void *(*)(const void *, const Selection &)>(
                         base, offsets::models_state_modifier)(state, id))
        .data;
}
} // namespace preform::mesh_edit
