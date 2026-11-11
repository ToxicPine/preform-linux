#include "server_registry.hpp"
#include "support/profile.hpp"
#include <QtCore/QMetaType>
#include <QtCore/QVariant>
#include <QtQml/QQmlEngine>
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>
#include <dlfcn.h>
#include <memory>

class SupportProfileFixture : public QObject {
    Q_OBJECT
    int status{};
    static uintptr_t base(QObject *scene) {
        Dl_info library{};
        return scene && dladdr(scene->metaObject(), &library)
                   ? reinterpret_cast<uintptr_t>(library.dli_fbase)
                   : 0;
    }

  public:
    using QObject::QObject;
    Q_INVOKABLE int lastStatus() const {
        return status;
    }
    Q_INVOKABLE QString capture(QObject *scene, QObject *manager, QObject *current) {
        QString text;
        status = preform_support_profile_capture(base(scene), scene, manager, current, &text);
        return text;
    }
    Q_INVOKABLE QString namedCapture(QObject *scene, QObject *manager, QObject *current,
                                     const QString &id, const QString &name,
                                     const QString &description) {
        QString text;
        status = preform_support_profile_named_capture(base(scene), scene, manager, current, &id,
                                                       &name, &description, &text);
        return text;
    }
    Q_INVOKABLE QVariantMap metadata(QObject *scene, const QString &text) {
        QVariantMap result;
        status = preform_support_profile_metadata(base(scene), &text, &result);
        return result;
    }
    Q_INVOKABLE QObject *restore(QObject *scene, QObject *manager, const QString &text) {
        QObject *result = nullptr;
        status = preform_support_profile_restore(base(scene), scene, manager, &text, &result);
        if (result)
            QQmlEngine::setObjectOwnership(result, QQmlEngine::JavaScriptOwnership);
        return result;
    }
    Q_INVOKABLE QObject *fromMap(QObject *source, const QVariantMap &values) {
        if (!source || !source->inherits("knobs::SupportSettingsProvider"))
            return nullptr;
        const auto type = QMetaType::fromName("knobs::SupportSettingsProvider");
        const auto address = base(source);
        if (!address || type.sizeOf() != 200 || type.alignOf() != 8)
            return nullptr;
        try {
            const auto free = [](void *value) { ::operator delete(value); };
            std::unique_ptr<void, decltype(free)> storage{::operator new(type.sizeOf()), free};
            using Construct = void (*)(void *, const QVariantMap &);
            reinterpret_cast<Construct>(address + preform::offsets::support_knobs_from_map)(
                storage.get(), values);
            auto *result = static_cast<QObject *>(storage.release());
            QQmlEngine::setObjectOwnership(result, QQmlEngine::JavaScriptOwnership);
            return result;
        } catch (...) {
            return nullptr;
        }
    }
    Q_INVOKABLE bool drop(QObject *object) {
        if (!object || QQmlEngine::objectOwnership(object) != QQmlEngine::JavaScriptOwnership)
            return false;
        delete object;
        return true;
    }
    Q_INVOKABLE bool rejectsBoundary(QObject *scene, QObject *manager, QObject *current) {
        QString text;
        QObject *result = nullptr;
        const auto address = base(scene);
        return preform_support_profile_capture(0, scene, manager, current, &text) == -1 &&
               preform_support_profile_capture(address, this, manager, current, &text) == -1 &&
               preform_support_profile_capture(address, scene, this, current, &text) == -1 &&
               preform_support_profile_capture(address, scene, manager, this, &text) == -1 &&
               preform_support_profile_restore(address, scene, manager, nullptr, &result) == -1 &&
               preform_support_profile_restore(address, scene, manager, &text, nullptr) == -1 &&
               preform_support_profile_capture(address, scene, manager, current, &text, this) == -1;
    }
};
class NativeSupportProfilePlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)

  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<SupportProfileFixture>(uri, 1, 0, "SupportProfileFixture");
    }
};
#include "fixture.moc"
