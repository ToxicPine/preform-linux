#include "native/bridge.hpp"
#include "native/json.hpp"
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

// Print-setting selection and support-knob mutation through the SDK's own
// policy. Native containers, unwinding and knob payloads stay in C++.
struct PrintSettingFunctions {
    preform::json::JsonFunctions json;
    const void *activePrintSetting;
    const void *materialIdentifier;
    const void *parseIdentifier;
    const void *destroyIdentifier;
    const void *constructCode;
    const void *select;
    const void *destroySetting;
    const void *metadata;
    const void *findQmlSetting;
};
static_assert(sizeof(PrintSettingFunctions) == 14 * sizeof(void *));

struct SupportDefaultsFunctions {
    const void *reduceToKnobs;
    const void *makeDefault;
    const void *toQml;
    const void *makeSettings;
    const void *destroyError;
    const void *errorMessage;
    const void *materialSupports;
    const void *enabledStructures;
    const void *breakawayAvailable;
};
static_assert(sizeof(SupportDefaultsFunctions) == 9 * sizeof(void *));

struct SupportOverrides {
    double numbers[7];
    uint32_t present;
    int32_t raftType;
    uint32_t booleans;
    int32_t structure;
};
static_assert(sizeof(SupportOverrides) == 72);

struct KnobGroupFunctions {
    const void *get;
    const void *copy;
    const void *destroy;
    const void *store;
};

struct SupportKnobFunctions {
    const void *make;
    const void *copy;
    KnobGroupFunctions material;
    KnobGroupFunctions raft;
    KnobGroupFunctions generation;
    const void *setDensity;
    const void *setPointSize;
    const void *setBreakaway;
    const void *raftRange;
    const void *setRaftThickness;
    const void *setRaftType;
    const void *setRaftLabel;
    const void *setInternal;
    const void *setBundled;
};
static_assert(sizeof(SupportKnobFunctions) == 23 * sizeof(void *));

struct AppliedSupportSettings {
    double density;
    double pointSize;
    int32_t raftType;
    uint32_t flags;
};
static_assert(sizeof(AppliedSupportSettings) == 24);

struct CopyImportFunctions {
    const void *active;
    const void *assign;
    const void *copy;
    const void *destroy;
};
static_assert(sizeof(CopyImportFunctions) == 4 * sizeof(void *));

