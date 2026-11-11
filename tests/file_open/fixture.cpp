#include "meta_contract.hpp"
#include <QtCore/QCoreApplication>
#include <QtCore/QEvent>
#include <QtCore/QFile>
#include <QtGui/QFileOpenEvent>
#include <QtQml/QQmlEngine>
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>

class FileOpenFixture : public QObject {
    Q_OBJECT
  public:
    using QObject::QObject;
    Q_INVOKABLE QObject *singleton() const {
        auto *engine = qmlEngine(this);
        const auto id = qmlTypeId("LibPreForm", 1, 0, "PreFormFileOpenEventCache");
        return engine && id >= 0 ? engine->singletonInstance<QObject *>(id) : nullptr;
    }
    Q_INVOKABLE bool save(QObject *object, const QUrl &url) const {
        return object && preform::test::writeContract(preform::test::metaContract(object), url);
    }
    Q_INVOKABLE bool saveStartupAsset(const QUrl &url) const {
        return QFile::copy(QStringLiteral(":/metadata/resin-droplet.svg"), url.toLocalFile());
    }
    Q_INVOKABLE bool sendFileEvent(const QUrl &url) const {
        QFileOpenEvent event{url};
        return QCoreApplication::sendEvent(QCoreApplication::instance(), &event);
    }
    Q_INVOKABLE bool popWithoutResult(QObject *object) const {
        return QMetaObject::invokeMethod(object, "popFileUrls", Qt::DirectConnection);
    }
    Q_INVOKABLE QStringList popTyped(QObject *object) const {
        QList<QUrl> result;
        if (!QMetaObject::invokeMethod(object, "popFileUrls", Qt::DirectConnection,
                                       Q_RETURN_ARG(QList<QUrl>, result)))
            return {};
        QStringList text;
        for (const auto &url : result)
            text.append(url.toString(QUrl::FullyEncoded));
        return text;
    }
};
class NativeFileOpenPlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<FileOpenFixture>(uri, 1, 0, "FileOpenFixture");
    }
};
#include "fixture.moc"
