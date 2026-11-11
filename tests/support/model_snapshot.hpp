#pragma once
#include "native/sdk.hpp"
#include "scene/object.hpp"
#include <QtCore/QSet>
#include <QtCore/QUuid>
#include <QtCore/QVariant>
#include <array>

namespace preform::test {
inline QVariantList modelSnapshot(uintptr_t base, QObject *object,
                                  const QVariantList &selected = {}) noexcept {
    try {
        const auto *scene = preform::scene::core(object);
        if (!base || !scene)
            return {};
        using Ids = QSet<QUuid> (*)(const void *);
        using Model = const void *(*)(const void *, QUuid);
        using Volume = double (*)(const void *, const QSet<QUuid> &, bool);
        struct Bounds {
            std::array<float, 3> minimum;
            std::array<float, 3> maximum;
        };
        struct Correction {
            float x = 1, y = 1, z = 1;
        };
        using Box = Bounds (*)(const void *, bool, const Correction &);
        QVariantList result;
        QSet<QUuid> ids;
        if (selected.isEmpty())
            ids =
                preform::sdk::function<Ids>(base, preform::offsets::scene_visible_model_ids)(scene);
        else
            for (const auto &value : selected)
                ids.insert(value.toUuid());
        for (const auto &id : ids) {
            const auto *model =
                preform::sdk::function<Model>(base, preform::offsets::scene_model)(scene, id);
            const auto bounds = preform::sdk::function<Box>(
                base, preform::offsets::model_bounding_box)(model, false, Correction{});
            const auto volume = preform::sdk::function<Volume>(
                base, preform::offsets::scene_models_volume_mm3)(scene, QSet<QUuid>{id}, false);
            result.push_back(
                QVariantMap{{QStringLiteral("id"), id},
                            {QStringLiteral("identity"),
                             QString::number(qulonglong(reinterpret_cast<uintptr_t>(model)), 16)},
                            {QStringLiteral("bounds"),
                             QVariantList{bounds.minimum[0], bounds.minimum[1], bounds.minimum[2],
                                          bounds.maximum[0], bounds.maximum[1], bounds.maximum[2]}},
                            {QStringLiteral("volume"), volume}});
        }
        return result;
    } catch (...) {
        return {};
    }
}
} // namespace preform::test