namespace {
using namespace preform::json;
using preform::bridge::nativeObject;
using preform::bridge::translateExceptions;
using DestroyNative = void (*)(void *);

PrintSettingFunctions printSettingFunctions(uintptr_t base) {
    PrintSettingFunctions f{};
    f.json = preform::json::functions(base);
    f.activePrintSetting = preform::sdk::address(base, preform::offsets::active_print_setting);
    f.materialIdentifier =
        preform::sdk::address(base, preform::offsets::print_setting_material_identifier);
    f.parseIdentifier = preform::sdk::address(base, preform::offsets::parse_material_identifier);
    f.destroyIdentifier =
        preform::sdk::address(base, preform::offsets::destroy_material_identifier);
    f.constructCode = preform::sdk::address(base, preform::offsets::construct_print_setting_code);
    f.select = preform::sdk::address(base, preform::offsets::select_print_setting);
    f.destroySetting = preform::sdk::address(base, preform::offsets::destroy_print_setting);
    f.metadata = preform::sdk::address(base, preform::offsets::print_setting_metadata);
    f.findQmlSetting = preform::sdk::address(base, preform::offsets::find_qml_print_setting);
    return f;
}

SupportDefaultsFunctions supportDefaultsFunctions(uintptr_t base) {
    SupportDefaultsFunctions f{};
    f.reduceToKnobs = preform::sdk::address(base, preform::offsets::print_setting_knobs);
    f.makeDefault = preform::sdk::address(base, preform::offsets::default_support_settings);
    f.toQml = preform::sdk::address(base, preform::offsets::support_settings_to_qml);
    f.makeSettings = preform::sdk::address(base, preform::offsets::make_support_settings);
    f.destroyError = preform::sdk::address(base, preform::offsets::destroy_task_error);
    f.errorMessage = preform::sdk::address(base, preform::offsets::task_error_message);
    f.materialSupports = preform::sdk::address(base, preform::offsets::material_support_knobs);
    f.enabledStructures = preform::sdk::address(base, preform::offsets::enabled_support_structures);
    f.breakawayAvailable =
        preform::sdk::address(base, preform::offsets::breakaway_supports_available);
    return f;
}

KnobGroupFunctions knobGroup(uintptr_t base, std::size_t get, std::size_t copy, std::size_t destroy,
                             std::size_t store) {
    return {preform::sdk::address(base, get), preform::sdk::address(base, copy),
            preform::sdk::address(base, destroy), preform::sdk::address(base, store)};
}

SupportKnobFunctions supportKnobFunctions(uintptr_t base) {
    SupportKnobFunctions f{};
    f.make = preform::sdk::address(base, preform::offsets::make_support_knobs);
    f.copy = preform::sdk::address(base, preform::offsets::copy_support_knobs);
    f.material = knobGroup(
        base, preform::offsets::support_material, preform::offsets::copy_support_material,
        preform::offsets::destroy_support_material, preform::offsets::store_support_material);
    f.raft =
        knobGroup(base, preform::offsets::support_raft, preform::offsets::copy_support_raft,
                  preform::offsets::destroy_support_raft, preform::offsets::store_support_raft);
    f.generation = knobGroup(
        base, preform::offsets::support_generation, preform::offsets::copy_support_generation,
        preform::offsets::destroy_support_generation, preform::offsets::store_support_generation);
    f.setDensity = preform::sdk::address(base, preform::offsets::set_support_density);
    f.setPointSize = preform::sdk::address(base, preform::offsets::set_support_point_size);
    f.setBreakaway = preform::sdk::address(base, preform::offsets::set_support_breakaway);
    f.raftRange = preform::sdk::address(base, preform::offsets::support_raft_range);
    f.setRaftThickness = preform::sdk::address(base, preform::offsets::set_support_raft_thickness);
    f.setRaftType = preform::sdk::address(base, preform::offsets::set_support_raft_type);
    f.setRaftLabel = preform::sdk::address(base, preform::offsets::set_support_raft_label);
    f.setInternal = preform::sdk::address(base, preform::offsets::set_support_internal);
    f.setBundled = preform::sdk::address(base, preform::offsets::set_support_bundled);
    return f;
}

CopyImportFunctions copyImportFunctions(uintptr_t base) {
    CopyImportFunctions f{};
    f.active = preform::sdk::address(base, preform::offsets::active_print_setting);
    f.assign = preform::sdk::address(base, preform::offsets::assign_print_setting);
    f.copy = preform::sdk::address(base, preform::offsets::copy_import_print_setting);
    f.destroy = preform::sdk::address(base, preform::offsets::destroy_print_setting);
    return f;
}

// Build the SDK identifier through its own JSON parser, sharing validation and
// lifetime rules between single-profile resolution and ordered card choices.
template <typename Action>
int withMaterialIdentifier(const PrintSettingFunctions &functions, const void *sceneManager,
                           const QVariantMap &map, Action action) {
    return withJson(
        functions.json, map, [&](void *validator, const void *value, const Trace &trace) {
            using Active = QObject *(*)(const void *);
            using Identifier = void (*)(void *, const void *);
            using Parse = void (*)(void *, const void *, const Trace &, const void *);
            // QmlPrintSetting owns a 40-byte payload after QObject.
            static_assert(sizeof(QObject) == 16);
            const std::unique_ptr<QObject> seed{reinterpret_cast<Active>(
                const_cast<void *>(functions.activePrintSetting))(sceneManager)};
            if (!seed)
                throw std::runtime_error("Active print setting is unavailable");
            alignas(8) std::array<std::byte, 120> identifier;
            reinterpret_cast<Identifier>(const_cast<void *>(functions.materialIdentifier))(
                identifier.data(),
                reinterpret_cast<const std::byte *>(seed.get()) + sizeof(QObject));
            const std::unique_ptr<void, Destroy> owner{
                identifier.data(),
                reinterpret_cast<Destroy>(const_cast<void *>(functions.destroyIdentifier))};
            // JsonParsingContext's validator is its only accessed field.
            reinterpret_cast<Parse>(const_cast<void *>(functions.parseIdentifier))(
                identifier.data(), value, trace, &validator);
            return action(identifier.data());
        });
}

void destroyStringPrefix(void *value) noexcept {
    static_cast<std::string *>(value)->~basic_string();
}

std::unique_ptr<QObject> materialProvider(const SupportDefaultsFunctions &functions,
                                          const QObject *setting, size_t providerSize) {
    if (!setting || !setting->inherits("PreForm::PrintSettings::QmlPrintSetting"))
        throw std::invalid_argument("Expected a native print setting");
    using Reduce = void (*)(void *, const void *, const void *);
    // Disengaged optional<IdAndCapabilities> uses the profile's material defaults.
    alignas(8) const std::array<std::byte, 72> machine{};
    return nativeObject(providerSize, [&](void *storage) {
        reinterpret_cast<Reduce>(const_cast<void *>(functions.reduceToKnobs))(
            storage, reinterpret_cast<const std::byte *>(setting) + sizeof(QObject),
            machine.data());
    });
}

template <typename Action>
void modifyKnobGroup(const KnobGroupFunctions &functions, QObject &provider, Action action) {
    using Get = const void *(*)(const void *);
    using Copy = void (*)(void *, const void *);
    using Store = void (*)(void *, void *);
    const auto *source = reinterpret_cast<Get>(const_cast<void *>(functions.get))(&provider);
    // These three audited knob groups are 32-byte nontrivial COW values.
    alignas(8) std::array<std::byte, 32> value;
    reinterpret_cast<Copy>(const_cast<void *>(functions.copy))(value.data(), source);
    const std::unique_ptr<void, Destroy> owner{
        value.data(), reinterpret_cast<Destroy>(const_cast<void *>(functions.destroy))};
    action(value.data());
    // The native by-value parameter is passed indirectly; its caller retains
    // destruction responsibility. The store copies the COW value into provider.
    reinterpret_cast<Store>(const_cast<void *>(functions.store))(&provider, value.data());
}

QVariantMap defaultSupportSettings(const SupportDefaultsFunctions &functions,
                                   const QObject &provider) {
    using Default = void (*)(void *, const void *);
    using ToQml = QVariantMap (*)(const void *);
    // UiSupportSettings is a trivial 104-byte value. Its native conversion
    // preserves the desktop's units, enums, and legacy property names.
    alignas(8) std::array<std::byte, 104> defaults;
    reinterpret_cast<Default>(const_cast<void *>(functions.makeDefault))(defaults.data(),
                                                                         &provider);
    return reinterpret_cast<ToQml>(const_cast<void *>(functions.toQml))(defaults.data());
}

} // namespace

