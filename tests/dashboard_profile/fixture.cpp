#include "server_registry.hpp"
#include <QtCore/QDateTime>
#include <QtCore/QHash>
#include <QtCore/QMetaProperty>
#include <QtCore/QPointer>
#include <QtNetwork/QNetworkCookie>
#include <QtQml/QQmlEngine>
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>
#include <QtWebEngineCore/QWebEngineCookieStore>
#include <QtWebEngineQuick/QQuickWebEngineProfile>
#include <dlfcn.h>
#include <memory>
#include <vector>

class DashboardFixture : public QObject {
    Q_OBJECT
  public:
    using QObject::QObject;

    Q_INVOKABLE bool restoring() const {
        return qEnvironmentVariableIsSet("PREFORM_PROFILE_RESTORE");
    }

    Q_INVOKABLE QVariantMap profileState(QObject *bridge) const {
        if (!bridge)
            return {};
        const auto *meta = bridge->metaObject();
        const auto property = meta->property(meta->indexOfProperty("webEngineProfile"));
        const auto type = property.metaType();
        QVariantMap state{{"type_valid", type.isValid()},
                          {"type_id", type.id()},
                          {"type_name", property.typeName()}};
        if (type.flags().testFlag(QMetaType::PointerToQObject) && type.sizeOf() == sizeof(void *)) {
            const auto value = property.read(bridge);
            auto *object =
                value.constData() ? *static_cast<QObject *const *>(value.constData()) : nullptr;
            state["object_present"] = object != nullptr;
            if (object) {
                state["storage_name"] = object->property("storageName");
                state["off_record"] = object->property("offTheRecord");
                QStringList names;
                const auto found = cookies.constFind(object);
                if (found != cookies.cend())
                    for (auto it = found->cbegin(); it != found->cend(); ++it)
                        names.append(QString::fromUtf8(it.key()));
                names.sort();
                state["cookie_names"] = names;
            }
        }
        return state;
    }

    Q_INVOKABLE QObject *manager(QObject *reference) noexcept {
        if (!isManager(reference))
            return nullptr;
        try {
            Dl_info info{};
            if (!dladdr(reinterpret_cast<const void *>(reference->metaObject()->d.static_metacall),
                        &info))
                return nullptr;
            base = reinterpret_cast<uintptr_t>(info.dli_fbase);
            using Create = std::shared_ptr<QObject> (*)();
            auto result = reinterpret_cast<Create>(base + preform::offsets::create_dashboard)();
            using Initialize = void (*)(QObject *, bool, bool);
            reinterpret_cast<Initialize>(base + preform::offsets::initialize_dashboard)(
                result.get(), false, false);
            QQmlEngine::setObjectOwnership(result.get(), QQmlEngine::CppOwnership);
            managers.push_back(std::move(result));
            return managers.back().get();
        } catch (...) {
            return nullptr;
        }
    }

    Q_INVOKABLE bool setToken(QObject *manager, const QString &token) noexcept {
        if (!base || !isManager(manager))
            return false;
        try {
            using Set = void (*)(QObject *, const QString &);
            reinterpret_cast<Set>(base + preform::offsets::dashboard_set_access_token)(manager,
                                                                                       token);
            return manager->property("isLoggedIn").toBool() == !token.isEmpty();
        } catch (...) {
            return false;
        }
    }

    Q_INVOKABLE bool endSession(QObject *manager) {
        return setToken(manager, {}) &&
               QMetaObject::invokeMethod(manager, "sessionEnded", Qt::DirectConnection);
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

    Q_INVOKABLE bool observe(QObject *object) {
        auto *profile = qobject_cast<QQuickWebEngineProfile *>(object);
        if (!profile || cookies.contains(profile))
            return false;
        cookies.insert(profile, {});
        auto *store = profile->cookieStore();
        connect(store, &QWebEngineCookieStore::cookieAdded, this,
                [this, profile](const QNetworkCookie &cookie) {
                    cookies[profile].insert(cookie.name(), cookie);
                });
        connect(store, &QWebEngineCookieStore::cookieRemoved, this,
                [this, profile](const QNetworkCookie &cookie) {
                    auto &observed = cookies[profile];
                    const auto current = observed.find(cookie.name());
                    if (current != observed.end() && current->value() == cookie.value() &&
                        current->domain() == cookie.domain() && current->path() == cookie.path())
                        observed.erase(current);
                });
        connect(profile, &QObject::destroyed, this, [this, profile] { cookies.remove(profile); });
        store->loadAllCookies();
        return true;
    }

    Q_INVOKABLE bool originalCookies(QObject *profile, const QString &token) const {
        const auto found = cookies.constFind(profile);
        if (found == cookies.cend())
            return false;
        const QHash<QByteArray, QByteArray> expected{
            {"flpc", token.toUtf8()},
            {"locale",
             "{%22region%22:%22us%22%2C%22language%22:%22en%22%2C%22currency%22:%22USD%22}"},
            {"hide-region-bar", "true"},
            {"dashboardInPreForm", "true"},
            {"dashboardHeaderInPreForm", "true"}};
        for (auto it = expected.cbegin(); it != expected.cend(); ++it) {
            const auto cookie = found->constFind(it.key());
            if (cookie == found->cend() || cookie->value() != it.value() ||
                (cookie->domain() != QStringLiteral("formlabs.com") &&
                 cookie->domain() != QStringLiteral(".formlabs.com")) ||
                cookie->path() != QStringLiteral("/") || cookie->isSecure() ||
                cookie->isHttpOnly() || !cookie->isSessionCookie())
                return false;
        }
        return true;
    }

    Q_INVOKABLE bool mark(QObject *object) {
        auto *profile = qobject_cast<QQuickWebEngineProfile *>(object);
        if (!profile)
            return false;
        QNetworkCookie cookie{"morpfer-fixture-marker", "persistent-fixture"};
        cookie.setDomain(QStringLiteral("example.invalid"));
        cookie.setPath(QStringLiteral("/"));
        cookie.setExpirationDate(QDateTime::currentDateTimeUtc().addDays(1));
        profile->cookieStore()->setCookie(cookie);
        return true;
    }

    Q_INVOKABLE bool marked(QObject *profile) const {
        const auto found = cookies.constFind(profile);
        return found != cookies.cend() && found->contains("morpfer-fixture-marker");
    }

  private:
    static bool isManager(QObject *object) {
        return object && object->inherits("PreForm::WebDashboard::DashboardConnectionManager");
    }
    uintptr_t base = 0;
    std::vector<std::shared_ptr<QObject>> managers;
    QHash<QObject *, QHash<QByteArray, QNetworkCookie>> cookies;
};

class Plugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<DashboardFixture>(uri, 1, 0, "DashboardFixture");
    }
};

#include "fixture.moc"
