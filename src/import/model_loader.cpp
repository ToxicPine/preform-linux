#include "import/source_jobs.hpp"
#include "native/sdk.hpp"
#include "scene/metadata.hpp"
#include "scene/object.hpp"
#include "task/task.hpp"
#include <QtCore/QObject>
#include <QtCore/QPointer>
#include <QtCore/QScopeGuard>
#include <QtCore/QSet>
#include <QtCore/QStringList>
#include <QtCore/QUrl>
#include <QtCore/QUuid>
#include <QtCore/QVariantList>
#include <QtCore/QVariantMap>
#include <algorithm>
#include <array>
#include <atomic>
#include <cmath>
#include <cstddef>
#include <cstring>
#include <exception>
#include <functional>
#include <memory>
#include <mutex>
#include <optional>
#include <set>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>

struct ModelLoadFunctions {
    const void *makeTask;
    const void *makeHandle;
    const void *copyScene;
    const void *destroyScene;
    const void *copyKnobs;
    const void *errorMessage;
    const void *resultPipeVtable;
    const void *postprocessorResultVtable;
    const void *postprocessorPipeVtable;
    const void *readerVtable;
    const void *needsRepair;
    const void *hasError;
    const void *loadErrors;
    const void *loadWarnings;
    const void *visibleModelIds;
    const void *modelsVolume;
    const void *makeConstant;
    const void *constantVtable;
    const void *makeRepair;
    const void *unitsManager;
    const void *unitsInvoker;
    const void *sceneModel;
    const void *modelBoundingBox;
    const void *likelyInches;
    const void *sceneBounds;
    const void *sceneCorrection;
    const void *makeRepairWorker;
    const void *makePostprocessWorker;
    const void *regularWorkerVtable;
    const void *resultConstantVtable;
    const void *destroyModel;
    const void *makeScaleSmallWorker;
    const void *modelFitsVolumeBox;
    const void *sceneFitsAnyOrientation;
    const void *makeScaleLargeWorker;
};

namespace {
ModelLoadFunctions modelLoadFunctions(uintptr_t base) {
    ModelLoadFunctions f{};
    f.makeTask = preform::sdk::address(base, preform::offsets::make_model_import_task);
    f.makeHandle = preform::sdk::address(base, preform::offsets::make_task_handle);
    f.copyScene = preform::sdk::address(base, preform::offsets::copy_core_scene);
    f.destroyScene = preform::sdk::address(base, preform::offsets::destroy_core_scene);
    f.copyKnobs = preform::sdk::address(base, preform::offsets::copy_material_provider);
    f.errorMessage = preform::sdk::address(base, preform::offsets::task_error_message);
    f.resultPipeVtable = preform::sdk::vtable(base, preform::offsets::model_result_pipe_vtable);
    f.postprocessorResultVtable =
        preform::sdk::vtable(base, preform::offsets::model_postprocessor_result_pipe_vtable);
    f.postprocessorPipeVtable =
        preform::sdk::vtable(base, preform::offsets::model_postprocessor_pipe_vtable);
    f.readerVtable = preform::sdk::vtable(base, preform::offsets::model_reader_task_vtable);
    f.needsRepair = preform::sdk::address(base, preform::offsets::model_needs_repair);
    f.hasError = preform::sdk::address(base, preform::offsets::model_has_load_error);
    f.loadErrors = preform::sdk::address(base, preform::offsets::model_load_errors);
    f.loadWarnings = preform::sdk::address(base, preform::offsets::model_load_warnings);
    f.visibleModelIds = preform::sdk::address(base, preform::offsets::scene_visible_model_ids);
    f.modelsVolume = preform::sdk::address(base, preform::offsets::scene_models_volume_mm3);
    f.makeConstant =
        preform::sdk::address(base, preform::offsets::make_model_processor_constant_task);
    f.constantVtable =
        preform::sdk::vtable(base, preform::offsets::model_processor_constant_vtable);
    f.makeRepair = preform::sdk::address(base, preform::offsets::make_model_repair_task);
    f.unitsManager = preform::sdk::address(base, preform::offsets::model_units_manager);
    f.unitsInvoker = preform::sdk::address(base, preform::offsets::model_units_invoker);
    f.sceneModel = preform::sdk::address(base, preform::offsets::scene_model);
    f.modelBoundingBox = preform::sdk::address(base, preform::offsets::model_bounding_box);
    f.likelyInches = preform::sdk::address(base, preform::offsets::model_likely_inches);
    f.sceneBounds = preform::sdk::address(base, preform::offsets::scene_printer_bounds);
    f.sceneCorrection = preform::sdk::address(base, preform::offsets::scene_print_scale_correction);
    f.makeRepairWorker = preform::sdk::address(base, preform::offsets::make_model_repair_worker);
    f.makePostprocessWorker =
        preform::sdk::address(base, preform::offsets::make_model_postprocess_worker);
    f.regularWorkerVtable = preform::sdk::vtable(base, preform::offsets::regular_task_vtable);
    f.resultConstantVtable =
        preform::sdk::vtable(base, preform::offsets::model_result_constant_vtable);
    f.destroyModel = preform::sdk::address(base, preform::offsets::destroy_core_model);
    f.makeScaleSmallWorker =
        preform::sdk::address(base, preform::offsets::make_model_scale_small_worker);
    f.modelFitsVolumeBox = preform::sdk::address(base, preform::offsets::model_fits_volume_box);
    f.sceneFitsAnyOrientation =
        preform::sdk::address(base, preform::offsets::scene_fits_any_orientation);
    f.makeScaleLargeWorker =
        preform::sdk::address(base, preform::offsets::make_model_scale_large_worker);
    return f;
}
} // namespace

namespace {
using Destroy = void (*)(void *);
using Copy = void (*)(void *, const void *);
using MakeTask = std::unique_ptr<QObject> (*)(void *, const void *, std::string);
using MakeHandle = std::unique_ptr<QObject> (*)(std::shared_ptr<QObject>);
using Processors = std::vector<std::shared_ptr<void>>;
using ProcessorContinuation = std::function<std::unique_ptr<QObject>(Processors)>;
static_assert(sizeof(Processors) == 3 * sizeof(void *));
static_assert(sizeof(std::shared_ptr<void>) == 2 * sizeof(void *));
static_assert(sizeof(ProcessorContinuation) == 4 * sizeof(void *));

struct SceneAndKnobs {
    alignas(8) std::array<std::byte, 0x218> scene;
    std::shared_ptr<QObject> knobs;
};
static_assert(sizeof(SceneAndKnobs) == 0x228);
static_assert(offsetof(SceneAndKnobs, knobs) == 0x218);

// ModelImportTaskArgs from I_PreFormApi's filename overload and the server's
// ImportModelCommand::runOn. The trailing flag selects split vs combined CAD
// bodies; it is independent of the two tessellation values.
struct CadTessellation {
    double chordalUm;
    double angleDeg;
};
static_assert(sizeof(CadTessellation) == 16);
struct ModelImportArguments {
    std::string file;
    std::array<std::byte, 32> policies{};
    CadTessellation tessellation;
    bool splitModels;

