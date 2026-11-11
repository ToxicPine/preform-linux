#include "native/sdk.hpp"
#include "project/supports.hpp"
#include "project/volumes.hpp"
#include "server_registry.hpp"
#include <QtCore/QDebug>
#include <QtCore/QMap>
#include <QtCore/QObject>
#include <QtCore/QPointer>
#include <QtCore/QUrl>
#include <QtCore/QUuid>
#include <QtCore/QVariantMap>
#include <QtGui/QImage>
#include <algorithm>
#include <array>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <exception>
#include <limits>
#include <memory>
#include <optional>
#include <stdexcept>
#include <string>
#include <vector>

namespace PreForm::Core {
class Supports;
}

// The pinned native factories return owning pointer wrappers and accept C++
// containers by value. Keep that template ABI and exception boundary in C++.
// QObject is at offset zero in the native task and handle hierarchies, and
// its virtual destructor dispatches to the actual native type.
using MakeHandle = std::unique_ptr<QObject> (*)(std::shared_ptr<QObject>);
static_assert(sizeof(std::unique_ptr<QObject>) == sizeof(void *));
static_assert(sizeof(std::shared_ptr<QObject>) == 2 * sizeof(void *));

struct ProjectLoadFunctions {
    const void *makeTask;
    const void *makeHandle;
    const void *setProject;
    const void *refreshActiveScene;
    const void *errorMessage;
    const void *taskVtable;
    const void *rawTaskVtable;
    const void *importVolumes;
    const void *readerMessages;
    const void *destroyReaderMessages;
    const void *activeProfile;
    const void *assignProfile;
    const void *jsonFromMap;
    const void *assignJsonObject;
    const void *destroyJson;
    const void *parseProfile;
    const void *copyProfile;
    const void *destroyProfile;
    const void *destroyError;
    const void *profileMetadata;
    const void *loadContext;
    const void *destroyContext;
    const void *importModels;
    const void *volumeScene;
    const void *volumeSetScene;
    const void *constructSceneCow;
    const void *destroySceneCow;
    const void *constructQmlScene;
    const void *sceneWithSupports;
    const void *destroyScene;
    const void *sceneHasModel;
    const void *copySceneCow;
    const void *copyVolume;
    const void *destroyVolume;
    const void *volumeSetPrintSetting;
    const void *volumeResolvedPrintSettings;
    const void *materialSupportKnobs;
    const void *materialSupportsDiffer;
    const void *mergeModels;
};

namespace {
ProjectLoadFunctions projectLoadFunctions(uintptr_t base) {
    ProjectLoadFunctions f{};
    f.makeTask = preform::sdk::address(base, preform::offsets::make_load_project_task);
    f.makeHandle = preform::sdk::address(base, preform::offsets::make_task_handle);
    f.setProject = preform::sdk::address(base, preform::offsets::set_project);
    f.refreshActiveScene = preform::sdk::address(base, preform::offsets::refresh_active_scene);
    f.errorMessage = preform::sdk::address(base, preform::offsets::task_error_message);
    f.taskVtable = preform::sdk::vtable(base, preform::offsets::load_project_task_vtable);
    f.rawTaskVtable = preform::sdk::vtable(base, preform::offsets::raw_form_task_vtable);
    f.importVolumes = preform::sdk::address(base, preform::offsets::command_import_volumes);
    f.readerMessages = preform::sdk::address(base, preform::offsets::form_reader_messages);
    f.destroyReaderMessages =
        preform::sdk::address(base, preform::offsets::destroy_form_reader_messages);
    f.activeProfile = preform::sdk::address(base, preform::offsets::active_print_setting);
    f.assignProfile = preform::sdk::address(base, preform::offsets::assign_print_setting);
    f.jsonFromMap = preform::sdk::address(base, preform::offsets::json_from_variant_map);
    f.assignJsonObject = preform::sdk::address(base, preform::offsets::assign_json_object);
    f.destroyJson = preform::sdk::address(base, preform::offsets::destroy_json_value);
    f.parseProfile = preform::sdk::address(base, preform::offsets::load_fps_json_print_setting);
    f.copyProfile = preform::sdk::address(base, preform::offsets::copy_print_setting);
    f.destroyProfile = preform::sdk::address(base, preform::offsets::destroy_print_setting);
    f.destroyError = preform::sdk::address(base, preform::offsets::destroy_task_error);
    f.profileMetadata = preform::sdk::address(base, preform::offsets::print_setting_metadata);
    f.loadContext = preform::sdk::address(base, preform::offsets::load_storable_project);
    f.destroyContext = preform::sdk::address(base, preform::offsets::destroy_project_context);
    f.importModels = preform::sdk::address(base, preform::offsets::command_import_models);
    f.volumeScene = preform::sdk::address(base, preform::offsets::volume_scene);
    f.volumeSetScene = preform::sdk::address(base, preform::offsets::volume_set_scene);
    f.constructSceneCow = preform::sdk::address(base, preform::offsets::construct_scene_cow);
    f.destroySceneCow = preform::sdk::address(base, preform::offsets::destroy_scene_cow);
    f.constructQmlScene = preform::sdk::address(base, preform::offsets::construct_qml_scene);
    f.sceneWithSupports = preform::sdk::address(base, preform::offsets::scene_with_supports);
    f.destroyScene = preform::sdk::address(base, preform::offsets::destroy_core_scene);
    f.sceneHasModel = preform::sdk::address(base, preform::offsets::scene_has_model);
    f.copySceneCow = preform::sdk::address(base, preform::offsets::copy_scene_cow);
    f.copyVolume = preform::sdk::address(base, preform::offsets::copy_build_volume);
    f.destroyVolume = preform::sdk::address(base, preform::offsets::destroy_build_volume);
    f.volumeSetPrintSetting =
        preform::sdk::address(base, preform::offsets::volume_set_print_setting);
    f.volumeResolvedPrintSettings =
        preform::sdk::address(base, preform::offsets::volume_resolved_print_settings);
    f.materialSupportKnobs = preform::sdk::address(base, preform::offsets::material_support_knobs);
    f.materialSupportsDiffer =
        preform::sdk::address(base, preform::offsets::material_supports_differ);
    f.mergeModels = preform::sdk::address(base, preform::offsets::merge_project_models);
    return f;
}
} // namespace