extern "C" int preform_profile_support_knobs(uintptr_t base, const QObject *setting,
                                             size_t materialSize, size_t supportSize,
                                             QObject **result, QString *message) noexcept {
    if (!base || !result || !message)
        return -1;
    const auto defaultTable = supportDefaultsFunctions(base);
    const auto knobTable = supportKnobFunctions(base);
    const auto *defaults = &defaultTable;
    const auto *functions = &knobTable;
    *result = nullptr;
    return translateExceptions(*message, [&] {
        const auto material = materialProvider(*defaults, setting, materialSize);
        using Make = void (*)(void *, const void *);
        auto provider = nativeObject(supportSize, [&](void *storage) {
            reinterpret_cast<Make>(const_cast<void *>(functions->make))(storage, material.get());
        });
        *result = provider.release();
        return 1;
    });
}

extern "C" int preform_apply_support_knobs(uintptr_t base, const QObject *source,
                                           size_t supportSize,
                                           const AppliedSupportSettings *settings, QObject **result,
                                           QString *message) noexcept {
    if (!base || !settings || !result || !message)
        return -1;
    const auto table = supportKnobFunctions(base);
    const auto *functions = &table;
    *result = nullptr;
    return translateExceptions(*message, [&] {
        if (!source || !source->inherits("knobs::SupportSettingsProvider"))
            throw std::invalid_argument("Expected a native support-settings provider");
        using Copy = void (*)(void *, const void *);
        auto provider = nativeObject(supportSize, [&](void *storage) {
            reinterpret_cast<Copy>(const_cast<void *>(functions->copy))(storage, source);
        });
        using SetNumber = bool (*)(void *, double);
        using SetBool = bool (*)(void *, bool);
        using SetString = bool (*)(void *, QString);
        modifyKnobGroup(functions->material, *provider, [&](void *knobs) {
            reinterpret_cast<SetNumber>(const_cast<void *>(functions->setDensity))(
                knobs, settings->density);
            reinterpret_cast<SetNumber>(const_cast<void *>(functions->setPointSize))(
                knobs, settings->pointSize);
            reinterpret_cast<SetBool>(const_cast<void *>(functions->setBreakaway))(
                knobs, settings->flags & 8);
            if (settings->flags & 16) {
                using Range = const std::vector<double> &(*)(const void *);
                const auto &range =
                    reinterpret_cast<Range>(const_cast<void *>(functions->raftRange))(knobs);
                if (range.size() != 2)
                    throw std::runtime_error("Invalid native raft-thickness range");
                reinterpret_cast<SetNumber>(const_cast<void *>(functions->setRaftThickness))(
                    knobs, range[1]);
            }
        });
        modifyKnobGroup(functions->raft, *provider, [&](void *knobs) {
            const auto type = settings->raftType == 2   ? QStringLiteral("None")
                              : settings->raftType == 1 ? QStringLiteral("Mini Rafts")
                                                        : QStringLiteral("Full Raft");
            reinterpret_cast<SetString>(const_cast<void *>(functions->setRaftType))(knobs, type);
            reinterpret_cast<SetBool>(const_cast<void *>(functions->setRaftLabel))(
                knobs, settings->flags & 1);
        });
        modifyKnobGroup(functions->generation, *provider, [&](void *knobs) {
            reinterpret_cast<SetBool>(const_cast<void *>(functions->setInternal))(
                knobs, settings->flags & 2);
            reinterpret_cast<SetBool>(const_cast<void *>(functions->setBundled))(
                knobs, settings->flags & 4);
        });
        *result = provider.release();
        return 1;
    });
}

