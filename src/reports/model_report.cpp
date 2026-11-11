#include "native/sdk.hpp"
#include "scene/items.hpp"
#include <QtCore/QByteArray>
#include <QtCore/QSet>
#include <QtCore/QString>
#include <QtCore/QUuid>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <memory>

namespace {
struct Functions {
    const void *(*contents)(const void *);
    const void *(*children)(const void *);
    const void *(*metadata)(const void *);
    void (*displayName)(QString *, const void *);
    double (*volume)(const void *, const QSet<QUuid> &, bool);
    void (*groupGeometry)(std::shared_ptr<const void> *, const void *);
};

Functions reportFunctions(uintptr_t base) {
    Functions f{};
    f.contents =
        preform::sdk::function<decltype(f.contents)>(base, preform::offsets::scene_contents);
    f.children =
        preform::sdk::function<decltype(f.children)>(base, preform::offsets::scene_item_children);
    f.metadata =
        preform::sdk::function<decltype(f.metadata)>(base, preform::offsets::scene_item_metadata);
    f.displayName = preform::sdk::function<decltype(f.displayName)>(
        base, preform::offsets::model_metadata_display_name);
    f.volume =
        preform::sdk::function<decltype(f.volume)>(base, preform::offsets::scene_models_volume_mm3);
    f.groupGeometry = preform::sdk::function<decltype(f.groupGeometry)>(
        base, preform::offsets::scene_item_group_geometry);
    return f;
}
using preform::scene::Items;
using Visit = bool (*)(void *, const QUuid *, int32_t, int32_t, int32_t, const char *, size_t,
                       double, bool);

bool visitItems(const Functions &functions, const void *scene, const Items &items, int32_t depth,
                Visit visit, void *context) {
    for (auto *item = items.begin; item != items.end; item += 72) {
        QUuid id;
        int32_t kind;
        std::memcpy(&id, item, sizeof(id));
        std::memcpy(&kind, item + 0x20, sizeof(kind));
        const auto &children = *static_cast<const Items *>(functions.children(item));
        const auto count = children.begin ? (children.end - children.begin) / 72 : 0;
        if (count > INT32_MAX || depth == INT32_MAX)
            return false;
        QString name;
        functions.displayName(&name, functions.metadata(item));
        const auto utf8 = name.toUtf8();
        const QSet<QUuid> selection{id};
        const auto volume = functions.volume(scene, selection, true);
        std::shared_ptr<const void> geometry;
        functions.groupGeometry(&geometry, item);
        if (!visit(context, &id, depth, kind, static_cast<int32_t>(count), utf8.constData(),
                   static_cast<size_t>(utf8.size()), volume, bool(geometry)) ||
            !visitItems(functions, scene, children, depth + 1, visit, context))
            return false;
    }
    return true;
}
} // namespace

// Preserve native QSet/QString/shared_ptr ownership and exception unwinding here;
// all report arithmetic, hierarchy aggregation and Qt model behavior live in Zig.
extern "C" int preform_visit_model_report(uintptr_t base, const void *scene, Visit visit,
                                          void *context) noexcept {
    const Functions resolved = reportFunctions(base);
    const Functions *functions = &resolved;
    if (!base || !scene || !visit)
        return -1;
    try {
        const auto &roots = *static_cast<const Items *>(functions->contents(scene));
        return visitItems(*functions, scene, roots, 0, visit, context) ? 1 : 0;
    } catch (...) {
        return -1;
    }
}
