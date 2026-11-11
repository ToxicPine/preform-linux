#include "mesh_edit/state.hpp"
#include <QtCore/QObject>
#include <QtCore/QString>
#include <QtCore/QUuid>
#include <QtCore/QVariant>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <map>
#include <memory>
#include <optional>
#include <string>
#include <vector>

namespace PreForm::UI {
struct ModelsListMeshLabelItem {
    Q_GADGET
    Q_PROPERTY(QString labelText MEMBER labelText)
    Q_PROPERTY(QString labelId MEMBER labelId)
  public:
    QString labelText;
    QString labelId;
    bool operator==(const ModelsListMeshLabelItem &other) const {
        return labelText == other.labelText && labelId == other.labelId;
    }
};
} // namespace PreForm::UI
using LabelItem = PreForm::UI::ModelsListMeshLabelItem;
Q_DECLARE_METATYPE(PreForm::UI::ModelsListMeshLabelItem)
static_assert(sizeof(LabelItem) == 48 && alignof(LabelItem) == 8 &&
              offsetof(LabelItem, labelId) == 24);

namespace {
namespace offsets = preform::offsets;
using preform::mesh_edit::controller;
using preform::mesh_edit::Cow;
using preform::mesh_edit::function;
using preform::mesh_edit::Get;
using preform::mesh_edit::read;
using preform::mesh_edit::Selection;
using preform::mesh_edit::stateModifier;
using preform::mesh_edit::underlying;
struct Items {
    const std::byte *begin;
    const std::byte *end;
    const std::byte *capacity;
};
static_assert(sizeof(Items) == 24);
const void *label(uintptr_t base, const void *edit) {
    return preform::mesh_edit::castEdit(base, edit, offsets::models_label_rtti);
}
LabelItem labelItem(uintptr_t base, const void *edit, const void *typed) {
    const auto *table = read<const uintptr_t *>(edit);
    const auto id = reinterpret_cast<QUuid (*)(const void *)>(table[8])(edit);
    const auto *value = function<Get>(base, offsets::models_label_value)(typed);
    const auto &text =
        *static_cast<const std::string *>(function<Get>(base, offsets::models_label_text)(value));
    return {QString::fromUtf8(text.data(), qsizetype(text.size())),
            id.toString(QUuid::WithoutBraces)};
}
QVariantList labels(uintptr_t base, const void *scene, const void *state, const QUuid &id) {
    QVariantList result;
    if (state) {
        const auto contains =
            function<bool (*)(const void *, const QUuid &)>(base, offsets::models_state_contains);
        if (!contains(state, id))
            return result;
        const auto at = function<const void *(*)(const void *, const QUuid &)>(
            base, offsets::models_state_model);
        // State::at(modelId) returns the inner map directly: its address is
        // node+0x30, immediately after the outer map's 16-byte QUuid key.
        // Only the map's Modifier values are COW; the strong ID wraps QUuid.
        const auto &modifiers = *static_cast<const std::map<QUuid, Cow> *>(at(state, id));
        for (const auto &entry : modifiers) {
            const auto *edit = underlying(entry.second.data);
            if (const auto *typed = label(base, edit))
                result.append(QVariant::fromValue(labelItem(base, edit, typed)));
        }
    } else {
        const auto model =
            function<const void *(*)(const void *, QUuid)>(base, offsets::scene_model);
        const auto *value = model(scene, id);
        if (!value)
            return result;
        // getMeshWithEditHistory copies the embedded PossiblyEditedMesh at
        // Model+0x40. Borrow its original interactive-edit vector instead.
        const auto get = function<Get>(base, offsets::models_interactive_edits);
        const auto *mesh = static_cast<const std::byte *>(value) + 0x40;
        const auto &edits =
            *static_cast<const std::vector<std::shared_ptr<const void>> *>(get(mesh));
        for (const auto &edit : edits)
            if (const auto *typed = label(base, edit.get()))
                result.append(QVariant::fromValue(labelItem(base, edit.get(), typed)));
    }
    return result;
}
void visit(uintptr_t base, const void *scene, const void *state, const Items &items, int depth,
           const QUuid &parent, const std::optional<Selection> &selection, QVariantList &rows) {
    for (const auto *item = items.begin; item != items.end; item += 72) {
        const auto id = read<QUuid>(item);
        const auto kind = read<int32_t>(item, 0x20);
        const auto &children =
            *static_cast<const Items *>(function<Get>(base, offsets::scene_item_children)(item));
        const auto count = children.begin ? (children.end - children.begin) / 72 : 0;
        if (count > INT32_MAX || depth == INT32_MAX)
            throw std::bad_array_new_length{};
        const auto *metadata = function<Get>(base, offsets::scene_item_metadata)(item);
        const auto name = function<QString (*)(const void *)>(
            base, offsets::model_metadata_display_name)(metadata);
        const auto geometry = function<std::shared_ptr<const void> (*)(const void *)>(
            base, offsets::scene_item_group_geometry)(item);
        // The pinned GroupGeometry copy constructor reads its variant index
        // as one byte at +0x70: Cage=0, Frame=1, valueless=0xff.
        const auto variant = geometry ? read<uint8_t>(geometry.get(), 0x70) : 0xff;
        rows.append(QVariantMap{
            {QStringLiteral("uuid"), id},
            {QStringLiteral("depth"), depth},
            {QStringLiteral("isRootNode"), kind == 1},
            {QStringLiteral("numChildren"), int(count)},
            {QStringLiteral("parentId"), parent.isNull() ? QString{} : parent.toString()},
            {QStringLiteral("name"), name},
            {QStringLiteral("editableName"), name},
            {QStringLiteral("modelId"), id.toString()},
            {QStringLiteral("meshLabels"), labels(base, scene, state, id)},
            {QStringLiteral("selectedMeshLabelId"),
             selection && selection->first == id ? selection->second.toString(QUuid::WithoutBraces)
                                                 : QString{}},
            {QStringLiteral("hasCage"), variant == 0},
            {QStringLiteral("hasFrame"), variant == 1}});
        visit(base, scene, state, children, depth + 1, id, selection, rows);
    }
}
} // namespace