extern "C" int preform_support_defaults(uintptr_t base, const QObject *setting, size_t providerSize,
                                        QVariantMap *result, QString *message) noexcept {
    if (!base || !result || !message)
        return -1;
    const auto table = supportDefaultsFunctions(base);
    const auto *functions = &table;
    result->clear();
    return translateExceptions(*message, [&] {
        const auto provider = materialProvider(*functions, setting, providerSize);
        *result = defaultSupportSettings(*functions, *provider);
        return 1;
    });
}

extern "C" int preform_resolve_support_overrides(uintptr_t base, const QObject *setting,
                                                 size_t providerSize,
                                                 const SupportOverrides *overrides,
                                                 QVariantMap *result, QString *message) noexcept {
    if (!base || !overrides || !result || !message)
        return -1;
    const auto table = supportDefaultsFunctions(base);
    const auto *functions = &table;
    result->clear();
    return translateExceptions(*message, [&] {
        const auto provider = materialProvider(*functions, setting, providerSize);
        const auto defaults = defaultSupportSettings(*functions, *provider);
        using Supports = const void *(*)(const void *);
        const auto *supports = reinterpret_cast<Supports>(
            const_cast<void *>(functions->materialSupports))(provider.get());
        if (overrides->structure == 1) {
            using Structures = const std::vector<QString> &(*)(const void *);
            const auto &structures = reinterpret_cast<Structures>(
                const_cast<void *>(functions->enabledStructures))(supports);
            if (std::none_of(structures.begin(), structures.end(), [](const QString &name) {
                    return name == QStringLiteral("LATTICE");
                })) {
                *message =
                    QStringLiteral("The selected material does not support lattice structures");
                return 0;
            }
        }
        if ((overrides->present & (1u << 10)) && (overrides->booleans & (1u << 3))) {
            using Available = const bool &(*)(const void *);
            if (!reinterpret_cast<Available>(const_cast<void *>(functions->breakawayAvailable))(
                    supports)) {
                *message =
                    QStringLiteral("The selected material does not support breakaway structures");
                return 0;
            }
        }
        const auto number = [&](unsigned index) -> std::optional<double> {
            if (overrides->present & (1u << index))
                return overrides->numbers[index];
            return std::nullopt;
        };
        const auto boolean = [&](unsigned index, const char *key) {
            return overrides->present & (1u << (7 + index))
                       ? bool(overrides->booleans & (1u << index))
                       : defaults.value(QString::fromLatin1(key)).toBool();
        };
        using Optional = std::optional<double>;
        static_assert(sizeof(Optional) == 16);
        // The SDK's optional unit and position wrappers have the same trivial
        // double/engagement layout and calling convention as optional<double>.
        using Make = void (*)(void *, Optional, Optional, bool, bool, Optional, Optional, Optional,
                              bool, int, Optional, Optional, const void *, int, bool);
        alignas(8) std::array<std::byte, 112> resolved;
        reinterpret_cast<Make>(const_cast<void *>(functions->makeSettings))(
            resolved.data(), number(0), number(1), boolean(1, "internalSupports"),
            boolean(2, "bundledSupports"), number(2), number(3), number(4), boolean(0, "labelRaft"),
            overrides->raftType, number(5), number(6), provider.get(), overrides->structure,
            boolean(3, "useBreakawaySupports"));
        // expected<UiSupportSettings, Task::Error> has a 104-byte union followed
        // by its success byte. Only the error alternative needs destruction.
        if (resolved[104] == std::byte{0}) {
            const std::unique_ptr<void, Destroy> errorOwner{
                resolved.data(),
                reinterpret_cast<Destroy>(const_cast<void *>(functions->destroyError))};
            using Message = QString (*)(const void *);
            *message = reinterpret_cast<Message>(const_cast<void *>(functions->errorMessage))(
                resolved.data());
            return 0;
        }
        using ToQml = QVariantMap (*)(const void *);
        *result = reinterpret_cast<ToQml>(const_cast<void *>(functions->toQml))(resolved.data());
        return 1;
    });
}

