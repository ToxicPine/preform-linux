#include "native/sdk.hpp"
#include <memory>
#include <new>

// I_PreFormApi::create returns a unique_ptr, not a shared_ptr. Adopt it once
// before passing shared ownership to SDK consumers and QML-owned API handles.
// The interface isn't a QObject; use its audited deleting-destructor slot.
extern "C" bool preform_share_api(void *storage, void *object) noexcept {
    static_assert(sizeof(std::shared_ptr<void>) == 2 * sizeof(void *));
    const auto destroy = [](void *api) {
        preform::sdk::virtualFunction<void (*)(void *)>(api, 1)(api);
    };
    try {
        new (storage) std::shared_ptr<void>(object, destroy);
        return true;
    } catch (...) {
        // shared_ptr invokes the deleter if allocating its control block fails.
        return false;
    }
}
