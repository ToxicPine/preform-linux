#include "meta_contract.hpp"
#include "server_registry.hpp"
#include <QtCore/QMetaEnum>
#include <QtCore/QPointer>
#include <QtGui/QVector3D>
#include <QtQml/QQmlEngine>
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>
#include <cstdint>
#include <cstring>
#include <dlfcn.h>

class TranslationFixture : public QObject {
    Q_OBJECT
  public:
    explicit TranslationFixture(QObject *parent = nullptr) : QObject(parent) {}
    Q_INVOKABLE QVector3D correction(QObject *scene) noexcept {
        try {
            if (!scene || !scene->inherits("PreForm::Core::QmlScene"))
                return {};
            Dl_info info{};
            if (!dladdr(reinterpret_cast<const void *>(scene->metaObject()->d.static_metacall),
                        &info))
                return {};
            const void *core;
            std::memcpy(&core, reinterpret_cast<const std::byte *>(scene) + 24, sizeof(core));
            struct Correction {
                float x, y, z;
            };
            using Get = Correction (*)(const void *);
            const auto value =
                reinterpret_cast<Get>(reinterpret_cast<uintptr_t>(info.dli_fbase) +
                                      preform::offsets::scene_print_scale_correction)(core);
            return {value.x, value.y, value.z};
        } catch (...) {
            return {};
        }
    }
    Q_INVOKABLE bool save(QObject *object, const QUrl &url) {
        if (!object)
            return false;
        const auto *meta = object->metaObject();
        const auto index = meta->indexOfEnumerator("Axis");
        if (index < 0)
            return false;
        const auto axis = meta->enumerator(index);
        return axis.isScoped() && axis.keyCount() == 3 && axis.keyToValue("X") == 0 &&
               axis.keyToValue("Y") == 1 && axis.keyToValue("Z") == 2 &&
               preform::test::writeContract(preform::test::metaContract(object), url);
    }
    Q_INVOKABLE QObject *find(QObject *root, const QString &name) {
        return root ? root->findChild<QObject *>(name) : nullptr;
    }
    Q_INVOKABLE bool disposeObject(QObject *object) {
        if (!object)
            return false;
        const QPointer<QObject> weak{object};
        delete object;
        return weak.isNull();
    }
};
class NativeTranslationPlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<TranslationFixture>(uri, 1, 0, "TranslationFixture");
    }
};
#include "fixture.moc"
