#include "native/bridge.hpp"
#include "native/sdk.hpp"
#include <QtCore/QJsonObject>
#include <QtCore/QObject>
#include <QtCore/QStringList>
#include <QtCore/QUrl>
#include <QtCore/QUuid>
#include <QtCore/QVariantList>
#include <QtCore/QVariantMap>
#include <array>
#include <cstddef>
#include <memory>
#include <optional>
#include <string>
#include <utility>
#include <vector>

// Job-setup material sources: native containers, optional Qt values and
// exceptions stay inside this bridge.
namespace {
using Destroy = void (*)(void *);
using Provider = const QObject *(*)(const void *);
using preform::bridge::translateExceptions;
using preform::sdk::virtualFunction;

struct ChoiceFunctions {
    void (*get)(void *, const void *, const void *);
    Destroy destroy;
    Provider provider;
    std::string (*baseCode)(const QObject *);
    std::string (*group)(const QObject *);
};

ChoiceFunctions choiceFunctions(uintptr_t base) {
    ChoiceFunctions f{};
    f.get =
        preform::sdk::function<decltype(f.get)>(base, preform::offsets::machine_loaded_materials);
    f.destroy = preform::sdk::function<decltype(f.destroy)>(
        base, preform::offsets::destroy_loaded_materials);
    f.provider = preform::sdk::function<decltype(f.provider)>(
        base, preform::offsets::loaded_material_provider);
    f.baseCode =
        preform::sdk::function<decltype(f.baseCode)>(base, preform::offsets::material_base_code);
    f.group = preform::sdk::function<decltype(f.group)>(base, preform::offsets::material_group);
    return f;
}
using VisitChoice = bool (*)(void *, const QObject *, const QString *, const QString *);
struct DefaultFunctions {
    void (*constructIdentifier)(void *, const void *, const QStringList &);
    void (*select)(void *, const void *, const void *);
    Destroy destroySetting;
    const QUuid *(*metadata)(const void *);
    QObject *(*find)(const void *, const QUuid &);
};

DefaultFunctions defaultFunctions(uintptr_t base) {
    DefaultFunctions f{};
    f.constructIdentifier = preform::sdk::function<decltype(f.constructIdentifier)>(
        base, preform::offsets::construct_machine_identifier);
    f.select = preform::sdk::function<decltype(f.select)>(
        base, preform::offsets::first_default_print_setting);
    f.destroySetting = preform::sdk::function<decltype(f.destroySetting)>(
        base, preform::offsets::destroy_print_setting);
    f.metadata = preform::sdk::function<decltype(f.metadata)>(
        base, preform::offsets::print_setting_metadata);
    f.find =
        preform::sdk::function<decltype(f.find)>(base, preform::offsets::find_qml_print_setting);
    return f;
}
} // namespace

extern "C" int preform_last_used_material_code(uintptr_t base, const void *registry,
                                               const QString *name, QString *result) noexcept {
    if (!base || !registry || !name || !result)
        return -1;
    const void *getFunction =
        preform::sdk::address(base, preform::offsets::last_used_material_code);
    const auto destroy =
        preform::sdk::function<Destroy>(base, preform::offsets::destroy_versioned_material_code);
    try {
        // MaterialName is read through its std::string prefix. The native
        // optional<VersionedMaterialCode> stores engagement at +40; its exported
        // destructor owns the entire engaged value, including validated state.
        using Get = void (*)(void *, const void *, const std::string &);
        alignas(8) std::array<std::byte, 48> code{};
        reinterpret_cast<Get>(const_cast<void *>(getFunction))(code.data(), registry,
                                                               name->toStdString());
        if (code[40] == std::byte{0})
            return 0;
        const std::unique_ptr<void, Destroy> owner{code.data(), destroy};
        *result = QString::fromStdString(*static_cast<const std::string *>(owner.get()));
        return 1;
    } catch (...) {
        return -1;
    }
}

