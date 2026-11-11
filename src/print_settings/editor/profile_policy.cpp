#include "server_registry.hpp"
#include <QtCore/QMetaType>
#include <QtCore/QObject>
#include <QtCore/QVariant>
#include <cstdint>
#include <dlfcn.h>
#include <memory>
#include <string>

extern "C" int preform_editor_profile_available(uintptr_t base, const QObject *manager,
                                                const QObject *profile, const QVariant *machine,
                                                bool *canonical) noexcept {
    if (!base || !manager || !profile || !machine || !canonical ||
        !manager->inherits("PreForm::PreFormPluginManager::PluginManager") ||
        !profile->inherits("PreForm::PrintSettings::QmlPrintSetting"))
        return -1;
    try {
        *canonical = false;
        const auto modelType = QMetaType::fromName("PreForm::MachineTypeModel");
        const auto identity = profile->property("machineTypeIdAndCapabilities");
        if (machine->metaType() != modelType || modelType.sizeOf() != 16 ||
            identity.metaType() != QMetaType::fromName("PreForm::MachineType::IdAndCapabilities") ||
            identity.metaType().sizeOf() != 64)
            return -1;
        // getMaterialFactory writes one owning pointer into its hidden return
        // storage. The public QML getter releases that unique_ptr to JavaScript.
        using Factory = std::unique_ptr<QObject> (*)(const QObject *, const void *);
        const auto factory = reinterpret_cast<Factory>(
            base + preform::offsets::editor_material_factory)(manager, machine->constData());
        int status = 0;
        if (factory) {
            if (!factory->inherits("PreForm::PrintSettings::I_MachineSpecificMaterialFactory"))
                return -1;
            // Audited Qt/GCC material-factory vtable slot 14: the development
            // status is an integer enum, not bool. Its implementation is SDK-owned.
            const auto function =
                (*reinterpret_cast<const void *const *const *>(factory.get()))[14];
            Dl_info location{};
            if (!function || !dladdr(function, &location) ||
                location.dli_fbase != reinterpret_cast<void *>(base))
                return -1;
            using Status = int (*)(const QObject *, const void *);
            status = reinterpret_cast<Status>(const_cast<void *>(function))(factory.get(),
                                                                            machine->constData());
        }
        if (!status)
            return 0;
        const auto &machineId = *static_cast<const std::string *>(identity.constData());
        using Category = std::string (*)(const void *);
        const auto category = reinterpret_cast<Category>(
            base + preform::offsets::editor_category_machine_id)(identity.constData());
        *canonical = category == machineId;
        return 1;
    } catch (...) {
        return -1;
    }
}

extern "C" int preform_editor_open_material_code(uintptr_t base, QVariant *result) noexcept {
    if (!base || !result)
        return -1;
    try {
        const auto &code = *reinterpret_cast<const std::string *>(
            base + preform::offsets::editor_open_material_code);
        if (code.empty())
            return -1;
        *result = QString::fromStdString(code);
        return 1;
    } catch (...) {
        return -1;
    }
}