namespace {
using namespace preform::project;
using DestroyNative = void (*)(void *);

struct SceneSnapshot {
    QPointer<QObject> object;
    size_t volume;
};

struct PreparedModels {
    alignas(8) std::array<std::byte, projectSize> project;
    DestroyNative destroy = nullptr;
    std::vector<SceneSnapshot> snapshots;
    bool edited = false;

    ~PreparedModels() {
        if (destroy)
            destroy(project.data());
    }

    VolumeSpan volumes() const {
        VolumeSpan result;
        std::memcpy(&result, project.data() + volumesOffset, sizeof(result));
        return result;
    }
};

struct LoadedProject {
    ProjectLoadFunctions functions;
    std::shared_ptr<QObject> task;
    QPointer<QObject> handle;
    bool applied = false;
    bool raw = false;
    std::unique_ptr<PreparedModels> prepared;

    QString error(int status) const {
        if (status == 2)
            return QStringLiteral("Opening the FORM project was canceled");
        if (status != 1)
            return {};
        const auto *bytes = reinterpret_cast<const std::byte *>(task.get());
        // Audited I_TaskT<PrintProjectContext>: optional context at 0x58,
        // engagement at 0xc0, optional Task::Error at 0xc8/0x100.
        const size_t errorOffset = raw ? 0x140 : 0xc8;
        const size_t errorEngaged = raw ? 0x178 : 0x100;
        if (bytes[errorEngaged] == std::byte{1}) {
            using Message = QString (*)(const void *);
            return reinterpret_cast<Message>(const_cast<void *>(functions.errorMessage))(
                bytes + errorOffset);
        }
        return QStringLiteral("The native FORM project loader failed");
    }
};

PreparedModels *prepareModels(LoadedProject &loaded, const void *api, const void *registry,
                              const void *plugins, int status, QString &message) {
    if (!loaded.raw || loaded.applied || !loaded.handle || status != 0) {
        message = QStringLiteral("No unapplied successful raw FORM task is available");
        return nullptr;
    }
    const auto *bytes = reinterpret_cast<const std::byte *>(loaded.task.get());
    if (bytes[0x138] != std::byte{1} || bytes[0xa0] != std::byte{1}) {
        message = QStringLiteral("The FORM reader returned no project");
        return nullptr;
    }
    if (!loaded.prepared) {
        auto result = std::make_unique<PreparedModels>();
        // The nontrivial context is returned through a hidden destination.
        using Load = void (*)(void *, const void *, const void *, const void *, const void *);
        reinterpret_cast<Load>(const_cast<void *>(loaded.functions.loadContext))(
            result->project.data(), bytes + 0x58, api, registry, plugins);
        result->destroy =
            reinterpret_cast<DestroyNative>(const_cast<void *>(loaded.functions.destroyContext));
        loaded.prepared = std::move(result);
    }
    return loaded.prepared.get();
}

std::unique_ptr<QObject> sceneSnapshot(const ProjectLoadFunctions &functions, const void *sourceCow,
                                       size_t objectSize) {
    // COW<Scene> is an intrusive model pointer plus a cached read pointer,
    // not a shared_ptr. Only the SDK constructs, moves and destroys it.
    alignas(8) std::array<std::byte, 2 * sizeof(void *)> cow;
    using ConstructCow = void (*)(void *, const void *);
    reinterpret_cast<ConstructCow>(const_cast<void *>(functions.copySceneCow))(cow.data(),
                                                                               sourceCow);
    const std::unique_ptr<void, DestroyNative> cowOwner{
        cow.data(), reinterpret_cast<DestroyNative>(const_cast<void *>(functions.destroySceneCow))};
    std::unique_ptr<void, DestroyNative> storage{::operator new(objectSize),
                                                 [](void *pointer) { ::operator delete(pointer); }};
    using ConstructQml = void (*)(void *, void *, QObject *);
    reinterpret_cast<ConstructQml>(const_cast<void *>(functions.constructQmlScene))(
        storage.get(), cow.data(), nullptr);
    return std::unique_ptr<QObject>(static_cast<QObject *>(storage.release()));
}

using SupportReplacements = QMap<QUuid, std::shared_ptr<const PreForm::Core::Supports>>;

std::optional<SupportReplacements> supportReplacements(const ProjectLoadFunctions &functions,
                                                       const void *scene,
                                                       const QVariantMap &supports,
                                                       QString &message) {
    SupportReplacements replacements;
    using HasModel = bool (*)(const void *, QUuid);
    for (auto it = supports.cbegin(); it != supports.cend(); ++it) {
        const QUuid id(it.key());
        if (id.isNull() || replacements.contains(id) ||
            !reinterpret_cast<HasModel>(const_cast<void *>(functions.sceneHasModel))(scene, id)) {
            message = QStringLiteral("Expected distinct model UUIDs from the scene");
            return std::nullopt;
        }
        auto replacement = preform::project::supports(it.value());
        if (!replacement) {
            message = QStringLiteral("Expected native support objects or null");
            return std::nullopt;
        }
        replacements.insert(id, std::move(*replacement));
    }
    return replacements;
}

bool prepareEmbeddedProfile(const LoadedProject &loaded, const void *api, std::byte *volume,
                            QString &message) {
    if (volume[0x2b8] == std::byte{1} || volume[0x288] != std::byte{1})
        return true;
    // FORM stores FPS JSON. Its parsed PrintSetting cache is initially empty;
    // parse through the SDK before conflict detection, preserving the file's
    // UUID/version rather than resolving it against the library prematurely.
    const auto &functions = loaded.functions;
    using Destroy = void (*)(void *);
    using FromMap = void (*)(void *, const QVariantMap &);
    using AssignObject = void *(*)(void *, const void *);
    alignas(8) std::array<std::byte, 24> json;
    reinterpret_cast<FromMap>(const_cast<void *>(functions.jsonFromMap))(json.data(), {});
    const std::unique_ptr<void, Destroy> jsonOwner{
        json.data(), reinterpret_cast<Destroy>(const_cast<void *>(functions.destroyJson))};
    reinterpret_cast<AssignObject>(const_cast<void *>(functions.assignJsonObject))(json.data(),
                                                                                   volume + 0x270);
    using Parse = void (*)(void *, const void *, const void *);
    alignas(8) std::array<std::byte, 64> parsed;
    reinterpret_cast<Parse>(const_cast<void *>(functions.parseProfile))(parsed.data(), api,
                                                                        json.data());
    const bool valid = parsed[56] == std::byte{1};
    const std::unique_ptr<void, Destroy> parsedOwner{
        parsed.data(), reinterpret_cast<Destroy>(const_cast<void *>(
                           valid ? functions.destroyProfile : functions.destroyError))};
    if (!valid) {
        using Message = QString (*)(const void *);
        message =
            reinterpret_cast<Message>(const_cast<void *>(functions.errorMessage))(parsed.data());
        return false;
    }
    using Copy = void (*)(void *, const void *);
    reinterpret_cast<Copy>(const_cast<void *>(functions.copyProfile))(volume + 0x290,
                                                                      parsed.data());
    volume[0x2b8] = std::byte{1};
    return true;
}
} // namespace

