#pragma once
#include "http.hpp"
#include "native/sdk.hpp"
#include "project/volumes.hpp"
#include "task/task.hpp"
#include <QtCore/QObject>
#include <QtCore/QString>
#include <QtCore/QUuid>
#include <array>
#include <atomic>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <functional>
#include <memory>
#include <new>
#include <optional>
#include <string>
#include <utility>
#include <vector>

namespace preform::http {
inline uintptr_t imageBase;

template <typename Function> Function entry(uintptr_t address) {
    return preform::sdk::function<Function>(imageBase, address);
}
template <typename Function> Function method(const void *object, size_t slot) {
    return preform::sdk::virtualFunction<Function>(object, slot);
}
struct BuildVolumeValue {
    alignas(8) std::array<std::byte, 0x550> payload;
    BuildVolumeValue() = delete;
    explicit BuildVolumeValue(const void *source) {
        entry<void (*)(void *, const void *)>(preform::offsets::copy_build_volume)(this, source);
    }
    BuildVolumeValue(const BuildVolumeValue &other) : BuildVolumeValue(&other) {}
    BuildVolumeValue(BuildVolumeValue &&other) noexcept {
        entry<void (*)(void *, void *)>(move_volume)(this, &other);
    }
    ~BuildVolumeValue() {
        entry<void (*)(void *)>(preform::offsets::destroy_build_volume)(this);
    }
};
static_assert(sizeof(BuildVolumeValue) == 0x550 && alignof(BuildVolumeValue) == 8);

struct ProjectValue {
    alignas(8) std::array<std::byte, 0x68> payload;
    // Same copy sequence as the SDK's ProjectStore::projectSnapshot: retain
    // the QString and trailing Qt shared-data reference, clone the volumes.
    // The uninterpreted 32-byte metadata range is trivially copied upstream.
    explicit ProjectValue(const void *source) {
        preform::project::copyContext(imageBase, payload.data(), source);
    }
    ProjectValue(const ProjectValue &) = delete;
    ~ProjectValue() {
        entry<void (*)(void *)>(preform::offsets::destroy_project_context)(payload.data());
    }
};
static_assert(sizeof(ProjectValue) == 0x68 && alignof(ProjectValue) == 8);

struct CowValue {
    void *control = nullptr;
    const void *data = nullptr;
    CowValue() = default;
    CowValue(const CowValue &other) : control(other.control), data(other.data) {
        if (control)
            count().fetch_add(1, std::memory_order_relaxed);
    }
    CowValue(CowValue &&other) noexcept
        : control(std::exchange(other.control, nullptr)), data(std::exchange(other.data, nullptr)) {
    }
    ~CowValue() {
        if (control && count().fetch_sub(1, std::memory_order_acq_rel) == 1)
            method<void (*)(void *)>(control, 1)(control);
    }
    std::atomic<uint64_t> &count() const {
        return *reinterpret_cast<std::atomic<uint64_t> *>(static_cast<std::byte *>(control) + 8);
    }
    template <typename Value> static CowValue copyValue(const void *source, uintptr_t vtable) {
        struct Model {
            uintptr_t table;
            std::atomic<uint64_t> references;
            Value value;
        };
        static_assert(offsetof(Model, value) == 16);
        static_assert(sizeof(Model) == 16 + sizeof(Value));
        auto *model = new Model{imageBase + vtable + 16, 1, Value(source)};
        CowValue result;
        result.control = model;
        result.data = &model->value;
        return result;
    }
};
static_assert(sizeof(CowValue) == 16);
using Error = preform::task::NativeError;

template <typename T> struct ApiResult {
    union Storage {
        T value;
        Error error;
        Storage() {}
        ~Storage() {}
    } storage;
    bool valid;
    explicit ApiResult(T value) : valid(true) {
        new (&storage.value) T(std::move(value));
    }
    explicit ApiResult(Error error) : valid(false) {
        new (&storage.error) Error(std::move(error));
    }
    ApiResult(const ApiResult &) = delete;
    ApiResult(ApiResult &&other) noexcept : valid(other.valid) {
        if (valid)
            new (&storage.value) T(std::move(other.storage.value));
        else
            new (&storage.error) Error(std::move(other.storage.error));
    }
    ~ApiResult() {
        if (valid)
            std::destroy_at(&storage.value);
        else
            std::destroy_at(&storage.error);
    }
};
static_assert(sizeof(ApiResult<QUuid>) == 64 && offsetof(ApiResult<QUuid>, valid) == 56);
using Ids = std::vector<QUuid>;
static_assert(sizeof(ApiResult<Ids>) == 64 && offsetof(ApiResult<Ids>, valid) == 56);

// Exact pinned ProjectManager order. Native task objects already implement
// their typed I_TaskT result contract; QObject is only an owning handle here.
class ProjectManager {
  public:
    virtual ~ProjectManager() = default;
    virtual QUuid defaultBuildVolumeId() const = 0;
    virtual QUuid mostRecentBuildVolumeId() const = 0;
    virtual bool hasBuildVolume(const QUuid &) const = 0;
    virtual Ids buildVolumeIds() const = 0;
    virtual std::unique_ptr<QObject> acquire(const QUuid &) = 0;
    virtual std::unique_ptr<QObject> snapshot(const QUuid &) = 0;
    virtual ApiResult<QUuid> addBuildVolume(BuildVolumeValue) = 0;
    virtual ApiResult<Ids> addBuildVolumes(std::vector<BuildVolumeValue>, bool) = 0;
    virtual void removeBuildVolume(const QUuid &) = 0;
    virtual CowValue projectSnapshot() const = 0;
    virtual void setProjectName(QString) = 0;
};
class LeaseTable {
    alignas(8) std::array<std::byte, 16> storage;

  public:
    using Deliver = std::function<void(std::optional<BuildVolumeValue>, size_t)>;
    using Checkout = std::function<void(const QUuid &, Deliver)>;
    using Commit = std::function<void(const QUuid &, BuildVolumeValue &&, size_t, QString)>;
    LeaseTable(Checkout checkout, Commit commit) {
        entry<void (*)(void *, Checkout *, Commit *)>(construct_leases)(storage.data(), &checkout,
                                                                        &commit);
    }
    ~LeaseTable() {
        entry<void (*)(void *)>(destroy_leases)(storage.data());
    }
    void track(const QUuid &id) {
        entry<void (*)(void *, const QUuid &)>(track_volume)(storage.data(), id);
    }
    void forget(const QUuid &id) {
        entry<void (*)(void *, const QUuid &)>(forget_volume)(storage.data(), id);
    }
    std::unique_ptr<QObject> acquire(const QUuid &id) {
        return entry<std::unique_ptr<QObject> (*)(void *, const QUuid &)>(acquire_lease)(
            storage.data(), id);
    }
};

} // namespace preform::http
