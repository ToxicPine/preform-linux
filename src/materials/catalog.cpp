#include "native/sdk.hpp"
#include <QtCore/QObject>
#include <QtCore/QStringList>
#include <QtCore/QUrl>
#include <QtCore/QUuid>
#include <QtCore/QVariantList>
#include <QtCore/QVariantMap>
#include <array>
#include <cstddef>
#include <memory>
#include <optional>
#include <string>
#include <utility>
#include <vector>

namespace {
using Destroy = void (*)(void *);
using GetAll = void (*)(void *, const void *);
using Provider = const QObject *(*)(const void *);
using PrinterSettings = void (*)(void *, const void *, const void *);
using Visit = bool (*)(void *, const QObject *, double);
using preform::sdk::virtualFunction;

struct Functions {
    GetAll all;
    Destroy destroy;
    Provider provider;
    PrinterSettings settings;
};

Functions catalogFunctions(uintptr_t base) {
    Functions f{};
    f.all = preform::sdk::function<decltype(f.all)>(base, preform::offsets::all_loaded_materials);
    f.destroy = preform::sdk::function<decltype(f.destroy)>(
        base, preform::offsets::destroy_loaded_materials);
    f.provider = preform::sdk::function<decltype(f.provider)>(
        base, preform::offsets::loaded_material_provider);
    f.settings = preform::sdk::function<decltype(f.settings)>(
        base, preform::offsets::material_printer_settings);
    return f;
}

void deleteSettings(void *object) {
    virtualFunction<Destroy>(object, 1)(object);
}
} // namespace

// Keep the SDK's vector and optional<unique_ptr<AnyDerived>> ownership in C++.
// LoadedMaterial is 56 bytes (native vector destructor advances by 0x38).
// Its public overrideKnobs() returns the retained QObject provider; callbacks
// borrow that object only until this function returns.
extern "C" int preform_visit_materials(uintptr_t base, const void *registry, Visit visit,
                                       void *context) noexcept {
    const Functions resolved = catalogFunctions(base);
    const Functions *functions = &resolved;
    if (!base || !registry || !visit)
        return -1;
    try {
        alignas(8) std::array<std::byte *, 3> materials{};
        functions->all(materials.data(), registry);
        const std::unique_ptr<void, Destroy> owner{materials.data(), functions->destroy};
        for (auto *material = materials[0]; material != materials[1]; material += 56) {
            // Audited optional<unique_ptr<I_MachineSpecificSettings>> has its
            // engagement byte at +8. The registry filters non-printer settings.
            struct Settings {
                void *object = nullptr;
                bool engaged = false;
            } settings;
            static_assert(sizeof(Settings) == 16);
            static_assert(offsetof(Settings, engaged) == 8);
            functions->settings(&settings, registry, material);
            const std::unique_ptr<void, Destroy> settingsOwner{
                settings.engaged ? settings.object : nullptr, deleteSettings};
            double refresh = 0;
            if (settingsOwner) {
                // AnyDerived::get() (+0x30) -> I_PrinterSpecificSettings;
                // defaultRefreshRate() is +0x28 on that interface. Both slots
                // match the desktop call and native SLA/SLS vtables.
                const auto *value = virtualFunction<const void *(*)(const void *)>(
                    settingsOwner.get(), 6)(settingsOwner.get());
                refresh = virtualFunction<double (*)(const void *)>(value, 5)(value);
            }
            if (!visit(context, functions->provider(material), refresh))
                return 0;
        }
        return 1;
    } catch (...) {
        return -1;
    }
}
