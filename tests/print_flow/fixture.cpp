#include "meta_contract.hpp"
#include <QtCore/QDir>
#include <QtCore/QJsonDocument>
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>
#include <cstdio>

class PrintFlowFixture : public QObject {
    Q_OBJECT
  public:
    using QObject::QObject;
    Q_INVOKABLE bool save(const QVariantMap &state, const QUrl &destination) const {
        if (!destination.isLocalFile())
            return false;
        return preform::test::writeContract(
            QJsonObject::fromVariantMap(state),
            QUrl::fromLocalFile(QDir(destination.toLocalFile()).filePath("result.json")));
    }
    Q_INVOKABLE void fail(const QString &code) const {
        const auto bytes =
            QJsonDocument(
                QJsonObject{{"event", "test_failure"}, {"case", "print_flow"}, {"code", code}})
                .toJson(QJsonDocument::Compact);
        std::fwrite(bytes.constData(), 1, bytes.size(), stderr);
        std::fputc('\n', stderr);
    }
};
class PrintFlowPlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<PrintFlowFixture>(uri, 1, 0, "PrintFlowFixture");
    }
};
#include "fixture.moc"
