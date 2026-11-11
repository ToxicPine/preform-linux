#include "http/values.hpp"
#include "project/command.hpp"
#include <QtCore/QCoreApplication>
#include <QtCore/QHash>
#include <QtCore/QMetaObject>
#include <QtCore/QPointer>
#include <QtCore/QThread>
#include <QtCore/QVariant>
#include <algorithm>
#include <cstdio>
#include <cstdlib>
#include <exception>
#include <stdexcept>
#include <type_traits>

namespace preform::http {
namespace {
using Command = PreForm::ProjectCommand;
using Runner = PreForm::ProjectCommandRunner;

template <typename Action> auto onGui(QObject *context, Action action) {
    using Value = std::invoke_result_t<Action>;
    if (QThread::currentThread() == context->thread())
        return action();
    std::exception_ptr failure;
    std::optional<std::conditional_t<std::is_void_v<Value>, bool, Value>> result;
    const bool delivered = QMetaObject::invokeMethod(
        context,
        [&] {
            try {
                if constexpr (std::is_void_v<Value>) {
                    action();
                    result.emplace(true);
                } else {
                    result.emplace(action());
                }
            } catch (...) {
                failure = std::current_exception();
            }
        },
        Qt::BlockingQueuedConnection);
    if (!delivered)
        throw std::runtime_error("NativeGuiDispatchFailed");
    if (failure)
        std::rethrow_exception(failure);
    if constexpr (!std::is_void_v<Value>)
        return std::move(*result);
}

template <typename Action> void queueGui(QObject *context, Action action) {
    if (!QMetaObject::invokeMethod(
            context,
            [action = std::move(action)]() mutable {
                try {
                    action();
                } catch (...) {
                    std::fputs("{\"event\":\"native_callback_failure\",\"code\":"
                               "\"HttpProjectCallbackFailed\"}\n",
                               stderr);
                    std::_Exit(1);
                }
            },
            Qt::QueuedConnection))
        throw std::runtime_error("NativeGuiDispatchFailed");
}

const void *project(const QObject *provider) {
    if (!provider)
        throw std::runtime_error("HttpProjectProviderDestroyed");
    return entry<const void *(*)(const void *)>(offsets::project_context)(provider);
}
const std::vector<BuildVolumeValue> &volumes(const void *context) {
    return *reinterpret_cast<const std::vector<BuildVolumeValue> *>(
        static_cast<const std::byte *>(context) + 0x10);
}
const QUuid &volumeId(const void *volume) {
    return entry<const QUuid &(*)(const void *)>(offsets::support_volume_id)(volume);
}
std::optional<size_t> volumeIndex(const void *context, const QUuid &id) {
    return entry<std::optional<size_t> (*)(const void *, const QUuid &)>(index_of_volume)(context,
                                                                                          id);
}
QObject *providerFromNotifier(void *notifier) {
    return reinterpret_cast<QObject *>(static_cast<std::byte *>(notifier) - 0x10);
}

// The desktop-only append command inserts the supplied context without changing
// the active volume. This mirrors Mac's command, absent from the server image.
class AppendVolumeCommand final : public Command {
    BuildVolumeValue value;

  public:
    explicit AppendVolumeCommand(BuildVolumeValue incoming) : value(std::move(incoming)) {}
    void run(void *scene, void *notifier) override {
        auto *provider = providerFromNotifier(notifier);
        const int index = int(volumes(project(provider)).size());
        entry<void (*)(void *, int, BuildVolumeValue)>(insert_volume)(scene, index, value);
        entry<void (*)(void *, int, int)>(offsets::notify_volumes_added)(provider, index, 1);
    }
    void undo(void *scene, void *notifier) override {
        if (const auto index =
                volumeIndex(project(providerFromNotifier(notifier)), volumeId(&value)))
            entry<void (*)(void *, void *, int)>(remove_and_notify)(scene, notifier, int(*index));
    }
    QString name() const override {
        return QCoreApplication::translate("UndoRedoMessages", "Add Build");
    }
};
class ImportVolumesCommand final : public Command {
    std::vector<std::unique_ptr<Command>> commands;

