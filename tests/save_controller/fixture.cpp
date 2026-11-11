#include "meta_contract.hpp"
#include <QtCore/QDir>
#include <QtCore/QJsonDocument>
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>
#include <cstdio>
#include <cstring>

class SaveFixture : public QObject {
    Q_OBJECT
  public:
    using QObject::QObject;
    Q_INVOKABLE bool observe(QObject *controller) {
        if (!controller)
            return false;
        const int signal = controller->metaObject()->indexOfSignal("allThumbnailsRendered()");
        const int slot = metaObject()->indexOfSlot("rendered()");
        return signal >= 0 && slot >= 0 &&
               QObject::connect(controller, controller->metaObject()->method(signal), this,
                                metaObject()->method(slot), Qt::DirectConnection);
    }
    Q_INVOKABLE bool describe(QObject *controller, const QUrl &root) const {
        if (!controller || !root.isLocalFile())
            return false;
        auto record = preform::test::metaContract(controller);
        QJsonArray parameters;
        const auto *meta = controller->metaObject();
        for (int index = meta->methodOffset(); index < meta->methodCount(); ++index) {
            QJsonArray names;
            for (const auto &name : meta->method(index).parameterNames())
                names.append(QString::fromUtf8(name));
            parameters.append(names);
        }
        record["argument_names"] = parameters;
        return preform::test::writeContract(
            record, QUrl::fromLocalFile(QDir(root.toLocalFile()).filePath("contract.json")));
    }
    Q_INVOKABLE bool save(const QVariantMap &state, const QUrl &root) const {
        return root.isLocalFile() &&
               preform::test::writeContract(
                   QJsonObject::fromVariantMap(state),
                   QUrl::fromLocalFile(QDir(root.toLocalFile()).filePath("result.json")));
    }
    Q_INVOKABLE qsizetype pending(QObject *scheduler) const {
        if (!scheduler || !scheduler->inherits("PreForm::CoreRendering::RenderTaskScheduler"))
            return -1;
        // pushRenderTask reads QList<shared_ptr<I_RenderTask>> at+0x10:
        // control pointer, data pointer, then its size at+0x20.
        qsizetype result;
        std::memcpy(&result, reinterpret_cast<const std::byte *>(scheduler) + 0x20, sizeof(result));
        return result;
    }
    Q_INVOKABLE void destroyObject(QObject *object) const {
        if (object)
            object->deleteLater();
    }
    Q_INVOKABLE void fail(const QString &code, int line, const QString &source,
                          const QString &type) const {
        const auto bytes = QJsonDocument(QJsonObject{{"event", "test_failure"},
                                                     {"case", "save_controller"},
                                                     {"code", code},
                                                     {"line", line},
                                                     {"source", source},
                                                     {"type", type}})
                               .toJson(QJsonDocument::Compact);
        std::fwrite(bytes.constData(), 1, bytes.size(), stderr);
        std::fputc('\n', stderr);
    }
  signals:
    void thumbnailsReady();
  private slots:
    void rendered() {
        emit thumbnailsReady();
    }
};
class SavePlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<SaveFixture>(uri, 1, 0, "SaveFixture");
    }
};
#include "fixture.moc"
