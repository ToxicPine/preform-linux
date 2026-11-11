#include <QtCore/QMetaType>
#include <QtCore/QObject>
#include <QtCore/QUrl>
#include <QtCore/QVariant>
#include <QtGui/QDesktopServices>
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>

class DesktopFixture : public QObject {
    Q_OBJECT
    Q_PROPERTY(QVariantList opened READ opened)
  public:
    explicit DesktopFixture(QObject *parent = nullptr) : QObject(parent) {
        QDesktopServices::setUrlHandler("file", this, "capture");
    }
    ~DesktopFixture() override {
        QDesktopServices::unsetUrlHandler("file");
    }
    QVariantList opened() const {
        return opened_;
    }
    Q_INVOKABLE QString remove(QObject *controller, const QVariant &tab, bool nullPointer) {
        if (!controller)
            return QStringLiteral("FixtureControllerUnavailable");
        if (!nullPointer &&
            tab.metaType() !=
                QMetaType::fromName("PreForm::PrintSettings::Editor::PrintSettingsSourceTab"))
            return QStringLiteral("FixtureSourceTypeMismatch");
        void *pointer = nullPointer ? nullptr : const_cast<void *>(tab.constData());
        QString result;
        if (!QMetaObject::invokeMethod(
                controller, "removeConfigurableSourceDir", Qt::DirectConnection,
                QGenericReturnArgument("QString", &result),
                QGenericArgument("PreForm::PrintSettings::Editor::PrintSettingsSourceTab*",
                                 &pointer)))
            return QStringLiteral("FixtureSourceCallFailed");
        return result;
    }
  public slots:
    void capture(const QUrl &url) {
        opened_.append(QVariant::fromValue(url));
    }

  private:
    QVariantList opened_;
};

class NativeEditorFilesPlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<DesktopFixture>(uri, 1, 0, "DesktopFixture");
    }
};
#include "fixture.moc"