    ModelImportArguments(std::string source, double chordal, double angle, bool split)
        : file(std::move(source)), tessellation{chordal, angle}, splitModels(split) {
        const int defaultPolicy = 1;
        std::memcpy(policies.data() + 8, &defaultPolicy, sizeof(defaultPolicy));
    }
};
static_assert(sizeof(ModelImportArguments) == 88);
static_assert(offsetof(ModelImportArguments, policies) == 0x20);
static_assert(offsetof(ModelImportArguments, tessellation) == 0x40);
static_assert(offsetof(ModelImportArguments, splitModels) == 0x50);

struct BoundingBox {
    std::array<float, 3> minimum;
    std::array<float, 3> maximum;
};
struct PrintScaleCorrection {
    float x = 1;
    float y = 1;
    float z = 1;
};
static_assert(sizeof(BoundingBox) == 24);
static_assert(sizeof(PrintScaleCorrection) == 12);

// PrinterBounds is a native virtual wrapper around a not_null<shared_ptr>.
// Its destructor only resets that shared ownership. Keep the wire vptr while
// using C++ to copy/release the actual control block across owning task calls.
struct PrinterBounds {
    const void *vtable = nullptr;
    std::shared_ptr<const void> implementation;
};
static_assert(sizeof(PrinterBounds) == 24);
static_assert(offsetof(PrinterBounds, implementation) == 8);

struct NativeModel {
    alignas(16) std::array<std::byte, 0x2d0> storage;
    Destroy destroy;

    NativeModel(const ModelLoadFunctions &f, const void *processor)
        : destroy(reinterpret_cast<Destroy>(const_cast<void *>(f.destroyModel))) {
        const void *source;
        std::memcpy(&source, static_cast<const std::byte *>(processor) + 0x18, sizeof(source));
        if (!source)
            throw std::runtime_error("The loaded model has no native model source");
        // Same virtual getter/StopToken as the SDK scaling methods. Native
        // vector destruction independently confirms Core::Model's 0x2d0 stride.
        using StopToken = std::shared_ptr<const std::atomic_bool>;
        using ReadModel = void (*)(void *, const void *, const StopToken &);
        const auto *vtable = *static_cast<const ReadModel *const *>(source);
        const StopToken stop = std::make_shared<const std::atomic_bool>(false);
        vtable[2](storage.data(), source, stop);
    }
    NativeModel(const NativeModel &) = delete;
    NativeModel &operator=(const NativeModel &) = delete;
    ~NativeModel() {
        destroy(storage.data());
    }
};

struct NativeScene {
    alignas(8) std::array<std::byte, 0x218> storage;
    Destroy destroy;

