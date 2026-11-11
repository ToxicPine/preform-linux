#include "printers/provider.hpp"
#include <QtCore/QJsonObject>
#include <QtCore/QMetaMethod>
#include <QtCore/QMetaProperty>
#include <QtCore/QMetaType>
#include <QtCore/QVariantMap>
#include <array>
#include <cstddef>
#include <cstring>
#include <stdexcept>
#include <string>

namespace {
QVariant gadgetValue(const QVariant &gadget) {
    const auto *meta = gadget.metaType().metaObject();
    const auto index = meta ? meta->indexOfProperty("value") : -1;
    if (index < 0)
        throw std::invalid_argument("InvalidNativeStringValue");
    const auto value = meta->property(index).readOnGadget(gadget.constData());
    if (value.metaType() != QMetaType::fromType<QString>())
        throw std::invalid_argument("InvalidNativeStringValue");
    return value;
}

QMetaType productNameType(uintptr_t base) {
    const auto *interface = reinterpret_cast<const QtPrivate::QMetaTypeInterface *>(
        base + preform::offsets::product_name_type);
    const QMetaType valueType{interface};
    if (valueType.sizeOf() != 40 || valueType.alignOf() != 8 ||
        std::strcmp(valueType.name(), "PreForm::ProductName") != 0)
        throw std::invalid_argument("InvalidNativeProductNameType");
    valueType.registerType();
    return valueType;
}

QVariant productNameForId(uintptr_t base, const QVariant &machine) {
    const auto modelType = QMetaType::fromName("PreForm::MachineTypeId");
    if (machine.metaType() != modelType || modelType.sizeOf() != 40)
        throw std::invalid_argument("InvalidNativeMachineType");
    const auto valueType = productNameType(base);
    // optional<ProductName>: 40-byte payload, engagement byte at +40, size 48.
    // The return uses a hidden result pointer before the machine-ID reference.
    auto storage = std::make_unique<std::byte[]>(48);
    using Get = void (*)(void *, const void *);
    const auto getName = reinterpret_cast<Get>(base + preform::offsets::printer_product_name);
    getName(storage.get(), machine.constData());
    if (storage[40] != std::byte{0} && storage[40] != std::byte{1})
        throw std::invalid_argument("InvalidNativeProductNameResult");
    const auto destroy = [valueType, engaged = storage[40] == std::byte{1}](void *object) {
        if (engaged)
            valueType.destruct(object);
    };
    const std::unique_ptr<void, decltype(destroy)> constructed{storage.get(), destroy};
    return QVariant{valueType, storage[40] == std::byte{1} ? storage.get() : nullptr};
}

QVariant productName(uintptr_t base, const QObject *printer) {
    const auto result = productNameForId(base, printer->property("machineTypeId"));
    if (printer->property("formAutoConnected").toBool()) {
        // The pinned ProductName's first member is a GNU std::string (audited
        // constructor/copy/destructor and gadget getter). Start from the native
        // default so its remaining state keeps native defaults after assignment.
        static_assert(sizeof(std::string) == 32);
        QVariant decorated{result.metaType()};
        auto *text = reinterpret_cast<std::string *>(decorated.data());
        if (!text->empty() || !gadgetValue(decorated).toString().isEmpty())
            throw std::invalid_argument("InvalidNativeProductNameLayout");
        *text = gadgetValue(result).toString().toStdString() + " (Auto)";
        return decorated;
    }
    return result;
}

QVariant machineId(uintptr_t base, const QString &text) {
    const auto type = QMetaType::fromName("PreForm::MachineTypeId");
    if (type.sizeOf() != 40 || type.alignOf() != 8)
        throw std::invalid_argument("InvalidNativeMachineType");
    alignas(8) std::array<std::byte, 40> storage;
    using Construct = void (*)(void *, const QString &);
    reinterpret_cast<Construct>(base + preform::offsets::construct_machine_type_id)(storage.data(),
                                                                                    text);
    const auto destroy = [type](void *object) { type.destruct(object); };
    const std::unique_ptr<void, decltype(destroy)> owner{storage.data(), destroy};
    return QVariant{type, storage.data()};
}

QVariant printerMachine(const QObject *printer) {
    const auto machine = printer->property("machineTypeModel");
    const auto type = QMetaType::fromName("PreForm::MachineTypeModel");
    if (type.sizeOf() != 16 || machine.metaType() != type)
        throw std::invalid_argument("InvalidNativeMachineModel");
    return machine;
}

// These pinned typed strings have a GNU std::string prefix and trivial cached
// validation state. Their audited getters/destructors access only that prefix.
void destroyString(void *storage) {
    std::destroy_at(static_cast<std::string *>(storage));
}

std::optional<QString> materialDescription(uintptr_t base, const void *registry,
                                           const QVariant &machine, const QString &code) {
    if (code.isEmpty())
        return std::nullopt;
    const auto text = code.toStdString();
    using BaseCode = void (*)(void *, const std::string &);
    alignas(8) std::array<std::byte, 40> baseCode;
    reinterpret_cast<BaseCode>(base + preform::offsets::material_code_base)(baseCode.data(), text);
    const std::unique_ptr<void, decltype(&destroyString)> baseOwner{baseCode.data(), destroyString};
    // optional<MaterialName>: 40-byte payload, engagement at +40, total size 48.
    alignas(8) std::array<std::byte, 48> name{};
    using Name = void (*)(void *, const void *, const void *, const void *);
    reinterpret_cast<Name>(base + preform::offsets::material_name_for_base_code)(
        name.data(), registry, machine.constData(), baseCode.data());
    if (name[40] == std::byte{0})
        return std::nullopt;
    if (name[40] != std::byte{1})
        throw std::invalid_argument("InvalidNativeMaterialNameResult");
    const std::unique_ptr<void, decltype(&destroyString)> nameOwner{name.data(), destroyString};
    // MaterialVersion is the same two-word return used by the version selector.
    struct Version {
        uint64_t major, minor;
    };
    using GetVersion = Version (*)(const std::string &);
    using Label = QString (*)(const void *);
    const auto version =
        reinterpret_cast<GetVersion>(base + preform::offsets::material_code_version)(text);
    const auto label =
        reinterpret_cast<Label>(base + preform::offsets::material_version_label)(&version);
    return QString::fromStdString(*static_cast<const std::string *>(nameOwner.get())) +
           QStringLiteral(" ") + label;
}
} // namespace

