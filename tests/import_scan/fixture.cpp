#include "native/sdk.hpp"
#include "scene/object.hpp"
#include <QtCore/QSet>
#include <QtCore/QUuid>
#include <QtCore/QtNumeric>
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>
#include <dlfcn.h>

class ScanImportFixture : public QObject {
    Q_OBJECT
  public:
    using QObject::QObject;
    Q_INVOKABLE double rawVolume(QObject *object) const noexcept {
        try {
            const auto *scene = preform::scene::core(object);
            Dl_info image{};
            if (!scene ||
                !dladdr(reinterpret_cast<const void *>(object->metaObject()->d.static_metacall),
                        &image))
                return qQNaN();
            const auto base = reinterpret_cast<uintptr_t>(image.dli_fbase);
            using Ids = QSet<QUuid> (*)(const void *);
            using Volume = double (*)(const void *, const QSet<QUuid> &, bool);
            const auto ids =
                preform::sdk::function<Ids>(base, preform::offsets::scene_visible_model_ids)(scene);
            return preform::sdk::function<Volume>(base, preform::offsets::scene_models_volume_mm3)(
                scene, ids, false);
        } catch (...) {
            return qQNaN();
        }
    }
};
class ScanImportPlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<ScanImportFixture>(uri, 1, 0, "ScanImportFixture");
    }
};
#include "fixture.moc"
