#pragma once
#include <cstddef>

namespace preform::scene {
// Borrowed SceneContents::rootItems / SceneItem::children vector headers.
// Native constructors and traversal establish the 72-byte SceneItem stride.
struct Items {
    const std::byte *begin;
    const std::byte *end;
    const std::byte *capacity;
    static constexpr std::ptrdiff_t stride = 72;
};
static_assert(sizeof(Items) == 3 * sizeof(void *));
} // namespace preform::scene