extern "C" void *preform_make_project_load_task(uintptr_t base, void *api, const QUrl *source,
                                                bool raw, QObject **handle,
                                                QString *message) noexcept {
    const ProjectLoadFunctions resolved = projectLoadFunctions(base);
    const ProjectLoadFunctions *functions = &resolved;
    if (!base || !api || !source || !handle || !message)
        return nullptr;
    *handle = nullptr;
    message->clear();
    try {
        if (!source->isLocalFile() || source->toLocalFile().isEmpty() ||
            source->toLocalFile().contains(QChar(u'\0'))) {
            *message = QStringLiteral("The FORM project must have a local filename");
            return nullptr;
        }
        using MakeTask = std::unique_ptr<QObject> (*)(void *, std::string);
        auto task = reinterpret_cast<MakeTask>(const_cast<void *>(functions->makeTask))(
            api, source->toLocalFile().toStdString());
        if (!task)
            throw std::runtime_error("The native FORM loader returned no task");
        if (*reinterpret_cast<const void *const *>(task.get()) != functions->taskVtable)
            throw std::runtime_error("Unexpected native FORM project task layout");
        if (raw) {
            // The server factory builds a raw reader followed by conversion to
            // PrintProjectContext. Retain its unstarted reader for desktop
            // warning/conflict handling, then destroy the unused continuation.
            // The pinned PipeTask destructor accepts a null source at +0x110
            // and deletes its connection context at +0x108.
            auto *bytes = reinterpret_cast<std::byte *>(task.get());
            QObject *reader;
            std::memcpy(&reader, bytes + 0x110, sizeof(reader));
            if (!reader ||
                *reinterpret_cast<const void *const *>(reader) != functions->rawTaskVtable)
                throw std::runtime_error("Unexpected native raw FORM task layout");
            QObject *empty = nullptr;
            std::memcpy(bytes + 0x110, &empty, sizeof(empty));
            task = std::unique_ptr<QObject>(reader);
        }
        auto operation = std::make_unique<LoadedProject>();
        operation->functions = *functions;
        operation->raw = raw;
        operation->task = std::shared_ptr<QObject>(std::move(task));
        auto result = reinterpret_cast<MakeHandle>(const_cast<void *>(functions->makeHandle))(
            operation->task);
        if (!result)
            throw std::runtime_error("The native FORM loader returned no task handle");
        operation->handle = result.get();
        *handle = result.release();
        return operation.release();
    } catch (const std::exception &error) {
        *message = QString::fromUtf8(error.what());
    } catch (...) {
        *message = QStringLiteral("UnknownNativeException");
    }
    return nullptr;
}

extern "C" void preform_destroy_project_load(void *operation) noexcept {
    delete static_cast<LoadedProject *>(operation);
}

extern "C" QObject *preform_project_load_handle(const void *operation) noexcept {
    return operation ? static_cast<const LoadedProject *>(operation)->handle.data() : nullptr;
}

extern "C" int preform_project_load_error(const void *operation, int status,
                                          QString *message) noexcept {
    if (!operation || !message)
        return -1;
    try {
        *message = static_cast<const LoadedProject *>(operation)->error(status);
        return 1;
    } catch (const std::exception &error) {
        *message = QString::fromUtf8(error.what());
    } catch (...) {
        *message = QStringLiteral("UnknownNativeException");
    }
    return -1;
}