    NativeScene(const ModelLoadFunctions &f, const void *scene)
        : destroy(reinterpret_cast<Destroy>(const_cast<void *>(f.destroyScene))) {
        reinterpret_cast<Copy>(const_cast<void *>(f.copyScene))(storage.data(), scene);
    }
    NativeScene(uintptr_t base, const NativeScene &target, const NativeScene &incoming,
                bool preserveLayout)
        : destroy(target.destroy) {
        using Import = void (*)(void *, const void *, const void *, bool);
        preform::sdk::function<Import>(base, preform::offsets::copy_scene_with_imported_models)(
            storage.data(), target.storage.data(), incoming.storage.data(), preserveLayout);
    }
    NativeScene(const NativeScene &) = delete;
    NativeScene &operator=(const NativeScene &) = delete;
    ~NativeScene() {
        destroy(storage.data());
    }
};

bool modelLikelyInches(const ModelLoadFunctions &f, const void *model) {
    using Box = BoundingBox (*)(const void *, bool, const PrintScaleCorrection &);
    using Small = bool (*)(const BoundingBox &);
    const auto box = reinterpret_cast<Box>(const_cast<void *>(f.modelBoundingBox))(
        model, false, PrintScaleCorrection{});
    return reinterpret_cast<Small>(const_cast<void *>(f.likelyInches))(box);
}

BoundingBox printerBox(const PrinterBounds &bounds) {
    using Box = BoundingBox (*)(const void *);
    const auto *source = bounds.implementation.get();
    if (!source)
        throw std::runtime_error("The native scene has no printer bounds");
    const auto *vtable = *static_cast<const Box *const *>(source);
    return vtable[3](source);
}

bool modelTooBig(const ModelLoadFunctions &f, const void *scene, const BoundingBox &box,
                 const PrintScaleCorrection &correction, const void *model) {
    using FitsBox = bool (*)(const void *, const BoundingBox &, const PrintScaleCorrection &);
    if (reinterpret_cast<FitsBox>(const_cast<void *>(f.modelFitsVolumeBox))(model, box, correction))
        return false;
    // Preserve the desktop's oriented-box fallback. The SDK's scene operation
    // also applies ModelPose scale/units to its PCA input vertices; the recovered
    // desktop fallback multiplies raw vertices only by material correction.
    using FitsOriented = bool (*)(const void *, const void *);
    return !reinterpret_cast<FitsOriented>(const_cast<void *>(f.sceneFitsAnyOrientation))(scene,
                                                                                          model);
}

struct PipelineOwner {
    std::unique_ptr<QObject> pipeline;
    // Declared last so the finished reader dies before its metadata creators.
    std::unique_ptr<QObject> originalReader;
};

struct ModelReadBatch;

struct ModelLoad {
    uintptr_t base;
    ModelLoadFunctions functions;
    PrinterBounds bounds;
    PrintScaleCorrection correction;
    BoundingBox volumeBox;
    std::unique_ptr<NativeScene> target;
    std::unique_ptr<NativeScene> incoming;
    std::shared_ptr<PipelineOwner> owner;
    std::shared_ptr<QObject> reader;
    std::shared_ptr<QObject> task;
    std::unique_ptr<QObject> prepared;
    QPointer<QObject> handle;
    std::shared_ptr<ModelReadBatch> batch;
    bool batchReading = false;
    bool raw;
    bool worker = false;
    bool staged = false;
    bool postprocessed = false;
    bool scaledSmall = false;
    bool scaledLarge = false;
};

// The reader callback returns native expected<Processors, Task::Error>. The
// error is larger than the vector; its discriminator remains at byte 56.
struct ModelReaderResult {
    union Storage {
        Processors value;
        preform::task::NativeError error;
        Storage() : value{} {}
        ~Storage() {}
    } storage;
    bool valid = true;
    ModelReaderResult() = default;
    ModelReaderResult(const ModelReaderResult &) = delete;
    ModelReaderResult(ModelReaderResult &&other) noexcept : valid(other.valid) {
        if (valid)
            storage.value = std::move(other.storage.value);
        else {
            std::destroy_at(&storage.value);
            new (&storage.error) preform::task::NativeError(std::move(other.storage.error));
        }
    }
    ~ModelReaderResult() {
        if (valid)
            std::destroy_at(&storage.value);
        else
            std::destroy_at(&storage.error);
    }
};
static_assert(sizeof(ModelReaderResult) == 64);
static_assert(offsetof(ModelReaderResult, valid) == 56);
using ModelReaderCallback =
    std::function<ModelReaderResult(std::shared_ptr<void>, preform::task::StopFlag)>;
static_assert(sizeof(ModelReaderCallback) == 32);

struct ModelReadBatch {
    struct Source {
        std::shared_ptr<PipelineOwner> owner;
        const ModelReaderCallback *read;
    };
    std::vector<Source> sources;
    std::mutex gate;
    std::optional<Processors> values;
    QString error;
};

struct PhaseOwner {
    std::shared_ptr<PipelineOwner> pipeline;
    std::unique_ptr<QObject> task;
};

QObject *installPhase(ModelLoad &loaded, std::unique_ptr<QObject> task) {
    auto owner = std::make_shared<PhaseOwner>();
    owner->pipeline = loaded.owner;
    owner->task = std::move(task);
    const std::shared_ptr<QObject> next{owner, owner->task.get()};
    auto handle =
        reinterpret_cast<MakeHandle>(const_cast<void *>(loaded.functions.makeHandle))(next);
    if (!handle)
        throw std::runtime_error("The SDK returned no model phase task handle");
    const QPointer<QObject> nextHandle{handle.get()};
    loaded.batchReading = false;
    loaded.task = next;
    loaded.handle = nextHandle;
    return handle.release();
}

Processors processorValues(const ModelLoad &loaded) {
    if (loaded.batch) {
        const std::lock_guard lock(loaded.batch->gate);
        if (!loaded.batch->values)
            throw std::runtime_error("ModelReadBatchUnavailable");
        return *loaded.batch->values;
    }
    if (!loaded.reader)
        throw std::runtime_error("No retained model-reader result is available");
    const auto *bytes = reinterpret_cast<const std::byte *>(loaded.reader.get());
    if (bytes[0x70] != std::byte{1})
        throw std::runtime_error("The model reader returned no result");
    auto models = *reinterpret_cast<const Processors *>(bytes + 0x58);
    if (models.empty())
        throw std::runtime_error("No mesh models were found in the file");
    for (const auto &model : models)
        if (!model)
            throw std::runtime_error("The model reader returned a null processor");
    return models;
}

// SceneContents is one owning vector of 72-byte SceneItems. Keep its native
// elements opaque; SDK constructors/destructors own each model COW and child
// vector. setSceneContents takes its nontrivial value indirectly and may move
// the buffer. Cleanup also handles its equal-contents path, which does not move.
struct ImportedSceneContents {
    struct alignas(8) Item {
        std::array<std::byte, 72> storage;
    };
    struct Metadata {
        std::array<std::byte, 12> storage{};
    };
    static_assert(sizeof(Item) == 72);
    static_assert(sizeof(Metadata) == 12);
    static_assert(sizeof(std::vector<Item>) == 24);
    uintptr_t base;
    std::vector<Item> items;

