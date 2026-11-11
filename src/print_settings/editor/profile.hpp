#pragma once
#include "server_registry.hpp"
#include <QtCore/QObject>
#include <cstddef>
#include <cstdint>
#include <memory>

namespace preform::editor {
static_assert(sizeof(QObject) == 16);

inline std::unique_ptr<QObject> copyProfile(uintptr_t base, const void *sceneManager,
                                            const void *value) {
    using Active = QObject *(*)(const void *);
    using Assign = void (*)(void *, const void *);
    std::unique_ptr<QObject> wrapper{
        reinterpret_cast<Active>(base + offsets::active_print_setting)(sceneManager)};
    if (!wrapper || !wrapper->inherits("PreForm::PrintSettings::QmlPrintSetting"))
        return nullptr;
    reinterpret_cast<Assign>(base + offsets::assign_print_setting)(
        reinterpret_cast<std::byte *>(wrapper.get()) + sizeof(QObject), value);
    return wrapper;
}
} // namespace preform::editor
