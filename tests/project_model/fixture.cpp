#include "meta_contract.hpp"
#include "server_registry.hpp"
#include <QtCore/QAbstractItemModel>
#include <QtCore/QPersistentModelIndex>
#include <QtCore/QPointer>
#include <QtCore/QRegularExpression>
#include <QtCore/QSet>
#include <QtCore/QSortFilterProxyModel>
#include <QtCore/QUuid>
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>
#include <cstring>
#include <dlfcn.h>
#include <memory>
#include <stdexcept>

struct ForwardedCommand {
    virtual ~ForwardedCommand() = default;
};
// Exercise the configured runner property while the real history owns and
// executes every command. QObject's two added runner slots are 0x60/0x68.
class ForwardingRunner : public QObject {
    QPointer<QObject> target;
    const QMetaObject *base;
    uintptr_t slot(size_t index) const {
        if (!target)
            throw std::runtime_error("MissingForwardedRunner");
        const uintptr_t *table;
        std::memcpy(&table, target.data(), sizeof(table));
        return table[index];
    }

  public:
    int owning = 0, oneOff = 0;
    ForwardingRunner(QObject *owner, QObject *runner)
        : QObject(owner), target(runner), base(runner->metaObject()->superClass()) {}
    const QMetaObject *metaObject() const override {
        return base;
    }
    void *qt_metacast(const char *name) override {
        return qstrcmp(name, "PreForm::ProjectCommandRunner") == 0 ? this
                                                                   : QObject::qt_metacast(name);
    }
    virtual void submit(std::unique_ptr<ForwardedCommand> command) {
        ++owning;
        using Submit = void (*)(QObject *, std::unique_ptr<ForwardedCommand>);
        reinterpret_cast<Submit>(slot(12))(target, std::move(command));
    }
    virtual void execute(const ForwardedCommand &command) {
        ++oneOff;
        using Execute = void (*)(QObject *, const ForwardedCommand &);
        reinterpret_cast<Execute>(slot(13))(target, command);
    }
};

class NameFilter : public QSortFilterProxyModel {
  public:
    using QSortFilterProxyModel::QSortFilterProxyModel;
    bool filterAcceptsRow(int row, const QModelIndex &parent) const override {
        const auto *object =
            sourceModel()->data(sourceModel()->index(row, 0, parent), 258).value<QObject *>();
        return object && object->property("name").toString().contains(filterRegularExpression());
    }
};

class ProjectModelFixture : public QObject {
    Q_OBJECT
    QList<QPersistentModelIndex> retained;
    QPointer<QAbstractItemModel> observed;
    int insertions = 0, removals = 0, moves = 0, changes = 0, resets = 0;

    QString validate(const QAbstractItemModel *model, const QModelIndex &parent, int depth) {
        if (depth > 32 || model->columnCount(parent) != 1)
            return QStringLiteral("columns_or_depth");
        const auto count = model->rowCount(parent);
        if (count < 0 || model->index(-1, 0, parent).isValid() ||
            model->index(count, 0, parent).isValid() || model->index(0, 1, parent).isValid())
            return QStringLiteral("index_bounds");
        void *parentPointer = nullptr;
        for (int row = 0; row < count; ++row) {
            const auto index = model->index(row, 0, parent);
            if (!index.isValid() || index.model() != model || index.row() != row ||
                index.column() != 0 || index.parent() != parent ||
                !model->checkIndex(index, QAbstractItemModel::CheckIndexOption::IndexIsValid))
                return QStringLiteral("index_identity");
            if ((parent.isValid() && !index.internalPointer()) ||
                (!parent.isValid() && index.internalPointer()) ||
                (row && index.internalPointer() != parentPointer))
                return QStringLiteral("parent_pointer");
            parentPointer = index.internalPointer();
            const auto kind = model->data(index, 257).toInt();
            const auto value = model->data(index, 258);
            const auto *object = value.value<QObject *>();
            const char *name = kind == 0   ? "PreForm::UI::BuildVolumeDisplayData"
                               : kind == 1 ? "PreForm::UI::SceneItemDisplayData"
                                           : "PreForm::UI::MeshEditDisplayData";
            if (kind < 0 || kind > 2 || value.metaType() != QMetaType::fromType<QObject *>() ||
                !object || !object->inherits(name) || model->data(index, 0).isValid() ||
                int(model->flags(index)) != (kind == 2 ? 0x21 : 0x2d) ||
                (!parent.isValid() && kind != 0))
                return QStringLiteral("row_contract");
            const auto error = validate(model, index, depth + 1);
            if (!error.isEmpty())
                return error;
        }
        return {};
    }