    explicit ImportedSceneContents(uintptr_t image, size_t count) : base(image) {
        items.reserve(count);
    }
    ImportedSceneContents(const ImportedSceneContents &) = delete;
    ~ImportedSceneContents() {
        for (auto &item : items)
            preform::sdk::function<Destroy>(base,
                                            preform::offsets::destroy_import_scene_item)(&item);
    }
    void append(const void *model) {
        alignas(8) std::array<std::byte, 16> cow{};
        preform::sdk::function<Copy>(base, preform::offsets::models_copy_model_cow)(cow.data(),
                                                                                    model);
        const auto release = qScopeGuard([&] {
            preform::sdk::function<Destroy>(base,
                                            preform::offsets::models_destroy_model_cow)(cow.data());
        });
        // Exact desktop metadata: new imported items are visible and selected;
        // locking and the remaining flags use their zero defaults.
        Metadata metadata;
        metadata.storage[0] = std::byte{1};
        metadata.storage[1] = std::byte{1};
        const auto id = QUuid::createUuid();
        using Construct = void (*)(void *, QUuid, void *, Metadata, int, std::vector<Item>);
        items.emplace_back();
        try {
            preform::sdk::function<Construct>(base, preform::offsets::construct_import_scene_item)(
                &items.back(), id, cow.data(), metadata, 0, {});
        } catch (...) {
            items.pop_back();
            throw;
        }
    }
    void setOn(void *scene) {
        using Set = void (*)(void *, void *);
        preform::sdk::function<Set>(base, preform::offsets::set_scene_contents)(scene, &items);
    }
};

bool processorFailed(const ModelLoadFunctions &functions, const void *processor) {
    if (!processor)
        return true;
    using Strings = QStringList (*)(const void *);
    using Predicate = bool (*)(const void *);
    return !reinterpret_cast<Strings>(const_cast<void *>(functions.loadErrors))(processor)
                .isEmpty() ||
           reinterpret_cast<Predicate>(const_cast<void *>(functions.hasError))(processor);
}

const NativeScene &incomingScene(ModelLoad &loaded) {
    if (loaded.incoming)
        return *loaded.incoming;
    if (!loaded.raw || !loaded.postprocessed || !loaded.target)
        throw std::runtime_error("ImportedModelsNotProcessed");
    const auto models = processorValues(loaded);
    ImportedSceneContents contents{loaded.base, models.size()};
    for (const auto &processor : models) {
        // Desktop preparation logs failed processors and omits them. Scan and
        // silent reload can reach this point with a mix of good and bad files.
        if (processorFailed(loaded.functions, processor.get()))
            continue;
        const NativeModel model{loaded.functions, processor.get()};
        contents.append(model.storage.data());
    }
    // Match the desktop's getImportedScene: captured settings, imported-only
    // contents, original model poses. Placement belongs to the later commit.
    auto scene = std::make_unique<NativeScene>(loaded.functions, loaded.target->storage.data());
    contents.setOn(scene->storage.data());
    loaded.incoming = std::move(scene);
    return *loaded.incoming;
}

std::unique_ptr<QObject> wrapImportedModels(uintptr_t base, const void *scene,
                                            const QSet<QUuid> &ids, const QString *groupName) {
    if (!groupName || groupName->isEmpty() || ids.isEmpty())
        return preform::scene::object(base, scene);
    const preform::scene::ModelMetadata metadata{base, QString{}, *groupName};
    const auto release = [](void *memory) { ::operator delete(memory); };
    std::unique_ptr<void, decltype(release)> memory{::operator new(0x218), release};
    using Group = void (*)(void *, const void *, const void *, const QSet<QUuid> &);
    preform::sdk::function<Group>(base, preform::offsets::copy_scene_with_new_group)(
        memory.get(), scene, metadata.get(), ids);
    const std::unique_ptr<void, preform::task::DestroyBase> grouped{
        memory.release(),
        {preform::sdk::function<Destroy>(base, preform::offsets::destroy_core_scene)}};
    return preform::scene::object(base, grouped.get());
}

const std::set<QUuid> &importedIds(const std::byte *result) {
    // The SDK's ImportModelCommand consumes the imported ID set at +0x228,
    // following SceneAndKnobsOld. Native copy/move paths agree on this layout.
    static_assert(sizeof(std::set<QUuid>) == 0x30);
    return *reinterpret_cast<const std::set<QUuid> *>(result + 0x228);
}

void checkVtable(const QObject *object, const void *expected) {
    if (!object || *reinterpret_cast<const void *const *>(object) != expected)
        throw std::runtime_error("Unexpected native model-loading task layout");
}

QObject *readerSource(QObject *task, size_t offset, const void *vtable, const void *sourceVtable) {
    checkVtable(task, vtable);
    const auto *bytes = reinterpret_cast<const std::byte *>(task);
    QObject *source;
    std::memcpy(&source, bytes + offset, sizeof(source));
    checkVtable(source, sourceVtable);
    return source;
}

std::unique_ptr<QObject> assembleModelTask(const ModelLoad &loaded, Processors models) {
    const auto &f = loaded.functions;
    auto *assembler = readerSource(loaded.owner->pipeline.get(), 0x378, f.resultPipeVtable,
                                   f.postprocessorResultVtable);
    const auto &assemble = *reinterpret_cast<const ProcessorContinuation *>(
        reinterpret_cast<const std::byte *>(assembler) + 0x380);
    auto task = assemble(std::move(models));
    checkVtable(task.get(), f.resultConstantVtable);
    return task;
}

const std::byte *processedResult(const ModelLoad &loaded) {
    if (loaded.raw)
        throw std::runtime_error("No processed model result is available");
    const auto *source = loaded.prepared ? loaded.prepared.get() : loaded.task.get();
    const auto *bytes = reinterpret_cast<const std::byte *>(source);
    if (bytes[0x328] != std::byte{1})
        throw std::runtime_error("No processed model result is available");
    return bytes + 0x58;
}

bool ready(const ModelLoad &loaded, int status, QString &message) {
    if (status == 0 && loaded.handle)
        return true;
    if (status == 1 && loaded.batchReading) {
        const std::lock_guard lock(loaded.batch->gate);
        message = loaded.batch->error;
    } else if (status == 1) {
        const auto *bytes = reinterpret_cast<const std::byte *>(loaded.task.get());
        const size_t errorOffset = loaded.worker ? 0x60 : loaded.raw ? 0x78 : 0x330;
        const size_t engaged = loaded.worker ? 0x98 : loaded.raw ? 0xb0 : 0x368;
        if (bytes[engaged] == std::byte{1}) {
            using Message = QString (*)(const void *);
            message = reinterpret_cast<Message>(const_cast<void *>(loaded.functions.errorMessage))(
                bytes + errorOffset);
        } else {
            message = QStringLiteral("The native model-loading task failed");
        }
    } else if (status == 2) {
        message = QStringLiteral("Model loading was canceled");
    } else {
        message = QStringLiteral("No completed model-loading task is available");
    }
    return false;
}
} // namespace

