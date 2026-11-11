#include <QtCore/QObject>
#include <QtCore/QVariant>
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>

class ReloadFixture : public QObject {
    Q_OBJECT
  public:
    using QObject::QObject;
    Q_INVOKABLE QObject *backend(QObject *root) const {
        if (root)
            for (auto *object : root->findChildren<QObject *>())
                if (object->metaObject()->indexOfMethod("qml_ResolveMultiModel(bool,bool)") >= 0)
                    return object;
        return nullptr;
    }
    Q_INVOKABLE QVariantList states(QObject *root) const {
        QVariantList result;
        if (root)
            for (auto *object : root->findChildren<QObject *>())
                if (object->property("stateName").isValid() &&
                    object->metaObject()->indexOfSignal("entered()") >= 0)
                    result.append(QVariant::fromValue(object));
        return result;
    }
};
class ReloadPlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<ReloadFixture>(uri, 1, 0, "ReloadFixture");
    }
};
#include "fixture.moc"
