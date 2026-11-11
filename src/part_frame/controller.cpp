#include "native/sdk.hpp"
#include "qt/abi.hpp"
#include "scene/metadata.hpp"
#include "scene/object.hpp"
#include "server_registry.hpp"
#include "task/task.hpp"
#include <QtCore/QCoreApplication>
#include <QtCore/QMetaProperty>
#include <QtCore/QMetaType>
#include <QtCore/QSet>
#include <QtCore/QStringList>
#include <QtCore/QThread>
#include <QtCore/QUuid>
#include <QtCore/QVariant>
#include <array>
#include <cstdio>
#include <cstdlib>
#include <mutex>
#include <optional>
#include <typeinfo>

namespace {
namespace offsets = preform::offsets;
using namespace preform::task;
using Scene = std::shared_ptr<const void>;
using preform::sdk::function;
using Copy = void (*)(void *, const void *);
using Destroy = void (*)(void *);
using Models = QSet<QUuid> (*)(const void *);
Scene snapshot(uintptr_t base, const void *source) {
    const auto release = [](void *p) { ::operator delete(p); };
    std::unique_ptr<void, decltype(release)> memory{::operator new(0x218), release};
    if (source)
        function<Copy>(base, offsets::copy_core_scene)(memory.get(), source);
    else
        function<Destroy>(base, offsets::construct_empty_scene)(memory.get());
    return Scene{memory.release(),
                 DestroyBase{function<Destroy>(base, offsets::destroy_core_scene)}};
}
struct Controller {
    uintptr_t base;
    Scene scene;
    QSet<QUuid> selected;
};
struct FrameProperties {
    QString mesh;
    std::array<double, 4> parameters;
};
static_assert(sizeof(FrameProperties) == 56 && offsetof(FrameProperties, parameters) == 24);
static_assert(sizeof(QVariant) == 32 && sizeof(std::optional<int>) == 8);

bool fullyRafted(const Controller &input) {
    for (const auto &id : input.selected) {
        const auto *model = function<const void *(*)(const void *, QUuid)>(
            input.base, offsets::scene_model)(input.scene.get(), id);
        if (!model ||
            !function<bool (*)(const void *)>(input.base, offsets::frame_model_has_supports)(model))
            return false;
        // The pinned Model embeds GeneratedGeometry at+0x100. Its getter
        // returns the owning, non-null shared_ptr<Supports> by const reference.
        const auto &supports = function<const std::shared_ptr<const void> &(*)(const void *)>(
            input.base,
            offsets::frame_generated_supports)(static_cast<const std::byte *>(model) + 0x100);
        if (!supports)
            return false;
        const auto raft = function<std::optional<int> (*)(const void *)>(
            input.base, offsets::frame_raft_type)(supports.get());
        if (!raft || *raft != 0) // FullRaft; mini rafts are rejected by the desktop.
            return false;
    }
    return true;
}
Scene createFrame(const Controller &input, const QString &name,
                  const std::shared_ptr<void> &progress, const StopFlag &stop) {
    const preform::scene::ModelMetadata metadata{input.base, QString{}, name};
    // Exact desktop3.64.2 defaults, including the bundled mesh's reference size.
    const FrameProperties properties{QStringLiteral(":/models/PartFrameBaseMesh.stl"),
                                     {2.0, 1.7320507764816284, 2.0, 194.855712890625}};
    // GroupGeometryMetaData is a strong QVariant wrapper; the desktop supplies
    // its default null value, rather than cage-label or custom metadata.
    const QVariant groupMetadata;
    const auto release = [](void *p) { ::operator delete(p); };
    std::unique_ptr<void, decltype(release)> output{::operator new(0x218), release};
    using Create =
        void (*)(void *, const void *, QUuid, const void *, FrameProperties, const QVariant &,
                 const QSet<QUuid> &, std::shared_ptr<void>, const StopFlag &);
    function<Create>(input.base, offsets::frame_create)(
        output.get(), input.scene.get(), QUuid::createUuid(), metadata.get(), properties,
        groupMetadata, input.selected, progress, stop);
    return Scene{output.release(),
                 DestroyBase{function<Destroy>(input.base, offsets::destroy_core_scene)}};
}
std::unique_ptr<QObject> futureCopy(QObject *source, const char *name) {
    if (!source || !source->inherits(name) || source->thread() != QThread::currentThread())
        throw std::bad_cast{};
    const auto type = QMetaType::fromName(name);
    if (type.sizeOf() != 40 || type.alignOf() != 8 || !type.isCopyConstructible())
        throw std::bad_cast{};
    auto *copy = static_cast<QObject *>(type.create(source));
    if (!copy)
        throw std::bad_cast{};
    return std::unique_ptr<QObject>{copy};
}
enum class Result { Unexpected, Unsupported, Created };
struct Output {
    std::mutex mutex;
    Result result = Result::Unexpected;
    Scene scene;
};
struct Publication : QObject {
    uintptr_t base;
    std::shared_ptr<Output> output;
    std::unique_ptr<QObject> sceneFuture, errorFuture;
    QString unsupported, unexpected;
    bool published = false;