namespace {
std::unique_ptr<ModelLoad> makeModelLoad(uintptr_t base, void *api, const QUrl &url,
                                         const QObject *scene, const QObject *knobs,
                                         size_t knobsSize, bool raw, double chordal, double angle,
                                         bool split) {
    const QUrl *source = &url;
    const ModelLoadFunctions resolved = modelLoadFunctions(base);
    const ModelLoadFunctions *functions = &resolved;

    if (!std::isfinite(chordal) || !std::isfinite(angle) || chordal <= 0 || angle <= 0)
        throw std::invalid_argument("InvalidModelTolerances");

    if (!source->isLocalFile() || source->toLocalFile().isEmpty() ||
        source->toLocalFile().contains(QChar(u'\0')))
        throw std::invalid_argument("Expected a local model filename");
    const void *core = preform::scene::core(scene);
    if (!core || !knobs || !knobs->inherits("knobs::MaterialProvider"))
        throw std::invalid_argument("Expected a native scene and material provider");
    std::unique_ptr<void, Destroy> storage{::operator new(knobsSize),
                                           [](void *p) { ::operator delete(p); }};
    reinterpret_cast<Copy>(const_cast<void *>(functions->copyKnobs))(storage.get(), knobs);
    SceneAndKnobs inputs;
    inputs.knobs = std::shared_ptr<QObject>(static_cast<QObject *>(storage.release()));
    reinterpret_cast<Copy>(const_cast<void *>(functions->copyScene))(inputs.scene.data(), core);
    const std::unique_ptr<void, Destroy> sceneOwner{
        inputs.scene.data(),
        reinterpret_cast<Destroy>(const_cast<void *>(functions->destroyScene))};
    std::unique_ptr<QObject> task;
    if (chordal == 10 && angle == 5 && split) {
        task = reinterpret_cast<MakeTask>(const_cast<void *>(functions->makeTask))(
            api, &inputs, source->toLocalFile().toStdString());
    } else {
        const ModelImportArguments arguments{source->toLocalFile().toStdString(), chordal, angle,
                                             split};
        using MaterialOverride = std::optional<std::shared_ptr<const QObject>>;
        static_assert(sizeof(MaterialOverride) == 24);
        using Import = std::unique_ptr<QObject> (*)(void *, const void *,
                                                    const ModelImportArguments &, MaterialOverride);
        task =
            preform::sdk::function<Import>(base, preform::offsets::make_model_import_with_options)(
                api, &inputs, arguments, MaterialOverride{});
    }
    checkVtable(task.get(), functions->resultPipeVtable);
    auto owner = std::make_shared<PipelineOwner>();
    owner->pipeline = std::move(task);
    QObject *selected = owner->pipeline.get();
    if (raw) {
        selected = readerSource(selected, 0x378, functions->resultPipeVtable,
                                functions->postprocessorResultVtable);
        selected = readerSource(selected, 0x378, functions->postprocessorResultVtable,
                                functions->postprocessorPipeVtable);
        selected = readerSource(selected, 0xc0, functions->postprocessorPipeVtable,
                                functions->postprocessorPipeVtable);
        selected = readerSource(selected, 0xc0, functions->postprocessorPipeVtable,
                                functions->readerVtable);
    }
    auto loaded = std::make_unique<ModelLoad>();
    loaded->base = base;
    loaded->functions = *functions;
    loaded->owner = owner;
    loaded->raw = raw;
    // Start only the reader, but retain the entire unstarted pipeline so
    // its metadata creators and copied scene/knobs outlive that reader.
    loaded->task = std::shared_ptr<QObject>(owner, selected);
    if (raw) {
        loaded->reader = loaded->task;
        using Bounds = PrinterBounds (*)(const void *);
        using Correction = PrintScaleCorrection (*)(const void *);
        loaded->bounds = reinterpret_cast<Bounds>(const_cast<void *>(functions->sceneBounds))(
            inputs.scene.data());
        loaded->correction = reinterpret_cast<Correction>(
            const_cast<void *>(functions->sceneCorrection))(inputs.scene.data());
        if (!loaded->bounds.vtable || !loaded->bounds.implementation)
            throw std::runtime_error("The native scene has no printer bounds");
        loaded->volumeBox = printerBox(loaded->bounds);
        loaded->target = std::make_unique<NativeScene>(*functions, inputs.scene.data());
    }
    return loaded;
}

const ModelReaderCallback &modelReaderCallback(const ModelLoad &loaded) {
    const auto *reader = loaded.reader.get();
    checkVtable(reader, loaded.functions.readerVtable);
    // LambdaTask<Processors>::startTask reads State at +0xc0. Its native State
    // factory moves this std::function to +0x60 (manager +0x70, invoker +0x78).
    // Borrow it while retaining the unstarted owning pipeline; never edit it.
    const void *state;
    std::memcpy(&state, reinterpret_cast<const std::byte *>(reader) + 0xc0, sizeof(state));
    if (!state)
        throw std::runtime_error("ModelReaderStateUnavailable");
    const auto &callback = *reinterpret_cast<const ModelReaderCallback *>(
        static_cast<const std::byte *>(state) + 0x60);
    if (!callback)
        throw std::runtime_error("ModelReaderCallbackUnavailable");
    return callback;
}
} // namespace

extern "C" void *preform_make_model_load_task(uintptr_t base, void *api, const QUrl *source,
                                              const QObject *scene, const QObject *knobs,
                                              size_t knobsSize, bool raw, double chordal,
                                              double angle, bool split, QObject **handle,
                                              QString *message) noexcept {
    *handle = nullptr;
    message->clear();
    try {
        auto loaded =
            makeModelLoad(base, api, *source, scene, knobs, knobsSize, raw, chordal, angle, split);
        auto result = reinterpret_cast<MakeHandle>(
            const_cast<void *>(loaded->functions.makeHandle))(loaded->task);
        if (!result)
            throw std::runtime_error("NativeModelHandleUnavailable");
        loaded->handle = result.get();
        *handle = result.release();
        return loaded.release();
    } catch (const std::exception &error) {
        *message = QString::fromUtf8(error.what());
    } catch (...) {
        *message = QStringLiteral("UnknownNativeException");
    }
    return nullptr;
}

extern "C" void *preform_make_model_read_batch(uintptr_t base, void *api,
                                               const QVariantList *sources, const QObject *scene,
                                               const QObject *knobs, size_t knobsSize,
                                               double chordal, double angle, bool split,
                                               QObject **handle, QString *message) noexcept {
    *handle = nullptr;
    message->clear();
    try {
        if (!sources || sources->size() < 2)
            throw std::invalid_argument("ExpectedMultipleModelFiles");
        const auto batch = std::make_shared<ModelReadBatch>();
        std::unique_ptr<ModelLoad> loaded;
        for (const auto &source : *sources) {
            auto item = makeModelLoad(base, api, source.toUrl(), scene, knobs, knobsSize, true,
                                      chordal, angle, split);
            batch->sources.push_back({item->owner, &modelReaderCallback(*item)});
            if (!loaded)
                loaded = std::move(item);
        }
        const auto functions = preform::task::callbackTaskFunctions(base);
        const auto failed = reinterpret_cast<preform::task::MakeError>(functions.failed);
        const auto aborted = reinterpret_cast<preform::task::MakeError>(functions.aborted);
        preform::task::NativeCallback read = [batch, base, failed,
                                              aborted](const std::shared_ptr<void> &progress,
                                                       const preform::task::StopFlag &stop) {
            try {
                using Children = std::vector<std::shared_ptr<void>> (*)(void *, size_t);
                const auto children = preform::sdk::function<Children>(
                    base, preform::offsets::make_progress_children)(progress.get(),
                                                                    batch->sources.size());
                if (children.size() != batch->sources.size())
                    throw std::runtime_error("ModelReadProgressMismatch");
                std::vector<std::optional<ModelReaderResult>> results(batch->sources.size());
                preform::model_import::readSources(batch->sources.size(), stop, [&](size_t index) {
                    results[index].emplace((*batch->sources[index].read)(children[index], stop));
                });
                if (stop && stop->load())
                    return preform::task::NativeResult::error(aborted);
                Processors values;
                for (auto &entry : results) {
                    if (!entry)
                        throw std::runtime_error("ModelReadResultUnavailable");
                    auto &result = *entry;
                    if (!result.valid) {
                        const std::lock_guard lock(batch->gate);
                        using Message = QString (*)(const void *);
                        batch->error = preform::sdk::function<Message>(
                            base, preform::offsets::task_error_message)(&result.storage.error);
                        auto failure = preform::task::NativeResult::error(failed);
                        failure.storage.error = std::move(result.storage.error);
                        return failure;
                    }
                    auto &models = result.storage.value;
                    values.insert(values.end(), std::make_move_iterator(models.begin()),
                                  std::make_move_iterator(models.end()));
                }
                if (stop && stop->load())
                    return preform::task::NativeResult::error(aborted);
                const std::lock_guard lock(batch->gate);
                batch->values = std::move(values);
                return preform::task::NativeResult{};
            } catch (...) {
                const std::lock_guard lock(batch->gate);
                batch->error = QStringLiteral("ModelReadBatchFailed");
                return preform::task::NativeResult::error(failed, batch->error);
            }
        };
        std::unique_ptr<QObject> task{preform::task::makeRegular(
            base, QStringLiteral("Loading..."), std::move(read), std::make_unique<QObject>())};
        if (!task)
            throw std::runtime_error("NativeModelBatchHandleUnavailable");
        loaded->batch = batch;
        loaded->batchReading = true;
        loaded->handle = task.get();
        *handle = task.release();
        return loaded.release();
    } catch (const std::exception &error) {
        *message = QString::fromUtf8(error.what());
    } catch (...) {
        *message = QStringLiteral("UnknownNativeException");
    }
    return nullptr;
}