extern "C" int preform_register_printer_information_types(uintptr_t base) noexcept {
    if (!base)
        return -1;
    try {
        productNameType(base);
        return 1;
    } catch (...) {
        return -1;
    }
}

// Result: 1 retained/found, 0 absent, -1 contract/exception failure.
extern "C" int preform_retain_printer(uintptr_t base, const QObject *provider,
                                      const QObject *printer, void *result) noexcept {
    const auto find = preform::printers::finder(base, provider);
    if (!find || !printer || !result || !printer->inherits("PreForm::Printer::I_Printer"))
        return -1;
    try {
        auto found =
            find(provider, [printer](const QObject *candidate) { return candidate == printer; });
        if (!found)
            return 0;
        new (result) std::shared_ptr<QObject>(std::move(*found));
        return 1;
    } catch (...) {
        return -1;
    }
}

extern "C" int preform_find_printer_serial(uintptr_t base, const QObject *provider,
                                           const QString *machine, const QString *serial,
                                           void *result) noexcept {
    const auto find = preform::printers::finder(base, provider);
    if (!find || !machine || !serial || !result)
        return -1;
    try {
        const auto id = machineId(base, *machine);
        // SerialNumber's audited conversion reads its std::string prefix.
        using PrinterId = std::optional<QString> (*)(const void *, const std::string &);
        const auto printerId = reinterpret_cast<PrinterId>(
            base + preform::offsets::printer_id_from_serial)(id.constData(), serial->toStdString());
        if (!printerId)
            return 0;
        auto found = find(provider, [&](const QObject *candidate) {
            return candidate->property("printerId").toString() == *printerId;
        });
        if (!found)
            return 0;
        new (result) std::shared_ptr<QObject>(std::move(*found));
        return 1;
    } catch (...) {
        return -1;
    }
}

extern "C" int preform_device_material_description(uintptr_t base, const void *registry,
                                                   const QObject *printer, const QString *code,
                                                   QString *result) noexcept {
    if (!base || !registry || !printer || !code || !result ||
        !printer->inherits("PreForm::Printer::I_Printer"))
        return -1;
    try {
        const auto description =
            materialDescription(base, registry, printerMachine(printer), *code);
        if (!description)
            return 0;
        *result = *description;
        return 1;
    } catch (...) {
        return -1;
    }
}

