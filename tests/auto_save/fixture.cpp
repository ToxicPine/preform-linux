#include "meta_contract.hpp"
#include <QtCore/QCoreApplication>
#include <QtCore/QDateTime>
#include <QtCore/QDir>
#include <QtCore/QFile>
#include <QtCore/QPointer>
#include <QtCore/QTimer>
#include <QtQml/QQmlEngine>
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>
#include <unistd.h>

class AutoSaveTracker : public QObject {
    Q_OBJECT
    Q_PROPERTY(bool isProjectDirty READ dirty WRITE setDirty NOTIFY isProjectDirtyChanged)
    Q_PROPERTY(bool isProjectEmpty READ empty WRITE setEmpty NOTIFY isProjectEmptyChanged)
  public:
    using QObject::QObject;
    bool dirty() const {
        return dirtyValue;
    }
    bool empty() const {
        return emptyValue;
    }
    void setDirty(bool value) {
        if (dirtyValue != value) {
            dirtyValue = value;
            emit isProjectDirtyChanged();
        }
    }
    void setEmpty(bool value) {
        if (emptyValue != value) {
            emptyValue = value;
            emit isProjectEmptyChanged();
        }
    }
  signals:
    void isProjectDirtyChanged();
    void isProjectEmptyChanged();

  private:
    bool dirtyValue = false;
    bool emptyValue = true;
};
class AutoSaveFixture : public QObject {
    Q_OBJECT
    static QUrl url(QObject *manager) {
        QUrl value;
        if (manager)
            QMetaObject::invokeMethod(manager, "getAutoSaveFileUrl", Q_RETURN_ARG(QUrl, value));
        return value;
    }

  public:
    using QObject::QObject;
    Q_INVOKABLE QObject *preferences() const {
        auto *engine = qmlEngine(this);
        return engine ? engine->singletonInstance<QObject *>(
                            qmlTypeId("UI", 1, 0, "UiPreferencesRegistry"))
                      : nullptr;
    }
    Q_INVOKABLE QObject *timer(QObject *manager) const {
        return manager ? manager->findChild<QTimer *>(QString{}, Qt::FindDirectChildrenOnly)
                       : nullptr;
    }
    Q_INVOKABLE int timerId(QObject *manager) const {
        const auto *value = qobject_cast<QTimer *>(timer(manager));
        return value ? value->timerId() : -1;
    }
    Q_INVOKABLE QString filePath(QObject *manager) const {
        return url(manager).toLocalFile();
    }
    Q_INVOKABLE bool exists(QObject *manager) const {
        const auto path = filePath(manager);
        return !path.isEmpty() && QFile::exists(path);
    }
    Q_INVOKABLE bool writeRecovery(QObject *manager) const {
        QFile file(filePath(manager));
        return file.open(QIODevice::WriteOnly) && file.write("recovery fixture") == 16 &&
               file.flush() &&
               file.setFileTime(QDateTime::fromSecsSinceEpoch(1700000000),
                                QFileDevice::FileModificationTime);
    }
    Q_INVOKABLE bool discardedResult(QObject *manager) const {
        return QMetaObject::invokeMethod(manager, "getAutoSaveFileUrl");
    }
    Q_INVOKABLE bool save(QObject *manager, const QUrl &root) const {
        const QDir directory(root.toLocalFile());
        return manager && root.isLocalFile() &&
               preform::test::writeContract(
                   preform::test::metaContract(manager),
                   QUrl::fromLocalFile(directory.filePath("contract.json"))) &&
               preform::test::writeContract(QJsonObject{{"path", filePath(manager)}},
                                            QUrl::fromLocalFile(directory.filePath("path.json")));
    }
    Q_INVOKABLE void dispose(QObject *object) {
        delete object;
    }
    Q_INVOKABLE QObject *newTracker() {
        return new AutoSaveTracker(this);
    }
    Q_INVOKABLE bool destroyTracker(QObject *tracker, QObject *manager) {
        const QPointer<QObject> observed(manager);
        const QPointer<QObject> clock(timer(manager));
        delete tracker;
        return observed.isNull() && clock.isNull();
    }
    Q_INVOKABLE void crash() {
        ::_exit(73);
    }
};
class NativeAutoSavePlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<AutoSaveTracker>(uri, 1, 0, "AutoSaveTracker");
        qmlRegisterType<AutoSaveFixture>(uri, 1, 0, "AutoSaveFixture");
    }
};
#include "fixture.moc"
