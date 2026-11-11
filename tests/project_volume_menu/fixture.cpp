#include "meta_contract.hpp"
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>

class VolumeMenuFixture : public QObject {
    Q_OBJECT
  public:
    explicit VolumeMenuFixture(QObject *parent = nullptr) : QObject(parent) {}
    Q_INVOKABLE bool save(QObject *object, const QUrl &url) {
        return object && preform::test::writeContract(preform::test::metaContract(object), url);
    }
    Q_INVOKABLE bool click(QObject *root, const QString &text) {
        if (!root)
            return false;
        for (auto *object : root->findChildren<QObject *>())
            if (object->property("text").toString() == text &&
                object->metaObject()->indexOfSignal("clicked()") >= 0)
                return QMetaObject::invokeMethod(object, "clicked", Qt::DirectConnection);
        return false;
    }
};
class NativeVolumeMenuPlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<VolumeMenuFixture>(uri, 1, 0, "VolumeMenuFixture");
    }
};
#include "fixture.moc"
