#include "server_registry.hpp"
#include <QtCore/QJsonArray>
#include <QtCore/QJsonDocument>
#include <QtCore/QJsonObject>
#include <QtCore/QMetaMethod>
#include <QtGui/QQuaternion>
#include <QtGui/QVector3D>
#include <QtNetwork/QLocalSocket>
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>
#include <dlfcn.h>

class SpaceballFixture : public QObject {
    Q_OBJECT
  public:
    using QObject::QObject;
    Q_INVOKABLE bool observe(QObject *events) {
        if (!events ||
            !events->inherits("PreForm::CoreRendering::Spaceball::SpaceballEventManager"))
            return false;
        Dl_info info{};
        if (!dladdr(reinterpret_cast<const void *>(events->metaObject()->d.static_metacall), &info))
            return false;
        const auto base = reinterpret_cast<uintptr_t>(info.dli_fbase);
        auto *manager =
            *reinterpret_cast<QObject **>(base + preform::offsets::spaceball_manager_instance);
        if (!manager || !manager->inherits("PreForm::CoreRendering::I_SpaceballManager"))
            return false;
        if (!connect(manager, SIGNAL(receivedMotionEvent(QQuaternion, QVector3D)), this,
                     SLOT(motion(QQuaternion, QVector3D)), Qt::DirectConnection) ||
            !connect(manager, SIGNAL(receivedStopEvent()), this, SLOT(stop()),
                     Qt::DirectConnection) ||
            !connect(manager, SIGNAL(receivedButtonEvent(uint)), this, SLOT(button(uint)),
                     Qt::DirectConnection))
            return false;
        const auto index =
            events->metaObject()->indexOfSignal("transform(SpaceballTransformEvent*)");
        const auto target = metaObject()->indexOfSlot("transform()");
        if (index < 0 || target < 0 ||
            !connect(events, events->metaObject()->method(index), this,
                     metaObject()->method(target), Qt::DirectConnection))
            return false;
        channel.connectToServer(qEnvironmentVariable("PREFORM_TEST_SPACEBALL_CONTROL"));
        if (!channel.waitForConnected(3000))
            return false;
        send({{"kind", "ready"}, {"supported", events->property("spaceballSupported").toBool()}});
        return true;
    }

  private slots:
    void motion(const QQuaternion &rotation, const QVector3D &translation) {
        send({{"kind", "motion"},
              {"rotation", QJsonArray{rotation.scalar(), rotation.x(), rotation.y(), rotation.z()}},
              {"translation", QJsonArray{translation.x(), translation.y(), translation.z()}}});
    }
    void stop() {
        send({{"kind", "stop"}});
    }
    void button(uint mask) {
        send({{"kind", "button"}, {"mask", static_cast<qint64>(mask)}});
    }
    void transform() {
        send({{"kind", "transform"}});
    }

  private:
    void send(const QJsonObject &value) {
        channel.write(QJsonDocument(value).toJson(QJsonDocument::Compact) + '\n');
        channel.flush();
    }
    QLocalSocket channel;
};

class SpaceballPlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<SpaceballFixture>(uri, 1, 0, "SpaceballFixture");
    }
};

#include "fixture.moc"