extern "C" int preform_apply_project_load(uintptr_t base, void *operation, void *sceneManager,
                                          void *projectInfo, int status,
                                          QString *message) noexcept {
    if (!base || !operation || !sceneManager || !projectInfo || !message)
        return -1;
    message->clear();
    try {
        auto &loaded = *static_cast<LoadedProject *>(operation);
        if (loaded.raw) {
            *message = QStringLiteral("A raw FORM result must be imported through command history");
            return 0;
        }
        if (loaded.applied) {
            *message = QStringLiteral("The FORM project result has already been applied");
            return 0;
        }
        if (!loaded.handle) {
            *message = QStringLiteral("The FORM task handle is no longer available");
            return 0;
        }
        if (status != 0) {
            *message = loaded.error(status);
            if (message->isEmpty())
                *message = QStringLiteral("The FORM project task has not succeeded");
            return 0;
        }
        const auto *bytes = reinterpret_cast<const std::byte *>(loaded.task.get());
        if (bytes[0xc0] != std::byte{1})
            throw std::runtime_error("The native FORM task has no project result");
        const auto *project = bytes + 0x58;
        VolumeSpan volumes;
        std::memcpy(&volumes, project + volumesOffset, sizeof(volumes));
        const size_t count = volumes.begin ? (volumes.end - volumes.begin) / volumeSize : 0;
        if (!count)
            throw std::runtime_error("The FORM project contains no build volumes");
        if (count > size_t(std::numeric_limits<int>::max()))
            throw std::runtime_error("ProjectVolumeCountOverflow");
        const auto *provider = static_cast<const QObject *>(projectInfo);
        if (!provider->inherits("PreForm::ProjectInfoProvider"))
            throw std::invalid_argument("ExpectedProjectInfoProvider");
        const auto previousCount = provider->property("buildVolumeCount").toInt();
        size_t active;
        std::memcpy(&active, project, sizeof(active));
        alignas(8) std::array<std::byte, projectSize> selected;
        if (project[sizeof(size_t)] == std::byte{0} || active >= count) {
            // Server-created files can omit the desktop's active-volume index.
            // Borrow the remaining header until setProject copies it; never
            // destroy or modify the source's QString/vector/COW values.
            static_assert(sizeof(std::optional<size_t>) == 16);
            const std::optional<size_t> first{0};
            std::memcpy(selected.data(), project, selected.size());
            std::memcpy(selected.data(), &first, sizeof(first));
            project = selected.data();
        }
        using SetProject = void (*)(void *, const void *);
        reinterpret_cast<SetProject>(const_cast<void *>(loaded.functions.setProject))(sceneManager,
                                                                                      project);
        loaded.applied = true;
        // setProject assigns its context without notifying provider observers.
        // Rebuild the native snapshot before publishing the replaced range.
        using RefreshScene = void (*)(void *);
        reinterpret_cast<RefreshScene>(const_cast<void *>(loaded.functions.refreshActiveScene))(
            projectInfo);
        // The real provider methods also maintain its scene baselines.
        using Volumes = void (*)(void *, int, int);
        reinterpret_cast<Volumes>(base + preform::offsets::notify_volumes_removed)(projectInfo, 0,
                                                                                   previousCount);
        reinterpret_cast<Volumes>(base + preform::offsets::notify_volumes_added)(projectInfo, 0,
                                                                                 int(count));
        using Active = void (*)(void *, int);
        reinterpret_cast<Active>(base + preform::offsets::notify_active_volume)(
            projectInfo, provider->property("activeBuildVolumeIndex").toInt());
        reinterpret_cast<RefreshScene>(base + preform::offsets::notify_project_data)(projectInfo);
        return 1;
    } catch (const std::exception &error) {
        *message = QString::fromUtf8(error.what());
    } catch (...) {
        *message = QStringLiteral("UnknownNativeException");
    }
    return -1;
}

extern "C" int preform_describe_form_result(const void *operation, int status, QVariantMap *result,
                                            QString *message) noexcept {
    if (!operation || !result || !message)
        return -1;
    result->clear();
    message->clear();
    try {
        const auto &loaded = *static_cast<const LoadedProject *>(operation);
        if (!loaded.raw || status != 0) {
            *message = QStringLiteral("No successful raw FORM result is available");
            return 0;
        }
        const auto *bytes = reinterpret_cast<const std::byte *>(loaded.task.get());
        // I_TaskT<LoadFormFileResult>: result size 0xe0 at +0x58,
        // engagement at +0x138. Its project is optional<StorablePrintProject>.
        if (bytes[0x138] != std::byte{1})
            throw std::runtime_error("The native raw FORM task has no result");
        const auto *data = bytes + 0x58;
        const bool hasProject = data[0x48] == std::byte{1};
        result->insert(QStringLiteral("hasProject"), hasProject);
        if (hasProject) {
            const auto &name = *reinterpret_cast<const QString *>(data + 0x10);
            VolumeSpan volumes;
            std::memcpy(&volumes, data + 0x28, sizeof(volumes));
            const size_t count = volumes.begin ? (volumes.end - volumes.begin) / 0x4b8 : 0;
            result->insert(QStringLiteral("projectName"), name);
            result->insert(QStringLiteral("buildVolumeCount"), int(count));
            if (count) {
                int workspace;
                std::memcpy(&workspace, volumes.begin + 0x240, sizeof(workspace));
                result->insert(QStringLiteral("firstWorkspace"), workspace);
            }
        }
        const auto *software = reinterpret_cast<const QObject *>(data + 0x50);
        QVariantMap softwareInfo;
        for (const char *name : {"softwareName", "softwareBuildType", "softwareBuildOS",
                                 "softwareBuildVersion", "softwareBuildCommit"})
            softwareInfo.insert(QString::fromLatin1(name), software->property(name));
        result->insert(QStringLiteral("software"), softwareInfo);
        unsigned flags;
        std::memcpy(&flags, data + 0xd8, sizeof(flags));
        result->insert(QStringLiteral("readerFlags"), flags);
        // The SDK translates its own reader flags into fatal/warning lists.
        // LoadFormFileTaskResult is an inline 64-byte QObject value here.
        alignas(8) std::array<std::byte, 64> messages;
        using ReadMessages = void (*)(void *, unsigned);
        using DestroyMessages = void (*)(void *);
        reinterpret_cast<ReadMessages>(const_cast<void *>(loaded.functions.readerMessages))(
            messages.data(), flags);
        const std::unique_ptr<void, DestroyMessages> cleanup(
            messages.data(), reinterpret_cast<DestroyMessages>(
                                 const_cast<void *>(loaded.functions.destroyReaderMessages)));
        const auto *object = reinterpret_cast<const QObject *>(messages.data());
        result->insert(QStringLiteral("fatalErrors"), object->property("fatalErrors"));
        result->insert(QStringLiteral("warnings"), object->property("warnings"));
        return 1;
    } catch (const std::exception &error) {
        *message = QString::fromUtf8(error.what());
    } catch (...) {
        *message = QStringLiteral("UnknownNativeException");
    }
    return -1;
}

