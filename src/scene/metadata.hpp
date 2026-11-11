#pragma once
#include "native/sdk.hpp"
#include <QtCore/QString>
#include <array>
#include <cstddef>
#include <utility>

namespace preform::scene {
// The native constructor/destructor own both QStrings, DisplayNameType and map.
class ModelMetadata {
    alignas(8) std::array<std::byte, 64> storage;
    void (*destroy)(void *);

  public:
    ModelMetadata(uintptr_t base, QString source, QString displayName, int nameType = 0)
        : destroy(sdk::function<void (*)(void *)>(base, offsets::destroy_model_metadata)) {
        sdk::function<void (*)(void *, QString, QString, int)>(
            base, offsets::construct_model_metadata)(storage.data(), std::move(source),
                                                     std::move(displayName), nameType);
    }
    ModelMetadata(const ModelMetadata &) = delete;
    ModelMetadata &operator=(const ModelMetadata &) = delete;
    ~ModelMetadata() {
        destroy(storage.data());
    }
    const void *get() const {
        return storage.data();
    }
};
} // namespace preform::scene
