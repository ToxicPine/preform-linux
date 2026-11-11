#include "meta_contract.hpp"
#include <QtCore/QCoreApplication>
#include <QtCore/QLocale>
#include <QtCore/QTranslator>
#include <QtQml/QQmlEngine>
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>

class UnitTranslator : public QTranslator {
  public:
    bool isEmpty() const override {
        return false;
    }
    QString translate(const char *context, const char *source, const char *, int) const override {
        if (QByteArrayView(context) != "PreForm::UI::UnitLabels")
            return {};
        return QStringLiteral("translated:") + QString::fromUtf8(source);
    }
};

class UnitLabelsFixture : public QObject {
    Q_OBJECT
  public:
    explicit UnitLabelsFixture(QObject *parent = nullptr) : QObject(parent) {}
    ~UnitLabelsFixture() override {
        QCoreApplication::removeTranslator(&translator);
    }
    Q_INVOKABLE QObject *labels() const {
        auto *engine = qmlEngine(this);
        const auto id = qmlTypeId("UI", 1, 0, "UnitLabels");
        return engine && id >= 0 ? engine->singletonInstance<QObject *>(id) : nullptr;
    }
    Q_INVOKABLE bool save(QObject *object, const QUrl &url) {
        return object && preform::test::writeContract(preform::test::metaContract(object), url);
    }
    Q_INVOKABLE bool installTranslator() {
        return QCoreApplication::installTranslator(&translator);
    }
    Q_INVOKABLE void setLocale(const QString &name) const {
        QLocale::setDefault(QLocale(name));
    }
    Q_INVOKABLE QVariant read(QObject *object, const QString &name) const {
        return object->property(name.toUtf8());
    }

  private:
    UnitTranslator translator;
};
class NativeUnitLabelsPlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<UnitLabelsFixture>(uri, 1, 0, "UnitLabelsFixture");
    }
};
#include "fixture.moc"
