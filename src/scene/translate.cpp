#include "native/sdk.hpp"
#include "scene/object.hpp"
#include "server_registry.hpp"
#include <QtCore/QMap>
#include <QtCore/QObject>
#include <QtCore/QSet>
#include <QtCore/QString>
#include <QtCore/QUuid>
#include <QtCore/QVariant>
#include <QtGui/QVector3D>
#include <array>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <memory>
#include <utility>

namespace {
namespace offsets = preform::offsets;
using preform::sdk::function;
template <typename T> T read(const void *memory, size_t offset) {
    T result;
    std::memcpy(&result, static_cast<const std::byte *>(memory) + offset, sizeof(result));
    return result;
}
using Destroy = void (*)(void *);
using Copy = void (*)(void *, const void *);
using Scene = std::array<std::byte, 0x218>;
struct Bounds {
    std::array<float, 3> low, high;
};
struct Correction {
    float x, y, z;
};
static_assert(sizeof(Bounds) == 24 && sizeof(Correction) == 12);
static_assert(sizeof(QVector3D) == 12 && alignof(QVector3D) == 4);

struct Snapshot {
    uintptr_t base;
    alignas(8) Scene scene;
    Snapshot(uintptr_t library, const void *source) : base(library) {
        function<Copy>(base, offsets::copy_core_scene)(scene.data(), source);
    }
    ~Snapshot() {
        function<Destroy>(base, offsets::destroy_core_scene)(scene.data());
    }
    Snapshot(const Snapshot &) = delete;
};

QSet<QUuid> selected(const Snapshot &snapshot) {
    return function<QSet<QUuid> (*)(const void *)>(
        snapshot.base, offsets::scene_visible_selected_ids)(snapshot.scene.data());
}

QVector3D centroid(const Snapshot &snapshot) {
    const auto ids = selected(snapshot);
    if (ids.isEmpty())
        return {};
    const auto correction = function<Correction (*)(const void *)>(
        snapshot.base, offsets::scene_print_scale_correction)(snapshot.scene.data());
    const auto model =
        function<const void *(*)(const void *, QUuid)>(snapshot.base, offsets::scene_model);
    const auto bounds = function<Bounds (*)(const void *, bool, const Correction &)>(
        snapshot.base, offsets::model_bounding_box);
    QVector3D sum;
    int count = 0;
    for (const auto &id : ids) {
        const auto *value = model(snapshot.scene.data(), id);
        if (!value)
            continue;
        const auto box = bounds(value, true, correction);
        if (box.low[0] > box.high[0] || box.low[1] > box.high[1] || box.low[2] > box.high[2])
            continue;
        sum += QVector3D{(box.low[0] + box.high[0]) * 0.5f, (box.low[1] + box.high[1]) * 0.5f,
                         (box.low[2] + box.high[2]) * 0.5f};
        ++count;
    }
    return count ? sum / float(count) : QVector3D{};
}

int translate(const Snapshot &snapshot, void *api, const QMap<QUuid, QVector3D> &translations,
              std::unique_ptr<QObject> &object) {
    struct Input {
        alignas(8) Scene scene;
        std::shared_ptr<const void> knobs;
    } input;
    static_assert(sizeof(Input) == 0x228 && offsetof(Input, knobs) == 0x218);
    // The desktop explicitly leaves knobs null for this operation.
    function<Copy>(snapshot.base, offsets::copy_core_scene)(input.scene.data(),
                                                            snapshot.scene.data());
    const std::unique_ptr<void, Destroy> sceneOwner{
        input.scene.data(), function<Destroy>(snapshot.base, offsets::destroy_core_scene)};
    using MakeTask =
        std::unique_ptr<QObject> (*)(void *, const void *, const QMap<QUuid, QVector3D> &);
    const auto *table = read<const uintptr_t *>(api, 0);
    const auto factory = snapshot.base + offsets::make_translate_models_task;
    // Independently audited I_PreFormApi slot; reject a different interface.
    if (table[0x168 / sizeof(void *)] != factory)
        return -1;
    const auto task = reinterpret_cast<MakeTask>(factory)(api, &input, translations);
    if (!task ||
        read<uintptr_t>(task.get(), 0) != snapshot.base + offsets::translate_constant_vtable + 16)
        return -1;
    // makeConstTask<SceneAndKnobsOld>: immediate optional result at +0x58,
    // engaged +0x280; GNU Error's optional marker is +0x2c0.
    if (read<bool>(task.get(), 0x2c0) || !read<bool>(task.get(), 0x280))
        return 0;
    object = preform::scene::object(
        snapshot.base,
        static_cast<const std::byte *>(static_cast<const void *>(task.get())) + 0x58);
    return 1;
}
} // namespace

extern "C" void *preform_translate_snapshot(uintptr_t base, QObject *object, float *center,
                                            bool *legal) noexcept {
    try {
        if (!object || !object->inherits("PreForm::Core::QmlScene"))
            return nullptr;
        auto snapshot = std::make_unique<Snapshot>(base, read<const void *>(object, 24));
        const auto point = centroid(*snapshot);
        center[0] = point.x();
        center[1] = point.y();
        center[2] = point.z();
        *legal =
            function<int (*)(const void *, int)>(base, offsets::scene_manipulation_availability)(
                snapshot->scene.data(), 2) == 0;
        return snapshot.release();
    } catch (...) {
        return nullptr;
    }
}

extern "C" void preform_translate_release(void *snapshot) noexcept {
    delete static_cast<Snapshot *>(snapshot);
}

extern "C" int preform_translate_apply(void *handle, void *api, const float *delta,
                                       QObject **result, QString *message) noexcept {
    *result = nullptr;
    try {
        const auto &snapshot = *static_cast<const Snapshot *>(handle);
        const auto ids = selected(snapshot);
        if (ids.isEmpty())
            return 0;
        QMap<QUuid, QVector3D> translations;
        for (const auto &id : ids)
            translations.insert(id, {delta[0], delta[1], delta[2]});
        std::unique_ptr<QObject> object;
        const auto status = translate(snapshot, api, translations, object);
        if (status != 1)
            return status;
        if (!object->property("allVisibleModelsAreInBuildVolume").toBool()) {
            // Native clamping uses floats. A large request can round its result
            // a few microns past the bed. Let the SDK apply zero displacement
            // once, accepting the correction only if it restores valid bounds.
            const Snapshot current{snapshot.base, read<const void *>(object.get(), 24)};
            for (auto &value : translations)
                value = {};
            std::unique_ptr<QObject> corrected;
            if (translate(current, api, translations, corrected) == 1 &&
                corrected->property("allVisibleModelsAreInBuildVolume").toBool())
                object = std::move(corrected);
        }
        *message = function<QString (*)(size_t)>(snapshot.base, offsets::undo_translate_models)(
            size_t(ids.size()));
        *result = object.release();
        return 1;
    } catch (...) {
        return -1;
    }
}
