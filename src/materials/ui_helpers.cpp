#include "native/sdk.hpp"
#include <QtCore/QMetaType>
#include <QtCore/QString>
#include <QtCore/QStringList>
#include <QtCore/QVariant>
#include <array>
#include <cstddef>
#include <memory>
#include <string>

extern "C" int preform_material_machine_identifier(uintptr_t base, const QString *id,
                                                   const QVariant *capabilities,
                                                   QVariant *result) noexcept {
    if (!base || !id || !capabilities || !result)
        return -1;
    try {
        const auto idType = QMetaType::fromName("PreForm::MachineTypeId");
        const auto identityType = QMetaType::fromName("PreForm::MachineType::IdAndCapabilities");
        if (idType.sizeOf() != 40 || idType.alignOf() != 8 || identityType.sizeOf() != 64 ||
            identityType.alignOf() != 8 ||
            capabilities->metaType() != QMetaType::fromType<QVariantList>())
            return -1;
        QStringList required;
        for (const auto &capability : capabilities->toList()) {
            if (capability.metaType() != QMetaType::fromType<QString>())
                return -1;
            required.append(capability.toString());
        }
        struct Destruct {
            QMetaType type;
            void operator()(void *storage) const {
                type.destruct(storage);
            }
        };
        alignas(8) std::array<std::byte, 40> machine{};
        preform::sdk::function<void (*)(void *, const QString &)>(
            base, preform::offsets::construct_machine_type_id)(machine.data(), *id);
        const std::unique_ptr<void, Destruct> machineOwner{machine.data(), {idType}};
        alignas(8) std::array<std::byte, 64> identity{};
        preform::sdk::function<void (*)(void *, const void *, const QStringList &)>(
            base, preform::offsets::construct_machine_identifier)(identity.data(),
                                                                  machineOwner.get(), required);
        const std::unique_ptr<void, Destruct> identityOwner{identity.data(), {identityType}};
        *result = QVariant{identityType, identityOwner.get()};
        return 1;
    } catch (...) {
        return -1;
    }
}

extern "C" int preform_material_code_version_label(uintptr_t base, const QString *code,
                                                   QString *result) noexcept {
    if (!base || !code || !result)
        return -1;
    try {
        // The desktop omits the version for the SDK's open-material sentinel.
        const auto *open = static_cast<const std::string *>(
            preform::sdk::address(base, preform::offsets::open_material_code));
        if (code->toStdString() == *open) {
            result->clear();
            return 1;
        }
        // VersionedMaterialCode owns a GNU string and validation state (40 bytes).
        // Its native parser and label formatter preserve minor and pseudo versions.
        alignas(8) std::array<std::byte, 40> storage{};
        preform::sdk::function<void (*)(void *, const QString &)>(
            base, preform::offsets::construct_versioned_material_code)(storage.data(), *code);
        using Destroy = void (*)(void *);
        const std::unique_ptr<void, Destroy> owner{
            storage.data(), preform::sdk::function<Destroy>(
                                base, preform::offsets::destroy_versioned_material_code)};
        const auto version = preform::sdk::function<std::array<uint64_t, 2> (*)(const void *)>(
            base, preform::offsets::material_code_version)(owner.get());
        *result = preform::sdk::function<QString (*)(const void *)>(
            base, preform::offsets::material_version_label)(&version);
        return 1;
    } catch (...) {
        return -1;
    }
}

extern "C" int preform_printer_accepts_biocompatible_material(uintptr_t base,
                                                              const QVariant *printer,
                                                              bool *result) noexcept {
    if (!base || !printer || !result)
        return -1;
    try {
        const auto type = QMetaType::fromName("PreForm::PreFormPluginManager::FormlabsPrinterType");
        if (printer->metaType() != type || type.sizeOf() != 4)
            return -1;
        *result = preform::sdk::function<bool (*)(const void *)>(
            base, preform::offsets::printer_biocompatible_materials)(printer->constData());
        return 1;
    } catch (...) {
        return -1;
    }
}
