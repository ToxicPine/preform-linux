#pragma once
// Entry points in the hash-verified SDK image. Offsets come only from the
// generated server_registry.hpp; bridges receive the image base from Zig.
#include "server_registry.hpp"
#include <cstddef>
#include <cstdint>

namespace preform::sdk {
inline const void *address(uintptr_t base, std::size_t offset) {
    return reinterpret_cast<const void *>(base + offset);
}

// An Itanium vtable symbol starts with offset-to-top and the RTTI pointer;
// objects store the address of the first virtual slot.
inline const void *vtable(uintptr_t base, std::size_t offset) {
    return address(base, offset + 2 * sizeof(void *));
}

template <typename Function> Function function(uintptr_t base, std::size_t offset) {
    return reinterpret_cast<Function>(base + offset);
}

// Virtual slot `slot` of a native object's primary vtable.
template <typename Function> Function virtualFunction(const void *object, std::size_t slot) {
    return reinterpret_cast<Function>((*static_cast<void *const *const *>(object))[slot]);
}
} // namespace preform::sdk
