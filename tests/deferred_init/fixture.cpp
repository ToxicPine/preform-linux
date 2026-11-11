#include <QtCore/QDateTime>
#include <QtCore/QDir>
#include <QtCore/QFile>
#include <QtCore/QFileInfo>
#include <QtCore/QUrl>
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>

class DeferredInitFixture : public QObject {
    Q_OBJECT
  public:
    using QObject::QObject;
    Q_INVOKABLE bool prepare(const QString &prints, const QUrl &root) {
        const auto owned = QDir(root.toLocalFile()).canonicalPath();
        const auto cache = QDir(prints).canonicalPath();
        if (owned.isEmpty() || cache.isEmpty() || !cache.startsWith(owned + '/'))
            return false;
        printRoot = cache;
        outside = owned + "/outside";
        if (!write(cache + "/expired/old.form", 16) || !write(cache + "/recent.form", 13) ||
            !write(cache + "/hidden-sibling/old.form", 16) ||
            !write(cache + "/hidden-sibling/.keep", 16) || !write(outside + "/external.form", 16))
            return false;
        return QFile::link(outside, cache + "/linked-folder") &&
               QFile::link(outside + "/external.form", cache + "/linked-file");
    }
    Q_INVOKABLE bool verify() const {
        return !printRoot.isEmpty() && !QFileInfo::exists(printRoot + "/expired") &&
               !QFileInfo::exists(printRoot + "/hidden-sibling/old.form") &&
               QFileInfo::exists(printRoot + "/hidden-sibling/.keep") &&
               QFileInfo::exists(printRoot + "/recent.form") &&
               QFileInfo::exists(outside + "/external.form") &&
               QFileInfo(printRoot + "/linked-folder").isSymLink() &&
               !QFileInfo::exists(printRoot + "/linked-file");
    }

  private:
    static bool write(const QString &path, int days) {
        if (!QDir().mkpath(QFileInfo(path).absolutePath()))
            return false;
        QFile file(path);
        return file.open(QIODevice::ReadWrite) && file.write("fixture") == 7 && file.flush() &&
               file.setFileTime(QDateTime::currentDateTime().addDays(-days),
                                QFileDevice::FileModificationTime);
    }
    QString printRoot;
    QString outside;
};

class DeferredInitPlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<DeferredInitFixture>(uri, 1, 0, "DeferredInitFixture");
    }
};
#include "fixture.moc"
