#include "http/values.hpp"
#include "native/bridge.hpp"
#include <QtCore/QEventLoop>
#include <QtNetwork/QHostAddress>
#include <QtNetwork/QTcpServer>
#include <map>

namespace {
// Pinned HttpServerConfig: enum-keyed status map, not QString-keyed nodes.
enum class HttpStatus : int {};
struct HttpConfig {
    QHostAddress host{QHostAddress::LocalHost};
    quint16 port = 0;
    int limits[7] = {100, 100, 16384, 104857600, 20, 5, 600};
    QString contentType = QStringLiteral("application/octet-stream");
    QString encoding = QStringLiteral("utf-8");
    int logging = 5;
    QString sslKey;
    QString sslCertificate;
    QString sslPassword;
    std::map<HttpStatus, QString> statusDescriptions;
    int cacheLifetime = 86400;
};
static_assert(sizeof(HttpConfig) == 0xe0 && alignof(HttpConfig) == 8);
bool configLayout(const HttpConfig &config) {
    // QHostAddress/QString/map make this a non-standard-layout type. Check
    // actual member addresses instead of using conditionally defined offsetof.
    const auto start = reinterpret_cast<uintptr_t>(&config);
    const auto at = [start](const auto &member, uintptr_t offset) {
        return reinterpret_cast<uintptr_t>(&member) - start == offset;
    };
    return at(config.limits, 0xc) && at(config.contentType, 0x28) && at(config.encoding, 0x40) &&
           at(config.logging, 0x58) && at(config.sslKey, 0x60) && at(config.sslCertificate, 0x78) &&
           at(config.sslPassword, 0x90) && at(config.statusDescriptions, 0xa8) &&
           at(config.cacheLifetime, 0xd8);
}

struct HttpTransport {
    uintptr_t base;
    std::unique_ptr<QObject> handler;
    std::unique_ptr<QObject> server;
    ~HttpTransport() {
        if (server) {
            preform::sdk::function<void (*)(void *)>(base,
                                                     preform::http::close_server)(server.get());
            disconnectConnections();
            finishRequests();
        }
        // Server must stop and release workers before their handler/store.
        server.reset();
        handler.reset();
    }
    void disconnectConnections() {
        // Pinned HttpServer stores vector<HttpConnection*> at +0x100. Closing
        // an active connection's socket emits disconnected(), whose server
        // slot erases that vector while the native destructor iterates it.
        // Disconnect these cleanup hooks before the server owns their teardown.
        auto **begin =
            *reinterpret_cast<QObject ***>(reinterpret_cast<std::byte *>(server.get()) + 0x100);
        auto **end =
            *reinterpret_cast<QObject ***>(reinterpret_cast<std::byte *>(server.get()) + 0x108);
        for (auto **entry = begin; entry != end; ++entry) {
            if (!*entry)
                continue;
            QObject::disconnect(*entry, nullptr, server.get(), nullptr);
        }
    }
    void finishRequests() {
        // Each connection retains accepted requests in its GNU unordered_map
        // at +0xa0 (element count +0xb8). Promise callbacks borrow their
        // responses, so keep the handler and connections alive until this map
        // drains. Qt dispatch must continue for desktop leases and completions.
        const auto pending = [this] {
            auto **begin =
                *reinterpret_cast<QObject ***>(reinterpret_cast<std::byte *>(server.get()) + 0x100);
            auto **end =
                *reinterpret_cast<QObject ***>(reinterpret_cast<std::byte *>(server.get()) + 0x108);
            for (auto **entry = begin; entry != end; ++entry) {
                if (*entry && *reinterpret_cast<const size_t *>(
                                  reinterpret_cast<const std::byte *>(*entry) + 0xb8))
                    return true;
            }
            return false;
        };
        QEventLoop events;
        while (pending())
            events.processEvents(QEventLoop::ExcludeUserInputEvents |
                                 QEventLoop::WaitForMoreEvents);
    }
};
} // namespace

extern "C" void *
preform_http_transport_open(uintptr_t base, const std::shared_ptr<void> *api,
                            const std::shared_ptr<preform::http::ProjectManager> *projects,
                            quint16 port, QObject **tcp) noexcept {
    if (!base || !api || !*api || !projects || !*projects || !tcp)
        return nullptr;
    try {
        using namespace preform;
        auto transport = std::make_unique<HttpTransport>();
        transport->base = base;
        std::shared_ptr<void> executor;
        sdk::function<void (*)(void *, const void *)>(base, http::make_executor)(&executor,
                                                                                 projects);
        if (!executor)
            return nullptr;
        transport->handler = bridge::nativeObject(0xb8, [&](void *storage) {
            auto ownedApi = *api;
            auto ownedProjects = *projects;
            auto ownedExecutor = executor;
            sdk::function<void (*)(void *, void *, void *, void *)>(base, http::construct_handler)(
                storage, &ownedApi, &ownedProjects, &ownedExecutor);
        });
        HttpConfig config;
        if (!configLayout(config))
            return nullptr;
        config.port = port;
        transport->server = bridge::nativeObject(0x118, [&](void *storage) {
            sdk::function<void (*)(void *, const void *, QObject *, QObject *)>(
                base, http::construct_server)(storage, &config, transport->handler.get(), nullptr);
        });
        auto *server = qobject_cast<QTcpServer *>(transport->server.get());
        if (!server || !server->inherits("HttpServer") ||
            !transport->handler->inherits("HttpRequestHandler"))
            return nullptr;
        sdk::function<bool (*)(void *)>(base, http::listen_server)(server);
        *tcp = server;
        return transport.release();
    } catch (...) {
        return nullptr;
    }
}
extern "C" void preform_http_transport_close(void *transport) noexcept {
    delete static_cast<HttpTransport *>(transport);
}
