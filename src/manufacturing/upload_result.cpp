#include "manufacturing.hpp"
#include "native/bridge.hpp"
#include "native/sdk.hpp"
#include <QtCore/QMetaProperty>
#include <QtCore/QPointer>
#include <QtCore/QUrl>
#include <QtCore/QVariant>
#include <memory>

namespace {
struct PendingUploadResult {
    std::unique_ptr<QObject> retained;
    QPointer<QObject> caller;
};

bool unfinished(const QObject *future) {
    return future && future->inherits("PreForm::Task::U_UrlResult") &&
           !future->property("isFinished").toBool();
}
} // namespace

extern "C" void *preform_copy_manufacturing_upload_result(uintptr_t base, QObject *future,
                                                          QObject **retained) noexcept {
    if (!base || !future || !retained)
        return nullptr;
    *retained = nullptr;
    try {
        if (!unfinished(future))
            return nullptr;
        auto pending = std::make_unique<PendingUploadResult>();
        pending->retained =
            preform::bridge::nativeObject(preform::sizes::url_future, [&](void *storage) {
                preform::sdk::function<void (*)(void *, const void *)>(
                    base, preform::offsets::copy_url_future)(storage, future);
            });
        pending->caller = future;
        *retained = pending->retained.get();
        return pending.release();
    } catch (...) {
        return nullptr;
    }
}

extern "C" void preform_destroy_manufacturing_upload_result(void *operation) noexcept {
    delete static_cast<PendingUploadResult *>(operation);
}

extern "C" int preform_finish_manufacturing_upload_result(uintptr_t base, void *operation,
                                                          const QUrl *url,
                                                          const QString *message) noexcept {
    if (!base || !operation || !url || !message)
        return -1;
    try {
        const auto &pending = *static_cast<const PendingUploadResult *>(operation);
        // Native copies share the value, but each wrapper emits only its own
        // notifications. Match the Mac callback by writing to the caller;
        // retain the value independently if QML destroys that caller meanwhile.
        auto *future = pending.caller ? pending.caller.data() : pending.retained.get();
        if (!unfinished(future))
            return -1;
        const auto property =
            future->metaObject()->property(future->metaObject()->indexOfProperty("data"));
        if (!property.isWritable() ||
            !property.metaType().flags().testFlag(QMetaType::PointerToQObject))
            return -1;
        // GCC passes these nontrivial by-value arguments indirectly. The native
        // constructor moves them; the local arguments still need destruction.
        auto value = preform::bridge::nativeObject(preform::sizes::url_result, [&](void *storage) {
            std::shared_ptr<const void> directory;
            QUrl destination = *url;
            QString error = *message;
            preform::sdk::function<void (*)(void *, void *, QUrl *, QString *)>(
                base, preform::manufacturing::construct_url_result)(storage, &directory,
                                                                    &destination, &error);
        });
        QObject *pointer = value.get();
        // U_UrlResult::data's native setter owns the copy and state locking.
        return property.write(future, QVariant(property.metaType(), &pointer)) &&
                       future->property("isFinished").toBool()
                   ? 1
                   : -1;
    } catch (...) {
        return -1;
    }
}
