#include "meta_contract.hpp"
#include <QtCore/QMetaEnum>
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>

class ContractFixture : public QObject {
    Q_OBJECT
  public:
    explicit ContractFixture(QObject *parent = nullptr) : QObject(parent) {}
    Q_INVOKABLE bool save(QObject *object, const QUrl &url) {
        if (!object || !url.isLocalFile())
            return false;
        const auto *meta = object->metaObject();
        auto result = preform::test::metaContract(object);
        const auto enumeration = meta->enumerator(meta->indexOfEnumerator("ImportConflictType"));
        QJsonObject keys;
        for (int i = 0; i < enumeration.keyCount(); ++i)
            keys[enumeration.key(i)] = enumeration.value(i);
        const auto type = enumeration.metaType();
        result["enum"] =
            QJsonObject{{"keys", keys},
                        {"scope", enumeration.scope()},
                        {"flags", static_cast<int>(type.flags())},
                        {"size", static_cast<int>(type.sizeOf())},
                        {"underlying", type.underlyingType().id()},
                        {"owner", type.metaObject() ? type.metaObject()->className() : ""}};
        return preform::test::writeContract(result, url);
    }
    Q_INVOKABLE bool discard(QObject *controller, const QUrl &url) {
        void *source = nullptr;
        return controller &&
               QMetaObject::invokeMethod(controller, "qml_getImportConflictType",
                                         Qt::DirectConnection, Q_ARG(QUrl, url)) &&
               QMetaObject::invokeMethod(
                   controller, "qml_removeConfigurableSourceDir", Qt::DirectConnection,
                   QGenericArgument("PreForm::PrintSettings::Editor::PrintSettingsSourceTab*",
                                    &source));
    }
};
class NativeEditorControllerPlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<ContractFixture>(uri, 1, 0, "ContractFixture");
    }
};
#include "fixture.moc"
