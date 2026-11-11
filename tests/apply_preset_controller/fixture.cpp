#include "meta_contract.hpp"
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>

class ApplyPresetFixture : public QObject {
    Q_OBJECT
  public:
    explicit ApplyPresetFixture(QObject *parent = nullptr) : QObject(parent) {}
    Q_INVOKABLE bool save(QObject *object, const QUrl &url) {
        return object && preform::test::writeContract(preform::test::metaContract(object), url);
    }
    Q_INVOKABLE void destroySelection(QObject *controller) {
        delete controller->property("selectedPreset").value<QObject *>();
    }
    Q_INVOKABLE bool selectionIsNull(QObject *controller) {
        return controller->property("selectedPreset").value<QObject *>() == nullptr;
    }
};
class NativeApplyPresetPlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<ApplyPresetFixture>(uri, 1, 0, "ApplyPresetFixture");
    }
};
#include "fixture.moc"
