#pragma once
#include <QtCore/QObject>
#include <QtCore/QString>
#include <cstddef>
#include <memory>
#include <optional>

namespace preform::project {
// Pinned GNU ABI: optional<QString> and optional<shared_ptr<I_Printer>>.
struct PrinterPreferences {
    std::optional<QString> name;
    std::optional<std::shared_ptr<QObject>> printer;
};
static_assert(sizeof(PrinterPreferences) == 56);
static_assert(sizeof(std::optional<PrinterPreferences>) == 64);
static_assert(sizeof(QObject) == 16);

inline const void *printSetting(const QObject *profile) noexcept {
    return profile && profile->inherits("PreForm::PrintSettings::QmlPrintSetting")
               ? reinterpret_cast<const std::byte *>(profile) + sizeof(QObject)
               : nullptr;
}
} // namespace preform::project