  public:
    explicit ImportVolumesCommand(std::vector<std::unique_ptr<Command>> incoming)
        : commands(std::move(incoming)) {}
    void run(void *scene, void *notifier) override {
        for (const auto &command : commands)
            command->run(scene, notifier);
    }
    void undo(void *scene, void *notifier) override {
        for (auto iterator = commands.rbegin(); iterator != commands.rend(); ++iterator)
            (*iterator)->undo(scene, notifier);
    }
    QString name() const override {
        return QCoreApplication::translate("QObject", "API: open project");
    }
};
std::unique_ptr<Command> replaceVolume(QUuid id, BuildVolumeValue value, QString label) {
    const auto release = [](void *storage) { ::operator delete(storage); };
    std::unique_ptr<void, decltype(release)> storage{::operator new(0x588), release};
    entry<void (*)(void *, QUuid, BuildVolumeValue, QString, int)>(construct_replace_volume)(
        storage.get(), id, std::move(value), std::move(label), 0);
    return std::unique_ptr<Command>{static_cast<Command *>(storage.release())};
}
Error apiError(uintptr_t factory) {
    return entry<Error (*)()>(factory)();
}
bool sameVolume(const BuildVolumeValue &left, const BuildVolumeValue &right) {
    // Mac compares scene COW identity, name, resolved settings and printer.
    // Both pinned volume layouts place the scene COW at +0x10 (data at +0x18).
    const auto scene = [](const BuildVolumeValue &value) {
        const void *result;
        std::memcpy(&result, value.payload.data() + 0x18, sizeof(result));
        return result;
    };
    if (scene(left) != scene(right))
        return false;
    const auto name = entry<const QString &(*)(const void *)>(volume_name);
    if (name(&left) != name(&right))
        return false;
    const auto settings = entry<const void *(*)(const void *)>(volume_settings);
    if (!entry<bool (*)(const void *, const void *)>(settings_equal)(settings(&left),
                                                                     settings(&right)))
        return false;
    const auto printer = entry<std::shared_ptr<QObject> (*)(const void *)>(offsets::volume_printer);
    return printer(&left).get() == printer(&right).get();
}
} // namespace

class DesktopProjects final : public QObject, public ProjectManager {
    Q_OBJECT
    QPointer<QObject> provider;
    QPointer<QObject> sceneManager;
    QPointer<Runner> history;
    size_t maximumVolumes;
    QHash<QUuid, size_t> generations;
    LeaseTable leases;

    const void *context() const {
        return project(provider);
    }
    void submit(std::unique_ptr<Command> command) {
        if (!history)
            throw std::runtime_error("HttpProjectHistoryDestroyed");
        history->submit(std::move(command));
    }
    size_t generation(const QUuid &id) {
        auto found = generations.find(id);
        if (found == generations.end())
            found = generations.insert(id, 1);
        return *found;
    }
    void checkout(const QUuid &id, LeaseTable::Deliver deliver) {
        queueGui(this, [this, id, deliver = std::move(deliver)] {
            const auto index = volumeIndex(context(), id);
            std::optional<BuildVolumeValue> volume;
            if (index)
                volume.emplace(&volumes(context())[*index]);
            deliver(std::move(volume), index ? generation(id) : 0);
        });
    }
    void commit(const QUuid &id, BuildVolumeValue value, size_t version, QString label) {
        queueGui(this,
                 [this, id, value = std::move(value), version, label = std::move(label)]() mutable {
                     const auto index = volumeIndex(context(), id);
                     if (!index || generation(id) != version ||
                         sameVolume(volumes(context())[*index], value))
                         return;
                     if (label.isEmpty())
                         label = QCoreApplication::translate("QObject", "API operation");
                     submit(replaceVolume(id, std::move(value), std::move(label)));
                 });
    }

