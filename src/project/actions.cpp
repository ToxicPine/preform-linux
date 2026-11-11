#include "native/sdk.hpp"
#include "project/command.hpp"
#include "scene/object.hpp"
#include <QtCore/QSet>
#include <QtCore/QString>
#include <QtCore/QUuid>
#include <QtCore/QVariant>
#include <cstring>
#include <iterator>
#include <utility>

namespace {
using preform::sdk::function;
static_assert(sizeof(QUuid) == 16);
QSet<QUuid> ids(const void *data, size_t count) {
    QSet<QUuid> result;
    const auto *bytes = static_cast<const std::byte *>(data);
    for (size_t i = 0; i < count; ++i) {
        QUuid id;
        std::memcpy(&id, bytes + i * sizeof(id), sizeof(id));
        result.insert(id);
    }
    return result;
}
bool services(uintptr_t base, const QObject *runner, const QObject *provider) {
    return base && runner && provider && runner->inherits("PreForm::ProjectCommandRunner") &&
           provider->inherits("PreForm::ProjectInfoProvider");
}
} // namespace

// Container conversion only: Zig owns tree selection/range and visibility policy.
// 1: success, 0: absent item/volume, -1: contract/exception failure.
extern "C" int preform_project_scene_ids(uintptr_t base, const QObject *scene, int kind,
                                         QVariant *output) noexcept {
    const auto *core = preform::scene::core(scene);
    constexpr uintptr_t offsets[]{preform::offsets::project_selected_ids,
                                  preform::offsets::project_hidden_ids,
                                  preform::offsets::scene_visible_selected_ids};
    if (!base || !core || !output || kind < 0 || size_t(kind) >= std::size(offsets))
        return -1;
    try {
        const auto values = function<QSet<QUuid> (*)(const void *)>(base, offsets[kind])(core);
        QVariantList result;
        result.reserve(values.size());
        for (const auto &id : values)
            result.append(id);
        *output = std::move(result);
        return 1;
    } catch (...) {
        return -1;
    }
}
extern "C" int preform_project_item_visible(uintptr_t base, const QObject *scene, const void *id,
                                            bool *visible) noexcept {
    const auto *core = preform::scene::core(scene);
    if (!base || !core || !id || !visible)
        return -1;
    try {
        QUuid key;
        std::memcpy(&key, id, sizeof(key));
        const auto *item = function<const void *(*)(const void *, QUuid)>(
            base, preform::offsets::project_find_item)(core, key);
        if (!item)
            return 0;
        // The same pinned SceneItem prefix is used by project/items.cpp.
        std::memcpy(visible, static_cast<const std::byte *>(item) + 0x24, sizeof(*visible));
        return 1;
    } catch (...) {
        return -1;
    }
}
extern "C" int preform_project_select_models(uintptr_t base, QObject *runner, QObject *provider,
                                             int volume, const void *data, size_t count) noexcept {
    if (!services(base, runner, provider) || (!data && count))
        return -1;
    try {
        if (volume < 0 || volume >= provider->property("buildVolumeCount").toInt())
            return 0;
        const auto values = ids(data, count);
        using Select = void (*)(QObject *, QObject *, int, const QSet<QUuid> &);
        function<Select>(base, preform::offsets::project_select_models)(runner, provider, volume,
                                                                        values);
        return 1;
    } catch (...) {
        return -1;
    }
}
extern "C" int preform_project_rename_item(uintptr_t base, QObject *runner, QObject *provider,
                                           const void *id, const QString *name) noexcept {
    if (!services(base, runner, provider) || !id || !name)
        return -1;
    try {
        const auto values = ids(id, 1);
        using Rename = void (*)(QObject *, QObject *, const QSet<QUuid> &, const QString &);
        function<Rename>(base, preform::offsets::project_rename_models)(runner, provider, values,
                                                                        *name);
        return 1;
    } catch (...) {
        return -1;
    }
}
extern "C" int preform_project_hide_models(uintptr_t base, QObject *runner, QObject *provider,
                                           const void *data, size_t count) noexcept {
    if (!services(base, runner, provider) || (!data && count))
        return -1;
    try {
        const auto values = ids(data, count);
        using Hide = void (*)(QObject *, QObject *, const QSet<QUuid> &);
        function<Hide>(base, preform::offsets::project_hide_models)(runner, provider, values);
        return 1;
    } catch (...) {
        return -1;
    }
}

extern "C" int preform_project_move_models(uintptr_t base, QObject *runner, QObject *provider,
                                           const void *data, size_t count, int source,
                                           int destination) noexcept {
    if (!services(base, runner, provider) || (!data && count))
        return -1;
    try {
        const int volumes = provider->property("buildVolumeCount").toInt();
        if (source < 0 || destination < 0 || source >= volumes || destination >= volumes ||
            source == destination || !count)
            return 0;
        QList<QUuid> values;
        values.reserve(qsizetype(count));
        for (size_t i = 0; i < count; ++i) {
            QUuid id;
            std::memcpy(&id, static_cast<const std::byte *>(data) + i * sizeof(id), sizeof(id));
            values.append(id);
        }
        using Move = void (*)(QObject *, QObject *, QList<QUuid>, int, int);
        function<Move>(base, preform::offsets::project_move_models)(runner, provider, values,
                                                                    source, destination);
        return 1;
    } catch (...) {
        return -1;
    }
}

// The caller filters group IDs and chooses the target. Native scene functions
// preserve model data; the actual PushSceneCommand owns undo/redo and signals.
extern "C" int preform_project_reparent_models(uintptr_t base, QObject *runner, QObject *provider,
                                               const QObject *scene, int volume, const void *data,
                                               size_t count, const void *group,
                                               const QString *label) noexcept {
    const auto *core = preform::scene::core(scene);
    if (!services(base, runner, provider) || !core || (!data && count) || !label)
        return -1;
    try {
        if (volume < 0 || volume >= provider->property("buildVolumeCount").toInt() || !count)
            return 0;
        const auto values = ids(data, count);
        alignas(8) std::array<std::byte, 0x218> changed;
        if (group) {
            QUuid key;
            std::memcpy(&key, group, sizeof(key));
            using Group = void (*)(void *, const void *, const QSet<QUuid> &, QUuid);
            function<Group>(base, preform::offsets::project_move_to_group)(changed.data(), core,
                                                                           values, key);
        } else {
            using Root = void (*)(void *, const void *, const QSet<QUuid> &);
            function<Root>(base, preform::offsets::project_move_to_root)(changed.data(), core,
                                                                         values);
        }
        using Destroy = void (*)(void *);
        const std::unique_ptr<void, Destroy> owner{
            changed.data(), function<Destroy>(base, preform::offsets::destroy_core_scene)};
        QString message = *label;
        using Make = std::unique_ptr<PreForm::ProjectCommand> (*)(int *, void *, QString *);
        auto command = function<Make>(base, preform::offsets::make_push_scene_command)(
            &volume, changed.data(), &message);
        if (!command)
            return -1;
        static_cast<PreForm::ProjectCommandRunner *>(runner)->submit(std::move(command));
        return 1;
    } catch (...) {
        return -1;
    }
}