extern "C" int preform_default_material_profile(uintptr_t base, const void *registry,
                                                const QVariant *model, QObject **result) noexcept {
    const DefaultFunctions resolved = defaultFunctions(base);
    const DefaultFunctions *functions = &resolved;
    if (!base || !registry || !model || !result)
        return -1;
    *result = nullptr;
    try {
        const auto modelType = QMetaType::fromName("PreForm::MachineTypeModel");
        const auto identifierType = QMetaType::fromName("PreForm::MachineType::IdAndCapabilities");
        if (model->metaType() != modelType || modelType.sizeOf() != 16 ||
            identifierType.sizeOf() != 64)
            return -1;
        const auto *impl = *static_cast<const void *const *>(model->constData());
        if (!impl)
            return -1;
        using Capabilities = QStringList (*)(const void *);
        const auto capabilities = virtualFunction<Capabilities>(impl, 3)(impl);
        alignas(8) std::array<std::byte, 64> identifier{};
        functions->constructIdentifier(identifier.data(), static_cast<const std::byte *>(impl) + 8,
                                       capabilities);
        struct Destruct {
            QMetaType type;
            void operator()(void *value) const {
                type.destruct(value);
            }
        };
        const std::unique_ptr<void, Destruct> identifierOwner{identifier.data(), {identifierType}};
        // The audited optional<PrintSetting> has its engagement byte at +40.
        alignas(8) std::array<std::byte, 48> setting{};
        functions->select(setting.data(), registry, identifierOwner.get());
        if (setting[40] == std::byte{0})
            return 0;
        const std::unique_ptr<void, Destroy> settingOwner{setting.data(),
                                                          functions->destroySetting};
        *result = functions->find(registry, *functions->metadata(settingOwner.get()));
        return *result ? 1 : -1;
    } catch (...) {
        return -1;
    }
}

extern "C" bool preform_material_identity(uintptr_t base, const QObject *provider,
                                          QVariantMap *result) noexcept {
    const void *baseFunction = preform::sdk::address(base, preform::offsets::material_base_code);
    const void *groupFunction = preform::sdk::address(base, preform::offsets::material_group);
    if (!base || !provider || !result || !provider->inherits("knobs::MaterialProvider"))
        return false;
    try {
        using Get = std::string (*)(const QObject *);
        *result = {{QStringLiteral("baseCode"), QString::fromStdString(reinterpret_cast<Get>(
                                                    const_cast<void *>(baseFunction))(provider))},
                   {QStringLiteral("group"), QString::fromStdString(reinterpret_cast<Get>(
                                                 const_cast<void *>(groupFunction))(provider))}};
        return true;
    } catch (...) {
        return false;
    }
}

extern "C" int preform_visit_machine_materials(uintptr_t base, const void *registry,
                                               const void *machine, VisitChoice visit,
                                               void *context) noexcept {
    const ChoiceFunctions resolved = choiceFunctions(base);
    const ChoiceFunctions *functions = &resolved;
    if (!base || !registry || !machine || !visit)
        return -1;
    try {
        alignas(8) std::array<std::byte *, 3> materials{};
        functions->get(materials.data(), registry, machine);
        const std::unique_ptr<void, Destroy> owner{materials.data(), functions->destroy};
        for (auto *material = materials[0]; material != materials[1]; material += 56) {
            const auto *provider = functions->provider(material);
            if (!provider)
                return -1;
            const auto baseCode = QString::fromStdString(functions->baseCode(provider));
            const auto group = QString::fromStdString(functions->group(provider));
            if (!visit(context, provider, &baseCode, &group))
                return 0;
        }
        return 1;
    } catch (...) {
        return -1;
    }
}

