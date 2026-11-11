#include "meta_contract.hpp"
#include <QtCore/QDir>
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>

class SupportProfilesFixture : public QObject {
    Q_OBJECT
  public:
    using QObject::QObject;
    Q_INVOKABLE bool save(QObject *object, const QUrl &url) const {
        return object && preform::test::writeContract(preform::test::metaContract(object), url);
    }
    Q_INVOKABLE bool report(const QVariantMap &value, const QUrl &url) const {
        return preform::test::writeContract(QJsonObject::fromVariantMap(value), url);
    }
    Q_INVOKABLE QString read(const QString &path) const {
        QFile file(path);
        return file.open(QIODevice::ReadOnly) ? QString::fromUtf8(file.readAll()) : QString{};
    }
    Q_INVOKABLE bool blockWrites(const QString &path, bool blocked) const {
        if (blocked)
            return QFile::rename(path, path + ".bak") && QDir{}.mkdir(path);
        return QDir{}.rmdir(path) && QFile::rename(path + ".bak", path);
    }
};
class NativeSupportProfilesPlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<SupportProfilesFixture>(uri, 1, 0, "SupportProfilesFixture");
    }
};
#include "fixture.moc"
