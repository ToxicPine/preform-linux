#include "meta_contract.hpp"
#include <QtCore/QDir>
#include <QtCore/QUuid>
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>
#include <cstdio>

class CollectionFixture : public QObject {
    Q_OBJECT
  public:
    using QObject::QObject;
    Q_INVOKABLE QUuid jobUuid() const {
        return QUuid(QStringLiteral("12345678-1234-1234-1234-123456789abc"));
    }
    Q_INVOKABLE QString stage(const QUrl &root) const {
        QFile file(QDir(root.toLocalFile()).filePath("stage"));
        return file.open(QIODevice::ReadOnly) ? QString::fromUtf8(file.readAll()) : QString{};
    }
    Q_INVOKABLE bool blockSave(const QUrl &root) const {
        if (!root.isLocalFile())
            return false;
        const QDir temporary(QDir(root.toLocalFile()).filePath("temporary"));
        const auto directories = temporary.entryList({"morpfer-collection-*"}, QDir::Dirs);
        return directories.size() == 1 &&
               QDir(temporary.filePath(directories.front())).mkpath("collection.form");
    }
    Q_INVOKABLE bool save(QObject *manager, const QUrl &root) const {
        return manager &&
               preform::test::writeContract(
                   preform::test::metaContract(manager),
                   QUrl::fromLocalFile(QDir(root.toLocalFile()).filePath("contract.json")));
    }
    Q_INVOKABLE void fail(const QString &code) const {
        const auto bytes =
            QJsonDocument(
                QJsonObject{{"event", "test_failure"}, {"case", "collection_task"}, {"code", code}})
                .toJson(QJsonDocument::Compact);
        std::fwrite(bytes.constData(), 1, bytes.size(), stderr);
        std::fputc('\n', stderr);
    }
};
class CollectionPlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<CollectionFixture>(uri, 1, 0, "CollectionFixture");
    }
};
#include "fixture.moc"