extern "C" int preform_fleet_member_information(uintptr_t base, const void *registry,
                                                const QObject *printer,
                                                QVariantMap *result) noexcept {
    if (!base || !registry || !printer || !result ||
        !printer->inherits("PreForm::Printer::I_Printer"))
        return -1;
    try {
        auto machine = printerMachine(printer);
        const auto idType = QMetaType::fromName("PreForm::MachineTypeId");
        const auto *meta = machine.metaType().metaObject();
        const auto getId = meta ? meta->indexOfMethod("getId()") : -1;
        if (getId < 0 || idType.sizeOf() != 40)
            return -1;
        QVariant id{idType};
        if (!meta->method(getId).invokeOnGadget(machine.data(),
                                                QGenericReturnArgument(idType.name(), id.data())))
            return -1;
        const auto *impl = *static_cast<const void *const *>(machine.constData());
        if (!impl)
            return -1;
        using UniqueId = QString (*)(const void *);
        const auto key =
            reinterpret_cast<UniqueId>(base + preform::offsets::machine_model_unique_id)(impl);
        QVariantMap next{{QStringLiteral("machine"), machine},
                         {QStringLiteral("machineTypeId"), id},
                         {QStringLiteral("productName"), productNameForId(base, id)},
                         {QStringLiteral("machineKey"), key}};
        const auto code = printer->property("primaryMaterialCode");
        if (code.metaType() != QMetaType::fromType<QString>())
            return -1;
        const auto description = materialDescription(base, registry, machine, code.toString());
        if (description)
            next.insert(QStringLiteral("material"), *description);
        *result = std::move(next);
        return 1;
    } catch (...) {
        return -1;
    }
}

extern "C" int preform_cloud_queue_information(uintptr_t base, const QObject *queue,
                                               QVariantMap *result) noexcept {
    if (!base || !queue || !result)
        return -1;
    try {
        const auto *meta =
            reinterpret_cast<const QMetaObject *>(base + preform::offsets::cloud_queue_meta);
        if (!meta->cast(queue))
            return -1;
        using Get = QJsonObject (*)(const QObject *);
        *result = reinterpret_cast<Get>(base + preform::offsets::cloud_queue_public_state)(queue)
                      .toVariantMap();
        return 1;
    } catch (...) {
        return -1;
    }
}

extern "C" int preform_printer_information(uintptr_t base, const QObject *provider,
                                           const QObject *printer, QVariantMap *result) noexcept {
    if (!base || !printer || !result || !printer->inherits("PreForm::Printer::I_Printer"))
        return -1;
    try {
        QVariantMap next;
        next.insert(QStringLiteral("productName"), productName(base, printer));
        const auto *formuleMeta =
            reinterpret_cast<const QMetaObject *>(base + preform::offsets::formule_printer_meta);
        const auto *formule = formuleMeta->cast(printer);
        if (!formule)
            return -1;
        using Version = QString (*)(const void *);
        next.insert(
            QStringLiteral("rawFirmwareVersion"),
            reinterpret_cast<Version>(base + preform::offsets::printer_display_firmware)(formule));
        next.insert(QStringLiteral("hasGroup"), false);
        if (provider) {
            const auto find = preform::printers::finder(base, provider);
            if (!find)
                return -1;
            const auto serial = printer->property("serialNumber");
            if (!serial.isValid() || std::strcmp(serial.typeName(), "PreForm::SerialNumber") != 0)
                return -1;
            const auto *queueMeta =
                reinterpret_cast<const QMetaObject *>(base + preform::offsets::cloud_queue_meta);
            using Contains = bool (*)(const void *, const void *);
            const auto contains =
                reinterpret_cast<Contains>(base + preform::offsets::cloud_queue_has_device);
            auto group = find(provider, [&](const QObject *candidate) {
                const auto *queue = queueMeta->cast(candidate);
                return queue && contains(queue, serial.constData());
            });
            if (group) {
                const auto *queue = group->get();
                using Id = QString (*)(const void *);
                next.insert(QStringLiteral("hasGroup"), true);
                next.insert(QStringLiteral("groupName"),
                            gadgetValue(queue->property("serialNumber")));
                next.insert(
                    QStringLiteral("groupId"),
                    reinterpret_cast<Id>(base + preform::offsets::cloud_queue_group_id)(queue));
                next.insert(QStringLiteral("cloudQueueId"),
                            reinterpret_cast<Id>(base + preform::offsets::cloud_queue_id)(queue));
            }
        }
        *result = std::move(next);
        return 1;
    } catch (...) {
        return -1;
    }
}
