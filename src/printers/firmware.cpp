#include "native/sdk.hpp"
#include <QtCore/QCoreApplication>
#include <QtCore/QMetaObject>
#include <QtCore/QObject>
#include <QtCore/QPointer>
#include <QtCore/QSemaphore>
#include <QtCore/QString>
#include <QtCore/QThread>
#include <QtCore/QUrl>
#include <QtCore/QVariant>
#include <array>
#include <atomic>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <functional>
#include <memory>
#include <mutex>
#include <new>
#include <string>
#include <thread>
#include <utility>

// The SDK's firmware download task, constructed in place from its audited
// size and owning a copy of the caller's unfinished URL future.
namespace {
struct DestroyBase {
    void (*destroy)(void *);
    void operator()(void *memory) const {
        destroy(memory);
        ::operator delete(memory);
    }
};
} // namespace

struct FirmwareDownloadFunctions {
    const void *constructTask;
    const void *copyFuture;
    const void *destroyFuture;
    const void *makeHandle;
    size_t taskSize;
    size_t futureSize;
};

namespace {
FirmwareDownloadFunctions firmwareDownloadFunctions(uintptr_t base) {
    FirmwareDownloadFunctions f{};
    f.constructTask = preform::sdk::address(base, preform::offsets::construct_firmware_download);
    f.copyFuture = preform::sdk::address(base, preform::offsets::copy_url_future);
    f.destroyFuture = preform::sdk::address(base, preform::offsets::destroy_url_future);
    f.makeHandle = preform::sdk::address(base, preform::offsets::make_task_handle);
    f.taskSize = preform::sizes::firmware_download;
    f.futureSize = preform::sizes::url_future;
    return f;
}
} // namespace

extern "C" QObject *preform_make_firmware_download(uintptr_t base, const QUrl *source,
                                                   QObject *future, QString *message) noexcept {
    const FirmwareDownloadFunctions resolved = firmwareDownloadFunctions(base);
    const FirmwareDownloadFunctions *functions = &resolved;
    message->clear();
    try {
        if (!source || !future || !future->inherits("PreForm::Task::U_UrlResult") ||
            future->property("isFinished").toBool()) {
            *message = QStringLiteral("Expected an unfinished native URL result");
            return nullptr;
        }
        using Copy = void (*)(void *, const void *);
        using Destroy = void (*)(void *);
        const auto destroy =
            reinterpret_cast<Destroy>(const_cast<void *>(functions->destroyFuture));
        auto *futureMemory = ::operator new(functions->futureSize);
        try {
            reinterpret_cast<Copy>(const_cast<void *>(functions->copyFuture))(futureMemory, future);
        } catch (...) {
            ::operator delete(futureMemory);
            throw;
        }
        std::unique_ptr<void, DestroyBase> copy{futureMemory, {destroy}};
        auto *memory = ::operator new(functions->taskSize);
        QUrl url = *source;
        try {
            // GCC's nontrivial by-value arguments are caller-owned copies
            // passed indirectly. The native constructor moves/copies them into
            // its fields; the caller destroys the argument objects afterward.
            using Construct = void (*)(void *, QUrl *, void *);
            reinterpret_cast<Construct>(const_cast<void *>(functions->constructTask))(memory, &url,
                                                                                      copy.get());
        } catch (...) {
            ::operator delete(memory);
            throw;
        }
        std::unique_ptr<QObject> task{static_cast<QObject *>(memory)};
        using MakeHandle = std::unique_ptr<QObject> (*)(std::shared_ptr<QObject>);
        return reinterpret_cast<MakeHandle>(const_cast<void *>(functions->makeHandle))(
                   std::shared_ptr<QObject>{std::move(task)})
            .release();
    } catch (const std::exception &error) {
        *message = QString::fromUtf8(error.what());
    } catch (...) {
        *message = QStringLiteral("UnknownNativeException");
    }
    return nullptr;
}
