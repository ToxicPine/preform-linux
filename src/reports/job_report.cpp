#include "native/sdk.hpp"
#include <QtCore/QMetaType>
#include <QtCore/QObject>
#include <QtCore/QSet>
#include <QtCore/QUuid>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <memory>

// Desktop report inputs: native QSet and shared_ptr ownership stay in C++.
namespace {
struct ReportFunctions {
    void (*allIds)(void *, const void *);
    void (*visibleIds)(void *, const void *);
    const void *(*findItem)(const void *, QUuid);
    void (*groupGeometry)(std::shared_ptr<const void> *, const void *);
    bool (*adaptive)(const void *);
    double (*thickness)(const void *);
};

ReportFunctions reportFunctions(uintptr_t base) {
    ReportFunctions f{};
    f.allIds =
        preform::sdk::function<decltype(f.allIds)>(base, preform::offsets::scene_all_model_ids);
    f.visibleIds = preform::sdk::function<decltype(f.visibleIds)>(
        base, preform::offsets::scene_visible_model_ids);
    f.findItem =
        preform::sdk::function<decltype(f.findItem)>(base, preform::offsets::scene_find_item);
    f.groupGeometry = preform::sdk::function<decltype(f.groupGeometry)>(
        base, preform::offsets::scene_item_group_geometry);
    f.adaptive = preform::sdk::function<decltype(f.adaptive)>(
        base, preform::offsets::material_adaptive_thickness);
    f.thickness = preform::sdk::function<decltype(f.thickness)>(
        base, preform::offsets::material_nominal_thickness);
    return f;
}
struct ReportInputs {
    int64_t models;
    int64_t cages;
    double layerHeightMm;
    bool adaptive;
};
} // namespace

extern "C" bool preform_job_report_inputs(uintptr_t base, const void *scene,
                                          ReportInputs *result) noexcept {
    const ReportFunctions resolved = reportFunctions(base);
    const ReportFunctions *functions = &resolved;
    if (!base || !scene || !result)
        return false;
    try {
        QSet<QUuid> all;
        QSet<QUuid> visible;
        functions->allIds(&all, scene);
        functions->visibleIds(&visible, scene);
        int64_t groups = 0;
        int64_t cages = 0;
        for (const auto &id : visible) {
            const auto *item = functions->findItem(scene, id);
            if (!item)
                return false;
            // SceneItem's native constructor stores its Type at +0x20.
            // Desktop report subtraction filters Type=1; cage counting uses
            // nonempty generated group geometry, a separate predicate.
            int32_t kind;
            std::memcpy(&kind, static_cast<const std::byte *>(item) + 0x20, sizeof(kind));
            groups += kind == 1;
            std::shared_ptr<const void> geometry;
            functions->groupGeometry(&geometry, item);
            cages += bool(geometry);
        }
        const auto *material = static_cast<const std::byte *>(scene) + 0x108;
        *result = {all.size() - groups, cages, functions->thickness(material),
                   functions->adaptive(material)};
        return true;
    } catch (...) {
        return false;
    }
}