extern "C" int preform_import_form_result(void *operation, void *runner, int status,
                                          bool allowOutside, QString *message) noexcept {
    if (!operation || !runner || !message)
        return -1;
    message->clear();
    try {
        auto &loaded = *static_cast<LoadedProject *>(operation);
        if (loaded.prepared && loaded.prepared->edited) {
            *message = QStringLiteral("Prepared changes require model import");
            return 0;
        }
        if (!loaded.raw || loaded.applied || !loaded.handle || status != 0) {
            *message = QStringLiteral("No unapplied successful raw FORM task is available");
            return 0;
        }
        const auto *bytes = reinterpret_cast<const std::byte *>(loaded.task.get());
        if (bytes[0x138] != std::byte{1} || bytes[0xa0] != std::byte{1}) {
            *message = QStringLiteral("The FORM reader returned no project");
            return 0;
        }
        using Import = void (*)(void *, const void *, bool);
        reinterpret_cast<Import>(const_cast<void *>(loaded.functions.importVolumes))(
            runner, bytes + 0x58, allowOutside);
        loaded.applied = true;
        loaded.prepared.reset();
        return 1;
    } catch (const std::exception &error) {
        *message = QString::fromUtf8(error.what());
    } catch (...) {
        *message = QStringLiteral("UnknownNativeException");
    }
    return -1;
}

extern "C" int preform_import_form_models(void *operation, void *runner, QObject *provider,
                                          const void *api, const void *registry,
                                          const void *plugins, int status,
                                          QString *message) noexcept {
    if (!operation || !runner || !provider || !api || !registry || !plugins || !message)
        return -1;
    message->clear();
    try {
        auto &loaded = *static_cast<LoadedProject *>(operation);
        if (!loaded.raw || loaded.applied || !loaded.handle || status != 0) {
            *message = QStringLiteral("No unapplied successful raw FORM task is available");
            return 0;
        }
        const auto *bytes = reinterpret_cast<const std::byte *>(loaded.task.get());
        if (bytes[0x138] != std::byte{1} || bytes[0xa0] != std::byte{1}) {
            *message = QStringLiteral("The FORM reader returned no project");
            return 0;
        }
        bool validIndex = false;
        const int index = provider->property("activeBuildVolumeIndex").toInt(&validIndex);
        if (!validIndex || index < 0) {
            *message = QStringLiteral("No active build volume is available for model import");
            return 0;
        }
        auto *prepared = prepareModels(loaded, api, registry, plugins, status, *message);
        if (!prepared)
            return 0;
        using Import = void (*)(void *, int, const void *);
        reinterpret_cast<Import>(const_cast<void *>(loaded.functions.importModels))(
            runner, index, prepared->project.data());
        loaded.applied = true;
        loaded.prepared.reset();
        return 1;
    } catch (const std::exception &error) {
        *message = QString::fromUtf8(error.what());
    } catch (...) {
        *message = QStringLiteral("UnknownNativeException");
    }
    return -1;
}

extern "C" int preform_prepare_form_models(void *operation, const void *api, const void *registry,
                                           const void *plugins, int status, size_t objectSize,
                                           QVariantList *result, QString *message) noexcept {
    if (!operation || !api || !registry || !plugins || !result || !message)
        return -1;
    result->clear();
    message->clear();
    try {
        auto &loaded = *static_cast<LoadedProject *>(operation);
        auto *prepared = prepareModels(loaded, api, registry, plugins, status, *message);
        if (!prepared)
            return 0;
        if (objectSize < sizeof(QObject))
            throw std::runtime_error("Invalid native scene wrapper size");
        const auto volumes = prepared->volumes();
        std::vector<std::unique_ptr<QObject>> snapshots;
        QVariantList values;
        using Scene = const void *(*)(const void *);
        for (auto *volume = volumes.begin; volume != volumes.end; volume += volumeSize) {
            const auto *scene =
                reinterpret_cast<Scene>(const_cast<void *>(loaded.functions.volumeScene))(volume);
            snapshots.push_back(sceneSnapshot(loaded.functions, scene, objectSize));
            values.append(QVariant::fromValue(snapshots.back().get()));
        }
        auto &records = prepared->snapshots;
        records.erase(std::remove_if(records.begin(), records.end(),
                                     [](const auto &entry) { return entry.object.isNull(); }),
                      records.end());
        prepared->snapshots.reserve(prepared->snapshots.size() + snapshots.size());
        for (size_t index = 0; index < snapshots.size(); ++index)
            prepared->snapshots.push_back({snapshots[index].get(), index});
        result->swap(values);
        for (auto &snapshot : snapshots)
            snapshot.release();
        return 1;
    } catch (const std::exception &error) {
        *message = QString::fromUtf8(error.what());
    } catch (...) {
        *message = QStringLiteral("UnknownNativeException");
    }
    return -1;
}

