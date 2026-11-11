#include "native/json.hpp"
#include <array>
#include <cstring>
#include <new>
#include <stdexcept>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

namespace {
enum class Mode {
    valid,
    rejected,
    emptyDiagnostic,
    unknown,
    noMemory,
    createFailure,
    convertFailure
};
Mode mode;
int validatorsDestroyed;
int valuesDestroyed;
bool argumentsValid;
constexpr unsigned magic = 0xabc123;
using Trace = std::vector<std::pair<std::string, std::string>>;

void create(void **result) {
    if (mode == Mode::createFailure)
        throw std::runtime_error("Cannot create validator");
    *result = new int(42);
}

void destroyValidator(void *object) {
    ++validatorsDestroyed;
    delete static_cast<int *>(object);
}

void convert(void *result, const QVariantMap &map) {
    if (mode == Mode::convertFailure)
        throw std::runtime_error("Cannot convert input");
    argumentsValid = map.value(QStringLiteral("name")).toString() == QStringLiteral("Test preset");
    std::memcpy(result, &magic, sizeof(magic));
}

void destroyValue(void *object) {
    unsigned value;
    std::memcpy(&value, object, sizeof(value));
    argumentsValid = argumentsValid && value == magic;
    ++valuesDestroyed;
}

void validate(const void *object, const void *value, std::string_view schema, const Trace &trace) {
    unsigned data;
    std::memcpy(&data, value, sizeof(data));
    argumentsValid = argumentsValid && *static_cast<const int *>(object) == 42 && data == magic &&
                     schema == "ScenePresets" && trace.empty();
    switch (mode) {
    case Mode::rejected:
        throw std::runtime_error("Invalid preset: 模型");
    case Mode::emptyDiagnostic:
        throw std::runtime_error("");
    case Mode::unknown:
        throw 123;
    case Mode::noMemory:
        throw std::bad_alloc();
    default:
        break;
    }
}
} // namespace

int main() {
    const preform::json::JsonFunctions functions{
        reinterpret_cast<const void *>(create), reinterpret_cast<const void *>(destroyValidator),
        reinterpret_cast<const void *>(convert), reinterpret_cast<const void *>(destroyValue),
        reinterpret_cast<const void *>(validate)};
    QVariantMap map;
    map.insert(QStringLiteral("name"), QStringLiteral("Test preset"));
    const std::array modes{Mode::valid,         Mode::rejected, Mode::emptyDiagnostic,
                           Mode::unknown,       Mode::noMemory, Mode::createFailure,
                           Mode::convertFailure};
    for (const auto current : modes) {
        mode = current;
        validatorsDestroyed = valuesDestroyed = 0;
        argumentsValid = true;
        QString message = QStringLiteral("Previous diagnostic");
        const int result = preform::json::validate(functions, map, "ScenePresets", message);
        const int expected = current == Mode::valid                                  ? 1
                             : current == Mode::unknown || current == Mode::noMemory ? -1
                                                                                     : 0;
        if (result != expected || !argumentsValid || message.isEmpty() != (current == Mode::valid))
            return 1;
        if (current == Mode::rejected && message != QString::fromUtf8("Invalid preset: 模型"))
            return 2;
        if (validatorsDestroyed != (current == Mode::createFailure ? 0 : 1))
            return 3;
        const bool valueCreated = current != Mode::createFailure && current != Mode::convertFailure;
        if (valuesDestroyed != (valueCreated ? 1 : 0))
            return 4;
    }
}
