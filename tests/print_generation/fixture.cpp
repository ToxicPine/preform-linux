#include "meta_contract.hpp"
#include <QtCore/QDir>
#include <QtCore/QFile>
#include <QtCore/QJsonDocument>
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>
#include <cstdio>

class PrintGenerationFixture : public QObject {
    Q_OBJECT
  public:
    using QObject::QObject;
    Q_INVOKABLE bool save(QObject *factory, QObject *printer, const QVariantMap &result,
                          const QVariantMap &state, const QUrl &destination) const {
        if (!factory || !printer || !destination.isLocalFile() ||
            !printer->inherits("PreForm::Formule::FormulePrinter"))
            return false;
        const QDir output(result.value("outputDirPath").toString());
        const QDir target(destination.toLocalFile());
        if (!output.exists() || !target.mkpath("output"))
            return false;
        for (const auto &file : output.entryList(QDir::Files))
            if (!QFile::copy(output.filePath(file), target.filePath("output/" + file)))
                return false;
        auto record = QJsonObject::fromVariantMap(state);
        record["factory"] = preform::test::metaContract(factory);
        record["printer_class"] = printer->metaObject()->className();
        record["virtual_printer"] = printer->property("isVirtual").toBool();
        return preform::test::writeContract(record,
                                            QUrl::fromLocalFile(target.filePath("result.json")));
    }
    Q_INVOKABLE void fail(const QString &code) const {
        const auto bytes = QJsonDocument(QJsonObject{{"event", "test_failure"},
                                                     {"case", "print_generation"},
                                                     {"code", code}})
                               .toJson(QJsonDocument::Compact);
        std::fwrite(bytes.constData(), 1, bytes.size(), stderr);
        std::fputc('\n', stderr);
    }
};
class PrintGenerationPlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<PrintGenerationFixture>(uri, 1, 0, "PrintGenerationFixture");
    }
};
#include "fixture.moc"
