#include "native/sdk.hpp"
#include "scene/items.hpp"
#include "scene/object.hpp"
#include <QtCore/QMetaType>
#include <QtCore/QSet>
#include <QtCore/QString>
#include <QtCore/QUuid>
#include <QtCore/QVariant>
#include <cstring>
#include <cxxabi.h>
#include <stdexcept>
#include <string>
#include <vector>

namespace {
using preform::sdk::function;
struct Cow {
    const void *owner;
    const void *data;
};
static_assert(sizeof(Cow) == 16);

QVariant printerType(uintptr_t base, const void *volume) {
    const auto printer = function<std::shared_ptr<QObject> (*)(const void *)>(
        base, preform::offsets::volume_printer)(volume);
    if (!printer || !printer->inherits("PreForm::Printer::I_Printer"))
        return {};
    const auto machine = printer->property("machineTypeModel");
    const auto machineType = QMetaType::fromName("PreForm::MachineTypeModel");
    const QMetaType type{reinterpret_cast<const QtPrivate::QMetaTypeInterface *>(
        base + preform::offsets::printer_type_type)};
    if (machineType.sizeOf() != 16 || machine.metaType() != machineType ||
        type.sizeOf() != sizeof(uint32_t) || type.alignOf() != alignof(uint32_t) ||
        std::strcmp(type.name(), "PreForm::PreFormPluginManager::FormlabsPrinterType") != 0)
        return {};
    type.registerType();
    const auto name = function<uint32_t (*)(const void *)>(
        base, preform::offsets::printer_type_from_model)(machine.constData());
    uint32_t storage;
    function<void (*)(void *, const uint32_t &)>(base, preform::offsets::construct_printer_type)(
        &storage, name);
    const auto destroy = [type](void *value) { type.destruct(value); };
    const std::unique_ptr<void, decltype(destroy)> owner{&storage, destroy};
    return QVariant{type, &storage};
}

namespace offsets = preform::offsets;
using preform::scene::Items;
using Get = const void *(*)(const void *);
template <typename T> T read(const void *object, size_t offset = 0) {
    T value;
    std::memcpy(&value, static_cast<const std::byte *>(object) + offset, sizeof(value));
    return value;
}
const void *castEdit(uintptr_t base, const void *edit, size_t target) {
    using Info = __cxxabiv1::__class_type_info;
    return __cxxabiv1::__dynamic_cast(
        edit, reinterpret_cast<const Info *>(base + offsets::models_interactive_rtti),
        reinterpret_cast<const Info *>(base + target), -1);
}
QVariantMap edit(uintptr_t base, const void *object) {
    const auto *table = read<const uintptr_t *>(object);
    const auto id = reinterpret_cast<QUuid (*)(const void *)>(table[8])(object);
    int kind;
    QString text;
    if (const auto *label = castEdit(base, object, offsets::models_label_rtti)) {
        kind = 0;
        const auto *value = function<Get>(base, offsets::models_label_value)(label);
        const auto &labelText = *static_cast<const std::string *>(
            function<Get>(base, offsets::models_label_text)(value));
        text = QString::fromUtf8(labelText.data(), qsizetype(labelText.size()));
    } else {
        const void *typed = nullptr;
        if ((typed = castEdit(base, object, offsets::project_hole_rtti)))
            kind = 1;
        else if ((typed = castEdit(base, object, offsets::project_hollow_rtti)))
            kind = 2;
        else if ((typed = castEdit(base, object, offsets::project_texture_rtti)))
            kind = 3;
        else
            throw std::invalid_argument("UnsupportedProjectMeshEdit");
        // The native modifier constructors move their custom QString name to
        // the common +8 prefix. Labels display their actual label text instead.
        text = *reinterpret_cast<const QString *>(static_cast<const std::byte *>(typed) + 8);
    }
    return {
        {QStringLiteral("id"), id}, {QStringLiteral("kind"), kind}, {QStringLiteral("text"), text}};
}
QVariantList edits(uintptr_t base, const void *scene, const QUuid &id) {
    const auto *model =
        function<const void *(*)(const void *, QUuid)>(base, offsets::scene_model)(scene, id);
    if (!model)
        throw std::invalid_argument("MissingProjectSceneModel");
    // Model::getMeshWithEditHistory copies PossiblyEditedMesh from+0x40;
    // borrow its ordered interactive-edit vector while the scene owns it.
    const auto *mesh = static_cast<const std::byte *>(model) + 0x40;
    const auto &values = *static_cast<const std::vector<std::shared_ptr<const void>> *>(
        function<Get>(base, offsets::models_interactive_edits)(mesh));
    QVariantList result;
    for (const auto &value : values) {
        if (!value)
            throw std::invalid_argument("MissingProjectMeshEdit");
        result.append(edit(base, value.get()));
    }
    return result;
}
QVariantList items(uintptr_t base, const void *scene, const Items &range) {
    QVariantList result;
    for (const auto *item = range.begin; item != range.end; item += Items::stride) {
        const auto id = read<QUuid>(item);
        const auto kind = read<int>(item, 0x20);
        if (kind != 0 && kind != 1)
            throw std::invalid_argument("UnexpectedProjectSceneItemKind");
        const auto &children =
            *static_cast<const Items *>(function<Get>(base, offsets::scene_item_children)(item));
        QSet<QUuid> subtree;
        if (kind == 1) {
            for (const auto *child = children.begin; child != children.end; child += Items::stride)
                subtree.insert(read<QUuid>(child));
        } else {
            subtree.insert(id);
        }
        const auto geometry = function<std::shared_ptr<const void> (*)(const void *)>(
            base, offsets::scene_item_group_geometry)(item);
        const auto geometryKind = geometry ? read<uint8_t>(geometry.get(), 0x70) : 0xff;
        const auto name =
            function<QString (*)(const void *)>(base, offsets::model_metadata_display_name)(
                function<Get>(base, offsets::scene_item_metadata)(item));
        const auto inside = function<bool (*)(const void *, const QSet<QUuid> &)>(
            base, offsets::project_models_inside)(scene, subtree);
        result.append(QVariantMap{
            {QStringLiteral("id"), id},
            {QStringLiteral("kind"), kind},
            {QStringLiteral("geometryKind"), geometryKind == 0xff ? -1 : int(geometryKind)},
            {QStringLiteral("name"), name},
            {QStringLiteral("selected"), read<bool>(item, 0x25)},
            {QStringLiteral("visible"), read<bool>(item, 0x24)},
            {QStringLiteral("locking"), read<int>(item, 0x28)},
            {QStringLiteral("inside"), inside},
            {QStringLiteral("children"), items(base, scene, children)},
            {QStringLiteral("edits"), kind == 0 ? edits(base, scene, id) : QVariantList{}}});
    }
    return result;
}
} // namespace

