#include "meta_contract.hpp"
#include "server_registry.hpp"
#include <QtCore/QMetaType>
#include <QtCore/QSet>
#include <QtCore/QUuid>
#include <QtQml/QQmlEngine>
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>
#include <dlfcn.h>

extern "C" int preform_project_scene_items(uintptr_t, const QObject *, QVariant *) noexcept;

class FrameFixture : public QObject {
    Q_OBJECT
    static uintptr_t base(const QObject *object) {
        Dl_info library{};
        if (!object ||
            !dladdr(reinterpret_cast<const void *>(object->metaObject()->d.static_metacall),
                    &library))
            return 0;
        return reinterpret_cast<uintptr_t>(library.dli_fbase);
    }

  public:
    using QObject::QObject;
    Q_INVOKABLE bool save(QObject *object, const QUrl &url) {
        return object && preform::test::writeContract(preform::test::metaContract(object), url);
    }
    Q_INVOKABLE QVariant items(QObject *scene) {
        QVariant result;
        if (preform_project_scene_items(base(scene), scene, &result) != 1)
            return {};
        return result;
    }
    Q_INVOKABLE bool select(QObject *runner, QObject *info, const QVariantList &values) {
        const auto library = base(info);
        if (!library || !runner || !runner->inherits("PreForm::ProjectCommandRunner") ||
            !info->inherits("PreForm::ProjectInfoProvider"))
            return false;
        QSet<QUuid> ids;
        for (const auto &value : values)
            ids.insert(QUuid{value.toString()});
        using Select = void (*)(QObject *, QObject *, int, const QSet<QUuid> &);
        reinterpret_cast<Select>(library + preform::offsets::project_select_models)(
            runner, info, info->property("activeBuildVolumeIndex").toInt(), ids);
        return true;
    }
    Q_INVOKABLE bool rename(QObject *runner, QObject *info, const QString &id,
                            const QString &name) {
        const auto library = base(info);
        if (!library || !runner || !runner->inherits("PreForm::ProjectCommandRunner") ||
            !info->inherits("PreForm::ProjectInfoProvider"))
            return false;
        using Rename = void (*)(QObject *, QObject *, const QSet<QUuid> &, const QString &);
        reinterpret_cast<Rename>(library + preform::offsets::project_rename_models)(
            runner, info, {QUuid{id}}, name);
        return true;
    }
    Q_INVOKABLE QObject *cloneFuture(QObject *source) {
        if (!source)
            return nullptr;
        const auto type = QMetaType::fromName(source->metaObject()->className());
        if (!type.isCopyConstructible() || type.sizeOf() != 40)
            return nullptr;
        auto *copy = static_cast<QObject *>(type.create(source));
        QQmlEngine::setObjectOwnership(copy, QQmlEngine::JavaScriptOwnership);
        return copy;
    }
    Q_INVOKABLE bool drop(QObject *object) {
        if (!object ||
            (!object->inherits("PreForm::Core::U_QmlScene") && !object->inherits("U_QString") &&
             !object->inherits("PreForm::PartFrame::PartFrameController")))
            return false;
        delete object;
        return true;
    }
};
class NativeFramePlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<FrameFixture>(uri, 1, 0, "FrameFixture");
    }
};
#include "fixture.moc"