extern "C" int preform_prepare_form_merge(void *operation, int status, const void *target,
                                          int targetIndex, const void *plugins, size_t objectSize,
                                          QObject **result, QString *message) noexcept {
    if (!operation || !target || !plugins || !result || !message)
        return -1;
    *result = nullptr;
    message->clear();
    try {
        const auto &loaded = *static_cast<const LoadedProject *>(operation);
        if (loaded.applied || status != 0 || !loaded.handle || !loaded.prepared) {
            *message = QStringLiteral("No prepared FORM project is available");
            return 0;
        }
        VolumeSpan original;
        const auto *project = static_cast<const std::byte *>(target);
        std::memcpy(&original, project + volumesOffset, sizeof(original));
        const size_t count =
            original.begin ? size_t(original.end - original.begin) / volumeSize : 0;
        if (targetIndex < 0 || size_t(targetIndex) >= count) {
            *message = QStringLiteral("No active build volume is available");
            return 0;
        }
        const auto &functions = loaded.functions;
        OwnedVolumes selected{
            nullptr, 0,
            reinterpret_cast<DestroyVolume>(const_cast<void *>(functions.destroyVolume))};
        selected.allocate(1);
        reinterpret_cast<CopyVolume>(const_cast<void *>(functions.copyVolume))(
            selected.storage.get(), original.begin + size_t(targetIndex) * volumeSize);
        selected.constructed = 1;
        // Only the native import's destination volume is mutable here. Borrow
        // the remaining context header until it returns, just as save-selection
        // snapshots do; never destroy its borrowed QString/shared metadata.
        alignas(8) std::array<std::byte, projectSize> context;
        std::memcpy(context.data(), project, context.size());
        const std::optional<size_t> active{0};
        static_assert(sizeof(active) == 16);
        std::memcpy(context.data(), &active, sizeof(active));
        const VolumeSpan volumes{selected.storage.get(), selected.storage.get() + volumeSize,
                                 selected.storage.get() + volumeSize};
        std::memcpy(context.data() + volumesOffset, &volumes, sizeof(volumes));
        using Merge = void (*)(void *, int, const void *, const void *);
        reinterpret_cast<Merge>(const_cast<void *>(functions.mergeModels))(
            context.data(), 0, loaded.prepared->project.data(), plugins);
        using Scene = const void *(*)(const void *);
        const auto *cow = reinterpret_cast<Scene>(const_cast<void *>(functions.volumeScene))(
            selected.storage.get());
        *result = sceneSnapshot(functions, cow, objectSize).release();
        return 1;
    } catch (const std::exception &error) {
        *message = QString::fromUtf8(error.what());
    } catch (...) {
        *message = QStringLiteral("UnknownNativeException");
    }
    return -1;
}

extern "C" int preform_form_scene_with_supports(void *operation, int status,
                                                const QObject *snapshot,
                                                const QVariantMap *supports, size_t objectSize,
                                                QObject **result, QString *message) noexcept {
    if (!operation || !supports || !result || !message)
        return -1;
    *result = nullptr;
    message->clear();
    try {
        const auto &loaded = *static_cast<const LoadedProject *>(operation);
        if (loaded.applied || status != 0 || !loaded.handle || !loaded.prepared) {
            *message = QStringLiteral("No prepared FORM project is available");
            return 0;
        }
        if (!snapshot || !snapshot->inherits("PreForm::Core::QmlScene")) {
            *message = QStringLiteral("Expected a native scene");
            return 0;
        }
        const auto &functions = loaded.functions;
        const auto *sourceCow = reinterpret_cast<const std::byte *>(snapshot) + sizeof(QObject);
        const void *scene;
        std::memcpy(&scene, sourceCow + sizeof(void *), sizeof(scene));
        const auto replacements = supportReplacements(functions, scene, *supports, *message);
        if (!replacements)
            return 0;
        if (replacements->isEmpty()) {
            *result = sceneSnapshot(functions, sourceCow, objectSize).release();
            return 1;
        }
        alignas(8) std::array<std::byte, 0x218> changed;
        using Replace = void (*)(void *, const void *, const SupportReplacements &);
        reinterpret_cast<Replace>(const_cast<void *>(functions.sceneWithSupports))(
            changed.data(), scene, *replacements);
        const std::unique_ptr<void, DestroyNative> sceneOwner{
            changed.data(),
            reinterpret_cast<DestroyNative>(const_cast<void *>(functions.destroyScene))};
        alignas(8) std::array<std::byte, 2 * sizeof(void *)> cow;
        using Construct = void (*)(void *, const void *);
        reinterpret_cast<Construct>(const_cast<void *>(functions.constructSceneCow))(
            cow.data(), changed.data());
        const std::unique_ptr<void, DestroyNative> cowOwner{
            cow.data(),
            reinterpret_cast<DestroyNative>(const_cast<void *>(functions.destroySceneCow))};
        *result = sceneSnapshot(functions, cow.data(), objectSize).release();
        return 1;
    } catch (const std::exception &error) {
        *message = QString::fromUtf8(error.what());
    } catch (...) {
        *message = QStringLiteral("UnknownNativeException");
    }
    return -1;
}

