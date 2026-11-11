#include "meta_contract.hpp"
#include <QtCore/QDir>
#include <QtQml/QQmlEngine>
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>

class RecentFilesFixture : public QObject {
    Q_OBJECT
  public:
    using QObject::QObject;
    Q_INVOKABLE QObject *registry() const {
        auto *engine = qmlEngine(this);
        const auto type = qmlTypeId("LibPreForm", 1, 0, "RecentFilesRegistry");
        return engine && type >= 0 ? engine->singletonInstance<QObject *>(type) : nullptr;
    }
    Q_INVOKABLE bool save(QObject *object, const QUrl &root) const {
        if (!object || !root.isLocalFile())
            return false;
        const QDir folder(root.toLocalFile());
        const auto property = object->property("allFilesList");
        if (property.metaType() != QMetaType::fromType<QList<QUrl>>())
            return false;
        QJsonArray urls;
        for (const auto &url : property.value<QList<QUrl>>())
            urls.append(url.toString());
        return preform::test::writeContract(
                   preform::test::metaContract(object),
                   QUrl::fromLocalFile(folder.filePath("contract.json"))) &&
               preform::test::writeContract(QJsonObject{{"urls", urls}},
                                            QUrl::fromLocalFile(folder.filePath("urls.json")));
    }
    Q_INVOKABLE bool discardedResult(QObject *object) const {
        return QMetaObject::invokeMethod(object, "makeUserVisiblePathFromUrl",
                                         Q_ARG(QUrl, QUrl("file:///tmp/discard.form")));
    }
};
class NativeRecentFilesPlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<RecentFilesFixture>(uri, 1, 0, "RecentFilesFixture");
    }
};
#include "fixture.moc"
