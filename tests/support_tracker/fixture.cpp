#include "meta_contract.hpp"
#include "server_registry.hpp"
#include <QtCore/QMetaType>
#include <QtQml/QQmlEngine>
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>
#include <dlfcn.h>
#include <memory>

class SupportTrackerFixture : public QObject {
    Q_OBJECT
  public:
    using QObject::QObject;
    Q_INVOKABLE bool save(QObject *object, const QUrl &url) {
        return object && preform::test::writeContract(preform::test::metaContract(object), url);
    }
    Q_INVOKABLE QObject *fromMap(QObject *source, const QVariantMap &values) {
        if (!source || !source->inherits("knobs::SupportSettingsProvider"))
            return nullptr;
        const auto type = QMetaType::fromName("knobs::SupportSettingsProvider");
        Dl_info library{};
        if (type.sizeOf() != 200 || type.alignOf() != 8 ||
            !dladdr(reinterpret_cast<void *>(source->metaObject()->d.static_metacall), &library))
            return nullptr;
        try {
            const auto release = [](void *value) { ::operator delete(value); };
            std::unique_ptr<void, decltype(release)> storage{::operator new(type.sizeOf()),
                                                             release};
            reinterpret_cast<void (*)(void *, const QVariantMap &)>(
                reinterpret_cast<uintptr_t>(library.dli_fbase) +
                preform::offsets::support_knobs_from_map)(storage.get(), values);
            auto *result = static_cast<QObject *>(storage.release());
            QQmlEngine::setObjectOwnership(result, QQmlEngine::JavaScriptOwnership);
            return result;
        } catch (...) {
            return nullptr;
        }
    }
    Q_INVOKABLE bool drop(QObject *source) {
        if (!source || !source->inherits("knobs::SupportSettingsProvider") ||
            QQmlEngine::objectOwnership(source) != QQmlEngine::JavaScriptOwnership)
            return false;
        delete source;
        return true;
    }
};
class NativeSupportTrackerPlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<SupportTrackerFixture>(uri, 1, 0, "SupportTrackerFixture");
    }
};
#include "fixture.moc"
