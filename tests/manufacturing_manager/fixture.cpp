#include "meta_contract.hpp"
#include "native/sdk.hpp"
#include <QtCore/QCoreApplication>
#include <QtCore/QPointer>
#include <QtCore/QTranslator>
#include <QtGui/QDesktopServices>
#include <QtQml/QQmlEngine>
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>
#include <dlfcn.h>
#include <memory>
#include <unistd.h>
#include <vector>

class ManufacturingTranslator final : public QTranslator {
  public:
    bool isEmpty() const override {
        return false;
    }
    QString translate(const char *context, const char *source, const char *, int) const override {
        if (QByteArrayView(context) != "QObject")
            return {};
        return QStringLiteral("translated:") + QString::fromUtf8(source);
    }
};

class ManufacturingFixture : public QObject {
    Q_OBJECT
  public:
    using QObject::QObject;
    ~ManufacturingFixture() override {
        QCoreApplication::removeTranslator(&translator);
        QDesktopServices::unsetUrlHandler("https");
    }
    Q_INVOKABLE bool installTranslator() {
        return QCoreApplication::installTranslator(&translator);
    }
    Q_INVOKABLE bool save(QObject *object, const QUrl &url) const {
        return object && preform::test::writeContract(preform::test::metaContract(object), url);
    }
    Q_INVOKABLE void reportFailure(const QString &encoded) const {
        const auto bytes = encoded.toUtf8() + '\n';
        (void)::write(2, bytes.constData(), size_t(bytes.size()));
    }
    Q_INVOKABLE bool hasText(QObject *object, const QString &text) const {
        if (!object)
            return false;
        const auto value = object->property("text");
        if (value.isValid() && value.toString() == text)
            return true;
        for (auto *child : object->children())
            if (hasText(child, text))
                return true;
        return false;
    }
    Q_INVOKABLE QObject *findState(QObject *object, const QString &name) const {
        if (!object)
            return nullptr;
        if (object->property("stateName").toString() == name)
            return object;
        for (auto *child : object->children())
            if (auto *found = findState(child, name))
                return found;
        return nullptr;
    }
    Q_INVOKABLE void interceptUrls() {
        QDesktopServices::setUrlHandler("https", this, "opened");
    }
    Q_INVOKABLE QStringList urls() const {
        return openedUrls;
    }
  public slots:
    void opened(const QUrl &url) {
        openedUrls.append(url.toString());
    }

  public:
    Q_INVOKABLE QObject *manager(QObject *reference) noexcept {
        try {
            Dl_info image{};
            if (!reference ||
                !reference->inherits("PreForm::WebDashboard::DashboardConnectionManager") ||
                !dladdr(reinterpret_cast<const void *>(reference->metaObject()->d.static_metacall),
                        &image))
                return nullptr;
            base = reinterpret_cast<uintptr_t>(image.dli_fbase);
            auto created = preform::sdk::function<std::shared_ptr<QObject> (*)()>(
                base, preform::offsets::create_dashboard)();
            preform::sdk::function<void (*)(QObject *, bool, bool)>(
                base, preform::offsets::initialize_dashboard)(created.get(), false, false);
            QQmlEngine::setObjectOwnership(created.get(), QQmlEngine::CppOwnership);
            managers.push_back(std::move(created));
            return managers.back().get();
        } catch (...) {
            return nullptr;
        }
    }
    Q_INVOKABLE bool setToken(QObject *manager, const QString &token) noexcept {
        try {
            if (!base || !manager ||
                !manager->inherits("PreForm::WebDashboard::DashboardConnectionManager"))
                return false;
            preform::sdk::function<void (*)(QObject *, const QString &)>(
                base, preform::offsets::dashboard_set_access_token)(manager, token);
            return manager->property("isLoggedIn").toBool() == !token.isEmpty();
        } catch (...) {
            return false;
        }
    }
    Q_INVOKABLE bool release(QObject *manager) {
        const QPointer<QObject> weak{manager};
        for (auto it = managers.begin(); it != managers.end(); ++it) {
            if (it->get() == manager) {
                managers.erase(it);
                return weak.isNull();
            }
        }
        return false;
    }

  private:
    uintptr_t base = 0;
    ManufacturingTranslator translator;
    std::vector<std::shared_ptr<QObject>> managers;
    QStringList openedUrls;
};

class ManufacturingPlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<ManufacturingFixture>(uri, 1, 0, "ManufacturingFixture");
    }
};
#include "fixture.moc"
