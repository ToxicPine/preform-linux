#include "meta_contract.hpp"
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>

class AutoOrientFixture : public QObject {
    Q_OBJECT
  public:
    using QObject::QObject;
    Q_INVOKABLE bool save(QObject *object, const QUrl &url) {
        return object && preform::test::writeContract(preform::test::metaContract(object), url);
    }
};

class AutoOrientPlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<AutoOrientFixture>(uri, 1, 0, "AutoOrientFixture");
    }
};
#include "fixture.moc"
