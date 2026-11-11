#include "native/sdk.hpp"
#include <QtCore/QObject>
#include <QtCore/QStringList>
#include <QtCore/QUuid>
#include <QtCore/QVariantList>
#include <QtCore/QVariantMap>
#include <cstddef>
#include <string>
#include <utility>
#include <vector>

// Keep the SDK's owning std::vector<QUuid> and native exceptions inside C++.
// The returned QVariantList owns its values; no borrowed registry storage escapes.
extern "C" bool preform_print_setting_ids(uintptr_t base, const void *registry,
                                          QVariantList *result) noexcept {
    if (!base || !registry || !result)
        return false;
    try {
        using GetIds = void (*)(std::vector<QUuid> *, const void *);
        std::vector<QUuid> ids;
        preform::sdk::function<GetIds>(base, preform::offsets::print_setting_ids)(&ids, registry);
        QVariantList values;
        values.reserve(static_cast<qsizetype>(ids.size()));
        for (const auto &id : ids)
            values.append(id);
        *result = std::move(values);
        return true;
    } catch (...) {
        return false;
    }
}