extern "C" int preform_machine_type_identifier(const QVariant *model, QVariantMap *result,
                                               QString *message) noexcept {
    if (!model || !result || !message)
        return -1;
    result->clear();
    return translateExceptions(*message, [&] {
        const auto type = QMetaType::fromName("PreForm::MachineTypeModel");
        if (!type.isValid() || model->metaType() != type || type.sizeOf() != 16) {
            *message = QStringLiteral("Expected a native machine-type model");
            return 0;
        }
        // The pinned model holds shared_ptr<I_MachineTypeModelImpl>. Its native
        // getId reads the string at impl+8; requiredCapabilities is virtual slot 3.
        // Keep the full model's capabilities: the ID alone conflates Form 4/4B.
        const void *impl = *static_cast<const void *const *>(model->constData());
        if (!impl) {
            *message = QStringLiteral("The machine-type model is empty");
            return 0;
        }
        const auto &id =
            *reinterpret_cast<const std::string *>(static_cast<const std::byte *>(impl) + 8);
        const auto *table = *static_cast<const void *const *const *>(impl);
        using Capabilities = QStringList (*)(const void *);
        const auto capabilities =
            reinterpret_cast<Capabilities>(const_cast<void *>(table[3]))(impl);
        result->insert(QStringLiteral("machine_type_id"), QString::fromStdString(id));
        result->insert(QStringLiteral("required_capabilities"), capabilities);
        return 1;
    });
}

extern "C" int preform_active_print_setting(uintptr_t base, const void *scene, QObject **result,
                                            QString *message) noexcept {
    if (!base || !scene || !result || !message)
        return -1;
    const void *active = preform::sdk::address(base, preform::offsets::active_print_setting);
    *result = nullptr;
    return translateExceptions(*message, [&] {
        using Active = QObject *(*)(const void *);
        *result = reinterpret_cast<Active>(const_cast<void *>(active))(scene);
        return *result ? 1 : 0;
    });
}

extern "C" int preform_clone_print_setting(uintptr_t base, const void *scene,
                                           const QObject *setting, QObject **result,
                                           QString *message) noexcept {
    if (!base || !scene || !result || !message)
        return -1;
    const void *active = preform::sdk::address(base, preform::offsets::active_print_setting);
    const void *assign = preform::sdk::address(base, preform::offsets::assign_print_setting);
    *result = nullptr;
    return translateExceptions(*message, [&] {
        if (!setting || !setting->inherits("PreForm::PrintSettings::QmlPrintSetting"))
            throw std::invalid_argument("Expected a native print setting");
        using Active = QObject *(*)(const void *);
        using Assign = void (*)(void *, const void *);
        // Start with a fully constructed native wrapper, then assign the actual
        // snapshot. This also preserves custom profiles absent from the registry.
        std::unique_ptr<QObject> copy{reinterpret_cast<Active>(const_cast<void *>(active))(scene)};
        if (!copy || !copy->inherits("PreForm::PrintSettings::QmlPrintSetting"))
            throw std::runtime_error("Cannot create a native print-setting wrapper");
        static_assert(sizeof(QObject) == 16);
        reinterpret_cast<Assign>(const_cast<void *>(assign))(
            reinterpret_cast<std::byte *>(copy.get()) + sizeof(QObject),
            reinterpret_cast<const std::byte *>(setting) + sizeof(QObject));
        *result = copy.release();
        return 1;
    });
}