namespace {
using AssetUrl = std::optional<QUrl> (*)(const void *, const std::string &);
using AssetDescription = std::optional<QString> (*)(const void *, const std::string &);
using AssetCategories = std::vector<int> (*)(const void *, const std::string &);
struct AssetFunctions {
    void (*construct)(void *, const QUrl &, const QUrl &);
    Destroy destroy;
    std::vector<int> (*orderedCategories)(const void *);
    AssetUrl icon;
    AssetDescription description;
    AssetCategories categories;
    AssetUrl link;
    AssetUrl groupIcon;
    AssetDescription groupDescription;
    AssetCategories groupCategories;
};

AssetFunctions assetFunctions(uintptr_t base) {
    AssetFunctions f{};
    f.construct = preform::sdk::function<decltype(f.construct)>(
        base, preform::offsets::construct_material_assets);
    f.destroy = preform::sdk::function<decltype(f.destroy)>(
        base, preform::offsets::destroy_material_assets);
    f.orderedCategories = preform::sdk::function<decltype(f.orderedCategories)>(
        base, preform::offsets::material_asset_category_order);
    f.icon = preform::sdk::function<decltype(f.icon)>(base, preform::offsets::material_asset_icon);
    f.description = preform::sdk::function<decltype(f.description)>(
        base, preform::offsets::material_asset_description);
    f.categories = preform::sdk::function<decltype(f.categories)>(
        base, preform::offsets::material_asset_categories);
    f.link = preform::sdk::function<decltype(f.link)>(base, preform::offsets::material_asset_link);
    f.groupIcon =
        preform::sdk::function<decltype(f.groupIcon)>(base, preform::offsets::material_group_icon);
    f.groupDescription = preform::sdk::function<decltype(f.groupDescription)>(
        base, preform::offsets::material_group_description);
    f.groupCategories = preform::sdk::function<decltype(f.groupCategories)>(
        base, preform::offsets::material_group_categories);
    return f;
}

QVariantList categoryValues(const std::vector<int> &categories) {
    QVariantList result;
    result.reserve(static_cast<qsizetype>(categories.size()));
    for (const int category : categories)
        result.append(category);
    return result;
}

QVariantMap assetValues(const void *provider, const QStringList &codes, AssetUrl icon,
                        AssetDescription description, AssetCategories categories,
                        AssetUrl link = nullptr) {
    QVariantMap result;
    for (const auto &text : codes) {
        // BaseMaterialCode and MaterialGroup are owning typed std::strings in
        // the pinned SDK. These const arguments never escape the native call.
        const auto code = text.toStdString();
        QVariantMap value{
            {QStringLiteral("categories"), categoryValues(categories(provider, code))}};
        if (const auto url = icon(provider, code))
            value.insert(QStringLiteral("iconUrl"), *url);
        if (const auto copy = description(provider, code))
            value.insert(QStringLiteral("description"), *copy);
        if (link)
            if (const auto url = link(provider, code))
                value.insert(QStringLiteral("learnMoreUrl"), *url);
        result.insert(text, std::move(value));
    }
    return result;
}
} // namespace

// Native containers, optional Qt values and exceptions stay inside this bridge.
// StandardMaterialAssetProvider's deleting destructor specifies size 0xd8;
// its constructor initializes two QUrls and four maps at +0x18/+0x48/+0x78/+0xa8.
extern "C" bool preform_material_assets(uintptr_t base, const QUrl *images, const QUrl *store,
                                        const QStringList *codes, const QStringList *groups,
                                        QVariantMap *result) noexcept {
    const AssetFunctions resolved = assetFunctions(base);
    const AssetFunctions *functions = &resolved;
    if (!base || !images || !store || !codes || !groups || !result)
        return false;
    static_assert(sizeof(std::string) == 32);
    static_assert(sizeof(std::optional<QString>) == 32);
    static_assert(sizeof(std::optional<QUrl>) == 16);
    try {
        alignas(8) std::array<std::byte, 0xd8> provider{};
        functions->construct(provider.data(), *images, *store);
        const std::unique_ptr<void, Destroy> owner{provider.data(), functions->destroy};
        QVariantMap values{
            {QStringLiteral("orderedCategories"),
             categoryValues(functions->orderedCategories(owner.get()))},
            {QStringLiteral("materials"),
             assetValues(owner.get(), *codes, functions->icon, functions->description,
                         functions->categories, functions->link)},
            {QStringLiteral("groups"),
             assetValues(owner.get(), *groups, functions->groupIcon, functions->groupDescription,
                         functions->groupCategories)}};
        *result = std::move(values);
        return true;
    } catch (...) {
        return false;
    }
}

extern "C" int preform_consumable_metadata(uintptr_t base, QVariantMap *result,
                                           QString *message) noexcept {
    if (!base || !result || !message)
        return -1;
    const void *baked = preform::sdk::address(base, preform::offsets::baked_consumables);
    const void *serialize = preform::sdk::address(base, preform::offsets::consumables_to_json);
    result->clear();
    return translateExceptions(*message, [&] {
        using Baked = const void *(*)();
        using Serialize = QJsonObject (*)(const void *);
        const auto *storage = reinterpret_cast<Baked>(const_cast<void *>(baked))();
        if (!storage)
            throw std::runtime_error("NativeConsumableStorageUnavailable");
        *result =
            reinterpret_cast<Serialize>(const_cast<void *>(serialize))(storage).toVariantMap();
        return 1;
    });
}
