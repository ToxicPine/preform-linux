#include "server_registry.hpp"
#include <QtCore/QMetaType>
#include <QtCore/QObject>
#include <QtCore/QStringList>
#include <QtCore/QUrl>
#include <QtCore/QVariant>
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>
#include <cstddef>
#include <dlfcn.h>
#include <memory>
#include <vector>

class MaterialFixture : public QObject {
    Q_OBJECT
    Q_PROPERTY(QString error READ error)
  public:
    explicit MaterialFixture(QObject *parent = nullptr) : QObject(parent) {}
    QString error() const {
        return error_;
    }
    Q_INVOKABLE bool discard(QObject *controller, const QUrl &url) {
        return controller &&
               QMetaObject::invokeMethod(controller, "qml_doesPrintSettingConflict",
                                         Qt::DirectConnection, Q_ARG(QUrl, url)) &&
               QMetaObject::invokeMethod(controller, "qml_getImportConflictType",
                                         Qt::DirectConnection, Q_ARG(QUrl, url)) &&
               QMetaObject::invokeMethod(controller, "qml_getImportConflictContent",
                                         Qt::DirectConnection, Q_ARG(QUrl, url));
    }
    Q_INVOKABLE bool change(QObject *profile, const QStringList &capabilities,
                            const QString &code) noexcept {
        error_.clear();
        if (!profile || !profile->inherits("PreForm::PrintSettings::QmlPrintSetting"))
            return fail("profile_type");
        try {
            Dl_info info{};
            if (!dladdr(reinterpret_cast<const void *>(profile->metaObject()->d.static_metacall),
                        &info))
                return fail("sdk_base");
            const auto base = reinterpret_cast<uintptr_t>(info.dli_fbase);
            // This QML getter allocates a native provider copy; own that copy
            // while the real native setters detach its scene's COW data.
            const auto material = profile->property("baseMaterial");
            if (material.metaType() != QMetaType::fromName("knobs::MaterialProvider*"))
                return fail("provider_meta_type");
            std::unique_ptr<QObject> provider{*static_cast<QObject *const *>(material.constData())};
            if (!provider || !provider->inherits("knobs::MaterialProvider"))
                return fail("provider_type");
            const auto value = provider->property("material_Scene");
            if (value.metaType() != QMetaType::fromName("const knobs::Material_Scene*"))
                return fail("scene_meta_type");
            auto *scene = *static_cast<QObject *const *>(value.constData());
            if (!scene || !scene->inherits("knobs::Material_Scene"))
                return fail("scene_type");
            using SetCapabilities = bool (*)(void *, std::vector<QString>);
            reinterpret_cast<SetCapabilities>(base +
                                              preform::offsets::editor_set_required_capabilities)(
                scene, std::vector<QString>{capabilities.cbegin(), capabilities.cend()});
            if (!code.isEmpty()) {
                using SetCode = bool (*)(void *, QString);
                reinterpret_cast<SetCode>(base + preform::offsets::editor_set_print_setting_code)(
                    scene, code);
            }
            using SetBase = void (*)(void *, const void *);
            static_assert(sizeof(QObject) == 16);
            reinterpret_cast<SetBase>(base + preform::offsets::set_print_setting_base_material)(
                reinterpret_cast<std::byte *>(profile) + sizeof(QObject), provider.get());
            return true;
        } catch (...) {
            return fail("native_exception");
        }
    }

  private:
    bool fail(const char *code) {
        error_ = QString::fromLatin1(code);
        return false;
    }
    QString error_;
};

class NativeEditorConflictPlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<MaterialFixture>(uri, 1, 0, "MaterialFixture");
    }
};
#include "fixture.moc"