  private slots:
    void volumeReplaced(int index) {
        const auto &current = volumes(context());
        if (index >= 0 && size_t(index) < current.size()) {
            const auto id = volumeId(&current[size_t(index)]);
            generations.insert(id, generation(id) + 1);
        }
    }

  public:
    DesktopProjects(QObject *info, QObject *scene, Runner *runner, size_t limit)
        : provider(info), sceneManager(scene), history(runner),
          maximumVolumes(std::max(size_t(1), limit)),
          leases([this](const QUuid &id,
                        LeaseTable::Deliver deliver) { checkout(id, std::move(deliver)); },
                 [this](const QUuid &id, BuildVolumeValue &&value, size_t version, QString label) {
                     commit(id, std::move(value), version, std::move(label));
                 }) {
        for (const auto &id : buildVolumeIds())
            leases.track(id);
        if (!QObject::connect(info, SIGNAL(buildVolumeReplaced(int)), this,
                              SLOT(volumeReplaced(int)), Qt::DirectConnection))
            throw std::runtime_error("HttpProjectGenerationConnectionFailed");
    }
    QUuid defaultBuildVolumeId() const override {
        return onGui(const_cast<DesktopProjects *>(this), [this] {
            const auto *current = context();
            entry<void (*)(void *)>(ensure_default_id)(const_cast<void *>(current));
            return *reinterpret_cast<const QUuid *>(static_cast<const std::byte *>(current) + 0x50);
        });
    }
    QUuid mostRecentBuildVolumeId() const override {
        return onGui(const_cast<DesktopProjects *>(this), [this] {
            const auto *current = context();
            const auto active = *static_cast<const std::optional<size_t> *>(current);
            return active ? volumeId(&volumes(current).at(*active))
                          : *reinterpret_cast<const QUuid *>(
                                static_cast<const std::byte *>(current) + 0x50);
        });
    }
    bool hasBuildVolume(const QUuid &id) const override {
        return onGui(const_cast<DesktopProjects *>(this),
                     [this, id] { return volumeIndex(context(), id).has_value(); });
    }
    Ids buildVolumeIds() const override {
        return onGui(const_cast<DesktopProjects *>(this), [this] {
            Ids ids;
            for (const auto &value : volumes(context()))
                ids.push_back(volumeId(&value));
            return ids;
        });
    }
    std::unique_ptr<QObject> acquire(const QUuid &id) override {
        onGui(this, [this, id] {
            if (volumeIndex(context(), id))
                leases.track(id);
            else
                leases.forget(id);
        });
        return leases.acquire(id);
    }
    std::unique_ptr<QObject> snapshot(const QUuid &id) override {
        return onGui(this, [this, id] {
            if (const auto index = volumeIndex(context(), id)) {
                auto value = CowValue::copyValue<BuildVolumeValue>(&volumes(context())[*index],
                                                                   volume_cow_vtable);
                return entry<std::unique_ptr<QObject> (*)(CowValue *)>(make_const_volume_task)(
                    &value);
            }
            auto error = apiError(unknown_volume_error);
            return entry<std::unique_ptr<QObject> (*)(Error *)>(make_error_volume_task)(&error);
        });
    }
    ApiResult<QUuid> addBuildVolume(BuildVolumeValue value) override {
        return onGui(this, [this, value = std::move(value)]() mutable -> ApiResult<QUuid> {
            if (volumes(context()).size() >= maximumVolumes)
                return ApiResult<QUuid>(apiError(volume_limit_error));
            entry<void (*)(const void *, void *)>(stamp_unique_id)(context(), &value);
            const auto id = volumeId(&value);
            submit(std::make_unique<AppendVolumeCommand>(std::move(value)));
            leases.track(id);
            return ApiResult<QUuid>(id);
        });
    }
    ApiResult<Ids> addBuildVolumes(std::vector<BuildVolumeValue> incoming,
                                   bool replacePristine) override {
        return onGui(
            this,
            [this, incoming = std::move(incoming), replacePristine]() mutable -> ApiResult<Ids> {
                const bool replace =
                    replacePristine && !incoming.empty() && !volumes(context()).empty() &&
                    entry<bool (*)(const void *)>(offsets::project_pristine)(context());
                if (volumes(context()).size() - size_t(replace) + incoming.size() > maximumVolumes)
                    return ApiResult<Ids>(apiError(volume_limit_error));
                Ids ids;
                std::vector<std::unique_ptr<Command>> commands;
                for (size_t index = 0; index < incoming.size(); ++index) {
                    auto &value = incoming[index];
                    if (index == 0 && replace) {
                        const auto id = defaultBuildVolumeId();
                        ids.push_back(id);
                        commands.push_back(replaceVolume(id, std::move(value), {}));
                    } else {
                        entry<void (*)(const void *, void *)>(stamp_unique_id)(context(), &value);
                        auto id = volumeId(&value);
                        while (std::find(ids.begin(), ids.end(), id) != ids.end()) {
                            id = QUuid::createUuid();
                            entry<void (*)(void *, const QUuid &)>(set_volume_id)(&value, id);
                        }
                        ids.push_back(id);
                        commands.push_back(std::make_unique<AppendVolumeCommand>(std::move(value)));
                    }
                }
                if (!commands.empty())
                    submit(std::make_unique<ImportVolumesCommand>(std::move(commands)));
                for (const auto &id : ids)
                    leases.track(id);
                return ApiResult<Ids>(std::move(ids));
            });
    }
    void removeBuildVolume(const QUuid &id) override {
        onGui(this, [this, id] {
            if (const auto index = volumeIndex(context(), id)) {
                entry<void (*)(void *, int)>(offsets::command_remove_volume)(history.data(),
                                                                             int(*index));
                leases.forget(id);
            }
        });
    }
    CowValue projectSnapshot() const override {
        return onGui(const_cast<DesktopProjects *>(this), [this] {
            return CowValue::copyValue<ProjectValue>(context(), project_cow_vtable);
        });
    }
    void setProjectName(QString name) override {
        onGui(this, [this, name = std::move(name)] {
            if (!sceneManager || !provider)
                throw std::runtime_error("HttpProjectServicesDestroyed");
            entry<void (*)(void *, const QString &)>(set_project_name)(sceneManager.data(), name);
            entry<void (*)(void *)>(offsets::notify_project_data)(provider.data());
        });
    }
};
} // namespace preform::http

extern "C" int
preform_http_projects_create(uintptr_t base, QObject *provider, QObject *scene, QObject *history,
                             size_t maximum,
                             std::shared_ptr<preform::http::ProjectManager> *result) noexcept {
    if (!base || !provider || !scene || !history || !result ||
        !provider->inherits("PreForm::ProjectInfoProvider") ||
        !scene->inherits("PreForm::SceneManager") ||
        !history->inherits("PreForm::ProjectCommandRunner") ||
        provider->thread() != QThread::currentThread() || history->thread() != provider->thread() ||
        scene->thread() != provider->thread())
        return -1;
    try {
        if (!preform::http::imageBase)
            preform::http::imageBase = base;
        else if (preform::http::imageBase != base)
            return -1;
        auto owner = std::shared_ptr<preform::http::DesktopProjects>{
            new preform::http::DesktopProjects(
                provider, scene, static_cast<PreForm::ProjectCommandRunner *>(history), maximum),
            [](preform::http::DesktopProjects *object) {
                if (QThread::currentThread() == object->thread())
                    delete object;
                else
                    object->deleteLater();
            }};
        *result = std::move(owner);
        return 1;
    } catch (...) {
        return -1;
    }
}
#include "project.moc"
