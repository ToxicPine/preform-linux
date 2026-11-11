#pragma once

#include "server_registry.hpp"
#include <QtCore/QObject>
#include <cstdint>
#include <functional>
#include <memory>
#include <optional>

namespace preform::printers {
using Predicate = std::function<bool(const QObject *)>;
using Find = std::optional<std::shared_ptr<QObject>> (*)(const QObject *, Predicate);
static_assert(sizeof(std::shared_ptr<QObject>) == 2 * sizeof(void *));

inline Find finder(uintptr_t base, const QObject *provider) noexcept {
    if (!base || !provider || !provider->inherits("PreForm::Printer::I_PrinterListProvider"))
        return nullptr;
    const auto find = reinterpret_cast<Find>(base + offsets::find_printer_address);
    // This concrete SDK lookup is slot 15 after QObject's vtable prefix.
    const auto *vtable = *reinterpret_cast<const void *const *const *>(provider);
    return vtable[15] == reinterpret_cast<const void *>(find) ? find : nullptr;
}
} // namespace preform::printers
