#include "printers/provider.hpp"
#include <QtCore/QMetaObject>
#include <QtCore/QObject>
#include <QtCore/QString>
#include <cstdint>

// The pinned SDK's gsl::not_null pointer wrappers have the same call layout
// as their wrapped pointers. Owning shared_ptr and optional values stay in C++.
// Result: 1 found (owning Shared), 0 absent, -1 contract/exception failure.
extern "C" int preform_find_printer_address(uintptr_t base, const QObject *provider,
                                            const QString *address, void *result) noexcept {
    const auto find = preform::printers::finder(base, provider);
    if (!find || !address || !result)
        return -1;
    try {
        using HasConnection = bool (*)(const QObject *, const QString &);
        const auto hasConnection =
            reinterpret_cast<HasConnection>(base + preform::offsets::printer_has_address);
        const auto *meta =
            reinterpret_cast<const QMetaObject *>(base + preform::offsets::formule_printer_meta);
        auto found = find(provider, [meta, hasConnection, address](const QObject *printer) {
            const auto *formule = meta->cast(printer);
            return formule && hasConnection(formule, *address);
        });
        if (!found)
            return 0;
        new (result) std::shared_ptr<QObject>(std::move(*found));
        return 1;
    } catch (...) {
        return -1;
    }
}