extern "C" int preform_copy_profile_for_import(uintptr_t base, const void *scene,
                                               const QObject *setting, QObject **result,
                                               QString *message) noexcept {
    if (!base || !scene || !result || !message)
        return -1;
    const auto table = copyImportFunctions(base);
    const auto *functions = &table;
    *result = nullptr;
    return translateExceptions(*message, [&] {
        if (!setting || !setting->inherits("PreForm::PrintSettings::QmlPrintSetting"))
            throw std::invalid_argument("Expected a native print setting");
        // PrintSetting is a 40-byte COW/shared-pointer value. Native copyForImport
        // owns UUID/source/timestamp policy; native destruction releases both
        // layers after assignment into a fully constructed QML wrapper.
        alignas(8) std::array<std::byte, 40> snapshot;
        using Copy = void (*)(void *, const void *);
        using Destroy = void (*)(void *);
        reinterpret_cast<Copy>(const_cast<void *>(functions->copy))(
            snapshot.data(), reinterpret_cast<const std::byte *>(setting) + sizeof(QObject));
        const std::unique_ptr<void, Destroy> cleanup{
            snapshot.data(), reinterpret_cast<Destroy>(const_cast<void *>(functions->destroy))};
        using Active = QObject *(*)(const void *);
        using Assign = void (*)(void *, const void *);
        std::unique_ptr<QObject> wrapper{
            reinterpret_cast<Active>(const_cast<void *>(functions->active))(scene)};
        if (!wrapper || !wrapper->inherits("PreForm::PrintSettings::QmlPrintSetting"))
            throw std::runtime_error("Cannot create an imported print-setting wrapper");
        reinterpret_cast<Assign>(const_cast<void *>(functions->assign))(
            reinterpret_cast<std::byte *>(wrapper.get()) + sizeof(QObject), snapshot.data());
        *result = wrapper.release();
        return 1;
    });
}

extern "C" int preform_print_setting_machine_id(const QObject *setting, QString *result,
                                                QString *message) noexcept {
    if (!result || !message)
        return -1;
    result->clear();
    return translateExceptions(*message, [&] {
        if (!setting || !setting->inherits("PreForm::PrintSettings::QmlPrintSetting"))
            throw std::invalid_argument("Expected a native print setting");
        const auto identifier = setting->property("machineTypeIdAndCapabilities");
        const auto type = QMetaType::fromName("PreForm::MachineType::IdAndCapabilities");
        if (!type.isValid() || identifier.metaType() != type || type.sizeOf() != 64)
            throw std::runtime_error("Invalid native machine identifier");
        // The pinned IdAndCapabilities starts with its GCC-ABI machine-ID string.
        *result = QString::fromStdString(*static_cast<const std::string *>(identifier.constData()));
        return 1;
    });
}

extern "C" int preform_resolve_print_setting(uintptr_t base, const void *sceneManager,
                                             const void *registry, const QVariantMap *map,
                                             const char *code, QObject **result,
                                             QString *message) noexcept {
    if (!base || !sceneManager || !registry || !map || !result || !message)
        return -1;
    const auto table = printSettingFunctions(base);
    const auto *functions = &table;
    *result = nullptr;
    return translateExceptions(*message, [&] {
        return withMaterialIdentifier(
            *functions, sceneManager, *map, [&](const std::byte *identifier) {
                using ConstructCode = void (*)(void *, const char *);
                using Select = void (*)(void *, const void *, const void *, const void *,
                                        const void *, const void *);
                using Metadata = const QUuid *(*)(const void *);
                using Find = QObject *(*)(const void *, const QUuid &);
                // optional<PrintSettingCode>: native string prefix, trivial tag bytes,
                // and the engagement byte at 0x28. Construct the string in the SDK.
                alignas(8) std::array<std::byte, 48> requestedCode{};
                std::unique_ptr<void, decltype(&destroyStringPrefix)> codeOwner{
                    nullptr, destroyStringPrefix};
                if (code) {
                    reinterpret_cast<ConstructCode>(const_cast<void *>(functions->constructCode))(
                        requestedCode.data(), code);
                    codeOwner.reset(requestedCode.data());
                    requestedCode[40] = std::byte{1};
                }
                // MaterialIdentifier = IdAndCapabilities (64), material code (40),
                // thickness variant (16). The selector returns optional<PrintSetting>.
                alignas(8) std::array<std::byte, 48> selected;
                reinterpret_cast<Select>(const_cast<void *>(functions->select))(
                    selected.data(), registry, identifier, identifier + 64, requestedCode.data(),
                    identifier + 104);
                if (selected[40] == std::byte{0}) {
                    *message = QStringLiteral("No print setting matches the requested material, "
                                              "thickness, capabilities and profile");
                    return 0;
                }
                const std::unique_ptr<void, Destroy> settingOwner{
                    selected.data(),
                    reinterpret_cast<Destroy>(const_cast<void *>(functions->destroySetting))};
                // Metadata starts with its QUuid, as used by QmlPrintSetting::getId.
                const auto *id = reinterpret_cast<Metadata>(
                    const_cast<void *>(functions->metadata))(selected.data());
                *result = reinterpret_cast<Find>(const_cast<void *>(functions->findQmlSetting))(
                    registry, *id);
                if (!*result) {
                    *message = QStringLiteral("The resolved print setting is no longer available");
                    return 0;
                }
                return 1;
            });
    });
}

