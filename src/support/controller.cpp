#include "native/sdk.hpp"
#include "scene/object.hpp"
#include "support_controller.hpp"
#include <QtCore/QMetaType>
#include <QtCore/QSet>
#include <QtCore/QUuid>
#include <cstddef>
#include <cstdint>
#include <memory>
#include <typeinfo>

namespace {
namespace offsets = preform::support_controller;
using Source = std::shared_ptr<const void>;
using Models = QSet<QUuid> (*)(const void *);
using preform::sdk::function;
Source modelSupports(uintptr_t base, const void *scene, const QUuid &id) {
    const auto *model =
        function<const void *(*)(const void *, QUuid)>(base, offsets::model)(scene, id);
    if (!model || !function<bool (*)(const void *)>(base, offsets::has_supports)(model))
        return {};
    // The pinned Model embeds GeneratedGeometry at +0x100. Its SDK getter
    // returns the owning shared_ptr also used by the frame controller.
    return function<const Source &(*)(const void *)>(base, offsets::supports)(
        static_cast<const std::byte *>(model) + 0x100);
}
QObject *clipboard(uintptr_t base) {
    return function<QObject *(*)()>(base, offsets::clipboard)();
}
bool reusable(uintptr_t base, const void *supports, const QObject *current) {
    if (!supports || function<bool (*)(const void *)>(base, offsets::manual_contacts)(supports))
        return false;
    const auto *contact =
        function<const std::byte *(*)(const void *)>(base, offsets::contact_settings)(supports);
    // optional<StoredSupportSettings>: provider200 after source map/version16,
    // with its engagement byte at216. Both values remain owned by Supports.
    if (!contact || contact[216] != std::byte{1})
        return false;
    const auto *structure =
        function<const std::byte *(*)(const void *)>(base, offsets::structure_settings)(supports);
    using Compare = bool (*)(const void *, const void *);
    return !function<Compare>(base, offsets::structure_invalidates)(current, structure + 16) &&
           function<Compare>(base, offsets::contacts_equal)(current, contact + 16) &&
           function<Compare>(base, offsets::private_equal)(current, contact + 16);
}
} // namespace

extern "C" int preform_support_controller_services(uintptr_t base, QObject **coreClipboard,
                                                   QObject **features) noexcept {
    if (!base || !coreClipboard || !features)
        return -1;
    try {
        *coreClipboard = clipboard(base);
        *features = function<QObject *(*)()>(base, offsets::features)();
        return *coreClipboard && (*coreClipboard)->inherits("PreForm::Core::Clipboard") &&
                       *features &&
                       (*features)->inherits("PreForm::FeatureFlags::DynamicFeatureFlagManager")
                   ? 1
                   : -1;
    } catch (...) {
        return -1;
    }
}
extern "C" int preform_support_feature_enabled(uintptr_t base, bool *result) noexcept {
    if (!base || !result)
        return -1;
    try {
        const auto *manager = function<QObject *(*)()>(base, offsets::features)();
        // DynamicFeature5 is copyPasteSupportSettings in both pinned builds.
        // The separate supportProfiles Qt property uses a different flag.
        *result =
            function<bool (*)(const QObject *, int)>(base, offsets::feature_enabled)(manager, 5);
        return 1;
    } catch (...) {
        return -1;
    }
}
extern "C" int preform_support_clipboard_available(uintptr_t base, bool *result) noexcept {
    if (!base || !result)
        return -1;
    try {
        *result = function<bool (*)(const QObject *)>(base, offsets::clipboard_has_supports)(
            clipboard(base));
        return 1;
    } catch (...) {
        return -1;
    }
}
extern "C" int preform_support_selected_source(uintptr_t base, const QObject *scene,
                                               void **result) noexcept {
    const auto *core = preform::scene::core(scene);
    if (!base || !core || !result)
        return -1;
    *result = nullptr;
    try {
        const auto selected = function<Models>(base, offsets::selected)(core);
        if (selected.size() != 1)
            return 0;
        const auto id = *selected.cbegin();
        if (!function<Models>(base, offsets::models)(core).contains(id))
            return 0;
        auto source = modelSupports(base, core, id);
        if (!source)
            return 0;
        *result = new Source(std::move(source));
        return 1;
    } catch (...) {
        return -1;
    }
}
extern "C" int preform_support_clipboard_source(uintptr_t base, void **result) noexcept {
    if (!base || !result)
        return -1;
    *result = nullptr;
    try {
        auto source = function<Source (*)(const QObject *)>(base, offsets::clipboard_supports)(
            clipboard(base));
        if (!source)
            return 0;
        *result = new Source(std::move(source));
        return 1;
    } catch (...) {
        return -1;
    }
}
extern "C" uintptr_t preform_support_source_identity(const void *source) noexcept {
    return source ? reinterpret_cast<uintptr_t>(static_cast<const Source *>(source)->get()) : 0;
}
extern "C" void preform_support_source_delete(void *source) noexcept {
    delete static_cast<Source *>(source);
}
extern "C" int preform_support_source_knobs(uintptr_t base, const void *source,
                                            QObject **result) noexcept {
    if (!base || !source || !result)
        return -1;
    *result = nullptr;
    try {
        const auto &owner = *static_cast<const Source *>(source);
        if (!owner)
            return -1;
        const auto type = QMetaType::fromName("knobs::SupportSettingsProvider");
        if (type.sizeOf() != 200 || type.alignOf() != 8 || !type.isCopyConstructible())
            return -1;
        const auto *settings = function<const std::byte *(*)(const void *)>(
            base, offsets::structure_settings)(owner.get());
        *result = static_cast<QObject *>(type.create(settings + 16));
        return *result ? 1 : -1;
    } catch (...) {
        return -1;
    }
}
extern "C" int preform_support_targets_reuse(uintptr_t base, const QObject *scene,
                                             const QObject *current, bool *result) noexcept {
    const auto *core = preform::scene::core(scene);
    if (!base || !core || !current || !current->inherits("knobs::SupportSettingsProvider") ||
        !result)
        return -1;
    try {
        // The desktop chooses visible selected models, or all visible models
        // when that set is empty, then intersects the printable model set.
        auto targets = function<Models>(base, offsets::visible_selected)(core);
        if (targets.isEmpty())
            targets = function<Models>(base, offsets::visible)(core);
        targets.intersect(function<Models>(base, offsets::print_models)(core));
        *result = false;
        if (targets.isEmpty())
            return 1;
        for (const auto &id : targets) {
            const auto source = modelSupports(base, core, id);
            if (!reusable(base, source.get(), current))
                return 1;
        }
        *result = true;
        return 1;
    } catch (...) {
        return -1;
    }
}
