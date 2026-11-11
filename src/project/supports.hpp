#pragma once
#include <QtCore/QObject>
#include <QtCore/QVariant>
#include <cstddef>
#include <memory>
#include <optional>

namespace PreForm::Core {
class Supports;
}
namespace preform::project {
using Supports = std::shared_ptr<const PreForm::Core::Supports>;

// A present empty owner means "clear supports"; nullopt is an invalid input.
inline std::optional<Supports> supports(const QVariant &value) {
    if (!value.isValid() || value.metaType().id() == QMetaType::Nullptr)
        return Supports{};
    if (!value.canConvert<QObject *>())
        return std::nullopt;
    const auto *object = value.value<QObject *>();
    if (!object)
        return Supports{};
    if (!object->inherits("PreForm::Core::QmlSupports"))
        return std::nullopt;
    // QmlSupports stores its owning shared_ptr immediately after QObject.
    return *reinterpret_cast<const Supports *>(reinterpret_cast<const std::byte *>(object) +
                                               sizeof(QObject));
}
} // namespace preform::project
