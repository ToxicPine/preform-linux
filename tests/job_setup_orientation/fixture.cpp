#include "meta_contract.hpp"
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>

class OrientationFixture : public QObject {
    Q_OBJECT
  public:
    explicit OrientationFixture(QObject *parent = nullptr) : QObject(parent) {}
    Q_INVOKABLE bool save(QObject *object, const QUrl &url) {
        return object && preform::test::writeContract(preform::test::metaContract(object), url);
    }
};
class NativeOrientationPlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<OrientationFixture>(uri, 1, 0, "OrientationFixture");
    }
};
#include "fixture.moc"
