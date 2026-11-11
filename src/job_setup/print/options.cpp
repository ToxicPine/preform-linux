#include "native/bridge.hpp"
#include "native/sdk.hpp"
#include <QtCore/QJsonObject>
#include <QtCore/QMetaType>
#include <QtCore/QObject>
#include <QtCore/QUuid>
#include <algorithm>
#include <array>
#include <cmath>
#include <cstddef>
#include <exception>
#include <memory>
#include <new>
#include <optional>
#include <stdexcept>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

struct PrinterCapabilityFunctions {
    const void *fromModel;
    const void *jobLabel;
    const void *seamline;
    const void *bp2;
    const void *timelapse;
};

namespace {
PrinterCapabilityFunctions printerCapabilityFunctions(uintptr_t base) {
    PrinterCapabilityFunctions f{};
    f.fromModel = preform::sdk::address(base, preform::offsets::printer_type_from_model);
    f.jobLabel = preform::sdk::address(base, preform::offsets::printer_job_label_supported);
    f.seamline = preform::sdk::address(base, preform::offsets::printer_seamline_supported);
    f.bp2 = preform::sdk::address(base, preform::offsets::printer_bp2_supported);
    f.timelapse = preform::sdk::address(base, preform::offsets::printer_timelapse_supported);
    return f;
}
} // namespace
static_assert(sizeof(PrinterCapabilityFunctions) == 5 * sizeof(void *));

struct Bp2Functions {
    const void *baseMaterial;
    const void *copyProvider;
    const void *materialSupports;
    const void *defaultRaftRange;
    const void *setRaftThickness;
    const void *setBaseMaterial;
};

namespace {
Bp2Functions bp2Functions(uintptr_t base) {
    Bp2Functions f{};
    f.baseMaterial = preform::sdk::address(base, preform::offsets::print_setting_base_material);
    f.copyProvider = preform::sdk::address(base, preform::offsets::copy_material_provider);
    f.materialSupports = preform::sdk::address(base, preform::offsets::material_support_knobs);
    f.defaultRaftRange = preform::sdk::address(base, preform::offsets::default_support_raft_range);
    f.setRaftThickness = preform::sdk::address(base, preform::offsets::set_support_raft_thickness);
    f.setBaseMaterial =
        preform::sdk::address(base, preform::offsets::set_print_setting_base_material);
    return f;
}
} // namespace
static_assert(sizeof(Bp2Functions) == 6 * sizeof(void *));

namespace {
using preform::bridge::nativeObject;
using preform::bridge::translateExceptions;
} // namespace

// The pinned FormlabsPrinterType is a trivial four-byte gadget. Keep native
// calls that can throw behind this boundary; policy stays in the SDK.
extern "C" int preform_printer_capabilities(uintptr_t base, const QVariant *model,
                                            QVariantMap *result, QString *message) noexcept {
    const PrinterCapabilityFunctions resolved = printerCapabilityFunctions(base);
    const PrinterCapabilityFunctions *functions = &resolved;
    if (!base || !model || !result || !message)
        return -1;
    result->clear();
    return translateExceptions(*message, [&] {
        const auto modelType = QMetaType::fromName("PreForm::MachineTypeModel");
        if (!modelType.isValid() || model->metaType() != modelType || modelType.sizeOf() != 16 ||
            !*static_cast<const void *const *>(model->constData())) {
            *message = QStringLiteral("ExpectedNativePrinterTypeModel");
            return 0;
        }
        using FromModel = uint32_t (*)(const void *);
        const auto printer = reinterpret_cast<FromModel>(const_cast<void *>(functions->fromModel))(
            model->constData());
        using Supported = bool (*)(const void *);
        const auto supported = [&](const void *function) {
            return reinterpret_cast<Supported>(const_cast<void *>(function))(&printer);
        };
        result->insert(QStringLiteral("job_label_supported"), supported(functions->jobLabel));
        result->insert(QStringLiteral("seamline_supported"), supported(functions->seamline));
        result->insert(QStringLiteral("bp2_supported"), supported(functions->bp2));
        result->insert(QStringLiteral("timelapse_supported"), supported(functions->timelapse));
        return 1;
    });
}

// Native knob mutation can allocate and throw; keep unwinding within C++.
extern "C" int preform_apply_print_options(uintptr_t base, QObject *profile, bool minimize,
                                           const bool *recordTimelapse, QString *message) noexcept {
    if (!base || !profile || !message)
        return -1;
    const void *seamline =
        preform::sdk::address(base, preform::offsets::set_print_setting_minimize_seamline);
    const void *timelapse =
        preform::sdk::address(base, preform::offsets::set_print_setting_timelapse);
    return translateExceptions(*message, [&] {
        if (!profile->inherits("PreForm::PrintSettings::QmlPrintSetting"))
            throw std::invalid_argument("Expected a native print setting");
        static_assert(sizeof(QObject) == 16);
        auto *payload = reinterpret_cast<std::byte *>(profile) + sizeof(QObject);
        using Set = void (*)(void *, bool);
        reinterpret_cast<Set>(const_cast<void *>(seamline))(payload, minimize);
        if (recordTimelapse)
            reinterpret_cast<Set>(const_cast<void *>(timelapse))(payload, *recordTimelapse);
        return 1;
    });
}

extern "C" int preform_apply_bp2(uintptr_t base, QObject *profile, size_t providerSize,
                                 QString *message) noexcept {
    const Bp2Functions resolved = bp2Functions(base);
    const Bp2Functions *functions = &resolved;
    if (!base || !profile || !message)
        return -1;
    return translateExceptions(*message, [&] {
        if (!profile->inherits("PreForm::PrintSettings::QmlPrintSetting"))
            throw std::invalid_argument("ExpectedNativePrintSetting");
        auto *payload = reinterpret_cast<std::byte *>(profile) + sizeof(QObject);
        using Get = const void *(*)(const void *);
        using Copy = void (*)(void *, const void *);
        const auto *base =
            reinterpret_cast<Get>(const_cast<void *>(functions->baseMaterial))(payload);
        auto provider = nativeObject(providerSize, [&](void *storage) {
            reinterpret_cast<Copy>(const_cast<void *>(functions->copyProvider))(storage, base);
        });
        using DefaultRange = std::vector<double> (*)();
        const auto range =
            reinterpret_cast<DefaultRange>(const_cast<void *>(functions->defaultRaftRange))();
        if (range.size() != 2 || !std::isfinite(range[1]) || range[0] > range[1])
            throw std::runtime_error("InvalidNativeDefaultRaftThicknessRange");
        // Each copied provider owns its knob-group QObjects; their data detaches
        // on mutation. Modify that copy, retaining the source profile's COW data.
        auto *supports = const_cast<void *>(
            reinterpret_cast<Get>(const_cast<void *>(functions->materialSupports))(provider.get()));
        using SetThickness = bool (*)(void *, double);
        reinterpret_cast<SetThickness>(const_cast<void *>(functions->setRaftThickness))(supports,
                                                                                        range[1]);
        // Match the desktop: replace base material and let the SDK reset public
        // fields and invalidate derived caches with its own native semantics.
        using SetBase = void (*)(void *, const void *);
        reinterpret_cast<SetBase>(const_cast<void *>(functions->setBaseMaterial))(payload,
                                                                                  provider.get());
        return 1;
    });
}