// Projection of borrowed SDK containers into owned Qt values. Zig owns all
// visibility, expansion, Qt row notifications and QObject lifetime policy.
extern "C" int preform_models_list_snapshot(uintptr_t base, const void *scene, QObject *edit,
                                            QVariant *result) noexcept {
    if (!base || !scene || !edit || !result)
        return -1;
    try {
        const auto *core = controller(base, edit);
        const void *state = nullptr;
        std::optional<Selection> selected;
        if (core) {
            scene = read<Cow>(function<Get>(base, offsets::models_edit_scene)(core)).data;
            state = read<Cow>(function<Get>(base, offsets::models_edit_state)(core)).data;
            const auto get = function<Get>(base, offsets::models_state_selected);
            selected = *static_cast<const std::optional<Selection> *>(get(state));
            if (selected && !label(base, underlying(stateModifier(base, state, *selected))))
                selected.reset();
        }
        const auto &roots =
            *static_cast<const Items *>(function<Get>(base, offsets::scene_contents)(scene));
        QVariantList rows;
        visit(base, scene, state, roots, 0, QUuid{}, selected, rows);
        *result = rows;
        return 1;
    } catch (...) {
        return -1;
    }
}

extern "C" int preform_models_scenes_equal(uintptr_t base, const void *a, const void *b,
                                           bool *result) noexcept {
    if (!base || !a || !b || !result)
        return -1;
    try {
        *result = function<bool (*)(const void *, const void *)>(
            base, offsets::models_scenes_equal)(a, b);
        return 1;
    } catch (...) {
        return -1;
    }
}

#include "model.moc"
