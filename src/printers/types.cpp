#include "native/sdk.hpp"
#include "server_registry.hpp"
#include <QtCore/QIterable>
#include <QtCore/QMetaContainer>
#include <QtCore/QMetaType>
#include <QtCore/QObject>
#include <QtCore/QUrl>
#include <QtCore/QVariantList>
#include <QtCore/QVariantMap>
#include <array>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <limits>
#include <memory>

namespace {
using Destroy = void (*)(void *);
struct Functions {
    QUrl (*image)(const void *);
    QUrl (*link)(const void *);
    void (*icons)(void *, const void *);
    void (*models)(void *, const void *);
    Destroy destroyModels;
    size_t (*count)(const void *, const void *, bool);
    size_t (*total)(const void *, bool);
    std::array<int32_t, 3> (*dimensions)(const void *);
    int (*technology)(const void *);
};

Functions typeFunctions(uintptr_t base) {
    Functions f{};
    f.image = preform::sdk::function<decltype(f.image)>(base, preform::offsets::printer_type_image);
    f.link = preform::sdk::function<decltype(f.link)>(base, preform::offsets::printer_type_link);
    f.icons = preform::sdk::function<decltype(f.icons)>(
        base, preform::offsets::construct_printer_type_icons);
    f.models = preform::sdk::function<decltype(f.models)>(
        base, preform::offsets::printer_supported_models);
    f.destroyModels = preform::sdk::function<decltype(f.destroyModels)>(
        base, preform::offsets::destroy_machine_models);
    f.count = preform::sdk::function<decltype(f.count)>(base, preform::offsets::printer_type_count);
    f.total =
        preform::sdk::function<decltype(f.total)>(base, preform::offsets::printer_type_total_count);
    f.dimensions = preform::sdk::function<decltype(f.dimensions)>(
        base, preform::offsets::printer_build_dimensions);
    f.technology =
        preform::sdk::function<decltype(f.technology)>(base, preform::offsets::printer_technology);
    return f;
}
void destroyIcons(void *storage) {
    // The pinned constructor owns three QUrl subobjects, at +0, +8 and +16.
    for (size_t index = 3; index > 0; --index)
        reinterpret_cast<QUrl *>(static_cast<std::byte *>(storage) + (index - 1) * sizeof(QUrl))
            ->~QUrl();
}
} // namespace

extern "C" int preform_cloud_queue_has_machine(uintptr_t base, const QObject *queue,
                                               const QVariant *machine, bool *present) noexcept {
    if (!base || !queue || !machine || !present)
        return -1;
    try {
        const auto modelType = QMetaType::fromName("PreForm::MachineTypeModel");
        if (!queue->inherits("PreForm::CloudQueue::Device::CloudQueueRemoteDevice") ||
            modelType.sizeOf() != 16 || machine->metaType() != modelType)
            return 0;
        // The pinned Linux SysV ABI passes absl::Span<const MachineTypeModel>
        // as its data pointer and element count. Borrow one live Qt value.
        using Contains = bool (*)(const QObject *, const void *, size_t);
        *present = reinterpret_cast<Contains>(base + preform::offsets::cloud_queue_has_machine)(
            queue, machine->constData(), 1);
        return 1;
    } catch (...) {
        return -1;
    }
}

extern "C" bool preform_printer_type_name(uintptr_t base, const QVariant *machine,
                                          QVariant *result) noexcept {
    if (!base || !machine || !result)
        return false;
    try {
        const auto modelType = QMetaType::fromName("PreForm::MachineTypeModel");
        const auto nameType =
            QMetaType::fromName("PreForm::PreFormPluginManager::FormlabsPrinterType::PrinterName");
        if (modelType.sizeOf() != 16 || machine->metaType() != modelType || nameType.sizeOf() != 4)
            return false;
        const auto name = preform::sdk::function<uint32_t (*)(const void *)>(
            base, preform::offsets::printer_type_from_model)(machine->constData());
        *result = QVariant{nameType, &name};
        return true;
    } catch (...) {
        return false;
    }
}

// Result: 1 valid policy, 0 rejected input, -1 contract/exception failure.
extern "C" int preform_printer_camera_policy(uintptr_t base, const QVariant *machine, int *family,
                                             bool *available, double *aspectRatio) noexcept {
    if (!base || !machine || !family || !available || !aspectRatio)
        return -1;
    try {
        const auto modelType = QMetaType::fromName("PreForm::MachineTypeModel");
        if (modelType.sizeOf() != 16 || machine->metaType() != modelType)
            return 0;
        const auto nameType =
            QMetaType::fromName("PreForm::PreFormPluginManager::FormlabsPrinterType::PrinterName");
        if (nameType.sizeOf() != 4)
            return -1;
        using From = uint32_t (*)(const void *);
        const auto type = reinterpret_cast<From>(base + preform::offsets::printer_type_from_model)(
            machine->constData());
        // FormlabsPrinterType contains its four-byte PrinterName. Keep its
        // methods and the machine-family classification in the SDK.
        *family = reinterpret_cast<int (*)(const void *)>(
            base + preform::offsets::printer_machine_family)(&type);
        *available = reinterpret_cast<bool (*)(const void *)>(
            base + preform::offsets::printer_camera_available)(&type);
        *aspectRatio = reinterpret_cast<double (*)(const void *)>(
            base + preform::offsets::printer_camera_aspect_ratio)(&type);
        if (*family < 0 || *family > 5 || !std::isfinite(*aspectRatio) || *aspectRatio <= 0)
            return -1;
        return 1;
    } catch (...) {
        return -1;
    }
}

