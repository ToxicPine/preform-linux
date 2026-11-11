#pragma once
// The SDK's boost::json conversion and schema validation, shared by the
// validator and print-setting resolution. Only this header maps their offsets.
#include "native/sdk.hpp"
#include <QtCore/QString>
#include <QtCore/QVariantMap>
#include <array>
#include <cstddef>
#include <cstdint>
#include <memory>
#include <stdexcept>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

namespace preform::json {
struct JsonFunctions {
    const void *createValidator;
    const void *destroyValidator;
    const void *fromVariantMap;
    const void *destroyValue;
    const void *validate;
};
static_assert(sizeof(JsonFunctions) == 5 * sizeof(void *));

inline JsonFunctions functions(uintptr_t base) {
    JsonFunctions f{};
    f.createValidator = preform::sdk::address(base, preform::offsets::create_json_validator);
    f.destroyValidator = preform::sdk::address(base, preform::offsets::destroy_json_validator);
    f.fromVariantMap = preform::sdk::address(base, preform::offsets::json_from_variant_map);
    f.destroyValue = preform::sdk::address(base, preform::offsets::destroy_json_value);
    f.validate = preform::sdk::address(base, preform::offsets::validate_json);
    return f;
}

using Destroy = void (*)(void *);
using CreateValidator = void (*)(void **);
using FromVariantMap = void (*)(void *, const QVariantMap &);
// JsonRefWithTrace's native constructor copies a vector of 64-byte layers.
// Each layer consists of two GCC-ABI strings; the root trace is an empty vector.
using TraceLayer = std::pair<std::string, std::string>;
using Trace = std::vector<TraceLayer>;
using Validate = void (*)(const void *, const void *, std::string_view, const Trace &);
static_assert(sizeof(TraceLayer) == 64);
static_assert(sizeof(Trace) == 24);

template <typename Action>
int withJson(const JsonFunctions &functions, const QVariantMap &map, Action action) {
    void *validator = nullptr;
    reinterpret_cast<CreateValidator>(const_cast<void *>(functions.createValidator))(&validator);
    if (!validator)
        throw std::runtime_error("Native JSON validator was not created");
    const std::unique_ptr<void, Destroy> validatorOwner{
        validator, reinterpret_cast<Destroy>(const_cast<void *>(functions.destroyValidator))};
    // JsonWithTrace stores the 24-byte boost::json::value before its trace.
    alignas(8) std::array<std::byte, 24> value;
    reinterpret_cast<FromVariantMap>(const_cast<void *>(functions.fromVariantMap))(value.data(),
                                                                                   map);
    const std::unique_ptr<void, Destroy> valueOwner{
        value.data(), reinterpret_cast<Destroy>(const_cast<void *>(functions.destroyValue))};
    const Trace trace;
    return action(validator, value.data(), trace);
}

// 1: valid, 0: rejected with the SDK's diagnostic, -1: boundary failure.
int validate(const JsonFunctions &functions, const QVariantMap &map, std::string_view schema,
             QString &message) noexcept;
} // namespace preform::json
