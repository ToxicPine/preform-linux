#include "native/bridge.hpp"
#include "native/json.hpp"

namespace preform::json {
int validate(const JsonFunctions &functions, const QVariantMap &map, std::string_view schema,
             QString &message) noexcept {
    return preform::bridge::translateExceptions(message, [&] {
        return withJson(functions, map,
                        [&](void *validator, const void *value, const Trace &trace) {
                            reinterpret_cast<Validate>(const_cast<void *>(functions.validate))(
                                validator, value, schema, trace);
                            return 1;
                        });
    });
}
} // namespace preform::json

extern "C" int preform_validate_json(uintptr_t base, const QVariantMap *map, const char *schema,
                                     size_t schemaLength, QString *message) noexcept {
    if (!base || !map || !schema || !message)
        return -1;
    return preform::json::validate(preform::json::functions(base), *map,
                                   std::string_view(schema, schemaLength), *message);
}