extern "C" int preform_apply_prepared_supports(void *operation, int status, QObject *snapshot,
                                               const QVariantMap *supports,
                                               QString *message) noexcept {
    if (!operation || !supports || !message)
        return -1;
    message->clear();
    try {
        auto &loaded = *static_cast<LoadedProject *>(operation);
        if (loaded.applied || status != 0 || !loaded.handle || !loaded.prepared || !snapshot) {
            *message = QStringLiteral("No prepared FORM scene is available");
            return 0;
        }
        auto &prepared = *loaded.prepared;
        const auto found =
            std::find_if(prepared.snapshots.begin(), prepared.snapshots.end(),
                         [snapshot](const auto &entry) { return entry.object == snapshot; });
        if (found == prepared.snapshots.end()) {
            *message = QStringLiteral("The prepared FORM scene is no longer current");
            return 0;
        }
        const size_t index = found->volume;
        auto *volume = prepared.volumes().begin + index * volumeSize;
        using GetScene = const void *(*)(const void *);
        const auto &functions = loaded.functions;
        const auto *sceneCow =
            reinterpret_cast<GetScene>(const_cast<void *>(functions.volumeScene))(volume);
        // BuildVolumeContext::scene returns const COW<Scene>&. The SDK's
        // convertBuildVolumeContextToSceneAndKnobs reads its cached pointer.
        const void *scene;
        std::memcpy(&scene, static_cast<const std::byte *>(sceneCow) + sizeof(void *),
                    sizeof(scene));
        const auto replacements = supportReplacements(functions, scene, *supports, *message);
        if (!replacements)
            return 0;
        if (replacements->isEmpty())
            return 1;
        alignas(8) std::array<std::byte, 0x218> changed;
        using Replace = void (*)(void *, const void *, const SupportReplacements &);
        reinterpret_cast<Replace>(const_cast<void *>(functions.sceneWithSupports))(
            changed.data(), scene, *replacements);
        const std::unique_ptr<void, DestroyNative> sceneOwner{
            changed.data(),
            reinterpret_cast<DestroyNative>(const_cast<void *>(functions.destroyScene))};
        alignas(8) std::array<std::byte, 2 * sizeof(void *)> cow;
        using Construct = void (*)(void *, const void *);
        reinterpret_cast<Construct>(const_cast<void *>(functions.constructSceneCow))(
            cow.data(), changed.data());
        const std::unique_ptr<void, DestroyNative> cowOwner{
            cow.data(),
            reinterpret_cast<DestroyNative>(const_cast<void *>(functions.destroySceneCow))};
        using Set = void (*)(void *, void *);
        reinterpret_cast<Set>(const_cast<void *>(functions.volumeSetScene))(volume, cow.data());
        prepared.edited = true;
        auto &records = prepared.snapshots;
        records.erase(std::remove_if(records.begin(), records.end(),
                                     [index](const auto &entry) { return entry.volume == index; }),
                      records.end());
        return 1;
    } catch (const std::exception &error) {
        *message = QString::fromUtf8(error.what());
    } catch (...) {
        *message = QStringLiteral("UnknownNativeException");
    }
    return -1;
}

extern "C" void preform_discard_form_models(void *operation) noexcept {
    if (operation)
        static_cast<LoadedProject *>(operation)->prepared.reset();
}

extern "C" int preform_retarget_form_models(void *operation, int status, const QObject *profile,
                                            const void *settingsApi, const void *registry,
                                            QString *message) noexcept {
    if (!operation || !settingsApi || !registry || !message)
        return -1;
    message->clear();
    try {
        auto &loaded = *static_cast<LoadedProject *>(operation);
        if (loaded.applied || status != 0 || !loaded.handle || !loaded.prepared) {
            *message = QStringLiteral("No prepared FORM project is available");
            return 0;
        }
        if (!profile || !profile->inherits("PreForm::PrintSettings::QmlPrintSetting")) {
            *message = QStringLiteral("Expected a native print setting");
            return 0;
        }
        // ImportModels clears supports when source/target Material_Supports
        // differ. Retarget the private contexts before regenerating supports,
        // so the eventual native command can retain the regenerated geometry.
        // Copy volumes before changing them, then exchange the vector only
        // after every native setter succeeds. Keep the context's other owning
        // fields intact. Existing snapshots remain independently readable.
        const auto &functions = loaded.functions;
        auto &prepared = *loaded.prepared;
        const auto volumes = prepared.volumes();
        const size_t count = volumes.begin ? size_t(volumes.end - volumes.begin) / volumeSize : 0;
        const auto destroy =
            reinterpret_cast<DestroyVolume>(const_cast<void *>(functions.destroyVolume));
        OwnedVolumes replacement{nullptr, 0, destroy};
        replacement.allocate(count);
        const auto copy = reinterpret_cast<CopyVolume>(const_cast<void *>(functions.copyVolume));
        const auto *setting = reinterpret_cast<const std::byte *>(profile) + sizeof(QObject);
        using Set = void (*)(void *, const void *, const void *, const void *);
        for (size_t index = 0; index < count; ++index) {
            auto *volume = replacement.storage.get() + index * volumeSize;
            copy(volume, volumes.begin + index * volumeSize);
            ++replacement.constructed;
            reinterpret_cast<Set>(const_cast<void *>(functions.volumeSetPrintSetting))(
                volume, setting, settingsApi, registry);
        }
        auto *begin = replacement.storage.release();
        replacement.constructed = 0;
        const VolumeSpan changed{begin, count ? begin + count * volumeSize : begin,
                                 count ? begin + count * volumeSize : begin};
        std::memcpy(prepared.project.data() + volumesOffset, &changed, sizeof(changed));
        prepared.edited = true;
        prepared.snapshots.clear();
        OwnedVolumes original{std::unique_ptr<std::byte, DeleteStorage>{volumes.begin}, count,
                              destroy};
        return 1;
    } catch (const std::exception &error) {
        *message = QString::fromUtf8(error.what());
    } catch (...) {
        *message = QStringLiteral("UnknownNativeException");
    }
    return -1;
}

extern "C" int preform_prepared_support_settings_match(const void *operation, int status,
                                                       const void *target, QVariantList *result,
                                                       QString *message) noexcept {
    if (!operation || !target || !result || !message)
        return -1;
    result->clear();
    message->clear();
    try {
        const auto &loaded = *static_cast<const LoadedProject *>(operation);
        if (loaded.applied || status != 0 || !loaded.handle || !loaded.prepared) {
            *message = QStringLiteral("No prepared FORM project is available");
            return 0;
        }
        const auto *project = static_cast<const std::byte *>(target);
        size_t active;
        std::memcpy(&active, project, sizeof(active));
        VolumeSpan volumes;
        std::memcpy(&volumes, project + volumesOffset, sizeof(volumes));
        const size_t count = volumes.begin ? size_t(volumes.end - volumes.begin) / volumeSize : 0;
        if (project[sizeof(size_t)] != std::byte{1} || active >= count) {
            *message = QStringLiteral("No active build volume is available");
            return 0;
        }
        const auto &functions = loaded.functions;
        using Get = const void *(*)(const void *);
        const auto resolved =
            reinterpret_cast<Get>(const_cast<void *>(functions.volumeResolvedPrintSettings));
        const auto material =
            reinterpret_cast<Get>(const_cast<void *>(functions.materialSupportKnobs));
        using Differ = bool (*)(const void *, const void *);
        const auto differ =
            reinterpret_cast<Differ>(const_cast<void *>(functions.materialSupportsDiffer));
        const auto *targetSupports = material(resolved(volumes.begin + active * volumeSize));
        // Match the exact native ImportModels material comparison. This does
        // not classify group handling or printer technology capabilities.
        const auto incoming = loaded.prepared->volumes();
        QVariantList values;
        for (auto *volume = incoming.begin; volume != incoming.end; volume += volumeSize)
            values.append(!differ(targetSupports, material(resolved(volume))));
        result->swap(values);
        return 1;
    } catch (const std::exception &error) {
        *message = QString::fromUtf8(error.what());
    } catch (...) {
        *message = QStringLiteral("UnknownNativeException");
    }
    return -1;
}

