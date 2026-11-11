#pragma once
// The pinned PrintProjectContext and its owning BuildVolume vector, shared by
// FORM loading and saving. Native copy/destroy calls own each volume's payload.
#include "native/sdk.hpp"
#include <QtCore/QString>
#include <array>
#include <atomic>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <memory>
#include <optional>
#include <stdexcept>

namespace preform::project {
constexpr size_t volumeSize = 0x550;
constexpr size_t projectSize = 0x68;
constexpr size_t volumesOffset = 0x10;

struct VolumeSpan {
    std::byte *begin;
    std::byte *end;
    std::byte *capacity;
};
static_assert(sizeof(VolumeSpan) == 24 && sizeof(QString) == 24 &&
              sizeof(std::optional<size_t>) == 16);

using CopyVolume = void (*)(void *, const void *);
using DestroyVolume = void (*)(void *);

struct DeleteStorage {
    void operator()(std::byte *storage) const {
        ::operator delete(storage);
    }
};

struct OwnedVolumes {
    std::unique_ptr<std::byte, DeleteStorage> storage;
    size_t constructed = 0;
    DestroyVolume destroy;

    void allocate(size_t count) {
        if (count > SIZE_MAX / volumeSize)
            throw std::length_error("Build-volume selection is too large");
        storage.reset(count ? static_cast<std::byte *>(::operator new(count * volumeSize))
                            : nullptr);
    }

    ~OwnedVolumes() {
        while (constructed)
            destroy(storage.get() + --constructed * volumeSize);
    }
};

// PrintProjectContext has a nontrivial volume vector, QString at+0x28 and
// trailing Qt shared-data reference at+0x60. This is the SDK ProjectStore's
// audited copy sequence. Never retain a shallow copy across queued work.
inline void copyContext(uintptr_t base, void *destination, const void *source,
                        const int *indices = nullptr, size_t count = 0,
                        const QString *name = nullptr) {
    const auto *bytes = static_cast<const std::byte *>(source);
    auto *target = static_cast<std::byte *>(destination);
    VolumeSpan original;
    std::memcpy(&original, bytes + volumesOffset, sizeof(original));
    const size_t total = original.begin ? (original.end - original.begin) / volumeSize : 0;
    const size_t selectedCount = count ? count : total;
    OwnedVolumes selected{
        nullptr, 0,
        preform::sdk::function<DestroyVolume>(base, preform::offsets::destroy_build_volume)};
    selected.allocate(selectedCount);
    std::optional<size_t> active{0};
    std::optional<size_t> originalActive;
    std::memcpy(&originalActive, bytes, sizeof(originalActive));
    const auto copy = preform::sdk::function<CopyVolume>(base, preform::offsets::copy_build_volume);
    for (size_t position = 0; position < selectedCount; ++position) {
        const size_t index = count ? size_t(indices[position]) : position;
        if (index >= total)
            throw std::out_of_range("InvalidSavedBuildVolume");
        copy(selected.storage.get() + position * volumeSize, original.begin + index * volumeSize);
        ++selected.constructed;
        if (originalActive && *originalActive == index)
            active = position;
    }
    std::memcpy(target, bytes, 16);
    if (count)
        std::memcpy(target, &active, sizeof(active));
    const VolumeSpan span{
        selected.storage.get(),
        selectedCount ? selected.storage.get() + selectedCount * volumeSize : nullptr,
        selectedCount ? selected.storage.get() + selectedCount * volumeSize : nullptr};
    std::memcpy(target + volumesOffset, &span, sizeof(span));
    new (target + 0x28) QString(name ? *name : *reinterpret_cast<const QString *>(bytes + 0x28));
    std::memcpy(target + 0x40, bytes + 0x40, 40);
    auto *reference = *reinterpret_cast<std::atomic<int> *const *>(bytes + 0x60);
    if (reference)
        reference->fetch_add(1, std::memory_order_relaxed);
    selected.constructed = 0;
    (void)selected.storage.release();
}

class OwnedProjectContext {
    uintptr_t base;
    alignas(8) std::array<std::byte, projectSize> context;

  public:
    OwnedProjectContext(uintptr_t library, const void *source, const int *indices = nullptr,
                        size_t count = 0, const QString *name = nullptr)
        : base(library) {
        copyContext(base, context.data(), source, indices, count, name);
    }
    OwnedProjectContext(const OwnedProjectContext &) = delete;
    ~OwnedProjectContext() {
        preform::sdk::function<void (*)(void *)>(base, preform::offsets::destroy_project_context)(
            context.data());
    }
    const void *get() const {
        return context.data();
    }
};
} // namespace preform::project
