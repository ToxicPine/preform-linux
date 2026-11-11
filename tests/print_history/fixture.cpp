#include "meta_contract.hpp"
#include "server_registry.hpp"
#include <QtCore/QAbstractItemModel>
#include <QtCore/QJsonArray>
#include <QtCore/QJsonDocument>
#include <QtCore/QJsonObject>
#include <QtCore/QLocale>
#include <QtCore/QPointer>
#include <QtQml/QQmlEngine>
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>
#include <cstdint>
#include <dlfcn.h>
#include <memory>
#include <vector>

class HistoryFixture : public QObject {
    Q_OBJECT
  public:
    explicit HistoryFixture(QObject *parent = nullptr) : QObject(parent) {}
    Q_INVOKABLE void setLocale(const QString &name) {
        QLocale::setDefault(QLocale{name});
    }
    Q_INVOKABLE bool save(QObject *object, const QUrl &url) {
        return object && preform::test::writeContract(preform::test::metaContract(object), url);
    }
    Q_INVOKABLE bool saveValue(const QVariant &value, const QUrl &url) {
        const auto *meta = value.metaType().metaObject();
        if (!meta)
            return false;
        auto contract = preform::test::metaContract(meta);
        contract["size"] = int(value.metaType().sizeOf());
        contract["meta_flags"] = int(meta->d.data[12]);
        return preform::test::writeContract(contract, url);
    }
    Q_INVOKABLE bool saveStatus(const QVariant &value, const QUrl &url) {
        const auto *meta = value.metaType().metaObject();
        if (meta) {
            const int property = meta->indexOfProperty("printStatus");
            meta = property >= 0 ? meta->property(property).metaType().metaObject() : nullptr;
        }
        if (!meta)
            return false;
        auto contract = preform::test::metaContract(meta);
        QJsonArray enums;
        for (int i = meta->enumeratorOffset(); i < meta->enumeratorCount(); ++i) {
            const auto enumeration = meta->enumerator(i);
            QJsonObject values;
            for (int j = 0; j < enumeration.keyCount(); ++j)
                values[enumeration.key(j)] = enumeration.value(j);
            enums.append(
                QJsonObject{{"name", enumeration.name()},
                            {"flags", int(enumeration.isFlag()) + 2 * int(enumeration.isScoped())},
                            {"values", values}});
        }
        contract["enums"] = enums;
        contract["type"] =
            value.metaType()
                .metaObject()
                ->property(value.metaType().metaObject()->indexOfProperty("printStatus"))
                .metaType()
                .name();
        return preform::test::writeContract(contract, url);
    }
    Q_INVOKABLE bool feed(QObject *manager, const QVariantList &rows) {
        const auto array = QJsonArray::fromVariantList(rows);
        return manager && QMetaObject::invokeMethod(manager, "receivedPrintHistory",
                                                    Qt::DirectConnection, Q_ARG(QJsonArray, array));
    }
    Q_INVOKABLE bool reply(QObject *manager, const QVariantMap &fields) {
        const auto object = QJsonObject::fromVariantMap(fields);
        return manager &&
               QMetaObject::invokeMethod(manager, "voteForPrintReply", Qt::DirectConnection,
                                         Q_ARG(QJsonObject, object));
    }
    Q_INVOKABLE int count(QObject *object) {
        const auto *model = qobject_cast<QAbstractItemModel *>(object);
        return model ? model->rowCount() : -1;
    }
    Q_INVOKABLE QVariant row(QObject *object, int row, int role = 257) {
        const auto *model = qobject_cast<QAbstractItemModel *>(object);
        return model ? model->data(model->index(row, 0), role) : QVariant{};
    }
    Q_INVOKABLE QVariantMap roles(QObject *object) {
        const auto *model = qobject_cast<QAbstractItemModel *>(object);
        QVariantMap values;
        if (!model)
            return values;
        const auto roles = model->roleNames();
        for (auto it = roles.cbegin(); it != roles.cend(); ++it)
            values[QString::number(it.key())] = QString::fromUtf8(it.value());
        return values;
    }
    Q_INVOKABLE void observe(QObject *object) {
        for (const auto &connection : connections)
            QObject::disconnect(connection);
        connections.clear();
        events.clear();
        auto *model = qobject_cast<QAbstractItemModel *>(object);
        if (!model)
            return;
        const auto recordRows = [this](const char *event, int first, int last) {
            events.append(QVariantMap{{"event", event}, {"first", first}, {"last", last}});
        };
        connections.push_back(
            QObject::connect(model, &QAbstractItemModel::rowsInserted, this,
                             [recordRows](const QModelIndex &, int first, int last) {
                                 recordRows("insert", first, last);
                             }));
        connections.push_back(
            QObject::connect(model, &QAbstractItemModel::rowsRemoved, this,
                             [recordRows](const QModelIndex &, int first, int last) {
                                 recordRows("remove", first, last);
                             }));
        connections.push_back(QObject::connect(
            model, &QAbstractItemModel::dataChanged, this,
            [this](const QModelIndex &first, const QModelIndex &last, const QList<int> &roles) {
                QVariantList changed;
                for (const auto role : roles)
                    changed.append(role);
                events.append(QVariantMap{{"event", "data"},
                                          {"first", first.row()},
                                          {"last", last.row()},
                                          {"roles", changed}});
            }));
    }
    Q_INVOKABLE QVariantList changes() const {
        return events;
    }
    Q_INVOKABLE void clearChanges() {
        events.clear();
    }
    Q_INVOKABLE bool historyEnabled(QObject *manager) const {
        if (!manager || !manager->inherits("PreForm::WebDashboard::DashboardConnectionManager"))
            return false;
        // Pinned setPrintHistoryEnabled reads/writes its bool at QObject+0xa8.
        return *(reinterpret_cast<const unsigned char *>(manager) + 0xa8) != 0;
    }
    Q_INVOKABLE bool routeLocally(QObject *reference, const QUrl &root) noexcept {
        if (!reference ||
            !reference->inherits("PreForm::WebDashboard::DashboardConnectionManager") ||
            root.scheme() != QStringLiteral("http") || root.host() != QStringLiteral("127.0.0.1"))
            return false;
        try {
            Dl_info info{};
            if (!dladdr(reinterpret_cast<const void *>(reference->metaObject()->d.static_metacall),
                        &info))
                return false;
            const auto base = reinterpret_cast<uintptr_t>(info.dli_fbase);
            using Get = QString (*)();
            const auto get = reinterpret_cast<Get>(base + preform::offsets::history_api_root);
            (void)get(); // Construct the SDK's memoized QString before assignment.
            // This server build compiles out environment overrides. Route its
            // isolated test process through the original endpoint cache instead.
            *reinterpret_cast<QString *>(base + preform::offsets::history_api_root_cache) =
                root.toString();
            return get() == root.toString();
        } catch (...) {
            return false;
        }
    }
    Q_INVOKABLE QObject *manager(QObject *reference) noexcept {
        if (!reference || !reference->inherits("PreForm::WebDashboard::DashboardConnectionManager"))
            return nullptr;
        try {
            Dl_info info{};
            if (!dladdr(reinterpret_cast<const void *>(reference->metaObject()->d.static_metacall),
                        &info))
                return nullptr;
            const auto base = reinterpret_cast<uintptr_t>(info.dli_fbase);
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
    Q_INVOKABLE bool releaseManager(QObject *manager) {
        const QPointer<QObject> weak{manager};
        for (auto it = managers.begin(); it != managers.end(); ++it) {
            if (it->get() == manager) {
                managers.erase(it);
                return weak.isNull();
            }
        }
        return false;
    }
    Q_INVOKABLE bool openPopup(QObject *root) {
        if (!root)
            return false;
        for (auto *child : root->findChildren<QObject *>())
            if (child->inherits("QQuickPopup") && !child->inherits("QQuickToolTip"))
                return QMetaObject::invokeMethod(child, "open", Qt::DirectConnection);
        return false;
    }
    Q_INVOKABLE bool popupOpened(QObject *root) {
        if (!root)
            return false;
        for (auto *child : root->findChildren<QObject *>())
            if (child->inherits("QQuickPopup") && !child->inherits("QQuickToolTip") &&
                child->property("opened").toBool())
                return true;
        return false;
    }
    Q_INVOKABLE int listCount(QObject *root) {
        if (root)
            for (auto *child : root->findChildren<QObject *>()) {
                if (!child->inherits("QQuickListView"))
                    continue;
                const auto *section = child->property("section").value<QObject *>();
                if (section &&
                    section->property("property").toString() == QStringLiteral("sectionModel"))
                    return child->property("count").toInt();
            }
        return -1;
    }
    Q_INVOKABLE bool clickVote(QObject *root, bool up) {
        if (!root)
            return false;
        const auto suffix =
            up ? QStringLiteral("voting-thumbs-up") : QStringLiteral("voting-thumbs-down");
        for (auto *child : root->findChildren<QObject *>())
            if (child->property("iconSource").toString().contains(suffix) &&
                child->property("enabled").toBool())
                return QMetaObject::invokeMethod(child, "clicked", Qt::DirectConnection);
        return false;
    }
    Q_INVOKABLE void disposeObject(QObject *object) {
        delete object;
    }

  private:
    QVariantList events;
    std::vector<QMetaObject::Connection> connections;
    std::vector<std::shared_ptr<QObject>> managers;
};
class NativeHistoryPlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<HistoryFixture>(uri, 1, 0, "HistoryFixture");
    }
};
#include "fixture.moc"
