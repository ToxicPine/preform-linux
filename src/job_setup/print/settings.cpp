#include "native/sdk.hpp"
#include <QtCore/QObject>
#include <QtCore/QStringList>
#include <QtCore/QUuid>
#include <QtCore/QVariantList>
#include <QtCore/QVariantMap>
#include <cstddef>
#include <string>
#include <utility>
#include <vector>

// These fields have no QML accessor. Copy the pinned metadata's owning Qt list
// and keep native hash exceptions and the SDK's typed string inside C++.
extern "C" bool preform_print_setting_card_details(uintptr_t base, const void *registry,
                                                   const QObject *profile,
                                                   QVariantMap *result) noexcept {
    if (!base || !registry || !profile || !result ||
        !profile->inherits("PreForm::PrintSettings::QmlPrintSetting"))
        return false;
    try {
        static_assert(sizeof(QObject) == 16);
        using Metadata = const std::byte *(*)(const void *);
        using Hash = QString (*)(const void *, const void *);
        const auto *payload = reinterpret_cast<const std::byte *>(profile) + sizeof(QObject);
        const auto *data = preform::sdk::function<Metadata>(
            base, preform::offsets::print_setting_metadata)(payload);
        // Metadata::toJson copies this exact QStringList at +0x60.
        const auto &tags = *reinterpret_cast<const QStringList *>(data + 0x60);
        *result = {{QStringLiteral("cardTags"), tags},
                   {QStringLiteral("bottomRightCornerLabel"),
                    preform::sdk::function<Hash>(base, preform::offsets::print_setting_card_hash)(
                        registry, payload)},
                   {QStringLiteral("openMaterialCode"),
                    QString::fromStdString(*static_cast<const std::string *>(
                        preform::sdk::address(base, preform::offsets::open_material_code)))}};
        return true;
    } catch (...) {
        return false;
    }
}
