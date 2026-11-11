#include "meta_contract.hpp"
#include <QtQml/QQmlEngine>
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>

class FileDialogFixture : public QObject {
    Q_OBJECT
  public:
    explicit FileDialogFixture(QObject *parent = nullptr) : QObject(parent) {}
    Q_INVOKABLE bool save(QObject *object, const QUrl &url) {
        return object && preform::test::writeContract(preform::test::metaContract(object), url);
    }
    Q_INVOKABLE QObject *registry() const {
        auto *engine = qmlEngine(this);
        const auto type = qmlTypeId("UI", 1, 0, "FileDialogRegistry");
        return engine && type >= 0 ? engine->singletonInstance<QObject *>(type) : nullptr;
    }
};
class NativeFileDialogPlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<FileDialogFixture>(uri, 1, 0, "FileDialogFixture");
    }
};
#include "fixture.moc"
