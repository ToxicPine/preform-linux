#include "native/sdk.hpp"
#include "scene/object.hpp"
#include <QtCore/QSet>
#include <QtCore/QUuid>
#include <QtCore/QVariant>
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>
#include <dlfcn.h>
#include <limits>
#include <link.h>

class CadFixture : public QObject {
    Q_OBJECT
    uintptr_t base = 0;

    double volumeFor(const void *scene, const QSet<QUuid> &ids) const {
        using Volume = double (*)(const void *, const QSet<QUuid> &, bool);
        return preform::sdk::function<Volume>(base, preform::offsets::scene_models_volume_mm3)(
            scene, ids, false);
    }

  public:
    using QObject::QObject;
    Q_INVOKABLE bool initialize(const QString &libraryPath) noexcept {
        const auto path = libraryPath.toLocal8Bit();
        auto *handle = dlopen(path.constData(), RTLD_NOW | RTLD_NOLOAD);
        link_map *image = nullptr;
        if (!handle || dlinfo(handle, RTLD_DI_LINKMAP, &image) != 0 || !image)
            return false;
        // Qt retains SDK descriptors until process exit; preserve its lifetime.
        base = image->l_addr;
        return base != 0;
    }
    Q_INVOKABLE double volume(QObject *object) const noexcept {
        try {
            const auto *scene = preform::scene::core(object);
            if (base && scene) {
                using Models = QSet<QUuid> (*)(const void *);
                return volumeFor(scene,
                                 preform::sdk::function<Models>(
                                     base, preform::offsets::scene_visible_model_ids)(scene));
            }
        } catch (...) {
        }
        return std::numeric_limits<double>::quiet_NaN();
    }
    Q_INVOKABLE double modelVolume(QObject *object, const QVariant &model) const noexcept {
        try {
            const auto *scene = preform::scene::core(object);
            const auto id = model.toUuid();
            if (base && scene && !id.isNull())
                return volumeFor(scene, QSet<QUuid>{id});
        } catch (...) {
        }
        return std::numeric_limits<double>::quiet_NaN();
    }
};
class CadPlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<CadFixture>(uri, 1, 0, "CadFixture");
    }
};
#include "fixture.moc"
