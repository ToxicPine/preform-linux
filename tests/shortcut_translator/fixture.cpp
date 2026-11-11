#include "meta_contract.hpp"
#include <QtCore/QCoreApplication>
#include <QtCore/QTranslator>
#include <QtGui/QKeySequence>
#include <QtQml/QQmlEngine>
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>

class KeyTranslator : public QTranslator {
  public:
    bool isEmpty() const override {
        return false;
    }
    QString translate(const char *context, const char *source, const char *comment,
                      int) const override {
        if (QByteArrayView(context) != "CoreKeyboardShortcuts")
            return {};
        return QString::fromUtf8(source) + QLatin1Char('|') + QString::fromUtf8(comment);
    }
};
class ShortcutFixture : public QObject {
    Q_OBJECT
  public:
    using QObject::QObject;
    ~ShortcutFixture() override {
        QCoreApplication::removeTranslator(&translator);
    }
    Q_INVOKABLE QObject *singleton() const {
        auto *engine = qmlEngine(this);
        const auto id = qmlTypeId("UI.Base", 1, 0, "ShortcutTranslator");
        return engine && id >= 0 ? engine->singletonInstance<QObject *>(id) : nullptr;
    }
    Q_INVOKABLE bool save(QObject *object, const QUrl &url) const {
        return object && preform::test::writeContract(preform::test::metaContract(object), url);
    }
    Q_INVOKABLE bool standardKeysMatch(QObject *object) const {
        for (int key = 1; key <= 70; ++key) {
            QString actual;
            const QVariant input{key};
            if (!QMetaObject::invokeMethod(object, "nativeText", Q_RETURN_ARG(QString, actual),
                                           Q_ARG(QVariant, input)) ||
                actual !=
                    QKeySequence{QKeySequence::StandardKey(key)}.toString(QKeySequence::NativeText))
                return false;
        }
        return true;
    }
    Q_INVOKABLE bool unsupportedTypesEmpty(QObject *object) const {
        for (const auto &input : {QVariant{true}, QVariant{1.5}, QVariant{QVariantMap{}},
                                  QVariant{QUrl{QStringLiteral("file:///tmp/key")}}}) {
            QString actual = QStringLiteral("unchanged");
            if (!QMetaObject::invokeMethod(object, "nativeText", Q_RETURN_ARG(QString, actual),
                                           Q_ARG(QVariant, input)) ||
                !actual.isEmpty())
                return false;
        }
        return true;
    }
    Q_INVOKABLE QString nativeText(const QString &text) const {
        return QKeySequence{text, QKeySequence::NativeText}.toString(QKeySequence::NativeText);
    }
    Q_INVOKABLE bool installTranslator() {
        return QCoreApplication::installTranslator(&translator);
    }

  private:
    KeyTranslator translator;
};
class NativeShortcutPlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<ShortcutFixture>(uri, 1, 0, "ShortcutFixture");
    }
};
#include "fixture.moc"
