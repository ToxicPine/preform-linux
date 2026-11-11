#include "project/print_setting.hpp"
#include "project/supports.hpp"
#include "project_commands.hpp"
#include "scene/object.hpp"
#include <QtCore/QMap>
#include <QtCore/QObject>
#include <QtCore/QSet>
#include <QtCore/QUuid>
#include <QtCore/QVariant>
#include <QtGui/QColor>
#include <QtGui/QQuaternion>
#include <QtGui/QVector3D>
#include <cstring>
#include <iterator>
#include <map>

namespace PreForm::Core {
enum class ModelLocking : int;
enum class ModelPoseUnits : int;
enum class Workspace : int;
namespace SceneFactory {
enum class FaceOrientation : int;
}
} // namespace PreForm::Core

namespace {
using Method = preform::commands::Method;
template <typename T> const T &argument(void **args, int index = 1) {
    return *static_cast<const T *>(args[index]);
}
template <typename... Args>
void project(const void *function, QObject *runner, QObject *provider, Args... args) {
    using Call = void (*)(QObject *, QObject *, Args...);
    reinterpret_cast<Call>(const_cast<void *>(function))(runner, provider, args...);
}
template <typename... Args> void run(const void *function, QObject *runner, Args... args) {
    using Call = void (*)(QObject *, Args...);
    reinterpret_cast<Call>(const_cast<void *>(function))(runner, args...);
}
QSet<QUuid> ids(const QVariantList &values) {
    QSet<QUuid> result;
    for (const auto &value : values)
        result.insert(value.toUuid());
    return result;
}
} // namespace

extern "C" int preform_project_command_types() noexcept {
    try {
        return qRegisterMetaType<QList<QColor>>();
    } catch (...) {
        return -1;
    }
}

extern "C" int preform_project_command_split(uintptr_t base, QObject *runner, QObject *provider,
                                             const void *data, bool *result) noexcept {
    if (!base || !runner || !provider || !data || !result ||
        !runner->inherits("PreForm::ProjectCommandRunner") ||
        !provider->inherits("PreForm::ProjectInfoProvider"))
        return -1;
    try {
        using Split = QSet<QUuid> (*)(QObject *, QObject *, QUuid);
        QUuid id;
        std::memcpy(&id, data, sizeof(id));
        const auto offset = preform::commands::offsets[int(Method::splitSelectedModelBodies)];
        *result = !reinterpret_cast<Split>(base + offset)(runner, provider, id).isEmpty();
        return 1;
    } catch (...) {
        return -1;
    }
}

extern "C" int preform_project_command_setting(uintptr_t base, QObject *runner, QObject *provider,
                                               QObject *plugin, int method, int volume,
                                               const QObject *profile, const QObject *printer,
                                               const QVariantMap *supports) noexcept {
    const auto *setting = preform::project::printSetting(profile);
    if (!base || !runner || !provider || !setting || method < 0 ||
        size_t(method) >= std::size(preform::commands::offsets) ||
        !runner->inherits("PreForm::ProjectCommandRunner") ||
        !provider->inherits("PreForm::ProjectInfoProvider"))
        return -1;
    try {
        const auto *function =
            reinterpret_cast<const void *>(base + preform::commands::offsets[method]);
        using Preferences = std::optional<preform::project::PrinterPreferences>;
        Preferences preferences;
        switch (static_cast<Method>(method)) {
        case Method::changeActivePrintSettingWithManualPrinterSelection: {
            if (!plugin || !printer || !printer->inherits("PreForm::Printer::I_Printer"))
                return -1;
            using Lookup = Preferences (*)(const QObject *, const void *, const QObject *);
            preferences = reinterpret_cast<Lookup>(
                base + preform::commands::manualPrinterPreferences)(plugin, setting, printer);
            [[fallthrough]];
        }
        case Method::changeActivePrintSettingWithAutoPrinterSelection: {
            using Change = void (*)(QObject *, int, const void *, Preferences);
            reinterpret_cast<Change>(const_cast<void *>(function))(runner, volume, setting,
                                                                   preferences);
            break;
        }
        case Method::changeActivePrintSettingWithSupportsCleared: {
            using Clear = void (*)(QObject *, QObject *, int, const void *, Preferences);
            reinterpret_cast<Clear>(const_cast<void *>(function))(runner, provider, volume, setting,
                                                                  std::nullopt);
            break;
        }
        case Method::changeActivePrintSettingWithSupportsMutated: {
            if (!supports)
                return -1;
            const auto scene = provider->property("scene");
            const auto *core = preform::scene::core(scene.value<QObject *>());
            if (!core)
                return -1;
            using HasModel = bool (*)(const void *, QUuid);
            const auto hasModel =
                reinterpret_cast<HasModel>(base + preform::offsets::scene_has_model);
            QMap<QUuid, preform::project::Supports> replacements;
            for (auto it = supports->cbegin(); it != supports->cend(); ++it) {
                const QUuid id(it.key());
                auto replacement = preform::project::supports(it.value());
                if (id.isNull() || replacements.contains(id) || !hasModel(core, id) || !replacement)
                    return -1;
                replacements.insert(id, std::move(*replacement));
            }
            using Mutate =
                void (*)(QObject *, int, decltype(replacements), const void *, Preferences);
            reinterpret_cast<Mutate>(const_cast<void *>(function))(
                runner, volume, std::move(replacements), setting, std::nullopt);
            break;
        }
        default:
            return -1;
        }
        return 1;
    } catch (...) {
        return -1;
    }
}

