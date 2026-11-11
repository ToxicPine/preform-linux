#include "meta_contract.hpp"
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>

class FilterFixture : public QObject {
    Q_OBJECT
  public:
    explicit FilterFixture(QObject *parent = nullptr) : QObject(parent) {}
    Q_INVOKABLE bool save(QObject *object, const QUrl &url) {
        return object && preform::test::writeContract(preform::test::metaContract(object), url);
    }
};
class NativeEditorFiltersPlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<FilterFixture>(uri, 1, 0, "FilterFixture");
    }
};
#include "fixture.moc"
