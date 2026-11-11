#include <QtCore/QMetaProperty>
#include <QtCore/QVariantMap>
#include <QtQml/QQmlEngine>
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>
#include <cstdint>
#include <dlfcn.h>

extern "C" int preform_project_volume_snapshot(uintptr_t, const QObject *, int, QObject **,
                                               QVariant *) noexcept;
extern "C" int preform_project_scene_items(uintptr_t, const QObject *, QVariant *) noexcept;

class ProjectSnapshotFixture : public QObject {
    Q_OBJECT
  public:
    explicit ProjectSnapshotFixture(QObject *parent = nullptr) : QObject(parent) {}
    Q_INVOKABLE QVariant items(QObject *scene) {
        Dl_info library{};
        if (!scene ||
            !dladdr(reinterpret_cast<const void *>(scene->metaObject()->d.static_metacall),
                    &library))
            return {};
        QVariant result;
        if (preform_project_scene_items(reinterpret_cast<uintptr_t>(library.dli_fbase), scene,
                                        &result) != 1)
            return {};
        return result;
    }
    Q_INVOKABLE QVariantMap snapshot(QObject *provider, int index) {
        Dl_info library{};
        if (!provider ||
            !dladdr(reinterpret_cast<const void *>(provider->metaObject()->d.static_metacall),
                    &library))
            return {};
        QObject *scene = nullptr;
        QVariant printer;
        const auto status = preform_project_volume_snapshot(
            reinterpret_cast<uintptr_t>(library.dli_fbase), provider, index, &scene, &printer);
        if (status != 1)
            return {{QStringLiteral("status"), status},
                    {QStringLiteral("machineTypeSize"),
                     QMetaType::fromName("PreForm::MachineTypeModel").sizeOf()},
                    {QStringLiteral("printerTypeSize"),
                     QMetaType::fromName("PreForm::PreFormPluginManager::FormlabsPrinterType")
                         .sizeOf()},
                    {QStringLiteral("outputsUntouched"), !scene && !printer.isValid()}};
        scene->setParent(this);
        QQmlEngine::setObjectOwnership(scene, QQmlEngine::CppOwnership);
        return {{QStringLiteral("status"), status},
                {QStringLiteral("scene"), QVariant::fromValue(scene)},
                {QStringLiteral("printerType"), printer}};
    }
    Q_INVOKABLE bool release(QObject *object) {
        if (!object || object->parent() != this)
            return false;
        delete object;
        return true;
    }
};
class NativeProjectSnapshotPlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<ProjectSnapshotFixture>(uri, 1, 0, "ProjectSnapshotFixture");
    }
};
#include "fixture.moc"