extern "C" void preform_destroy_model_load(void *operation) noexcept {
    delete static_cast<ModelLoad *>(operation);
}

extern "C" QObject *preform_model_load_handle(const void *operation) noexcept {
    return static_cast<const ModelLoad *>(operation)->handle.data();
}

extern "C" int preform_model_load_error(const void *operation, int status,
                                        QString *message) noexcept {
    message->clear();
    try {
        ready(*static_cast<const ModelLoad *>(operation), status, *message);
        return 1;
    } catch (...) {
        *message = QStringLiteral("Could not read the native model-loading error");
        return 0;
    }
}

extern "C" int preform_model_read_metadata(const void *operation, int status, QVariantList *result,
                                           QString *message) noexcept {
    result->clear();
    message->clear();
    try {
        const auto &loaded = *static_cast<const ModelLoad *>(operation);
        if (!ready(loaded, status, *message))
            return 0;
        const auto models = processorValues(loaded);
        using Predicate = bool (*)(const void *);
        using Strings = QStringList (*)(const void *);
        const auto &f = loaded.functions;
        QVariantList rows;
        for (const auto &processor : models) {
            const auto *model = processor.get();
            const auto errors = reinterpret_cast<Strings>(const_cast<void *>(f.loadErrors))(model);
            // Preserve both I/O and post-processing errors. Desktop processing
            // omits these models but keeps their diagnostics for the dialog.
            const bool failed = !errors.isEmpty() ||
                                reinterpret_cast<Predicate>(const_cast<void *>(f.hasError))(model);
            bool small = false;
            bool large = false;
            if (!failed) {
                const NativeModel value(f, model);
                small = modelLikelyInches(f, value.storage.data());
                large = modelTooBig(f, loaded.target->storage.data(), loaded.volumeBox,
                                    loaded.correction, value.storage.data());
            }
            rows.append(QVariantMap{
                {QStringLiteral("hasError"), failed},
                {QStringLiteral("needsRepair"),
                 !failed && reinterpret_cast<Predicate>(const_cast<void *>(f.needsRepair))(model)},
                {QStringLiteral("likelyInches"), small},
                {QStringLiteral("tooBig"), large},
                {QStringLiteral("errors"), errors},
                {QStringLiteral("warnings"),
                 reinterpret_cast<Strings>(const_cast<void *>(f.loadWarnings))(model)}});
        }
        result->swap(rows);
        return 1;
    } catch (const std::exception &error) {
        *message = QString::fromUtf8(error.what());
    } catch (...) {
        *message = QStringLiteral("UnknownNativeException");
    }
    return -1;
}

