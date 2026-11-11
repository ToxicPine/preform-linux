#include "meta_contract.hpp"
#include <QtCore/QCryptographicHash>
#include <QtCore/QDir>
#include <QtCore/QUrlQuery>
#include <QtGui/QDesktopServices>
#include <QtQml/QQmlEngine>
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>

class UrlsFixture : public QObject {
    Q_OBJECT
  public:
    using QObject::QObject;
    ~UrlsFixture() override {
        QDesktopServices::unsetUrlHandler("https");
    }
    Q_INVOKABLE QObject *singleton() const {
        auto *engine = qmlEngine(this);
        const auto id = qmlTypeId("Core.UI", 1, 0, "PreFormURLs");
        return engine && id >= 0 ? engine->singletonInstance<QObject *>(id) : nullptr;
    }
    Q_INVOKABLE bool save(QObject *object, const QUrl &root) const {
        if (!object || !root.isLocalFile())
            return false;
        const QDir directory(root.toLocalFile());
        QJsonObject values;
        const auto *meta = object->metaObject();
        for (int index = meta->propertyOffset(); index < meta->propertyCount(); ++index) {
            const auto property = meta->property(index);
            values.insert(QString::fromUtf8(property.name()), property.read(object).toString());
        }
        return preform::test::writeContract(
                   preform::test::metaContract(object),
                   QUrl::fromLocalFile(directory.filePath("contract.json"))) &&
               preform::test::writeContract(values,
                                            QUrl::fromLocalFile(directory.filePath("values.json")));
    }
    Q_INVOKABLE bool typedCalls(QObject *object) {
        const QList<QList<QByteArray>> names{
            {"url"},
            {"url"},
            {"url"},
            {"url"},
            {"workspace", "username", "printerType", "preFormVersion"},
            {"verifier", "state"}};
        const auto *meta = object->metaObject();
        if (meta->methodCount() - meta->methodOffset() != names.size())
            return false;
        for (int index = 0; index < names.size(); ++index)
            if (meta->method(meta->methodOffset() + index).parameterNames() != names[index])
                return false;
        const QUrl input{QStringLiteral("https://example.invalid/a%2Fb?utm_source=old#anchor")};
        const QUrl expected{QStringLiteral(
            "https://example.invalid/a%2Fb?utm_source=old&utm_source=preform#anchor")};
        QUrl actual;
        QString text;
        const auto source = input.toString();
        if (!QMetaObject::invokeMethod(object, "addSourceFlags", Q_RETURN_ARG(QUrl, actual),
                                       Q_ARG(QUrl, input)) ||
            actual != expected ||
            !QMetaObject::invokeMethod(object, "addSourceFlags", Q_RETURN_ARG(QString, text),
                                       Q_ARG(QString, source)) ||
            text != expected.toString() ||
            !QMetaObject::invokeMethod(object, "addSourceFlags", Q_ARG(QUrl, input)) ||
            !QMetaObject::invokeMethod(object, "addSourceFlags", Q_ARG(QString, source)))
            return false;
        QDesktopServices::setUrlHandler("https", this, "opened");
        openedUrls.clear();
        return QMetaObject::invokeMethod(object, "openExternalUrl", Q_ARG(QUrl, input)) &&
               QMetaObject::invokeMethod(object, "openExternalUrl", Q_ARG(QString, source)) &&
               openedUrls == QList<QUrl>{expected, expected};
    }
    Q_INVOKABLE bool binaryAuth(QObject *object) const {
        const auto verifier = QByteArray::fromHex("00616263ff2b2f3d");
        const auto state = QByteArray::fromHex("007374617465ff26233d2b252f");
        QString actual;
        if (!QMetaObject::invokeMethod(object, "authURLWithChallenge",
                                       Q_RETURN_ARG(QString, actual), Q_ARG(QByteArray, verifier),
                                       Q_ARG(QByteArray, state)))
            return false;
        return validAuth(actual, verifier, state) &&
               QMetaObject::invokeMethod(object, "authURLWithChallenge",
                                         Q_ARG(QByteArray, verifier), Q_ARG(QByteArray, state));
    }
    Q_INVOKABLE bool validAuth(const QString &url, const QByteArray &verifier,
                               const QByteArray &state) const {
        const QString prefix = QStringLiteral("https://dashboard.formlabs.com/#auth?");
        if (!url.startsWith(prefix))
            return false;
        const QUrlQuery query(url.mid(prefix.size()));
        const auto items = query.queryItems(QUrl::FullyDecoded);
        const auto challenge = QString::fromLatin1(
            QCryptographicHash::hash(verifier, QCryptographicHash::Sha256)
                .toBase64(QByteArray::Base64UrlEncoding | QByteArray::OmitTrailingEquals));
        return items == QList<QPair<QString, QString>>{{"source", "pf"},
                                                       {"code_challenge", challenge},
                                                       {"state", QString::fromUtf8(state)}};
    }
    Q_INVOKABLE bool browserStateReady(const QByteArray &verifier, const QByteArray &state) const {
        return !verifier.isEmpty() && !state.isEmpty();
    }
    Q_INVOKABLE QString clickBrowserLogin(QObject *window) {
        if (!window)
            return {};
        QDesktopServices::setUrlHandler("https", this, "opened");
        openedUrls.clear();
        for (auto *object : window->findChildren<QObject *>()) {
            if (object->property("text").toString() == "Log in with browser" &&
                object->property("visible").toBool() && object->property("enabled").toBool() &&
                object->metaObject()->indexOfSignal("clicked()") >= 0 &&
                QMetaObject::invokeMethod(object, "clicked"))
                return openedUrls.size() == 1 ? openedUrls.first().toString() : QString{};
        }
        return {};
    }
    Q_INVOKABLE bool validOpenedAuth(const QString &url, const QByteArray &verifier,
                                     const QByteArray &state) const {
        const QUrl target(url);
        return target.scheme() == "https" && target.host() == "dashboard.formlabs.com" &&
               target.path() == "/" &&
               QUrlQuery(target).queryItems() ==
                   QList<QPair<QString, QString>>{{"utm_source", "preform"}} &&
               validAuth(QStringLiteral("https://dashboard.formlabs.com/#") + target.fragment(),
                         verifier, state);
    }
    Q_INVOKABLE bool validFeedback(const QString &url, const QString &session,
                                   const QString &computer, int workspace, const QString &email,
                                   const QString &printer, const QString &version) const {
        const QUrl target(url);
        if (target.scheme() != "https" || target.host() != "formlabs.com" ||
            target.path() != "/r/preform/feedback/")
            return false;
        QList<QPair<QString, QString>> expected{{"session_ID", session},
                                                {"computer_ID", computer},
                                                {"source", workspace == 0   ? "default"
                                                           : workspace == 1 ? "dental"
                                                                            : ""}};
        if (!email.isEmpty())
            expected.append(QPair<QString, QString>{"dash", email});
        expected.append(QPair<QString, QString>{"channel", "release"});
        expected.append(QPair<QString, QString>{"scene", printer});
        expected.append(QPair<QString, QString>{"v", version});
        return QUrlQuery(target).queryItems(QUrl::FullyDecoded) == expected;
    }
  private slots:
    void opened(const QUrl &url) {
        openedUrls.append(url);
    }

  private:
    QList<QUrl> openedUrls;
};
class NativeUrlsPlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<UrlsFixture>(uri, 1, 0, "UrlsFixture");
    }
};
#include "fixture.moc"
