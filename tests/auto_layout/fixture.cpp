#include "meta_contract.hpp"
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>

class LayoutFixture : public QObject {
    Q_OBJECT
  public:
    using QObject::QObject;
    Q_INVOKABLE bool save(QObject *object, const QUrl &url) const {
        return object && preform::test::writeContract(preform::test::metaContract(object), url);
    }
    Q_INVOKABLE QObject *child(QObject *object, const QString &name) const {
        return object ? object->findChild<QObject *>(name) : nullptr;
    }
};
class NativeLayoutPlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<LayoutFixture>(uri, 1, 0, "LayoutFixture");
    }
};
#include "fixture.moc"
