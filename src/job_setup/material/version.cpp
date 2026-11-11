#include "native/bridge.hpp"
#include "native/sdk.hpp"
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

struct MaterialVersionFunctions {
    const void *identifier;
    const void *destroyIdentifier;
    const void *version;
    const void *label;
};

namespace {
MaterialVersionFunctions materialVersionFunctions(uintptr_t base) {
    MaterialVersionFunctions f{};
    f.identifier = preform::sdk::address(base, preform::offsets::print_setting_material_identifier);
    f.destroyIdentifier =
        preform::sdk::address(base, preform::offsets::destroy_material_identifier);
    f.version = preform::sdk::address(base, preform::offsets::material_code_version);
    f.label = preform::sdk::address(base, preform::offsets::material_version_label);
    return f;
}
} // namespace
static_assert(sizeof(MaterialVersionFunctions) == 4 * sizeof(void *));

struct MaterialVersionNumber {
    uint64_t major;
    uint64_t minor;
};
static_assert(sizeof(MaterialVersionNumber) == 16);

namespace {
using Destroy = void (*)(void *);
using preform::bridge::translateExceptions;
} // namespace

extern "C" int preform_material_version_label(uintptr_t base, const QObject *profile,
                                              MaterialVersionNumber *number, QString *result,
                                              QString *message) noexcept {
    const MaterialVersionFunctions resolved = materialVersionFunctions(base);
    const MaterialVersionFunctions *functions = &resolved;
    if (!base || !profile || !number || !result || !message)
        return -1;
    result->clear();
    return translateExceptions(*message, [&] {
        if (!profile->inherits("PreForm::PrintSettings::QmlPrintSetting"))
            throw std::invalid_argument("ExpectedNativePrintSetting");
        using Identifier = void (*)(void *, const void *);
        alignas(8) std::array<std::byte, 120> identifier;
        reinterpret_cast<Identifier>(const_cast<void *>(functions->identifier))(
            identifier.data(), reinterpret_cast<const std::byte *>(profile) + sizeof(QObject));
        const std::unique_ptr<void, Destroy> owner{
            identifier.data(),
            reinterpret_cast<Destroy>(const_cast<void *>(functions->destroyIdentifier))};
        // MaterialIdentifier contains IdAndCapabilities (64), followed by the
        // native versioned material code (40). MaterialVersion is a trivial
        // two-word value, returned in integer registers by the pinned SDK.
        using GetVersion = MaterialVersionNumber (*)(const void *);
        const auto version = reinterpret_cast<GetVersion>(const_cast<void *>(functions->version))(
            identifier.data() + 64);
        using Label = QString (*)(const void *);
        *result = reinterpret_cast<Label>(const_cast<void *>(functions->label))(&version);
        *number = version;
        return 1;
    });
}