extern "C" QObject *preform_process_model_read(void *operation, int status, bool repair,
                                               bool inches, QString *message) noexcept {
    message->clear();
    try {
        auto &loaded = *static_cast<ModelLoad *>(operation);
        if (!ready(loaded, status, *message))
            return nullptr;
        if (!loaded.raw || loaded.staged || loaded.owner->originalReader)
            throw std::runtime_error("No unprocessed model-reader result is available");
        // gsl::not_null<shared_ptr<ModelPostProcessor>> has the shared_ptr wire
        // representation. Copy strong ownership; never memcpy reference counts.
        using Constant = std::unique_ptr<QObject> (*)(Processors *);
        // The native factory captures whether all models are forced through
        // repair and the requested policy. 0 repairs as needed; 1 reports a
        // broken-model error (the API default); 2 forces repair; 3 skips it.
        enum class RepairPolicy : int { ifNeeded = 0, skip = 3 };
        struct RepairContext {
            bool force = false;
            std::array<std::byte, 3> padding{};
            RepairPolicy policy;
        };
        static_assert(sizeof(RepairContext) == 8);
        static_assert(offsetof(RepairContext, policy) == 4);
        using Repair = std::unique_ptr<QObject> (*)(const RepairContext *, Processors);
        auto models = processorValues(loaded);
        const auto &f = loaded.functions;
        using Strings = QStringList (*)(const void *);
        using Predicate = bool (*)(const void *);
        for (const auto &model : models) {
            if (!model ||
                !reinterpret_cast<Strings>(const_cast<void *>(f.loadErrors))(model.get())
                     .isEmpty() ||
                reinterpret_cast<Predicate>(const_cast<void *>(f.hasError))(model.get()))
                throw std::runtime_error("The model-reader result contains load errors");
        }
        auto *root = loaded.owner->pipeline.get();
        auto *assembler =
            readerSource(root, 0x378, f.resultPipeVtable, f.postprocessorResultVtable);
        auto *repairStage =
            readerSource(assembler, 0x378, f.postprocessorResultVtable, f.postprocessorPipeVtable);
        auto *loadChecks =
            readerSource(repairStage, 0xc0, f.postprocessorPipeVtable, f.postprocessorPipeVtable);
        auto *reader = readerSource(loadChecks, 0xc0, f.postprocessorPipeVtable, f.readerVtable);
        if (reader != loaded.task.get())
            throw std::runtime_error("The retained model reader is no longer current");
        // The pinned makeAdjustUnitsTask closure is a single ModelUnits enum
        // stored inline in libstdc++'s std::function. Its manager copies exactly
        // four bytes; verify both native callbacks before editing that policy.
        // ModelUnits::Inches (2) changes only ModelImportResult.importedIds.
        // The SDK owns the actual pose conversion and scene copy.
        auto *units = reinterpret_cast<std::byte *>(root) + 0x380;
        const void *manager;
        const void *invoker;
        int originalUnits;
        std::memcpy(&originalUnits, units, sizeof(originalUnits));
        std::memcpy(&manager, units + 2 * sizeof(void *), sizeof(manager));
        std::memcpy(&invoker, units + 3 * sizeof(void *), sizeof(invoker));
        if (manager != f.unitsManager || invoker != f.unitsInvoker || originalUnits != 0)
            throw std::runtime_error("Unexpected native model-units continuation layout");
        const auto makeConstant = reinterpret_cast<Constant>(const_cast<void *>(f.makeConstant));
        auto constant = makeConstant(&models);
        checkVtable(constant.get(), f.constantVtable);
        const auto makeRepair = reinterpret_cast<Repair>(const_cast<void *>(f.makeRepair));
        const RepairContext choice{.policy = repair ? RepairPolicy::ifNeeded : RepairPolicy::skip};
        ProcessorContinuation repairPolicy = [makeRepair, choice](Processors values) {
            return makeRepair(&choice, std::move(values));
        };
        const std::shared_ptr<QObject> completed{loaded.owner, root};
        auto handle = reinterpret_cast<MakeHandle>(const_cast<void *>(f.makeHandle))(completed);
        if (!handle)
            throw std::runtime_error("The SDK returned no model-processing task handle");
        const QPointer<QObject> nextHandle{handle.get()};
        // All allocations and validation precede these nonthrowing ownership
        // changes. The original reader remains alive for old handles/metadata.
        // No stage is removed, so native progress counts remain accurate.
        auto &continuation = *reinterpret_cast<ProcessorContinuation *>(
            reinterpret_cast<std::byte *>(repairStage) + 0xc8);
        continuation = std::move(repairPolicy);
        if (inches) {
            const int requestedUnits = 2;
            std::memcpy(units, &requestedUnits, sizeof(requestedUnits));
        }
        auto *replacement = constant.release();
        std::memcpy(reinterpret_cast<std::byte *>(loadChecks) + 0xc0, &replacement,
                    sizeof(replacement));
        loaded.owner->originalReader.reset(reader);
        loaded.task = completed;
        loaded.handle = nextHandle;
        loaded.raw = false;
        return handle.release();
    } catch (const std::exception &error) {
        *message = QString::fromUtf8(error.what());
    } catch (...) {
        *message = QStringLiteral("UnknownNativeException");
    }
    return nullptr;
}

extern "C" QObject *preform_model_read_phase(void *operation, int status, int phase,
                                             bool skipFailed, QString *message) noexcept {
    message->clear();
    try {
        auto &loaded = *static_cast<ModelLoad *>(operation);
        if (!ready(loaded, status, *message))
            return nullptr;
        if (!loaded.raw || phase < 0 || phase > 4)
            throw std::runtime_error("No model-reader phase is available");
        if (phase == 3 && (!loaded.postprocessed || loaded.scaledSmall || loaded.scaledLarge))
            throw std::runtime_error("No unscaled post-processed models are available");
        if (phase == 4 && (!loaded.postprocessed || loaded.scaledLarge))
            throw std::runtime_error("No unfitted post-processed models are available");
        if (phase == 0 && loaded.postprocessed)
            throw std::runtime_error("Repair must precede model post-processing");
        if (phase == 1 && loaded.postprocessed)
            throw std::runtime_error("The loaded models have already been post-processed");
        auto models = processorValues(loaded);
        const auto &f = loaded.functions;
        std::unique_ptr<QObject> task;
        if (phase == 2) {
            if (!loaded.staged || !loaded.postprocessed)
                throw std::runtime_error("The model processors have not completed post-processing");
            // Reuse the SDK's captured target scene and import options. This
            // creates its owning ConstTask<ModelImportResult> without repeating
            // repair, post-processing, or any source file reads.
            task = assembleModelTask(loaded, std::move(models));
        } else {
            using Predicate = bool (*)(const void *);
            const auto failed = [&](const auto &model) { return processorFailed(f, model.get()); };
            if (skipFailed)
                models.erase(std::remove_if(models.begin(), models.end(), failed), models.end());
            else if (std::any_of(models.begin(), models.end(), failed))
                throw std::runtime_error("ModelReaderContainsLoadErrors");
            if (phase == 0) {
                models.erase(std::remove_if(models.begin(), models.end(),
                                            [&](const auto &model) {
                                                return !reinterpret_cast<Predicate>(
                                                    const_cast<void *>(f.needsRepair))(model.get());
                                            }),
                             models.end());
                if (models.empty())
                    throw std::runtime_error("No loaded models need repair");
                using Repair = std::unique_ptr<QObject> (*)(Processors);
                task = reinterpret_cast<Repair>(const_cast<void *>(f.makeRepairWorker))(
                    std::move(models));
            } else {
                if (phase == 3 || phase == 4) {
                    models.erase(std::remove_if(
                                     models.begin(), models.end(),
                                     [&](const auto &model) {
                                         const NativeModel value(f, model.get());
                                         return phase == 3
                                                    ? !modelLikelyInches(f, value.storage.data())
                                                    : !modelTooBig(f, loaded.target->storage.data(),
                                                                   loaded.volumeBox,
                                                                   loaded.correction,
                                                                   value.storage.data());
                                     }),
                                 models.end());
                    if (models.empty())
                        throw std::runtime_error("No loaded models need the requested scaling");
                }
                using Postprocess =
                    std::unique_ptr<QObject> (*)(Processors, PrinterBounds, PrintScaleCorrection);
                const auto factory = phase == 3   ? f.makeScaleSmallWorker
                                     : phase == 4 ? f.makeScaleLargeWorker
                                                  : f.makePostprocessWorker;
                task = reinterpret_cast<Postprocess>(const_cast<void *>(factory))(
                    std::move(models), loaded.bounds, loaded.correction);
            }
            checkVtable(task.get(), f.regularWorkerVtable);
        }
        auto *handle = installPhase(loaded, std::move(task));
        loaded.worker = phase != 2;
        loaded.raw = phase != 2;
        loaded.staged = true;
        loaded.postprocessed = phase == 1 || phase == 3 || phase == 4;
        loaded.scaledSmall = loaded.scaledSmall || phase == 3;
        loaded.scaledLarge = loaded.scaledLarge || phase == 4;
        return handle;
    } catch (const std::exception &error) {
        *message = QString::fromUtf8(error.what());
    } catch (...) {
        *message = QStringLiteral("UnknownNativeException");
    }
    return nullptr;
}