// Build the registered SDK QList through Qt's native mutable sequence view.
// No duplicate C++ definition of MachineTypeModel or its container is needed.
extern "C" bool preform_machine_model_list(const QVariantList *input, QVariant *result) noexcept {
    if (!input || !result)
        return false;
    try {
        const auto listType = QMetaType::fromName("QList<PreForm::MachineTypeModel>");
        const auto modelType = QMetaType::fromName("PreForm::MachineTypeModel");
        if (!listType.isValid() || modelType.sizeOf() != 16)
            return false;
        QVariant converted{listType};
        QIterable<QMetaSequence> sequence{QMetaSequence{}, static_cast<uint16_t *>(nullptr)};
        if (!QMetaType::view(listType, converted.data(),
                             QMetaType::fromType<QIterable<QMetaSequence>>(), &sequence))
            return false;
        if (sequence.metaContainer().valueMetaType() != modelType ||
            !sequence.metaContainer().canAddValueAtEnd())
            return false;
        for (const auto &model : *input) {
            if (model.metaType() != modelType)
                return false;
            sequence.metaContainer().addValueAtEnd(sequence.mutableIterable(), model.constData());
        }
        if (sequence.size() != input->size())
            return false;
        *result = std::move(converted);
        return true;
    } catch (...) {
        return false;
    }
}

// Owning SDK containers and exceptions stay inside C++; Qt role/selection
// policy remains in Zig. The native vector destructor releases every model.
extern "C" bool preform_printer_type_details(uintptr_t base, const QObject *source,
                                             const QVariant *type, QVariantMap *result) noexcept {
    const Functions resolved = typeFunctions(base);
    const Functions *functions = &resolved;
    if (!base || !type || !result ||
        (source && !source->inherits("PreForm::UI::ListModels::JobSetupPrintersListModel")))
        return false;
    try {
        const auto typeMeta =
            QMetaType::fromName("PreForm::PreFormPluginManager::FormlabsPrinterType");
        const auto modelMeta = QMetaType::fromName("PreForm::MachineTypeModel");
        if (!typeMeta.isValid() || type->metaType() != typeMeta || typeMeta.sizeOf() != 4 ||
            modelMeta.sizeOf() != 16 || sizeof(QUrl) != 8)
            return false;
        const auto *printer = type->constData();
        const auto name = *static_cast<const uint32_t *>(printer);
        alignas(8) std::array<std::byte, 24> icons{};
        functions->icons(icons.data(), printer);
        const std::unique_ptr<void, Destroy> iconsOwner{icons.data(), destroyIcons};
        alignas(8) std::array<std::byte *, 3> models{};
        functions->models(models.data(), printer);
        const std::unique_ptr<void, Destroy> modelsOwner{models.data(), functions->destroyModels};
        QVariantList supported;
        for (auto *model = models[0]; model != models[1]; model += 16)
            supported.append(QVariant{modelMeta, model});
        // The desktop deliberately excludes virtual printers from type counts.
        const auto count = !source      ? size_t{0}
                           : name == 15 ? functions->total(source, false)
                                        : functions->count(source, models.data(), false);
        if (count > static_cast<size_t>(std::numeric_limits<int>::max()))
            return false;
        const auto dimensions = functions->dimensions(printer);
        const auto icon = [&](size_t index) {
            return *reinterpret_cast<const QUrl *>(icons.data() + index * sizeof(QUrl));
        };
        *result = {{QStringLiteral("imageUrl"), functions->image(printer)},
                   {QStringLiteral("learnMoreUrl"), functions->link(printer)},
                   {QStringLiteral("selectedIconUrl"), icon(0)},
                   {QStringLiteral("normalIconUrl"), icon(1)},
                   {QStringLiteral("hiddenIconUrl"), icon(2)},
                   {QStringLiteral("printerCount"), static_cast<int>(count)},
                   {QStringLiteral("supportedMachineTypes"), supported},
                   {QStringLiteral("technology"), functions->technology(printer)},
                   {QStringLiteral("buildVolumeDimensions"),
                    QVariantList{dimensions[0], dimensions[1], dimensions[2]}}};
        return true;
    } catch (...) {
        return false;
    }
}
