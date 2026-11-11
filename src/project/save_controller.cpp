#include "native/sdk.hpp"
#include "project/preview.hpp"
#include "project/volumes.hpp"
#include <QtCore/QCoreApplication>
#include <QtCore/QMetaObject>
#include <QtCore/QObject>
#include <QtCore/QThread>
#include <QtCore/QUrl>
#include <QtCore/private/qobject_p.h>
#include <QtGui/QImage>
#include <atomic>
#include <cstring>
#include <limits>
#include <map>
#include <memory>
#include <optional>
#include <vector>

namespace PreForm::CoreRendering {
struct R_Data;
namespace Shader {
class R_ShaderManager;
}
namespace Texture {
class R_TextureManager;
}
class R_ViewManager;
// Pinned native interface: QObject only, then draw at vtable slot twelve.
// Concrete adapters forward metadata to the SDK and own their C++ destruction.
class I_RenderTask : public QObject {
  public:
    virtual void draw(const R_Data &, const Shader::R_ShaderManager &,
                      const Texture::R_TextureManager &, R_ViewManager &) = 0;
};
static_assert(sizeof(I_RenderTask) == 16);
} // namespace PreForm::CoreRendering

namespace {
using preform::sdk::function;
namespace offsets = preform::offsets;
using preform::project::OwnedProjectContext;
using preform::project::ThumbnailSettings;
using preform::project::VolumeSpan;
using Thumbnails = std::vector<std::optional<QImage>>;
using Rendered = void (*)(void *, bool);

struct SaveSnapshot {
    uintptr_t base;
    OwnedProjectContext project;
    ThumbnailSettings settings;
    Thumbnails images;
    std::atomic_bool canceled = false;

    SaveSnapshot(uintptr_t library, const void *source, const int *indices, size_t count,
                 const QString *name, const ThumbnailSettings &preview, bool render)
        : base(library), project(base, source, indices, count, name), settings(preview) {
        if (render)
            images.resize(volumeCount());
    }
    VolumeSpan volumes() const {
        VolumeSpan result;
        std::memcpy(&result,
                    static_cast<const std::byte *>(project.get()) + preform::project::volumesOffset,
                    sizeof(result));
        return result;
    }
    size_t volumeCount() const {
        const auto span = volumes();
        return span.begin ? (span.end - span.begin) / preform::project::volumeSize : 0;
    }
    const void *scene(size_t index) const {
        const auto *volume = volumes().begin + index * preform::project::volumeSize;
        const auto *cow =
            function<const void *(*)(const void *)>(base, offsets::volume_scene)(volume);
        // BuildVolumeContext::scene() returns the owning COW, not Core::Scene.
        const void *value;
        std::memcpy(&value, static_cast<const std::byte *>(cow) + sizeof(void *), sizeof(value));
        return value;
    }
};
using Snapshot = std::shared_ptr<SaveSnapshot>;

class ThumbnailViews {
    uintptr_t base;
    // GNU std::map header: color+padding, root, leftmost, rightmost, count.
    // The native factory constructs it; its native erase routine owns all nodes.
    alignas(8) std::array<std::byte, 48> storage;

  public:
    ThumbnailViews(uintptr_t library, const void *scene, void *buffers) : base(library) {
        static_assert(sizeof(std::map<int, int>) == 48);
        function<void (*)(void *, const void *, void *)>(base, offsets::make_thumbnail_views)(
            storage.data(), scene, buffers);
    }
    ~ThumbnailViews() {
        void *root;
        std::memcpy(&root, storage.data() + 16, sizeof(root));
        // The pinned optimized _M_erase.isra.0 takes only its node argument.
        function<void (*)(void *)>(base, offsets::destroy_thumbnail_views)(root);
    }
    const void *get() const {
        return storage.data();
    }
};

// Native I_RenderTask adds draw after QObject's twelve vtable slots, with no
// data beyond QObject. Preserve its metadata and signals, while C++ owns this
// subclass and its destructor. No SDK vtable or object memory is patched.
class SaveThumbnailRenderTask final : public PreForm::CoreRendering::I_RenderTask {
    Snapshot snapshot;
    size_t index;

