#include "native/sdk.hpp"
#include "server_registry.hpp"
#include <QtCore/QMap>
#include <QtCore/QMetaType>
#include <QtCore/QObject>
#include <QtCore/QString>
#include <QtCore/QUuid>
#include <QtCore/QVariant>
#include <array>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <memory>
#include <optional>
#include <typeinfo>

namespace {
constexpr auto providerName = "knobs::SupportSettingsProvider";
using preform::sdk::function;
QMetaType providerType() {
    const auto type = QMetaType::fromName(providerName);
    if (type.sizeOf() != 200 || type.alignOf() != 8 || !type.isCopyConstructible())
        throw std::bad_cast{};
    return type;
}
bool provider(const QObject *object) {
    return object && object->inherits(providerName);
}
std::unique_ptr<QObject> copy(const QObject *source) {
    if (!provider(source))
        throw std::bad_cast{};
    const auto type = providerType();
    const auto free = [](void *p) { ::operator delete(p); };
    std::unique_ptr<void, decltype(free)> storage{::operator new(type.sizeOf()), free};
    if (!type.construct(storage.get(), source))
        throw std::bad_cast{};
    return std::unique_ptr<QObject>{static_cast<QObject *>(storage.release())};
}

// StoredSupportSettings embeds a real provider value, rather than a pointer.
// Delegate its lifetime to the SDK's Qt metatype; no QObject fields are mirrored.
struct alignas(8) ProviderValue {
    std::array<std::byte, 200> storage;
    ProviderValue(const ProviderValue &other) {
        if (!providerType().construct(storage.data(), other.storage.data()))
            throw std::bad_cast{};
    }
    ProviderValue(ProviderValue &&other) : ProviderValue(other) {}
    ~ProviderValue() {
        QMetaType::fromName(providerName).destruct(storage.data());
    }
};
struct StoredSettings {
    QMap<QString, QVariant> source;
    int version;
    ProviderValue provider;
};
static_assert(sizeof(QMap<QString, QVariant>) == 8);
static_assert(sizeof(ProviderValue) == 200 && alignof(ProviderValue) == 8);
static_assert(offsetof(StoredSettings, provider) == 16 && sizeof(StoredSettings) == 216);
static_assert(sizeof(std::optional<StoredSettings>) == 224);

const void *volume(uintptr_t base, const QObject *info, int index) {
    if (!info || !info->inherits("PreForm::ProjectInfoProvider"))
        throw std::bad_cast{};
    if (index < 0 || index >= info->property("buildVolumeCount").toInt())
        return nullptr;
    return function<const void *(*)(const QObject *, int)>(
        base, preform::offsets::project_build_volume)(info, index);
}
const QUuid &identifier(uintptr_t base, const void *value) {
    return function<const QUuid &(*)(const void *)>(base,
                                                    preform::offsets::support_volume_id)(value);
}
QVariantMap values(const QObject *object) {
    QVariantMap result;
    if (!QMetaObject::invokeMethod(const_cast<QObject *>(object), "getKeyValuePairs",
                                   Qt::DirectConnection, Q_RETURN_ARG(QVariantMap, result)))
        throw std::bad_cast{};
    return result;
}
} // namespace

extern "C" int preform_support_from_material(uintptr_t base, const QObject *material,
                                             QObject **result) noexcept {
    if (!base || !material || !result || !material->inherits("knobs::MaterialProvider"))
        return -1;
    *result = nullptr;
    try {
        const auto type = providerType();
        const auto free = [](void *p) { ::operator delete(p); };
        std::unique_ptr<void, decltype(free)> storage{::operator new(type.sizeOf()), free};
        // The nontrivial provider result uses the pinned Itanium hidden-return ABI.
        function<void (*)(void *, const QObject *)>(base, preform::offsets::make_support_knobs)(
            storage.get(), material);
        *result = static_cast<QObject *>(storage.release());
        return 1;
    } catch (...) {
        return -1;
    }
}

