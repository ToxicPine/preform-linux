#include "meta_contract.hpp"
#include <QtCore/QSettings>
#include <QtQml/QQmlEngine>
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>

class ViewPreferencesFixture : public QObject {
    Q_OBJECT
  public:
    using QObject::QObject;
    Q_INVOKABLE QObject *singleton() const {
        auto *engine = qmlEngine(this);
        const auto id = qmlTypeId("LibPreForm", 1, 0, "PreferencesRegistry");
        return engine && id >= 0 ? engine->singletonInstance<QObject *>(id) : nullptr;
    }
    Q_INVOKABLE bool save(QObject *object, const QUrl &url) const {
        return object && preform::test::writeContract(preform::test::metaContract(object), url);
    }
    Q_INVOKABLE bool stored(const QString &key) const {
        QSettings settings;
        settings.beginGroup(QStringLiteral("PreferencesRegistry"));
        return settings.value(key, true).toBool();
    }
};
class NativeViewPreferencesPlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<ViewPreferencesFixture>(uri, 1, 0, "ViewPreferencesFixture");
    }
};
#include "fixture.moc"