  public:
    SaveThumbnailRenderTask(Snapshot owner, size_t position)
        : snapshot(std::move(owner)), index(position) {}
    const QMetaObject *metaObject() const override {
        return reinterpret_cast<const QMetaObject *>(snapshot->base +
                                                     offsets::render_task_meta_object);
    }
    void *qt_metacast(const char *name) override {
        return function<void *(*)(void *, const char *)>(snapshot->base,
                                                         offsets::render_task_metacast)(this, name);
    }
    int qt_metacall(QMetaObject::Call call, int method, void **arguments) override {
        return function<int (*)(void *, QMetaObject::Call, int, void **)>(
            snapshot->base, offsets::render_task_metacall)(this, call, method, arguments);
    }
    void draw(const PreForm::CoreRendering::R_Data &,
              const PreForm::CoreRendering::Shader::R_ShaderManager &shader,
              const PreForm::CoreRendering::Texture::R_TextureManager &texture,
              PreForm::CoreRendering::R_ViewManager &) override {
        const auto base = snapshot->base;
        try {
            if (snapshot->canceled.load(std::memory_order_acquire)) {
                function<void (*)(void *)>(base, offsets::render_task_failed)(this);
                return;
            }
            const auto *scene = snapshot->scene(index);
            const auto buffers =
                function<std::shared_ptr<void> (*)()>(base, offsets::make_thumbnail_buffers)();
            if (!scene || !buffers)
                throw std::runtime_error("SaveThumbnailSceneUnavailable");
            const ThumbnailViews views(base, scene, buffers.get());
            using Render = QImage (*)(const void *, const void *, const void *, ThumbnailSettings,
                                      const void *);
            auto image = function<Render>(base, offsets::render_thumbnail_with_views)(
                scene, &shader, &texture, snapshot->settings, views.get());
            if (image.isNull())
                throw std::runtime_error("SaveThumbnailEmpty");
            snapshot->images[index] = std::move(image);
            function<void (*)(void *)>(base, offsets::render_task_succeeded)(this);
        } catch (...) {
            function<void (*)(void *)>(base, offsets::render_task_failed)(this);
        }
    }
};
bool observe(QObject *sender, const char *signal, QObject *context, Rendered callback, void *data,
             bool success) {
    const int index = sender->metaObject()->indexOfSignal(signal);
    if (index < 0)
        return false;
    auto *slot = QtPrivate::makeCallableObject<void (*)()>(
        [callback, data, success] { callback(data, success); });
    return bool(QObjectPrivate::connect(sender, index, context, slot, Qt::QueuedConnection));
}
} // namespace

extern "C" void *preform_capture_save_project(uintptr_t base, const void *project,
                                              const int *indices, size_t count, const QString *name,
                                              const ThumbnailSettings *settings, bool render,
                                              size_t *volumes) noexcept {
    if (!base || !project || !settings || !volumes || (count && !indices))
        return nullptr;
    try {
        auto snapshot =
            std::make_shared<SaveSnapshot>(base, project, indices, count, name, *settings, render);
        *volumes = snapshot->volumeCount();
        return new Snapshot(std::move(snapshot));
    } catch (...) {
        return nullptr;
    }
}
extern "C" void preform_release_save_project(void *pointer) noexcept {
    const std::unique_ptr<Snapshot> owner{static_cast<Snapshot *>(pointer)};
    (*owner)->canceled.store(true, std::memory_order_release);
}
extern "C" bool preform_queue_save_thumbnails(void *pointer, QObject *scheduler, QObject *context,
                                              Rendered callback, void *data) noexcept {
    try {
        if (!pointer || !scheduler || !context || !callback ||
            context->thread() != QThread::currentThread() ||
            !scheduler->inherits("PreForm::CoreRendering::RenderTaskScheduler"))
            return false;
        const auto snapshot = *static_cast<Snapshot *>(pointer);
        std::vector<std::shared_ptr<PreForm::CoreRendering::I_RenderTask>> jobs;
        for (size_t index = 0; index < snapshot->volumeCount(); ++index) {
            auto task = std::shared_ptr<SaveThumbnailRenderTask>(
                new SaveThumbnailRenderTask(snapshot, index),
                [](auto *task) { task->deleteLater(); });
            if (!observe(task.get(), "Succeeded()", context, callback, data, true) ||
                !observe(task.get(), "Failed()", context, callback, data, false))
                return false;
            jobs.push_back(std::move(task));
        }
        using Queue = void (*)(QObject *, std::shared_ptr<PreForm::CoreRendering::I_RenderTask>);
        const auto queue = function<Queue>(snapshot->base, offsets::queue_render_task);
        for (auto &job : jobs)
            queue(scheduler, std::move(job));
        return true;
    } catch (...) {
        return false;
    }
}
extern "C" QObject *preform_make_captured_project_save(void *pointer, void *api,
                                                       const QUrl *destination) noexcept {
    if (!pointer || !api || !destination || !destination->isLocalFile())
        return nullptr;
    try {
        const auto snapshot = *static_cast<Snapshot *>(pointer);
        if (snapshot->canceled.load(std::memory_order_acquire))
            return nullptr;
        using Save = std::unique_ptr<QObject> (*)(void *, const void *, std::string, Thumbnails);
        auto task = function<Save>(snapshot->base, offsets::make_save_project_task)(
            api, snapshot->project.get(), destination->toLocalFile().toStdString(),
            snapshot->images);
        if (!task)
            return nullptr;
        using Handle = std::unique_ptr<QObject> (*)(std::shared_ptr<QObject>);
        return function<Handle>(snapshot->base, offsets::make_task_handle)(
                   std::shared_ptr<QObject>{std::move(task)})
            .release();
    } catch (...) {
        return nullptr;
    }
}
