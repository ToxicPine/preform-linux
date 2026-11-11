#pragma once
#include "native/sdk.hpp"
#include <QtCore/QObject>
#include <QtCore/QString>
#include <atomic>
#include <cstddef>
#include <cstdint>
#include <functional>
#include <memory>
#include <new>
#include <string>
#include <utility>

namespace preform::task {
// Regular-task construction entry points, resolved from the SDK image base.
struct CallbackTaskFunctions {
    const void *constructBase;
    const void *destroyBase;
    const void *baseVtable;
    const void *taskVtable;
    const void *makeState;
    const void *makeHandle;
    const void *failed;
    const void *aborted;
};

inline CallbackTaskFunctions callbackTaskFunctions(uintptr_t base) {
    CallbackTaskFunctions f{};
    f.constructBase = sdk::address(base, offsets::construct_task);
    f.destroyBase = sdk::address(base, offsets::destroy_regular_task_base);
    f.baseVtable = sdk::vtable(base, offsets::regular_task_base_vtable);
    f.taskVtable = sdk::vtable(base, offsets::regular_task_vtable);
    f.makeState = sdk::address(base, offsets::make_regular_task_state);
    f.makeHandle = sdk::address(base, offsets::make_task_handle);
    f.failed = sdk::address(base, offsets::lambda_task_failed);
    f.aborted = sdk::address(base, offsets::lambda_task_aborted);
    return f;
}
// Native Error's category/code/policy remain opaque and are initialized by the
// SDK. Only its std::string message is edited. Preserve nontrivial movement:
// copying opaque bytes would leave short strings pointing at expired storage.
struct NativeError {
    const void *category;
    uint32_t code;
    std::string message;
    uint32_t policy;
};
static_assert(sizeof(NativeError) == 56);
static_assert(offsetof(NativeError, message) == 16);
static_assert(offsetof(NativeError, policy) == 48);
using MakeError = void (*)(void *);

struct NativeResult {
    union Storage {
        std::byte value;
        NativeError error;
        Storage() : value{} {}
        ~Storage() {}
    } storage;
    bool valid = true;

    NativeResult() = default;
    NativeResult(const NativeResult &) = delete;
    NativeResult(NativeResult &&other) noexcept : valid(other.valid) {
        if (!valid)
            new (&storage.error) NativeError(std::move(other.storage.error));
    }
    ~NativeResult() {
        if (!valid)
            std::destroy_at(&storage.error);
    }

    static NativeResult error(MakeError factory, const QString &message = {}) {
        NativeResult result;
        factory(&result.storage.error);
        result.valid = false;
        if (!message.isEmpty()) {
            const auto text = message.toUtf8();
            result.storage.error.message.assign(text.constData(), size_t(text.size()));
        }
        return result;
    }
};
static_assert(sizeof(NativeResult) == 64);
static_assert(offsetof(NativeResult, valid) == 56);

// The native std::function invoker passes references to its two argument
// wrappers. Each wraps a shared_ptr; borrow them without copying Progress or
// StopToken objects. The SDK owns their construction and destruction.
using StopFlag = std::shared_ptr<const std::atomic_bool>;
using NativeCallback = std::function<NativeResult(std::shared_ptr<void>, StopFlag)>;
static_assert(sizeof(NativeCallback) == 32);

struct DestroyBase {
    void (*destroy)(void *);
    void operator()(void *memory) const {
        destroy(memory);
        ::operator delete(memory);
    }
};

// SDK task construction owns the Qt context and runs the callable on its worker.
QObject *makeRegular(uintptr_t base, const QString &, NativeCallback, std::unique_ptr<QObject>);
} // namespace preform::task
