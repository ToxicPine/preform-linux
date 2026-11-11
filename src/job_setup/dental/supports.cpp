#include "server_registry.hpp"
#include <QtCore/QObject>
#include <QtCore/QVariant>
#include <array>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <memory>
#include <new>
#include <string>

namespace {
static_assert(sizeof(QObject) == 16);
using Construct = void (*)(void *, const void *);
using Destroy = void (*)(void *);

// SupportSettingsDefaults is 392 bytes with GCC's 32-byte std::string.
// The Mac value is 344 bytes: six strings account for the entire difference.
struct Range {
    double minimum;
    double maximum;
    std::string name;
    double value;
};
static_assert(sizeof(Range) == 56);
struct Defaults {
    double pointMinimum, gentleWarning, strongWarning, pointMaximum, pointDefault;
    Range raft;
    double extra;
    Range ranges[5];
    int raftType;
    bool label, internal, bundled, breakaway;
};
static_assert(sizeof(Defaults) == 392);
static_assert(offsetof(Defaults, ranges) == 0x68);
static_assert(offsetof(Defaults, raftType) == 0x180);

// Read trivial fields as bytes and borrow the actual std::string subobjects;
// the layout declarations above describe offsets, not C++ aliasing types.
template <typename T> T scalar(const std::byte *storage, size_t offset) {
    T value;
    std::memcpy(&value, storage + offset, sizeof(value));
    return value;
}
QVariantMap rangeMap(const std::byte *storage) {
    const auto *name =
        std::launder(reinterpret_cast<const std::string *>(storage + offsetof(Range, name)));
    return {{QStringLiteral("min"), scalar<double>(storage, offsetof(Range, minimum))},
            {QStringLiteral("max"), scalar<double>(storage, offsetof(Range, maximum))},
            {QStringLiteral("name"), QString::fromStdString(*name)},
            {QStringLiteral("defaultValue"), scalar<double>(storage, offsetof(Range, value))}};
}
QVariantMap describe(const std::byte *storage) {
    const auto pointMinimum = scalar<double>(storage, offsetof(Defaults, pointMinimum));
    const auto gentleWarning = scalar<double>(storage, offsetof(Defaults, gentleWarning));
    const auto strongWarning = scalar<double>(storage, offsetof(Defaults, strongWarning));
    const auto pointMaximum = scalar<double>(storage, offsetof(Defaults, pointMaximum));
    const auto pointDefault = scalar<double>(storage, offsetof(Defaults, pointDefault));
    const auto raftType = scalar<int>(storage, offsetof(Defaults, raftType));
    const auto label = scalar<bool>(storage, offsetof(Defaults, label));
    const auto internal = scalar<bool>(storage, offsetof(Defaults, internal));
    const auto bundled = scalar<bool>(storage, offsetof(Defaults, bundled));
    const auto breakaway = scalar<bool>(storage, offsetof(Defaults, breakaway));
    // Preserve the native equality inputs, including ranges not shown here.
    // Also compare density and the final defaults: upstream overlooks these,
    // leaving reset controls stale when only those material settings change.
    QVariantList comparison{pointMinimum,
                            gentleWarning,
                            strongWarning,
                            pointMaximum,
                            pointDefault,
                            scalar<double>(storage, offsetof(Defaults, extra)),
                            rangeMap(storage + offsetof(Defaults, raft))};
    for (size_t i = 0; i < 5; ++i)
        comparison.append(rangeMap(storage + offsetof(Defaults, ranges) + i * sizeof(Range)));
    comparison.append(raftType);
    comparison.append(label);
    comparison.append(internal);
    comparison.append(bundled);
    comparison.append(breakaway);
    const QVariantMap point{{QStringLiteral("min"), pointMinimum},
                            {QStringLiteral("max"), pointMaximum},
                            {QStringLiteral("name"), QStringLiteral("touchpoint_size_mm")},
                            {QStringLiteral("defaultValue"), pointDefault}};
    return {{QStringLiteral("raftTypeDefault"), raftType},
            {QStringLiteral("includeRaftLabelDefault"), label},
            {QStringLiteral("useBreakawaySupportsDefault"), breakaway},
            {QStringLiteral("internalSupportsDefault"), internal},
            {QStringLiteral("bundledSupportsDefault"), bundled},
            {QStringLiteral("densityRange"),
             rangeMap(storage + offsetof(Defaults, ranges) + 4 * sizeof(Range))},
            {QStringLiteral("pointSizeRange"), point},
            {QStringLiteral("pointSizeGeneralWarningThreshold_mm"), float(gentleWarning)},
            {QStringLiteral("pointSizeMaterialWarningThreshold_mm"), float(strongWarning)},
            {QStringLiteral("comparison"), comparison}};
}
} // namespace

extern "C" int preform_job_support_defaults(uintptr_t base, const QObject *profile,
                                            size_t materialSize, void *settings,
                                            QVariantMap *result) noexcept {
    if (!base || !settings || !result ||
        (profile && !profile->inherits("PreForm::PrintSettings::QmlPrintSetting")))
        return -1;
    try {
        result->clear();
        if (!profile) {
            using Default = void (*)(void *);
            reinterpret_cast<Default>(base +
                                      preform::offsets::construct_support_settings)(settings);
            return 1;
        }
        // Disengaged optional<IdAndCapabilities>, as in the desktop step.
        alignas(8) const std::array<std::byte, 72> machine{};
        using Reduce = void (*)(void *, const void *, const void *);
        const auto release = [](void *p) { ::operator delete(p); };
        std::unique_ptr<void, decltype(release)> storage{::operator new(materialSize), release};
        reinterpret_cast<Reduce>(base + preform::offsets::print_setting_knobs)(
            storage.get(), reinterpret_cast<const std::byte *>(profile) + sizeof(QObject),
            machine.data());
        const std::unique_ptr<QObject> material{static_cast<QObject *>(storage.release())};
        reinterpret_cast<Construct>(base + preform::offsets::default_support_settings)(
            settings, material.get());
        alignas(Defaults) std::array<std::byte, sizeof(Defaults)> info;
        reinterpret_cast<Construct>(base + preform::offsets::construct_support_defaults)(
            info.data(), material.get());
        const std::unique_ptr<void, Destroy> owner{
            info.data(),
            reinterpret_cast<Destroy>(base + preform::offsets::destroy_support_defaults)};
        *result = describe(info.data());
        return 1;
    } catch (...) {
        return -1;
    }
}

extern "C" int preform_job_support_equal(uintptr_t base, const void *left, const void *right,
                                         bool *result) noexcept {
    if (!base || !left || !right || !result)
        return -1;
    try {
        using Equal = bool (*)(const void *, const void *);
        *result =
            reinterpret_cast<Equal>(base + preform::offsets::support_settings_equal)(left, right);
        return 1;
    } catch (...) {
        return -1;
    }
}

extern "C" int preform_job_support_to_qml(uintptr_t base, const void *settings,
                                          QVariantMap *result) noexcept {
    if (!base || !settings || !result)
        return -1;
    try {
        using ToQml = QVariantMap (*)(const void *);
        *result =
            reinterpret_cast<ToQml>(base + preform::offsets::support_settings_to_qml)(settings);
        return 1;
    } catch (...) {
        return -1;
    }
}
