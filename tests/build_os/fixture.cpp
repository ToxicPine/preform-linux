#include "meta_contract.hpp"
#include <QtCore/QObject>
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>

class BuildOSFixture : public QObject {
    Q_OBJECT
  public:
    using QObject::QObject;
    Q_INVOKABLE bool save(QObject *object, const QUrl &url) const {
        return object && preform::test::writeContract(preform::test::metaContract(object), url);
    }
};
class NativeBuildOSPlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<BuildOSFixture>(uri, 1, 0, "BuildOSFixture");
    }
};
#include "fixture.moc"
