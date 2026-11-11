#include "mesh_edit/state.hpp"
#include "scene/object.hpp"
#include <QtCore/QString>
#include <QtGui/QMatrix4x4>
#include <QtGui/QVector3D>
#include <functional>
#include <memory>
#include <string>

namespace {
using namespace preform::mesh_edit;
namespace offsets = preform::offsets;
struct CameraFrame {
    float coordinates[12];
    float modelToUser[16];
};
static_assert(sizeof(CameraFrame) == 112);
enum class Origin { ModelsList, ProjectTree };

int select(uintptr_t base, QObject *edit, const void *scene, const Selection &id, int kind,
           Origin origin, CameraFrame *frame) {
    if (!controller(base, edit) || !read<bool>(edit, 0x10))
        return 0;
    // Hold the native controller through execute's synchronous observers.
    const auto core = *reinterpret_cast<const std::shared_ptr<void> *>(
        reinterpret_cast<const std::byte *>(edit) + 0x28);
    const auto *state = read<Cow>(function<Get>(base, offsets::models_edit_state)(core.get())).data;
    if (!function<bool (*)(const void *, const Selection &)>(
            base, offsets::models_state_has_modifier)(state, id))
        return 0;
    const auto *modifier = stateModifier(base, state, id);
    const auto *typed =
        castEdit(base, underlying(modifier),
                 kind == 0 ? offsets::models_label_rtti : offsets::project_hole_rtti);
    if (!typed || !read<bool>(modifier, 8))
        return 0;
    if (frame) {
        // Capture COW data before execute replaces the editor state.
        if (kind == 0) {
            const auto *value = function<Get>(base, offsets::models_label_value)(typed);
            const auto *coordinates = function<Get>(base, offsets::models_label_coordinates)(value);
            std::memcpy(frame->coordinates, coordinates, sizeof(frame->coordinates));
        } else {
            // VentHoleModifier's native constructor stores args data at+0xb0.
            // VentHoleArgs::coordinateSystem returns a trivial 48-byte frame.
            struct Coordinates {
                float values[12];
            };
            const auto coordinates = function<Coordinates (*)(const void *)>(
                base, offsets::project_hole_coordinates)(read<const void *>(typed, 0xb0));
            std::memcpy(frame->coordinates, coordinates.values, sizeof(frame->coordinates));
        }
        const auto *source =
            origin == Origin::ModelsList
                ? read<Cow>(function<Get>(base, offsets::models_edit_scene)(core.get())).data
                : scene;
        if (!source)
            return -1;
        const auto *model = function<const void *(*)(const void *, QUuid)>(
            base, offsets::scene_model)(source, id.first);
        if (!model)
            return -1;
        const auto *pose = function<Get>(base, offsets::models_model_pose)(model);
        const auto matrix =
            function<QMatrix4x4 (*)(const void *)>(base, offsets::models_user_from_model)(pose);
        std::memcpy(frame->modelToUser, matrix.constData(), sizeof(frame->modelToUser));
    }
    auto message = origin == Origin::ModelsList
                       ? function<std::string (*)(int)>(base, offsets::models_label_message)(2)
                       : std::string{};
    auto selected = function<std::shared_ptr<void> (*)(const Selection &, std::string &&)>(
        base, offsets::models_select_modifier)(id, std::move(message));
    // SelectModifier virtually inherits Command<State>; alias its native owner
    // to the command address point immediately before RTTI.
    const auto *table = read<const ptrdiff_t *>(selected.get());
    std::shared_ptr<void> command(selected, static_cast<std::byte *>(selected.get()) + table[-3]);
    struct StateDiff {
        std::byte storage[80];
    };
    (void)function<StateDiff (*)(void *, std::shared_ptr<void>)>(base, offsets::models_execute)(
        core.get(), std::move(command));
    const auto plugin = function<std::shared_ptr<void> (*)(const void *)>(
        base, offsets::models_active_plugin)(core.get());
    if (!plugin)
        return -1;
    const auto *pluginTable = read<const uintptr_t *>(plugin.get());
    reinterpret_cast<void (*)(void *)>(pluginTable[5])(plugin.get());
    return 1;
}
} // namespace

// Preserve the old model-list API while sharing native session/command code.
extern "C" int preform_models_select_label(uintptr_t base, QObject *edit, const void *scene,
                                           const QString *modelId, const QString *labelId,
                                           CameraFrame *frame) noexcept {
    if (!base || !edit || !scene || !modelId || !labelId)
        return 0;
    try {
        return select(base, edit, scene, {QUuid{*modelId}, QUuid{*labelId}}, 0, Origin::ModelsList,
                      frame);
    } catch (...) {
        return -1;
    }
}

// 1: opened; 0: unavailable/disabled/unknown edit; -1: ABI/exception failure.
extern "C" int preform_project_open_edit(uintptr_t base, QObject *edit, const QObject *scene,
                                         const void *modelId, const void *editId, int kind,
                                         CameraFrame *frame) noexcept {
    if (!base || !edit || !modelId || !editId || (kind != 0 && kind != 1))
        return -1;
    try {
        Selection id;
        std::memcpy(&id.first, modelId, sizeof(id.first));
        std::memcpy(&id.second, editId, sizeof(id.second));
        return select(base, edit, preform::scene::core(scene), id, kind, Origin::ProjectTree,
                      frame);
    } catch (...) {
        return -1;
    }
}

extern "C" int preform_mesh_edit_look_at(uintptr_t base, QObject *camera, const float *eye,
                                         const float *target, const float *up) noexcept {
    if (!base || !camera || !eye || !target || !up ||
        !camera->inherits("PreForm::Camera::CameraManager"))
        return -1;
    try {
        const QVector3D position{eye[0], eye[1], eye[2]};
        const QVector3D center{target[0], target[1], target[2]};
        const QVector3D vertical{up[0], up[1], up[2]};
        const std::function<void()> finished = [] {};
        using LookAt = void (*)(QObject *, const QVector3D &, const QVector3D &, const QVector3D &,
                                const std::function<void()> &);
        function<LookAt>(base, offsets::models_camera_look_at)(camera, position, center, vertical,
                                                               finished);
        return 1;
    } catch (...) {
        return -1;
    }
}