  public:
    using QObject::QObject;
    Q_INVOKABLE QVariant uuid(const QString &text) const {
        return QUuid{text};
    }
    Q_INVOKABLE QObject *forwardRunner(QObject *runner) {
        if (!runner || !runner->inherits("PreForm::ProjectCommandRunner") ||
            qstrcmp(runner->metaObject()->superClass()->className(),
                    "PreForm::ProjectCommandRunner") != 0)
            return nullptr;
        return new ForwardingRunner(this, runner);
    }
    Q_INVOKABLE QVariantMap runnerCounts(QObject *object) const {
        const auto *runner = dynamic_cast<ForwardingRunner *>(object);
        return runner ? QVariantMap{{"owning", runner->owning}, {"oneOff", runner->oneOff}}
                      : QVariantMap{};
    }
    Q_INVOKABLE bool group(QObject *runner, QObject *provider, const QVariantList &values,
                           const QString &name) {
        if (!runner || !provider || !runner->inherits("PreForm::ProjectCommandRunner") ||
            !provider->inherits("PreForm::ProjectInfoProvider"))
            return false;
        Dl_info library{};
        if (!dladdr(reinterpret_cast<const void *>(provider->metaObject()->d.static_metacall),
                    &library))
            return false;
        try {
            QSet<QUuid> ids;
            for (const auto &value : values) {
                if (value.metaType() != QMetaType::fromType<QUuid>())
                    return false;
                ids.insert(value.toUuid());
            }
            using Group = void (*)(QObject *, QObject *, const QSet<QUuid> &, const QString &);
            reinterpret_cast<Group>(reinterpret_cast<uintptr_t>(library.dli_fbase) +
                                    preform::offsets::project_group_models)(runner, provider, ids,
                                                                            name);
            return true;
        } catch (...) {
            return false;
        }
    }
    Q_INVOKABLE QObject *filter(QObject *object, const QString &text) {
        auto *model = qobject_cast<QAbstractItemModel *>(object);
        if (!model)
            return nullptr;
        auto *proxy = new NameFilter(this);
        proxy->setSourceModel(model);
        proxy->setFilterRole(258);
        proxy->setRecursiveFilteringEnabled(true);
        proxy->setFilterRegularExpression(text);
        return proxy;
    }
    Q_INVOKABLE QString check(QObject *object) {
        auto *model = qobject_cast<QAbstractItemModel *>(object);
        if (!model || !object->inherits("PreForm::UI::ProjectItemModel") ||
            qstrcmp(object->metaObject()->superClass()->className(), "QAbstractItemModel") != 0)
            return QStringLiteral("model_base");
        if (model->roleNames() != QHash<int, QByteArray>{{257, "itemType"}, {258, "displayData"}} ||
            model->flags(QModelIndex{}) != Qt::NoItemFlags ||
            model->data(QModelIndex{}, 258).isValid())
            return QStringLiteral("model_roles");
        // The original explicitly rejects setData; Qt's inherited default
        // must retain that behavior even for a valid row and the edit role.
        if (model->rowCount() &&
            model->setData(model->index(0, 0), QStringLiteral("ignored"), Qt::EditRole))
            return QStringLiteral("model_read_only");
        for (const auto *signature :
             {"openEdit(QModelIndex)", "beginItemMove(QModelIndex)", "endItemMove(QModelIndex)"}) {
            const int index = object->metaObject()->indexOfMethod(signature);
            if (index < 0)
                return QStringLiteral("move_method_missing");
            const auto method = object->metaObject()->method(index);
            const auto parameter = QByteArray{signature}.startsWith("begin") ? "source"
                                   : QByteArray{signature}.startsWith("end") ? "destination"
                                                                             : "index";
            if (method.access() != QMetaMethod::Public ||
                method.methodType() != QMetaMethod::Method || method.isConst() ||
                method.returnMetaType() != QMetaType::fromType<void>() ||
                method.parameterNames() != QList<QByteArray>{parameter})
                return QStringLiteral("move_method_contract");
        }
        for (const auto *name : {"projectInfoProvider", "commandRunner"}) {
            const auto property =
                object->metaObject()->property(object->metaObject()->indexOfProperty(name));
            if (!property.isRequired() || !property.isWritable() || property.hasNotifySignal())
                return QStringLiteral("required_service");
        }
        const auto error = validate(model, {}, 0);
        return error.isEmpty() ? QStringLiteral("ok") : error;
    }
    Q_INVOKABLE bool removeRows(QObject *object, const QModelIndex &parent, int row, int count) {
        auto *model = qobject_cast<QAbstractItemModel *>(object);
        return model && model->removeRows(row, count, parent);
    }
    Q_INVOKABLE QModelIndex at(QObject *object, const QVariantList &path) {
        const auto *model = qobject_cast<QAbstractItemModel *>(object);
        if (!model)
            return {};
        QModelIndex result;
        for (const auto &row : path) {
            result = model->index(row.toInt(), 0, result);
            if (!result.isValid())
                break;
        }
        return result;
    }
    Q_INVOKABLE int hold(const QModelIndex &index) {
        retained.append(QPersistentModelIndex{index});
        return int(retained.size() - 1);
    }
    Q_INVOKABLE QModelIndex held(int index) {
        return index >= 0 && index < retained.size() ? QModelIndex{retained.at(index)}
                                                     : QModelIndex{};
    }
    Q_INVOKABLE void observe(QObject *object) {
        if (observed)
            QObject::disconnect(observed, nullptr, this, nullptr);
        observed = qobject_cast<QAbstractItemModel *>(object);
        insertions = removals = moves = changes = resets = 0;
        if (!observed)
            return;
        connect(observed, &QAbstractItemModel::rowsInserted, this, [this] { ++insertions; });
        connect(observed, &QAbstractItemModel::rowsRemoved, this, [this] { ++removals; });
        connect(observed, &QAbstractItemModel::rowsMoved, this, [this] { ++moves; });
        connect(observed, &QAbstractItemModel::dataChanged, this, [this] { ++changes; });
        connect(observed, &QAbstractItemModel::modelReset, this, [this] { ++resets; });
    }
    Q_INVOKABLE QVariantMap events() const {
        return {{"insertions", insertions},
                {"removals", removals},
                {"moves", moves},
                {"changes", changes},
                {"resets", resets}};
    }
};
class NativeProjectModelPlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<ProjectModelFixture>(uri, 1, 0, "ProjectModelFixture");
    }
};
#include "fixture.moc"
