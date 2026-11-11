#include "native/sdk.hpp"
#include <QtCore/QMetaType>
#include <QtCore/QObject>
#include <QtCore/QSet>
#include <QtCore/QUuid>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <memory>

namespace {
struct Pair {
    double first;
    double second;
};
struct Parameters {
    double unfusedDensity;
    double fusedDensity;
    double preprintPowder;
    double postprintPowder;
};
} // namespace

// All addresses and descriptors come from the hash-verified SDK. Keep native
// exception unwinding and its printer-interface virtual calls inside C++.
extern "C" QObject *preform_create_sls_usage(uintptr_t base,
                                             const QtPrivate::QMetaTypeInterface *type,
                                             const void *scene, Parameters *parameters) noexcept {
    if (!base || !type || !scene || !parameters)
        return nullptr;
    const void *getSettings = preform::sdk::address(base, preform::offsets::scene_printer_settings);
    try {
        using GetSettings = const void *(*)(const void *);
        using GetPair = Pair (*)(const void *);
        // QmlScene::machineTypeIdStringPropertyGetter adds 0x108 to Core::Scene
        // before calling MaterialSettings::machineTypeId. Its printer settings
        // accessor supplies the actual scene settings, including custom values.
        const auto *settings = reinterpret_cast<GetSettings>(const_cast<void *>(getSettings))(
            static_cast<const std::byte *>(scene) + 0x108);
        if (!settings)
            return nullptr;
        const auto *table = *static_cast<void *const *const *>(settings);
        // materialDensity returns (unfused, fused) in g/cm^3; the process pair
        // contains preprint/postprint grams. Native x86 returns each pair in
        // xmm0/xmm1, matching this trivial two-double aggregate.
        const auto density = reinterpret_cast<GetPair>(table[6])(settings);
        const auto process = reinterpret_cast<GetPair>(table[7])(settings);
        *parameters = {density.first, density.second, process.first, process.second};
        // The native metatype owns construction; QObject's native virtual
        // destructor owns teardown. No native class layout is reconstructed.
        return static_cast<QObject *>(QMetaType(type).create());
    } catch (...) {
        return nullptr;
    }
}
