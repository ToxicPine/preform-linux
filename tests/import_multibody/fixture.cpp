#include "model_snapshot.hpp"
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>
#include <dlfcn.h>
#include <link.h>

class MultiBodyFixture : public QObject {
    Q_OBJECT
    uintptr_t base = 0;

  public:
    using QObject::QObject;
    Q_INVOKABLE bool initialize(const QString &path) noexcept {
        auto *handle = dlopen(path.toLocal8Bit().constData(), RTLD_NOW | RTLD_NOLOAD);
        link_map *image = nullptr;
        if (!handle || dlinfo(handle, RTLD_DI_LINKMAP, &image) != 0 || !image)
            return false;
        base = image->l_addr;
        return base != 0;
    }
    Q_INVOKABLE QObject *backend(QObject *state) const noexcept {
        if (state)
            for (auto *object : state->findChildren<QObject *>())
                if (object->metaObject()->indexOfMethod("qml_ResolveMultiModel(bool,bool)") >= 0)
                    return object;
        return nullptr;
    }
    Q_INVOKABLE QVariantList snapshot(QObject *object,
                                      const QVariantList &selected = {}) const noexcept {
        return preform::test::modelSnapshot(base, object, selected);
    }
};
class MultiBodyPlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<MultiBodyFixture>(uri, 1, 0, "MultiBodyFixture");
    }
};
#include "fixture.moc"
