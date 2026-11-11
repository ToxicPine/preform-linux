#include "meta_contract.hpp"
#include <QtCore/QMetaMethod>
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>

class ApplicationCloserFixture : public QObject {
    Q_OBJECT
  public:
    using QObject::QObject;
    Q_INVOKABLE bool save(QObject *object, const QUrl &url) const {
        if (!object)
            return false;
        const auto *meta = object->metaObject();
        const int index = meta->indexOfMethod("ApplicationClosingHandler()");
        if (index < 0 || meta->method(index).access() != QMetaMethod::Private ||
            meta->method(index).methodType() != QMetaMethod::Slot ||
            meta->methodCount() - meta->methodOffset() != 4)
            return false;
        return preform::test::writeContract(preform::test::metaContract(meta), url);
    }
};
class ApplicationCloserPlugin final : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<ApplicationCloserFixture>(uri, 1, 0, "ApplicationCloserFixture");
    }
};
#include "fixture.moc"