// Only ABI calls, Qt/STL conversions and exception containment live here.
// Desktop state, command selection and any extra orchestration belong in Zig.
// Method ordinals come from the same pinned contract as the Zig enum.
// 1: success; -1: invalid ABI contract, unsupported forward or native exception.
extern "C" int preform_project_command_native(uintptr_t base, QObject *runner, QObject *provider,
                                              int index, int volume, void **args) noexcept {
    if (!base || !runner || !provider || !args || index < 0 ||
        size_t(index) >= std::size(preform::commands::signatures) ||
        !runner->inherits("PreForm::ProjectCommandRunner") ||
        !provider->inherits("PreForm::ProjectInfoProvider"))
        return -1;
    const auto offset = preform::commands::offsets[index];
    if (!offset)
        return -1;
    const auto *function = reinterpret_cast<const void *>(base + offset);
    const auto &signature = preform::commands::signatures[index];
    for (size_t i = 1; i <= signature.count; ++i)
        if (!args[i])
            return -1;
    try {
        switch (static_cast<Method>(index)) {
        case Method::addBuildVolume:
            run(function, runner);
            break;
        case Method::duplicateBuildVolume:
        case Method::removeBuildVolume:
        case Method::oneOff_switchToBuildVolume:
            run<int>(function, runner, argument<int>(args));
            break;
        case Method::clearBuildVolume:
        case Method::duplicateSelectedModels:
        case Method::sendSelectedModelsToBuildVolume:
            project<int>(function, runner, provider, argument<int>(args));
            break;
        case Method::groupSelectedModels:
        case Method::ungroupSelectedModels:
        case Method::mirrorSelectedModels:
        case Method::showSelectedModels:
        case Method::hideSelectedModels:
        case Method::hideUnselectedModels:
        case Method::showAllModels:
        case Method::deleteSelectedModels:
        case Method::deleteSupportsFromAlgoModels:
        case Method::copySelectedModels:
        case Method::pasteScale:
        case Method::pasteOrientation:
        case Method::pasteSupports:
        case Method::resetColorsOnSelectedModels:
        case Method::sendSelectedModelsToNewBuildVolume:
            project(function, runner, provider);
            break;
        case Method::pasteClipboardModels: {
            const auto metadata = provider->property("activeMachineTypeMetadata");
            if (qstrcmp(metadata.typeName(), "PreForm::MachineType::MachineTypeMetadata") != 0)
                return -1;
            project<const void *>(function, runner, provider, metadata.constData());
            break;
        }
        case Method::scaleSelectedModels:
        case Method::setScaleForSelectedModels:
        case Method::userZAxisRotateSelectedModels:
            project<double>(function, runner, provider, argument<double>(args));
            break;
        case Method::translateSelectedModels:
            project<const QVector3D &>(function, runner, provider, argument<QVector3D>(args));
            break;
        case Method::rotateSelectedModels:
            project<const QQuaternion &>(function, runner, provider, argument<QQuaternion>(args));
            break;
        case Method::setSelectedModelOrientationAngles:
            project<const QVector3D &, const QVector3D &>(function, runner, provider,
                                                          argument<QVector3D>(args),
                                                          argument<QVector3D>(args, 2));
            break;
        case Method::setSelectedModelLockings:
            project<PreForm::Core::ModelLocking>(
                function, runner, provider,
                static_cast<PreForm::Core::ModelLocking>(argument<int>(args)));
            break;
        case Method::changeSelectedModelsUnits:
            project<PreForm::Core::ModelPoseUnits>(
                function, runner, provider,
                static_cast<PreForm::Core::ModelPoseUnits>(argument<int>(args)));
            break;
        case Method::orientSelectedModels:
            project<PreForm::Core::SceneFactory::FaceOrientation>(
                function, runner, provider,
                static_cast<PreForm::Core::SceneFactory::FaceOrientation>(argument<int>(args)));
            break;
        case Method::setColorOnSelectedModels:
            project<const QColor &>(function, runner, provider, argument<QColor>(args));
            break;
        case Method::randomizeColorsOnSelectedModels:
            project<const QList<QColor> &>(function, runner, provider,
                                           argument<QList<QColor>>(args));
            break;
        case Method::applyAutoOrientRotations: {
            QMap<QUuid, QQuaternion> rotations;
            const auto &values = argument<QVariantMap>(args);
            for (auto it = values.cbegin(); it != values.cend(); ++it)
                rotations.insert(QUuid(it.key()), it.value().value<QQuaternion>());
            project<const QMap<QUuid, QQuaternion> &>(function, runner, provider, rotations);
            break;
        }
        case Method::setModelLockings: {
            std::map<QUuid, PreForm::Core::ModelLocking> lockings;
            const auto &values = argument<QVariantMap>(args);
            for (auto it = values.cbegin(); it != values.cend(); ++it)
                lockings.emplace(QUuid(it.key()),
                                 static_cast<PreForm::Core::ModelLocking>(it.value().toInt()));
            project<const decltype(lockings) &>(function, runner, provider, lockings);
            break;
        }
        case Method::setHiddenModels: {
            const auto values = ids(argument<QVariantList>(args));
            project<const QSet<QUuid> &>(function, runner, provider, values);
            break;
        }
        case Method::setModelDisplayNames: {
            const auto values = ids(argument<QVariantList>(args));
            project<const QSet<QUuid> &, const QString &>(function, runner, provider, values,
                                                          argument<QString>(args, 2));
            break;
        }
        case Method::oneOff_setSelectedModels: {
            const auto values = ids(argument<QVariantList>(args));
            project<int, const QSet<QUuid> &>(function, runner, provider, volume, values);
            break;
        }
        case Method::oneOff_selectOthers:
        case Method::oneOff_selectAllModels:
        case Method::oneOff_deselectAllModels:
        case Method::oneOff_selectNextModel:
        case Method::oneOff_selectPreviousModel:
            project<int>(function, runner, provider, volume);
            break;
        case Method::oneOff_shiftSelectedModelIndex:
            project<int, int>(function, runner, provider, volume, argument<int>(args));
            break;
        case Method::setBuildVolumeName:
            run<int, QString>(function, runner, argument<int>(args), argument<QString>(args, 2));
            break;
        case Method::setWorkspace:
            run<PreForm::Core::Workspace>(
                function, runner, static_cast<PreForm::Core::Workspace>(argument<int>(args)));
            break;
        case Method::startNewProject:
            run<PreForm::Core::Workspace, bool>(
                function, runner, static_cast<PreForm::Core::Workspace>(argument<int>(args)),
                argument<bool>(args, 2));
            break;
        default:
            return -1;
        }
        return 1;
    } catch (...) {
        return -1;
    }
}