// 1: owning scene/type snapshots; 0: invalid index; -1: contract/exception failure.
// Both outputs remain untouched on failure. The caller owns the returned QObject.
extern "C" int preform_project_volume_snapshot(uintptr_t base, const QObject *provider, int index,
                                               QObject **scene, QVariant *printer) noexcept {
    if (!base || !provider || !scene || !printer ||
        !provider->inherits("PreForm::ProjectInfoProvider"))
        return -1;
    try {
        if (index < 0 || index >= provider->property("buildVolumeCount").toInt())
            return 0;
        const auto *volume = function<const void *(*)(const void *, int)>(
            base, preform::offsets::project_build_volume)(provider, index);
        if (!volume)
            return -1;
        const auto *source =
            function<const void *(*)(const void *)>(base, preform::offsets::volume_scene)(volume);
        if (!source)
            return -1;
        Cow cow;
        std::memcpy(&cow, source, sizeof(cow));
        if (!cow.data)
            return -1;
        auto type = printerType(base, volume);
        if (!type.isValid())
            return -1;
        auto object = preform::scene::object(base, cow.data);
        *printer = std::move(type);
        *scene = object.release();
        return 1;
    } catch (...) {
        return -1;
    }
}

// Raw SDK hierarchy and values; Zig owns feature gates, display fallbacks,
// QObject row identity, model notifications and interaction policy.
extern "C" int preform_project_scene_items(uintptr_t base, const QObject *scene,
                                           QVariant *result) noexcept {
    const auto *core = preform::scene::core(scene);
    if (!base || !core || !result)
        return -1;
    try {
        const auto &roots =
            *static_cast<const Items *>(function<Get>(base, offsets::scene_contents)(core));
        *result = items(base, core, roots);
        return 1;
    } catch (...) {
        return -1;
    }
}