    static void changed(void *value) noexcept {
        auto &self = *static_cast<Publication *>(value);
        try {
            if (self.published)
                return;
            self.published = true;
            Scene result;
            Result code;
            {
                const std::lock_guard lock(self.output->mutex);
                result = self.output->scene;
                code = self.output->result;
            }
            if (code == Result::Created && result) {
                const auto object = preform::scene::object(self.base, result.get());
                auto *pointer = object.get();
                const auto *meta = self.sceneFuture->metaObject();
                const auto property = meta->property(meta->indexOfProperty("data"));
                const QVariant data{property.metaType(), &pointer};
                if (property.write(self.sceneFuture.get(), data))
                    return;
            } else if (self.errorFuture->setProperty("data", code == Result::Unsupported
                                                                 ? self.unsupported
                                                                 : self.unexpected)) {
                return;
            }
        } catch (...) {
        }
        std::fputs("{\"event\":\"native_service_update_failed\",\"service\":\"PartFrame\",\"code\":"
                   "\"FrameFuturePublicationFailed\"}\n",
                   stderr);
        std::_Exit(1);
    }
};
} // namespace

extern "C" void *preform_frame_controller(uintptr_t base) noexcept {
    if (!base)
        return nullptr;
    try {
        return new Controller{base, snapshot(base, nullptr), {}};
    } catch (...) {
        return nullptr;
    }
}
extern "C" void preform_frame_release(void *value) noexcept {
    delete static_cast<Controller *>(value);
}
extern "C" QObject *preform_frame_scene(void *value) noexcept {
    try {
        const auto &self = *static_cast<const Controller *>(value);
        return preform::scene::object(self.base, self.scene.get()).release();
    } catch (...) {
        return nullptr;
    }
}
extern "C" int preform_frame_set_scene(void *value, const QObject *object) noexcept {
    if (!object)
        return 0;
    try {
        auto &self = *static_cast<Controller *>(value);
        const auto *source = preform::scene::core(object);
        if (!source)
            return -1;
        if (function<bool (*)(const void *, const void *)>(self.base, offsets::core_scene_equal)(
                self.scene.get(), source))
            return 0;
        self.scene = snapshot(self.base, source);
        return 1;
    } catch (...) {
        return -1;
    }
}
extern "C" int preform_frame_selection(void *value) noexcept {
    try {
        auto &self = *static_cast<Controller *>(value);
        self.selected =
            function<Models>(self.base, offsets::project_selected_ids)(self.scene.get());
        return 1;
    } catch (...) {
        return -1;
    }
}
extern "C" int preform_frame_names(void *value, QVariant *output) noexcept {
    try {
        const auto &self = *static_cast<const Controller *>(value);
        const auto ids =
            function<Models>(self.base, offsets::scene_all_model_ids)(self.scene.get());
        QStringList names;
        for (const auto &id : ids) {
            const auto *model = function<const void *(*)(const void *, QUuid)>(
                self.base, offsets::scene_model)(self.scene.get(), id);
            if (!model)
                return -1;
            const auto *metadata = function<const void *(*)(const void *)>(
                self.base, offsets::frame_model_metadata)(model);
            names.append(function<QString (*)(const void *)>(
                self.base, offsets::model_metadata_display_name)(metadata));
        }
        *output = std::move(names);
        return 1;
    } catch (...) {
        return -1;
    }
}
extern "C" QObject *preform_frame_task(void *value, QObject *sceneFuture, QObject *errorFuture,
                                       const QString *name, const QString *unsupported,
                                       const QString *unexpected) noexcept {
    if (!value || !name || !unsupported || !unexpected)
        return nullptr;
    try {
        const auto *application = QCoreApplication::instance();
        if (!application || application->thread() != QThread::currentThread())
            return nullptr;
        const auto input = *static_cast<const Controller *>(value);
        const auto base = input.base;
        auto publication = std::make_unique<Publication>();
        publication->base = base;
        publication->output = std::make_shared<Output>();
        publication->sceneFuture = futureCopy(sceneFuture, "PreForm::Core::U_QmlScene");
        publication->errorFuture = futureCopy(errorFuture, "U_QString");
        publication->unsupported = *unsupported;
        publication->unexpected = *unexpected;
        const auto state = publication->output;
        const auto failed = function<MakeError>(base, offsets::lambda_task_failed);
        const auto aborted = function<MakeError>(base, offsets::lambda_task_aborted);
        NativeCallback callback = [input, state, name = *name, failed, aborted](
                                      const std::shared_ptr<void> &progress, const StopFlag &stop) {
            try {
                if (stop && stop->load())
                    return NativeResult::error(aborted);
                if (!fullyRafted(input)) {
                    const std::lock_guard lock(state->mutex);
                    state->result = Result::Unsupported;
                } else {
                    auto result = createFrame(input, name, progress, stop);
                    const std::lock_guard lock(state->mutex);
                    state->scene = std::move(result);
                    state->result = Result::Created;
                }
                return NativeResult{};
            } catch (...) {
                return NativeResult::error(stop && stop->load() ? aborted : failed);
            }
        };
        std::unique_ptr<QObject> handle{
            makeRegular(base, QStringLiteral("Create Frame"), std::move(callback), nullptr)};
        // TaskHandle releases its task before forwarding completion. Own the
        // publication here and connect before QML observers so both the result
        // and its future writers survive that release on the application thread.
        auto *receiver = publication.get();
        if (!preform_on_signal(handle.get(), "returning(PreForm::Task::I_Task::ReturnStatus)",
                               receiver, Publication::changed, receiver))
            return nullptr;
        receiver->setParent(handle.get());
        publication.release();
        return handle.release();
    } catch (...) {
        return nullptr;
    }
}
