#pragma once
// Exception containment at extern "C" bridge boundaries. Results are 1 for
// success, 0 for a rejected input carrying the SDK's own message, and -1 for
// boundary failures. Fallback diagnostics are stable codes, not prose.
#include <QtCore/QObject>
#include <QtCore/QString>
#include <cstddef>
#include <exception>
#include <memory>
#include <new>
#include <stdexcept>

namespace preform::bridge {
template <typename Action> int translateExceptions(QString &message, Action action) noexcept {
    message.clear();
    try {
        return action();
    } catch (const std::bad_alloc &) {
        message = QStringLiteral("NativeOutOfMemory");
        return -1;
    } catch (const std::exception &error) {
        message = QString::fromUtf8(error.what());
        if (message.isEmpty())
            message = QStringLiteral("NativeOperationFailed");
        return 0;
    } catch (...) {
        message = QStringLiteral("UnknownNativeException");
        return -1;
    }
}

// Allocate a native QObject of the SDK's audited size and construct it in
// place. The SDK's deleting destructor later owns its payloads.
template <typename Construct>
std::unique_ptr<QObject> nativeObject(size_t providerSize, Construct construct) {
    if (providerSize < sizeof(QObject))
        throw std::runtime_error("Invalid native QObject size");
    const auto releaseStorage = [](void *value) { ::operator delete(value); };
    std::unique_ptr<void, decltype(releaseStorage)> storage{::operator new(providerSize),
                                                            releaseStorage};
    construct(storage.get());
    // The constructed QObject's native deleting destructor owns its knob payloads.
    return std::unique_ptr<QObject>{static_cast<QObject *>(storage.release())};
}
} // namespace preform::bridge
