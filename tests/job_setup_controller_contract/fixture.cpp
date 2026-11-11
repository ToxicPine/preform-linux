#include "meta_contract.hpp"
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>
class ControllerContractFixture : public QObject {
    Q_OBJECT
  public:
    explicit ControllerContractFixture(QObject *parent = nullptr) : QObject(parent) {}
    Q_INVOKABLE bool save(QObject *object, const QUrl &url) {
        return object && preform::test::writeContract(preform::test::metaContract(object), url);
    }
    Q_INVOKABLE bool saveDeviceInterface(QObject *object, const QUrl &url) {
        const auto *meta = object ? object->metaObject() : nullptr;
        while (meta && qstrcmp(meta->className(), "PreForm::UI::JobSetup::I_DeviceInfoModel") != 0)
            meta = meta->superClass();
        return meta && preform::test::writeContract(preform::test::metaContract(meta), url);
    }
};
class NativeControllerContractPlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<ControllerContractFixture>(uri, 1, 0, "ControllerContractFixture");
    }
};
#include "fixture.moc"
