#include "model_snapshot.hpp"
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>
#include <dlfcn.h>

class PartialImportFixture : public QObject {
    Q_OBJECT
  public:
    using QObject::QObject;
    Q_INVOKABLE QObject *backend(QObject *root) const {
        if (root)
            for (auto *object : root->findChildren<QObject *>())
                if (object->metaObject()->indexOfMethod("qml_ResolveMultiModel(bool,bool)") >= 0)
                    return object;
        return nullptr;
    }
    Q_INVOKABLE QVariantList snapshot(QObject *scene,
                                      const QVariantList &selected = {}) const noexcept {
        Dl_info image{};
        if (!preform::scene::core(scene) ||
            !dladdr(reinterpret_cast<const void *>(scene->metaObject()->d.static_metacall), &image))
            return {};
        return preform::test::modelSnapshot(reinterpret_cast<uintptr_t>(image.dli_fbase), scene,
                                            selected);
    }
};
class PartialImportPlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<PartialImportFixture>(uri, 1, 0, "PartialImportFixture");
    }
};
#include "fixture.moc"
