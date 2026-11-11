#include "native/sdk.hpp"
#include <QtCore/QString>
#include <QtCore/QVariantMap>
#include <memory>
#include <new>

namespace {
using preform::sdk::function;
namespace offsets = preform::offsets;
using Destroy = void (*)(void *);
struct Deleter {
    Destroy destroy;
    void operator()(void *memory) const noexcept {
        destroy(memory);
        ::operator delete(memory);
    }
};
} // namespace

extern "C" void *preform_scoped_logger_create(uintptr_t base, const QString *name,
                                              const QVariantMap *properties) noexcept {
    // Pinned SDK: flags at 0/1, QString at 8, map at 32, clock at 40,
    // exception count at 48. The desktop allocation is likewise 56 bytes.
    void *memory = nullptr;
    try {
        memory = ::operator new(56);
        using Construct = void (*)(void *, QString, QVariantMap);
        function<Construct>(base, offsets::construct_scoped_logger)(memory, *name, *properties);
    } catch (...) {
        ::operator delete(memory);
        return nullptr;
    }
    std::unique_ptr<void, Deleter> logger(
        memory, {function<Destroy>(base, offsets::destroy_scoped_logger)});
    try {
        using Start = void (*)(void *, QVariantMap);
        function<Start>(base, offsets::start_scoped_logger)(memory, {});
        return logger.release();
    } catch (...) {
        return nullptr;
    }
}

extern "C" void preform_scoped_logger_destroy(uintptr_t base, void *logger) noexcept {
    if (logger)
        Deleter{function<Destroy>(base, offsets::destroy_scoped_logger)}(logger);
}

extern "C" bool preform_scoped_logger_event(uintptr_t base, void *logger, int event,
                                            const QString *step,
                                            const QVariantMap *properties) noexcept {
    try {
        if (event == 1) {
            using Step = void (*)(void *, const QString &, QVariantMap);
            function<Step>(base, offsets::step_scoped_logger)(logger, *step, *properties);
        } else {
            using Done = void (*)(void *, int, QVariantMap);
            function<Done>(base, offsets::finish_scoped_logger)(logger, event, *properties);
        }
        return true;
    } catch (...) {
        return false;
    }
}