extern "C" int preform_sorted_print_setting_ids(uintptr_t base, const void *sceneManager,
                                                const void *registry, const QVariantMap *map,
                                                QVariantList *result, QString *message) noexcept {
    if (!base || !sceneManager || !registry || !map || !result || !message)
        return -1;
    const auto table = printSettingFunctions(base);
    const auto *functions = &table;
    const void *sorted = preform::sdk::address(base, preform::offsets::sorted_print_settings);
    const void *destroyVector =
        preform::sdk::address(base, preform::offsets::destroy_print_settings);
    result->clear();
    return translateExceptions(*message, [&] {
        return withMaterialIdentifier(*functions, sceneManager, *map, [&](const void *identifier) {
            using Sorted = void (*)(void *, const void *, const void *);
            using Metadata = const QUuid *(*)(const void *);
            // The pinned SDK returns vector<PrintSetting>, with 40-byte elements.
            // Its native destructor owns both the elements and their allocation.
            struct Vector {
                const std::byte *begin;
                const std::byte *end;
                const std::byte *capacity;
            } settings;
            static_assert(sizeof(Vector) == 24);
            reinterpret_cast<Sorted>(const_cast<void *>(sorted))(&settings, registry, identifier);
            const std::unique_ptr<void, Destroy> owner{
                &settings, reinterpret_cast<Destroy>(const_cast<void *>(destroyVector))};
            QVariantList ids;
            for (auto entry = settings.begin; entry != settings.end; entry += 40)
                ids.append(
                    *reinterpret_cast<Metadata>(const_cast<void *>(functions->metadata))(entry));
            *result = std::move(ids);
            return 1;
        });
    });
}

extern "C" int preform_store_import_profile(uintptr_t base, void *registry, const QObject *profile,
                                            QString *message) noexcept {
    if (!base || !registry || !message)
        return -1;
    const void *function =
        preform::sdk::address(base, preform::offsets::store_import_print_setting);
    const void *destroyError = preform::sdk::address(base, preform::offsets::destroy_task_error);
    const void *errorMessage = preform::sdk::address(base, preform::offsets::task_error_message);
    message->clear();
    try {
        if (!profile || !profile->inherits("PreForm::PrintSettings::QmlPrintSetting")) {
            *message = QStringLiteral("Expected a native print setting");
            return 0;
        }
        // expected<RegularVoid, Task::Error>: 56-byte error, success flag +56.
        // The native store task itself destroys only the error alternative.
        alignas(8) std::array<std::byte, 64> result;
        using Store = void (*)(void *, void *, const void *);
        reinterpret_cast<Store>(const_cast<void *>(function))(
            result.data(), registry,
            reinterpret_cast<const std::byte *>(profile) + sizeof(QObject));
        if (result[56] == std::byte{1})
            return 1;
        const std::unique_ptr<void, DestroyNative> errorOwner{
            result.data(), reinterpret_cast<DestroyNative>(const_cast<void *>(destroyError))};
        using Message = QString (*)(const void *);
        *message = reinterpret_cast<Message>(const_cast<void *>(errorMessage))(result.data());
        return 0;
    } catch (const std::exception &error) {
        *message = QString::fromUtf8(error.what());
    } catch (...) {
        *message = QStringLiteral("UnknownNativeException");
    }
    return -1;
}