extern "C" int preform_support_volume_state(uintptr_t base, const QObject *info, int index,
                                            QString *id, QObject **settings) noexcept {
    if (!base || !id || !settings)
        return -1;
    *settings = nullptr;
    id->clear();
    try {
        const auto *source = volume(base, info, index);
        if (!source)
            return 0;
        *id = identifier(base, source).toString();
        const auto &stored = function<const std::optional<StoredSettings> &(*)(const void *)>(
            base, preform::offsets::support_volume_settings)(source);
        if (stored)
            *settings =
                copy(reinterpret_cast<const QObject *>(stored->provider.storage.data())).release();
        return 1;
    } catch (...) {
        return -1;
    }
}

extern "C" int preform_support_store_volume(uintptr_t base, const QObject *info, const QString *id,
                                            const QObject *settings) noexcept {
    if (!base || !info || !id || (settings && !provider(settings)))
        return -1;
    try {
        const auto target = QUuid::fromString(*id);
        if (id->isEmpty())
            return 0;
        for (int index = 0; index < info->property("buildVolumeCount").toInt(); ++index) {
            auto *source = const_cast<void *>(volume(base, info, index));
            if (!source || identifier(base, source) != target)
                continue;
            std::optional<StoredSettings> value;
            if (settings) {
                providerType();
                value.emplace(function<StoredSettings (*)(const QObject *)>(
                    base, preform::offsets::stored_support_from_provider)(settings));
            }
            // The SDK owns the stored copy. The caller destroys the moved argument.
            function<void (*)(void *, std::optional<StoredSettings>)>(
                base, preform::offsets::set_support_volume_settings)(source, std::move(value));
            return 1;
        }
        return 0;
    } catch (...) {
        return -1;
    }
}

extern "C" int preform_support_reset_fields(uintptr_t base, const QObject *current,
                                            const QVariantList *affected, const QObject *baseline,
                                            QObject **result) noexcept {
    if (!base || !current || !affected || !result || !provider(current))
        return -1;
    *result = nullptr;
    if (!baseline)
        return 0;
    try {
        if (!provider(baseline))
            return -1;
        auto fields = values(current);
        const auto defaults = values(baseline);
        for (const auto &entry : *affected) {
            const auto descriptor = entry.toMap();
            const auto category = descriptor.value("category").toString();
            const auto key = descriptor.value("key").toString();
            auto group = fields.value(category).toMap();
            group.insert(key, defaults.value(category).toMap().value(key));
            fields.insert(category, group);
        }
        const auto type = providerType();
        const auto free = [](void *p) { ::operator delete(p); };
        std::unique_ptr<void, decltype(free)> storage{::operator new(type.sizeOf()), free};
        function<void (*)(void *, const QVariantMap &)>(
            base, preform::offsets::support_knobs_from_map)(storage.get(), fields);
        *result = static_cast<QObject *>(storage.release());
        return 1;
    } catch (...) {
        return -1;
    }
}

extern "C" int preform_support_from_model(uintptr_t base, const QObject *supports,
                                          QObject **result) noexcept {
    if (!base || !result || !supports || !supports->inherits("PreForm::Core::QmlSupports"))
        return -1;
    *result = nullptr;
    try {
        // QmlSupports owns a shared_ptr<Core::Supports> immediately after QObject.
        // The pinned Linux metacall loads it at +0x10 before calling Supports.
        static_assert(sizeof(QObject) == 16);
        const void *source;
        std::memcpy(&source, reinterpret_cast<const std::byte *>(supports) + sizeof(QObject),
                    sizeof(source));
        if (!source)
            return -1;
        // The desktop loads supportStructureSettings (+0xe0), rather than the
        // separate contact-generation settings. Both are StoredSupportSettings.
        const auto &settings = function<const StoredSettings &(*)(const void *)>(
            base, preform::offsets::model_support_structure_settings)(source);
        *result =
            copy(reinterpret_cast<const QObject *>(settings.provider.storage.data())).release();
        return 1;
    } catch (...) {
        return -1;
    }
}
