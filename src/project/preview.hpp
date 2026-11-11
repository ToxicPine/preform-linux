#pragma once
#include <array>
#include <cstddef>

namespace preform::project {
// The pinned ThumbnailPreviewSettings is a trivial 92-byte value. Policy and
// its named fields live in preview.zig; C++ only handles its by-value SDK ABI.
struct alignas(4) ThumbnailSettings {
    std::array<std::byte, 92> storage;
};
} // namespace preform::project