extern "C" int preform_form_embedded_profiles(const void *operation, int status, const void *scene,
                                              const void *settingsApi, QVariantList *result,
                                              QString *message) noexcept {
    if (!operation || !scene || !settingsApi || !result || !message)
        return -1;
    result->clear();
    message->clear();
    try {
        const auto &loaded = *static_cast<const LoadedProject *>(operation);
        if (!loaded.raw || status != 0) {
            *message = QStringLiteral("No successful raw FORM result is available");
            return 0;
        }
        const auto *bytes = reinterpret_cast<const std::byte *>(loaded.task.get());
        if (bytes[0x138] != std::byte{1} || bytes[0xa0] != std::byte{1}) {
            *message = QStringLiteral("The FORM reader returned no project");
            return 0;
        }
        VolumeSpan volumes;
        std::memcpy(&volumes, bytes + 0x58 + 0x28, sizeof(volumes));
        using Active = QObject *(*)(const void *);
        using Assign = void (*)(void *, const void *);
        std::vector<std::unique_ptr<QObject>> profiles;
        for (auto *volume = volumes.begin; volume != volumes.end; volume += 0x4b8) {
            if (!prepareEmbeddedProfile(loaded, settingsApi, volume, *message))
                return 0;
            // Audited StorableBuildVolume: optional<PrintSetting> at +0x290,
            // engagement at +0x2b8. Native assignment retains both COW layers.
            if (volume[0x2b8] != std::byte{1})
                continue;
            std::unique_ptr<QObject> profile{reinterpret_cast<Active>(
                const_cast<void *>(loaded.functions.activeProfile))(scene)};
            if (!profile)
                throw std::runtime_error("Cannot create an embedded print-setting snapshot");
            static_assert(sizeof(QObject) == 16);
            reinterpret_cast<Assign>(const_cast<void *>(loaded.functions.assignProfile))(
                reinterpret_cast<std::byte *>(profile.get()) + sizeof(QObject), volume + 0x290);
            profiles.push_back(std::move(profile));
        }
        for (const auto &profile : profiles)
            result->append(QVariant::fromValue(profile.get()));
        for (auto &profile : profiles)
            profile.release();
        return 1;
    } catch (const std::exception &error) {
        *message = QString::fromUtf8(error.what());
    } catch (...) {
        *message = QStringLiteral("UnknownNativeException");
    }
    result->clear();
    return -1;
}

extern "C" int preform_replace_form_profile(void *operation, int status, const void *settingsApi,
                                            const QUuid *id, const QObject *profile,
                                            QString *message) noexcept {
    if (!operation || !settingsApi || !id || !message)
        return -1;
    message->clear();
    try {
        auto &loaded = *static_cast<LoadedProject *>(operation);
        if (!loaded.raw || loaded.applied || !loaded.handle || status != 0) {
            *message = QStringLiteral("No unapplied successful raw FORM task is available");
            return 0;
        }
        if (id->isNull() || !profile ||
            !profile->inherits("PreForm::PrintSettings::QmlPrintSetting")) {
            *message = QStringLiteral("Expected an embedded profile UUID and native print setting");
            return 0;
        }
        const auto *bytes = reinterpret_cast<const std::byte *>(loaded.task.get());
        if (bytes[0x138] != std::byte{1} || bytes[0xa0] != std::byte{1}) {
            *message = QStringLiteral("The FORM reader returned no project");
            return 0;
        }
        VolumeSpan volumes;
        std::memcpy(&volumes, bytes + 0x58 + 0x28, sizeof(volumes));
        using Metadata = const QUuid *(*)(const void *);
        using Assign = void (*)(void *, const void *);
        std::vector<void *> matches;
        for (auto *volume = volumes.begin; volume != volumes.end; volume += 0x4b8) {
            if (!prepareEmbeddedProfile(loaded, settingsApi, volume, *message))
                return 0;
            if (volume[0x2b8] == std::byte{1} &&
                *reinterpret_cast<Metadata>(const_cast<void *>(loaded.functions.profileMetadata))(
                    volume + 0x290) == *id)
                matches.push_back(volume + 0x290);
        }
        if (matches.empty()) {
            *message =
                QStringLiteral("The FORM result contains no matching embedded print setting");
            return 0;
        }
        // The parsed cache takes precedence when the SDK imports the volume.
        // Keep the source JSON intact, and update every occurrence of this UUID
        // before the controller advances to another conflict.
        const auto *replacement = reinterpret_cast<const std::byte *>(profile) + sizeof(QObject);
        loaded.prepared.reset();
        for (auto *match : matches)
            reinterpret_cast<Assign>(const_cast<void *>(loaded.functions.assignProfile))(
                match, replacement);
        return 1;
    } catch (const std::exception &error) {
        *message = QString::fromUtf8(error.what());
    } catch (...) {
        *message = QStringLiteral("UnknownNativeException");
    }
    return -1;
}
