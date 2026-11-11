#include "meta_contract.hpp"
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>

class PresetSelectionFixture : public QObject {
    Q_OBJECT
  public:
    explicit PresetSelectionFixture(QObject *parent = nullptr) : QObject(parent) {}
    Q_INVOKABLE bool save(QObject *object, const QUrl &url) {
        return object && preform::test::writeContract(preform::test::metaContract(object), url);
    }
    Q_INVOKABLE bool discard(QObject *model, QObject *preset) {
        return model &&
               QMetaObject::invokeMethod(model, "qml_isCardSelected", Qt::DirectConnection,
                                         QGenericArgument("PreForm::Presets::QmlPreset*", &preset));
    }
};
class NativePresetSelectionPlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<PresetSelectionFixture>(uri, 1, 0, "PresetSelectionFixture");
    }
};
#include "fixture.moc"
