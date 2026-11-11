#include "meta_contract.hpp"
#include <QtCore/QCoreApplication>
#include <QtCore/QLocale>
#include <QtCore/QMetaMethod>
#include <QtCore/QTranslator>
#include <QtCore/QVariant>
#include <QtQml/QQmlEngine>
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>

class MaterialUiTranslator final : public QTranslator {
  public:
    bool isEmpty() const override {
        return false;
    }
    QString translate(const char *context, const char *source, const char *, int) const override {
        if (QByteArrayView(context) != "PreForm::UI::MaterialUiHelpers")
            return {};
        return QStringLiteral("translated:") + QString::fromUtf8(source);
    }
};

class MaterialUiFixture : public QObject {
    Q_OBJECT
  public:
    using QObject::QObject;
    ~MaterialUiFixture() override {
        QCoreApplication::removeTranslator(&translator);
    }
    Q_INVOKABLE bool installTranslator() {
        return QCoreApplication::installTranslator(&translator);
    }
    Q_INVOKABLE bool save(QObject *object, const QUrl &url) const {
        return object && preform::test::writeContract(preform::test::metaContract(object), url);
    }
    Q_INVOKABLE QVariant nullSceneResult(QObject *object, const QByteArray &signature) const {
        if (!object)
            return {};
        const auto *meta = object->metaObject();
        const int index = meta->indexOfMethod(signature);
        if (index < 0)
            return {};
        const auto method = meta->method(index);
        if (method.parameterCount() < 1 || method.parameterCount() > 2)
            return {};
        for (int i = 0; i < method.parameterCount(); ++i)
            if (!method.parameterMetaType(i).flags().testFlag(QMetaType::PointerToQObject))
                return {};
        QVariant result(method.returnMetaType());
        void *scene = nullptr, *plugin = nullptr;
        void *arguments[] = {result.data(), &scene, &plugin};
        if (QMetaObject::metacall(object, QMetaObject::InvokeMetaMethod, index, arguments) >= 0)
            return {};
        return result;
    }
    Q_INVOKABLE void useCLocale() const {
        QLocale::setDefault(QLocale::c());
    }

  private:
    MaterialUiTranslator translator;
};
class NativeMaterialUiPlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<MaterialUiFixture>(uri, 1, 0, "MaterialUiFixture");
    }
};
#include "fixture.moc"
