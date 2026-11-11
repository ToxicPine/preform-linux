#include "meta_contract.hpp"
#include <QtCore/QCoreApplication>
#include <QtCore/QVariant>
#include <QtGui/QDesktopServices>
#include <QtGui/QMouseEvent>
#include <QtGui/QWindow>
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>

class BannerFixture : public QObject {
    Q_OBJECT
    Q_PROPERTY(QVariantList opened READ opened)
  public:
    explicit BannerFixture(QObject *parent = nullptr) : QObject(parent) {
        QDesktopServices::setUrlHandler("https", this, "capture");
    }
    ~BannerFixture() override {
        QDesktopServices::unsetUrlHandler("https");
    }
    QVariantList opened() const {
        return opened_;
    }
    Q_INVOKABLE bool save(QObject *object, const QUrl &url) {
        return object && preform::test::writeContract(preform::test::metaContract(object), url);
    }
    Q_INVOKABLE bool click(QObject *object, double x, double y) {
        auto *window = qobject_cast<QWindow *>(object);
        if (!window)
            return false;
        const QPointF local{x, y};
        const QPointF global{window->mapToGlobal(local.toPoint())};
        QMouseEvent press{QEvent::MouseButtonPress, local,          global,
                          Qt::LeftButton,           Qt::LeftButton, Qt::NoModifier};
        QMouseEvent release{QEvent::MouseButtonRelease,
                            local,
                            global,
                            Qt::LeftButton,
                            Qt::NoButton,
                            Qt::NoModifier};
        const bool accepted = QCoreApplication::sendEvent(window, &press);
        return QCoreApplication::sendEvent(window, &release) && accepted;
    }
  public slots:
    void capture(const QUrl &url) {
        opened_.append(QVariant::fromValue(url));
    }

  private:
    QVariantList opened_;
};
class NativeBannerPlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<BannerFixture>(uri, 1, 0, "BannerFixture");
    }
};
#include "fixture.moc"
