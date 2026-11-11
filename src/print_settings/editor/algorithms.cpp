#include "print_settings/editor/profile.hpp"
#include <array>

namespace {
bool isProfile(const QObject *object) {
    return object && object->inherits("PreForm::PrintSettings::QmlPrintSetting");
}
} // namespace

extern "C" int preform_editor_set_algorithms(uintptr_t base, QObject *profile,
                                             const QObject *const *algorithms,
                                             size_t count) noexcept {
    if (!base || !isProfile(profile) || (count && !algorithms))
        return -1;
    try {
        for (size_t index = 0; index < count; ++index)
            if (!algorithms[index] ||
                !algorithms[index]->inherits("PreForm::PrintSettings::QmlAlgorithmProfile"))
                return -1;
        // The pinned GCC vector has three pointers. Its SDK growth insertion
        // copies and owns every AlgorithmProfile; the native destructor handles
        // both normal and exceptional exits. No element layout is mirrored.
        std::array<void *, 3> values{};
        using Destroy = void (*)(void *);
        const std::unique_ptr<void, Destroy> owner{
            values.data(),
            reinterpret_cast<Destroy>(base + preform::offsets::editor_destroy_algorithms)};
        using Append = void (*)(void *, void *, const void *);
        const auto append =
            reinterpret_cast<Append>(base + preform::offsets::editor_append_algorithm);
        for (size_t index = 0; index < count; ++index)
            append(values.data(), values[1],
                   reinterpret_cast<const std::byte *>(algorithms[index]) + sizeof(QObject));
        using Set = void (*)(QObject *, const void *);
        reinterpret_cast<Set>(base + preform::offsets::editor_set_algorithms)(profile,
                                                                              values.data());
        return 1;
    } catch (...) {
        return -1;
    }
}

extern "C" int preform_editor_copy_algorithms(uintptr_t base, QObject *target,
                                              const QObject *source) noexcept {
    if (!base || !isProfile(target) || !isProfile(source))
        return -1;
    try {
        using Get = const void *(*)(const void *);
        const auto *values = reinterpret_cast<Get>(base + preform::offsets::editor_get_algorithms)(
            reinterpret_cast<const std::byte *>(source) + sizeof(QObject));
        if (!values)
            return -1;
        using Set = void (*)(QObject *, const void *);
        reinterpret_cast<Set>(base + preform::offsets::editor_set_algorithms)(target, values);
        return 1;
    } catch (...) {
        return -1;
    }
}