extern "C" bool preform_prepare_model_read_result(void *operation, int status,
                                                  QString *message) noexcept {
    message->clear();
    try {
        auto &loaded = *static_cast<ModelLoad *>(operation);
        if (!ready(loaded, status, *message))
            return false;
        if (!loaded.raw || !loaded.postprocessed)
            throw std::runtime_error("No post-processed model reader is available");
        auto task = assembleModelTask(loaded, processorValues(loaded));
        // ConstTask materializes its optional value before scheduling completion.
        // Use that value without inventing another desktop progress phase.
        const auto *bytes = reinterpret_cast<const std::byte *>(task.get());
        if (bytes[0x328] != std::byte{1})
            throw std::runtime_error("The native constant task has no materialized result");
        loaded.prepared = std::move(task);
        loaded.raw = false;
        return true;
    } catch (const std::exception &error) {
        *message = QString::fromUtf8(error.what());
    } catch (...) {
        *message = QStringLiteral("UnknownNativeException");
    }
    return false;
}

extern "C" QObject *preform_model_result_scene(const void *operation, int status,
                                               const QString *groupName,
                                               QString *message) noexcept {
    message->clear();
    try {
        const auto &loaded = *static_cast<const ModelLoad *>(operation);
        if (!ready(loaded, status, *message))
            return nullptr;
        const auto *value = processedResult(loaded);
        if (importedIds(value).empty())
            throw std::runtime_error("No imported mesh models were returned");
        QSet<QUuid> selected;
        for (const auto &id : importedIds(value))
            selected.insert(id);
        return wrapImportedModels(loaded.base, value, selected, groupName).release();
    } catch (const std::exception &error) {
        *message = QString::fromUtf8(error.what());
    } catch (...) {
        *message = QStringLiteral("UnknownNativeException");
    }
    return nullptr;
}

extern "C" QObject *preform_model_import_scene(void *operation, int status, bool place,
                                               bool preserveLayout, const QString *groupName,
                                               QString *diagnostic) noexcept {
    diagnostic->clear();
    try {
        auto &loaded = *static_cast<ModelLoad *>(operation);
        if (!ready(loaded, status, *diagnostic))
            return nullptr;
        const auto &incoming = incomingScene(loaded);
        if (!place)
            return preform::scene::object(loaded.base, incoming.storage.data()).release();
        const NativeScene placed{loaded.base, *loaded.target, incoming, preserveLayout};
        // copyWithImportedScene gives incoming items fresh IDs. Match the
        // desktop's post-placement difference, so grouping uses committed IDs.
        QSet<QUuid> added;
        if (groupName && !groupName->isEmpty()) {
            using Ids = QSet<QUuid> (*)(const void *);
            const auto ids =
                preform::sdk::function<Ids>(loaded.base, preform::offsets::scene_visible_model_ids);
            added = ids(placed.storage.data());
            added.subtract(ids(loaded.target->storage.data()));
        }
        return wrapImportedModels(loaded.base, placed.storage.data(), added, groupName).release();
    } catch (...) {
        *diagnostic = QStringLiteral("ImportedSceneAssemblyFailed");
    }
    return nullptr;
}

extern "C" int preform_model_result_metadata(const void *operation, int status, QVariantMap *result,
                                             QString *message) noexcept {
    result->clear();
    message->clear();
    try {
        const auto &loaded = *static_cast<const ModelLoad *>(operation);
        if (!ready(loaded, status, *message))
            return 0;
        const auto *value = processedResult(loaded);
        using Ids = QSet<QUuid> (*)(const void *);
        using Volume = double (*)(const void *, const QSet<QUuid> &, bool);
        const auto ids =
            reinterpret_cast<Ids>(const_cast<void *>(loaded.functions.visibleModelIds))(value);
        const auto volume = reinterpret_cast<Volume>(
            const_cast<void *>(loaded.functions.modelsVolume))(value, ids, false);
        QVariantList imported;
        QVariantList small;
        QVariantList large;
        using Model = const void *(*)(const void *, QUuid);
        using Bounds = PrinterBounds (*)(const void *);
        using Correction = PrintScaleCorrection (*)(const void *);
        const auto &f = loaded.functions;
        const auto &newIds = importedIds(value);
        PrinterBounds bounds;
        BoundingBox volumeBox{};
        PrintScaleCorrection correction;
        if (!newIds.empty()) {
            bounds = reinterpret_cast<Bounds>(const_cast<void *>(f.sceneBounds))(value);
            volumeBox = printerBox(bounds);
            correction = reinterpret_cast<Correction>(const_cast<void *>(f.sceneCorrection))(value);
        }
        for (const auto &id : newIds) {
            imported.append(QVariant::fromValue(id));
            const auto *model =
                reinterpret_cast<Model>(const_cast<void *>(f.sceneModel))(value, id);
            if (!model)
                throw std::runtime_error("An imported model is missing from its result scene");
            if (modelLikelyInches(f, model))
                small.append(QVariant::fromValue(id));
            if (modelTooBig(f, value, volumeBox, correction, model))
                large.append(QVariant::fromValue(id));
        }
        // Nominal mesh volume in millimetres, before material compensation.
        *result = {{QStringLiteral("visibleModelCount"), ids.size()},
                   {QStringLiteral("volumeMm3"), volume},
                   {QStringLiteral("importedModelIds"), imported},
                   {QStringLiteral("smallModelIds"), small},
                   {QStringLiteral("largeModelIds"), large}};
        return 1;
    } catch (const std::exception &error) {
        *message = QString::fromUtf8(error.what());
    } catch (...) {
        *message = QStringLiteral("UnknownNativeException");
    }
    return -1;
}
