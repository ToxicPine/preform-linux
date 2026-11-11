#include "print_settings/editor/profile.hpp"
#include <QtCore/QDateTime>
#include <QtCore/QMetaType>
#include <QtCore/QUuid>
#include <QtCore/QVariantList>
#include <array>

extern "C" int preform_editor_proxy_ids(const QVariantList *values, QVariant *result) noexcept {
    if (!values || !result)
        return -1;
    try {
        QList<QUuid> ids;
        ids.reserve(values->size());
        for (const auto &value : *values) {
            if (value.metaType() != QMetaType::fromType<QUuid>())
                return -1;
            ids.append(value.toUuid());
        }
        *result = QVariant::fromValue(ids);
        return 1;
    } catch (...) {
        return -1;
    }
}

extern "C" int preform_editor_profile_modified(uintptr_t base, const QObject *profile,
                                               QVariant *result) noexcept {
    if (!base || !profile || !result ||
        !profile->inherits("PreForm::PrintSettings::QmlPrintSetting"))
        return -1;
    try {
        // The pinned native localized-time getter reads optional<QDateTime> at
        // metadata+0x130, engagement +0x138. Copy through Qt; never mirror Metadata.
        static_assert(sizeof(QDateTime) == 8);
        using Metadata = const std::byte *(*)(const void *);
        const auto *metadata =
            reinterpret_cast<Metadata>(base + preform::offsets::print_setting_metadata)(
                reinterpret_cast<const std::byte *>(profile) + sizeof(QObject));
        const auto engaged = metadata[0x138];
        if (engaged != std::byte{0} && engaged != std::byte{1})
            return -1;
        *result = engaged == std::byte{1}
                      ? QVariant{*reinterpret_cast<const QDateTime *>(metadata + 0x130)}
                      : QVariant{};
        return 1;
    } catch (...) {
        return -1;
    }
}

extern "C" int preform_editor_same_identity(uintptr_t base, const QObject *first,
                                            const QObject *second, bool *result) noexcept {
    if (!base || !first || !second || !result ||
        !first->inherits("PreForm::PrintSettings::QmlPrintSetting") ||
        !second->inherits("PreForm::PrintSettings::QmlPrintSetting"))
        return -1;
    try {
        const auto a = first->property("source").toInt();
        const auto b = second->property("source").toInt();
        *result = false;
        if (a != b)
            return 1;
        if (a == 1) {
            const auto left = first->property("id"), right = second->property("id");
            if (left.metaType() != QMetaType::fromType<QUuid>() ||
                right.metaType() != left.metaType())
                return -1;
            *result = left.toUuid() == right.toUuid();
            return 1;
        }
        if (a != 0)
            return -1;
        // Built-ins are identified by their complete native material identity,
        // not by the custom-profile UUID or by full editable content equality.
        alignas(8) std::array<std::byte, 120> left, right;
        using Get = void (*)(void *, const void *);
        using Destroy = void (*)(void *);
        const auto get =
            reinterpret_cast<Get>(base + preform::offsets::print_setting_material_identifier);
        const auto destroy =
            reinterpret_cast<Destroy>(base + preform::offsets::destroy_material_identifier);
        get(left.data(), reinterpret_cast<const std::byte *>(first) + sizeof(QObject));
        const std::unique_ptr<void, Destroy> leftOwner{left.data(), destroy};
        get(right.data(), reinterpret_cast<const std::byte *>(second) + sizeof(QObject));
        const std::unique_ptr<void, Destroy> rightOwner{right.data(), destroy};
        using Equal = bool (*)(const void *, const void *);
        *result = reinterpret_cast<Equal>(
            base + preform::offsets::editor_material_identifier_equal)(left.data(), right.data());
        return 1;
    } catch (...) {
        return -1;
    }
}
