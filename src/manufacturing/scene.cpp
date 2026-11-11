#include "manufacturing.hpp"
#include "native/bridge.hpp"
#include "native/sdk.hpp"
#include "scene/object.hpp"
#include <QtCore/QSet>
#include <QtCore/QUrl>
#include <QtCore/QUuid>
#include <QtCore/QVariantMap>
#include <QtGui/QImage>
#include <array>
#include <limits>
#include <string>

extern "C" int preform_manufacturing_scene_fields(uintptr_t base, const QObject *qmlScene,
                                                  int quantity, QVariant *result) noexcept {
    if (!base || !qmlScene || !result || quantity <= 0)
        return -1;
    try {
        const auto *scene = preform::scene::core(qmlScene);
        if (!scene)
            return -1;
        namespace quote = preform::manufacturing;
        using preform::sdk::function;
        const auto ids = function<QSet<QUuid> (*)(const void *)>(base, quote::model_ids)(scene);
        const auto visible =
            function<QSet<QUuid> (*)(const void *)>(base, quote::visible_model_ids)(scene);
        if (ids.size() > std::numeric_limits<int>::max())
            return -1;
        QVariantMap models;
        for (const auto &id : ids) {
            const auto *model = function<const void *(*)(const void *, QUuid)>(
                base, preform::offsets::scene_model)(scene, id);
            if (!model)
                return -1;
            auto fields =
                function<QVariantMap (*)(const void *)>(base, quote::model_segment_data)(model);
            const auto *metadata = function<const void *(*)(const void *)>(
                base, preform::offsets::frame_model_metadata)(model);
            fields.insert(QStringLiteral("displayName"),
                          function<QString (*)(const void *)>(
                              base, preform::offsets::model_metadata_display_name)(metadata));
            models.insert(id.toString(), fields);
        }
        // Scene's audited MaterialSettings member is at +0x108, as in the
        // native thumbnail/bounds paths. Keep its adaptive policy SDK-owned.
        const auto *material = static_cast<const std::byte *>(scene) + 0x108;
        const auto hash = function<QUuid (*)(const void *)>(base, quote::scene_hash)(scene);
        *result = QVariantMap{
            {QStringLiteral("version"), 1},
            {QStringLiteral("segmentData"),
             function<QVariantMap (*)(const void *)>(base, quote::scene_segment_data)(scene)},
            {QStringLiteral("modelsVolume_withSupports_mm3"),
             function<double (*)(const void *, const QSet<QUuid> &, bool)>(
                 base, preform::offsets::scene_models_volume_mm3)(scene, visible, true)},
            {QStringLiteral("numLayers"),
             function<int (*)(const void *)>(base, quote::num_layers)(scene)},
            {QStringLiteral("quantity"), quantity},
            {QStringLiteral("scene_hash"), hash.toString()},
            {QStringLiteral("adaptiveThicknessActive"),
             function<bool (*)(const void *)>(base, preform::offsets::material_adaptive_thickness)(
                 material)},
            {QStringLiteral("averageModelLayerThickness_mm"),
             function<double (*)(const void *)>(base, quote::average_layer_thickness)(scene)},
            {QStringLiteral("preform_fullVersionString"),
             function<QString (*)()>(base, quote::long_version)()},
            {QStringLiteral("preform_gitCommit"),
             function<QString (*)()>(base, quote::git_commit)()},
            {QStringLiteral("preform_buildNumber"),
             function<QString (*)()>(base, quote::build_number)()},
            // Preserve the desktop schema: despite this field's name, the
            // original iterates modelIds(), while volume uses visibleModelIds().
            {QStringLiteral("numVisibleModels"), int(ids.size())},
            {QStringLiteral("modelsData"), models}};
        return 1;
    } catch (...) {
        return -1;
    }
}

extern "C" int preform_manufacturing_visible_count(uintptr_t base, const QObject *qmlScene,
                                                   int *result) noexcept {
    if (!base || !qmlScene || !result)
        return -1;
    try {
        const auto *scene = preform::scene::core(qmlScene);
        if (!scene)
            return -1;
        const auto ids = preform::sdk::function<QSet<QUuid> (*)(const void *)>(
            base, preform::manufacturing::visible_model_ids)(scene);
        if (ids.size() > std::numeric_limits<int>::max())
            return -1;
        *result = int(ids.size());
        return 1;
    } catch (...) {
        return -1;
    }
}

extern "C" int preform_manufacturing_upload_metrics(uintptr_t base, const QObject *qmlScene,
                                                    double *volumes, float *dimensions) noexcept {
    if (!base || !qmlScene || !volumes || !dimensions)
        return -1;
    try {
        const auto *scene = preform::scene::core(qmlScene);
        if (!scene)
            return -1;
        using preform::sdk::function;
        const auto ids = function<QSet<QUuid> (*)(const void *)>(
            base, preform::manufacturing::visible_model_ids)(scene);
        const auto volume = function<double (*)(const void *, const QSet<QUuid> &, bool)>(
            base, preform::offsets::scene_models_volume_mm3);
        volumes[0] = volume(scene, ids, true);
        volumes[1] = volume(scene, ids, false);
        struct Correction {
            float x, y, z;
        };
        struct Bounds {
            std::array<float, 3> low, high;
        };
        static_assert(sizeof(Correction) == 12 && sizeof(Bounds) == 24);
        const auto correction = function<Correction (*)(const void *)>(
            base, preform::offsets::scene_print_scale_correction)(scene);
        const auto bounds =
            function<Bounds (*)(const void *, const QSet<QUuid> &, bool, const Correction &)>(
                base, preform::manufacturing::bounding_box)(scene, ids, true, correction);
        // Preserve the desktop/backend convention: width X, height Y, depth Z.
        for (size_t axis = 0; axis < 3; ++axis)
            dimensions[axis] = bounds.high[axis] - bounds.low[axis];
        return 1;
    } catch (...) {
        return -1;
    }
}
