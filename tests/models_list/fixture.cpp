#include "meta_contract.hpp"
#include "server_registry.hpp"
#include <QtCore/QAbstractItemModel>
#include <QtCore/QPointer>
#include <QtGui/QQuaternion>
#include <QtGui/QVector3D>
#include <QtQml/QQmlEngine>
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>
#include <array>
#include <cstdint>
#include <cstring>
#include <dlfcn.h>
#include <memory>
#include <optional>
#include <utility>
#include <vector>
extern "C" int preform_project_scene_items(uintptr_t, const QObject *, QVariant *) noexcept;

class ModelsListFixture : public QObject {
    Q_OBJECT
  public:
    explicit ModelsListFixture(QObject *parent = nullptr) : QObject(parent) {}
    Q_INVOKABLE QVariant treeItems(QObject *scene) {
        QVariant result;
        const auto base = libraryBase(scene);
        return base && preform_project_scene_items(base, scene, &result) == 1 ? result : QVariant{};
    }
    Q_INVOKABLE QObject *createController(QObject *reference) noexcept {
        if (!reference)
            return nullptr;
        try {
            Dl_info info{};
            if (!dladdr(reinterpret_cast<const void *>(reference->metaObject()->d.static_metacall),
                        &info))
                return nullptr;
            using Create = std::shared_ptr<QObject> (*)();
            auto value =
                reinterpret_cast<Create>(reinterpret_cast<uintptr_t>(info.dli_fbase) +
                                         preform::offsets::models_create_edit_controller)();
            QQmlEngine::setObjectOwnership(value.get(), QQmlEngine::CppOwnership);
            controllers.push_back(std::move(value));
            return controllers.back().get();
        } catch (...) {
            return nullptr;
        }
    }
    Q_INVOKABLE bool releaseController(QObject *object) {
        const QPointer<QObject> weak{object};
        for (auto it = controllers.begin(); it != controllers.end(); ++it)
            if (it->get() == object) {
                controllers.erase(it);
                return weak.isNull();
            }
        return false;
    }
    Q_INVOKABLE bool previewLabel(QObject *reference, QObject *controller, QObject *scene,
                                  const QUuid &id, const QString &text) noexcept {
        try {
            const auto base = libraryBase(reference);
            if (!base || !controller || !scene || !controller->property("isActive").toBool())
                return false;
            const auto *core = read<const void *>(controller, 0x28);
            using Plugin = std::shared_ptr<void> (*)(const void *);
            const auto plugin =
                reinterpret_cast<Plugin>(base + preform::offsets::models_active_plugin)(core);
            // ControllerPlugin is the secondary base at +16 (the SDK's -16
            // getModifiers/sync thunks audit the adjustment to QObject).
            auto *object = reinterpret_cast<QObject *>(static_cast<std::byte *>(plugin.get()) - 16);
            if (!object->inherits("PreForm::MeshEditMode::Plugins::MeshLabelPlugin"))
                return false;
            auto *preview = read<QObject *>(object, 0x40);
            if (!preview || !preview->inherits("PreForm::MeshEditMode::Plugins::EditPreviewLabel"))
                return false;
            if (!QMetaObject::invokeMethod(preview, "setText", Qt::DirectConnection,
                                           Q_ARG(QString, text)) ||
                !QMetaObject::invokeMethod(preview, "setTextHeight_mm", Qt::DirectConnection,
                                           Q_ARG(float, 2.0f)))
                return false;
            const auto *source = read<const void *>(scene, 24);
            using Model = const void *(*)(const void *, QUuid);
            const auto *model =
                reinterpret_cast<Model>(base + preform::offsets::scene_model)(source, id);
            if (!model)
                return false;
            struct Cow {
                void *owner = nullptr;
                const void *data = nullptr;
            };
            struct Hover {
                QUuid id;
                Cow model;
                std::array<float, 12> coordinates;
                Hover(QUuid value)
                    : id(value), coordinates{1, 0, 0, 0, 1, 0, 0, 0, 1, 10, 15, 20} {}
                Hover(const Hover &) = delete;
                Hover(Hover &&other) noexcept
                    : id(other.id), model(std::exchange(other.model, {})),
                      coordinates(other.coordinates) {}
                ~Hover() {
                    if (model.owner)
                        reinterpret_cast<void (*)(void *)>(
                            nativeBase + preform::offsets::models_destroy_model_cow)(&model);
                }
            };
            static_assert(sizeof(Hover) == 80 && sizeof(std::optional<Hover>) == 88);
            // Local model coordinates: cube's upper face, right-handed basis.
            nativeBase = base;
            std::optional<Hover> hover{std::in_place, id};
            using Copy = void (*)(Cow *, const void *);
            reinterpret_cast<Copy>(base + preform::offsets::models_copy_model_cow)(&hover->model,
                                                                                   model);
            using Notify = void (*)(QObject *, std::optional<Hover>);
            reinterpret_cast<Notify>(base + preform::offsets::models_label_hover)(preview,
                                                                                  std::move(hover));
            return true;
        } catch (...) {
            return false;
        }
    }
    Q_INVOKABLE bool acceptLabel(QObject *reference, QObject *controller) noexcept {
        try {
            const auto base = libraryBase(reference);
            if (!base || !controller || !controller->property("isActive").toBool())
                return false;
            using Plugin = std::shared_ptr<void> (*)(const void *);
            const auto plugin =
                reinterpret_cast<Plugin>(base + preform::offsets::models_active_plugin)(
                    read<const void *>(controller, 0x28));
            // The renderer normally calls ControllerPlugin::sync each frame.
            // It harvests SerialTaskArena results before hasPreview can change.
            // ControllerImpl::undo audits the same virtual slot at +0x28.
            const auto *table = read<const uintptr_t *>(plugin.get(), 0);
            reinterpret_cast<void (*)(void *)>(table[5])(plugin.get());
            auto *object = reinterpret_cast<QObject *>(static_cast<std::byte *>(plugin.get()) - 16);
            using Has = bool (*)(const void *);
            if (!reinterpret_cast<Has>(base + preform::offsets::models_label_has_preview)(object))
                return false;
            reinterpret_cast<void (*)(void *)>(
                base + preform::offsets::models_label_accept_preview)(object);
            return true;
        } catch (...) {
            return false;
        }
    }
    Q_INVOKABLE bool previewHole(QObject *reference, QObject *controller, QObject *scene,
                                 const QUuid &id) noexcept {
        try {
            const auto base = libraryBase(reference);
            if (!base || !controller || !scene || !controller->property("isActive").toBool())
                return false;
            using Plugin = std::shared_ptr<void> (*)(const void *);
            const auto plugin =
                reinterpret_cast<Plugin>(base + preform::offsets::models_active_plugin)(
                    read<const void *>(controller, 0x28));
            auto *object = reinterpret_cast<QObject *>(static_cast<std::byte *>(plugin.get()) - 16);
            if (!object->inherits("PreForm::MeshEditMode::Plugins::HoleDrillingPlugin"))
                return false;
            auto *preview = read<QObject *>(object, 0x50);
            if (!preview ||
                !preview->inherits("PreForm::MeshEditMode::Plugins::EditPreviewVentHole") ||
                !QMetaObject::invokeMethod(preview, "setMode", Qt::DirectConnection,
                                           Q_ARG(int, 1)) ||
                !QMetaObject::invokeMethod(preview, "setDepth_mm", Qt::DirectConnection,
                                           Q_ARG(float, 3.0f)) ||
                !QMetaObject::invokeMethod(preview, "setRadius_mm", Qt::DirectConnection,
                                           Q_ARG(float, 1.0f)))
                return false;
            const auto *source = read<const void *>(scene, 24);
            const auto *model = reinterpret_cast<const void *(*)(const void *, QUuid)>(
                base + preform::offsets::scene_model)(source, id);
            if (!model)
                return false;
            struct Cow {
                void *owner = nullptr;
                const void *data = nullptr;
            };
            struct Hover {
                QUuid id;
                Cow model;
                int64_t triangle = 2;
                float point[3] = {5, 5, 20};
                float normal[3] = {0, 0, 1};
                explicit Hover(QUuid value) : id(value) {}
                Hover(const Hover &) = delete;
                Hover(Hover &&other) noexcept
                    : id(other.id), model(std::exchange(other.model, {})) {
                    std::memcpy(point, other.point, sizeof(point));
                    std::memcpy(normal, other.normal, sizeof(normal));
                }
                ~Hover() {
                    if (model.owner)
                        reinterpret_cast<void (*)(void *)>(
                            nativeBase + preform::offsets::models_destroy_model_cow)(&model);
                }
            };
            // The renderer's caller copies triangle index at+0x20, local point
            // at+0x28 and surface normal at+0x34; optional engaged is+0x40.
            static_assert(sizeof(Hover) == 64 && sizeof(std::optional<Hover>) == 72);
            nativeBase = base;
            std::optional<Hover> hover{std::in_place, id};
            reinterpret_cast<void (*)(Cow *, const void *)>(
                base + preform::offsets::models_copy_model_cow)(&hover->model, model);
            reinterpret_cast<void (*)(QObject *, std::optional<Hover>)>(
                base + preform::offsets::project_hole_hover)(preview, std::move(hover));
            return true;
        } catch (...) {
            return false;
        }
    }
    Q_INVOKABLE bool acceptHole(QObject *reference, QObject *controller) noexcept {
        try {
            const auto base = libraryBase(reference);
            if (!base || !controller || !controller->property("isActive").toBool())
                return false;
            const auto plugin = reinterpret_cast<std::shared_ptr<void> (*)(const void *)>(
                base +
                preform::offsets::models_active_plugin)(read<const void *>(controller, 0x28));
            const auto *table = read<const uintptr_t *>(plugin.get(), 0);
            reinterpret_cast<void (*)(void *)>(table[5])(plugin.get());
            auto *object = reinterpret_cast<QObject *>(static_cast<std::byte *>(plugin.get()) - 16);
            if (!object->inherits("PreForm::MeshEditMode::Plugins::HoleDrillingPlugin"))
                return false;
            const auto *preview = read<const void *>(object, 0x50);
            if (!preview || !read<bool>(preview, 0xa8))
                return false;
            reinterpret_cast<void (*)(QObject *)>(
                base + preform::offsets::project_hole_accept_preview)(object);
            return true;
        } catch (...) {
            return false;
        }
    }
    Q_INVOKABLE QVariantList editSelection(QObject *reference, QObject *controller) {
        const auto base = libraryBase(reference);
        if (!base || !controller || !controller->property("isActive").toBool())
            return {};
        const auto *core = read<const void *>(controller, 0x28);
        const auto *cow = reinterpret_cast<const void *(*)(const void *)>(
            base + preform::offsets::models_edit_state)(core);
        const auto *state = read<const void *>(cow, 8);
        const auto *value = reinterpret_cast<const void *(*)(const void *)>(
            base + preform::offsets::models_state_selected)(state);
        const auto &selected = *static_cast<const std::optional<std::pair<QUuid, QUuid>> *>(value);
        return selected ? QVariantList{selected->first, selected->second} : QVariantList{};
    }
    Q_INVOKABLE QVariantMap labelState(QObject *reference, QObject *controller) {
        const auto base = libraryBase(reference);
        if (!base || !controller || !controller->property("isActive").toBool())
            return {{"active", false}};
        using Plugin = std::shared_ptr<void> (*)(const void *);
        const auto plugin = reinterpret_cast<Plugin>(base + preform::offsets::models_active_plugin)(
            read<const void *>(controller, 0x28));
        const auto *object = static_cast<const std::byte *>(plugin.get()) - 16;
        auto *preview = read<QObject *>(object, 0x40);
        return {{"active", true},
                {"mode", read<bool>(object, 0x38)},
                {"hover", read<bool>(preview, 0xf8)},
                {"preview", read<bool>(preview, 0x130)},
                {"text", preview->property("text")},
                {"height", preview->property("textHeight_mm")},
                {"depth", preview->property("textDepth_mm")},
                {"font", preview->property("fontName")}};
    }
    Q_INVOKABLE bool refresh(QObject *controller) {
        return controller &&
               QMetaObject::invokeMethod(controller, "dataReady", Qt::DirectConnection);
    }
    Q_INVOKABLE bool check(QObject *object) {
        const QAbstractItemModel *model = qobject_cast<QAbstractListModel *>(object);
        return model && model->roleNames().size() == 13 &&
               object->inherits("PreForm::QtUtils::ShallowTreeViewModel") &&
               object->inherits("PreForm::QtUtils::AssignableListModel") &&
               !model->data(QModelIndex{}, 258).isValid() && !model->index(-1, 0).isValid() &&
               !model->index(model->rowCount(), 0).isValid();
    }
    Q_INVOKABLE bool discardReturns(QObject *model, QObject *registry) {
        int row = 0;
        QObject *scene = nullptr;
        QString code = QStringLiteral("FLGPBK05");
        for (const auto *signature : {"qml_getNameAtIndex(int)", "qml_getModelIdAtIndex(int)"}) {
            void *args[] = {nullptr, &row};
            const auto index = model->metaObject()->indexOfMethod(signature);
            if (index < 0 ||
                QMetaObject::metacall(model, QMetaObject::InvokeMetaMethod, index, args) >= 0)
                return false;
        }
        for (const auto *signature :
             {"qml_materials()", "qml_slaCosts(QObject*)", "qml_slsStatistics(QObject*)",
              "isSLAMaterial(QString)", "isSLSMaterial(QString)"}) {
            const auto index = registry->metaObject()->indexOfMethod(signature);
            void *args[] = {nullptr, signature[0] == 'i' ? static_cast<void *>(&code) : &scene};
            if (index < 0 ||
                QMetaObject::metacall(registry, QMetaObject::InvokeMetaMethod, index, args) >= 0)
                return false;
        }
        return true;
    }
    Q_INVOKABLE void observe(QObject *object) {
        for (const auto &connection : connections)
            QObject::disconnect(connection);
        connections.clear();
        events.clear();
        auto *model = qobject_cast<QAbstractItemModel *>(object);
        if (!model)
            return;
        connections.push_back(QObject::connect(
            model, &QAbstractItemModel::dataChanged, this,
            [this](const QModelIndex &first, const QModelIndex &last, const QList<int> &roles) {
                QVariantList changed;
                for (const auto role : roles)
                    changed.append(role);
                events.append(QVariantMap{{"event", "change"},
                                          {"first", first.row()},
                                          {"last", last.row()},
                                          {"roles", changed}});
            }));
        connections.push_back(QObject::connect(
            model, &QAbstractItemModel::rowsInserted, this,
            [this](const QModelIndex &, int first, int last) {
                events.append(QVariantMap{{"event", "insert"}, {"first", first}, {"last", last}});
            }));
        connections.push_back(QObject::connect(
            model, &QAbstractItemModel::rowsRemoved, this,
            [this](const QModelIndex &, int first, int last) {
                events.append(QVariantMap{{"event", "remove"}, {"first", first}, {"last", last}});
            }));
    }
    Q_INVOKABLE QVariantList changes() const {
        return events;
    }
    Q_INVOKABLE void clearChanges() {
        events.clear();
    }
    Q_INVOKABLE bool saveLabel(const QVariant &value, const QUrl &url) {
        const auto *meta = value.metaType().metaObject();
        if (!meta)
            return false;
        auto record = preform::test::metaContract(meta);
        record["size"] = int(value.metaType().sizeOf());
        record["alignment"] = int(value.metaType().alignOf());
        record["meta_flags"] = int(meta->d.data[12]);
        return preform::test::writeContract(record, url);
    }
    Q_INVOKABLE bool saveModel(QObject *object, const QUrl &url) {
        return object && preform::test::writeContract(preform::test::metaContract(object), url);
    }
    Q_INVOKABLE QObject *findModel(QObject *root) {
        if (root)
            for (auto *model : root->findChildren<QAbstractListModel *>())
                if (model->inherits("PreForm::UI::ModelsListViewModel"))
                    return model;
        return nullptr;
    }
    Q_INVOKABLE QVariantList cameraState(QObject *camera) {
        auto *pose = camera ? camera->property("cameraPose").value<QObject *>() : nullptr;
        if (!pose)
            return {};
        const auto rotation = pose->property("rotation_camera_from_world").value<QQuaternion>();
        const auto origin = pose->property("worldOrigin_camera").value<QVector3D>();
        return {rotation.scalar(), rotation.x(), rotation.y(), rotation.z(),
                origin.x(),        origin.y(),   origin.z(),   pose->property("zoom")};
    }
    Q_INVOKABLE void disposeObject(QObject *object) {
        delete object;
    }

  private:
    inline static uintptr_t nativeBase = 0;
    template <typename T> static T read(const void *object, size_t offset) {
        T value;
        std::memcpy(&value, static_cast<const std::byte *>(object) + offset, sizeof(value));
        return value;
    }
    static uintptr_t libraryBase(QObject *reference) {
        Dl_info info{};
        return reference && dladdr(reinterpret_cast<const void *>(
                                       reference->metaObject()->d.static_metacall),
                                   &info)
                   ? reinterpret_cast<uintptr_t>(info.dli_fbase)
                   : 0;
    }
    std::vector<std::shared_ptr<QObject>> controllers;
    std::vector<QMetaObject::Connection> connections;
    QVariantList events;
};
class NativeModelsListPlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<ModelsListFixture>(uri, 1, 0, "ModelsListFixture");
    }
};
#include "fixture.moc"
