#include "meta_contract.hpp"
#include "native/sdk.hpp"
#include <QtCore/QCoreApplication>
#include <QtCore/QFile>
#include <QtCore/QJsonArray>
#include <QtCore/QJsonDocument>
#include <QtCore/QJsonObject>
#include <QtCore/QMetaEnum>
#include <QtCore/QMetaObject>
#include <QtCore/QSaveFile>
#include <QtCore/QSet>
#include <QtCore/QTimer>
#include <QtCore/QUuid>
#include <QtCore/QVariant>
#include <QtGui/QClipboard>
#include <QtGui/QGuiApplication>
#include <QtGui/QInputDevice>
#include <cstdio>
#include <memory>
#include <stdexcept>

namespace {
bool save(const QString &path, const QJsonObject &value) {
    QSaveFile file(path);
    if (!file.open(QIODevice::WriteOnly))
        return false;
    const auto bytes = QJsonDocument(value).toJson(QJsonDocument::Compact);
    return file.write(bytes) == bytes.size() && file.commit();
}
class HttpProjectFixture : public QObject {
    Q_OBJECT
  public:
    uintptr_t base;
    QObject *provider;
    QObject *history;
    QObject *server;
    int runningChanges = 0;
    int errorChanges = 0;
    bool lastStartResult = false;
    QString root;
    QTimer timer;
    int sequence = 0;

  public slots:
    void runningChanged() {
        ++runningChanges;
    }
    void errorChanged() {
        ++errorChanges;
    }

  public:
    bool start(int port) {
        bool result = false;
        int trigger = 0;
        void *args[]{&result, &port, &trigger};
        const int index = server->metaObject()->indexOfMethod("startServer(int,StartTrigger)");
        if (index < 0)
            throw std::runtime_error("HttpStartMethodMissing");
        QMetaObject::metacall(server, QMetaObject::InvokeMetaMethod, index, args);
        lastStartResult = result;
        return result;
    }
    void stop() {
        int trigger = 0;
        void *args[]{nullptr, &trigger};
        QMetaObject::metacall(server, QMetaObject::InvokeMetaMethod,
                              server->metaObject()->indexOfMethod("stopServer(StopTrigger)"), args);
    }
    QJsonObject state() const {
        using preform::sdk::function;
        using namespace preform;
        const auto *context = static_cast<const std::byte *>(
            function<const void *(*)(const void *)>(base, offsets::project_context)(provider));
        const auto *begin = *reinterpret_cast<const std::byte *const *>(context + 0x10);
        const auto *end = *reinterpret_cast<const std::byte *const *>(context + 0x18);
        QJsonArray volumes;
        for (const auto *value = begin; value != end; value += 0x550) {
            const auto &id =
                function<const QUuid &(*)(const void *)>(base, offsets::support_volume_id)(value);
            // BuildVolumeContext::scene returns the borrowed COW, whose data
            // pointer is its second word. No QML engine belongs to this copy.
            const auto *cow =
                function<const void *(*)(const void *)>(base, offsets::volume_scene)(value);
            const auto *core = static_cast<const void *const *>(cow)[1];
            QSet<QUuid> ids;
            function<void (*)(QSet<QUuid> *, const void *)>(base, offsets::scene_all_model_ids)(
                &ids, core);
            volumes.append(
                QJsonObject{{"id", id.toString(QUuid::WithoutBraces)}, {"models", ids.size()}});
        }
        return {{"sequence", sequence},
                {"volumes", volumes},
                {"active", provider->property("activeBuildVolumeIndex").toInt()},
                {"can_undo", history->property("canUndo").toBool()},
                {"can_redo", history->property("canRedo").toBool()},
                {"http",
                 QJsonObject{{"running", server->property("running").toBool()},
                             {"port", server->property("port").toInt()},
                             {"url", server->property("url").toString()},
                             {"error", server->property("lastStartError").toInt()},
                             {"error_text", server->property("lastStartErrorString").toString()},
                             {"started", lastStartResult},
                             {"running_changes", runningChanges},
                             {"error_changes", errorChanges},
                             {"clipboard", QGuiApplication::clipboard()->text()},
                             {"clipboard_available", QGuiApplication::platformName() != "wayland" ||
                                                         !QInputDevice::devices().isEmpty()}}}};
    }
    void poll() {
        QFile file(root + "/command.json");
        if (!file.open(QIODevice::ReadOnly))
            return;
        const auto command = QJsonDocument::fromJson(file.readAll()).object();
        const int next = command.value("sequence").toInt();
        if (next <= sequence)
            return;
        sequence = next;
        const auto operation = command.value("operation").toString();
        bool valid = true;
        if (operation == "undo" || operation == "redo")
            valid = QMetaObject::invokeMethod(history, operation.toLatin1().constData(),
                                              Qt::DirectConnection);
        else if (operation == "start")
            start(command.value("port").toInt());
        else if (operation == "stop")
            stop();
        else if (operation == "clipboard")
            valid = QMetaObject::invokeMethod(server, "copyUrlToClipboard", Qt::DirectConnection);
        else if (operation != "state" && operation != "quit")
            valid = false;
        if (!valid || !save(root + "/state.json", state())) {
            std::fputs("{\"event\":\"test_failure\",\"case\":\"http_project\",\"code\":"
                       "\"FixtureCommandFailed\"}\n",
                       stderr);
            QCoreApplication::exit(1);
        } else if (operation == "quit") {
            QCoreApplication::quit();
        }
    }
};
} // namespace
extern "C" void *preform_test_http_project_start(uintptr_t base, QObject *provider,
                                                 QObject *history, QObject *server,
                                                 const char *directory, int port) noexcept {
    try {
        auto fixture = std::make_unique<HttpProjectFixture>();
        fixture->base = base;
        fixture->provider = provider;
        fixture->history = history;
        fixture->root = QString::fromUtf8(directory);
        fixture->server = server;
        if (!QObject::connect(server, SIGNAL(runningChanged()), fixture.get(),
                              SLOT(runningChanged())) ||
            !QObject::connect(server, SIGNAL(lastStartErrorChanged()), fixture.get(),
                              SLOT(errorChanged())))
            return nullptr;
        const auto *meta = server->metaObject();
        auto contract = preform::test::metaContract(meta);
        QJsonArray enumerations;
        for (int index = meta->enumeratorOffset(); index < meta->enumeratorCount(); ++index) {
            const auto entry = meta->enumerator(index);
            QJsonObject values;
            for (int key = 0; key < entry.keyCount(); ++key)
                values[entry.key(key)] = entry.value(key);
            enumerations.append(QJsonObject{
                {"name", entry.name()}, {"scoped", entry.isScoped()}, {"values", values}});
        }
        contract["enums"] = enumerations;
        if (!save(fixture->root + "/contract.json", contract) || !fixture->start(port) ||
            !save(fixture->root + "/ready.json", {{"port", server->property("port").toInt()}}))
            return nullptr;
        QObject::connect(&fixture->timer, &QTimer::timeout,
                         [self = fixture.get()] { self->poll(); });
        fixture->timer.start(20);
        return fixture.release();
    } catch (...) {
        return nullptr;
    }
}
extern "C" void preform_test_http_project_stop(void *fixture) noexcept {
    delete static_cast<HttpProjectFixture *>(fixture);
}

#include "fixture.moc"
