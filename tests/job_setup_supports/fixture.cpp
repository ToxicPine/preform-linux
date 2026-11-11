#include "meta_contract.hpp"
#include "server_registry.hpp"
#include <QtCore/QObject>
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>
#include <cstddef>
#include <cstdint>
#include <dlfcn.h>
#include <memory>

class SupportsFixture : public QObject {
    Q_OBJECT
  public:
    explicit SupportsFixture(QObject *parent = nullptr) : QObject(parent) {}
    Q_INVOKABLE bool save(QObject *object, const QUrl &url) {
        return object && preform::test::writeContract(preform::test::metaContract(object), url);
    }
    Q_INVOKABLE bool density(QObject *profile, double value) noexcept {
        if (!profile || !profile->inherits("PreForm::PrintSettings::QmlPrintSetting"))
            return false;
        try {
            Dl_info info{};
            if (!dladdr(reinterpret_cast<const void *>(profile->metaObject()->d.static_metacall),
                        &info))
                return false;
            const auto base = reinterpret_cast<uintptr_t>(info.dli_fbase);
            const auto material = profile->property("baseMaterial");
            if (material.metaType() != QMetaType::fromName("knobs::MaterialProvider*"))
                return false;
            const std::unique_ptr<QObject> provider{
                *static_cast<QObject *const *>(material.constData())};
            using Get = const void *(*)(const void *);
            auto *supports = const_cast<void *>(reinterpret_cast<Get>(
                base + preform::offsets::material_support_knobs)(provider.get()));
            using Set = bool (*)(void *, double);
            reinterpret_cast<Set>(base + preform::offsets::set_support_density)(supports, value);
            using SetBase = void (*)(void *, const void *);
            reinterpret_cast<SetBase>(base + preform::offsets::set_print_setting_base_material)(
                reinterpret_cast<std::byte *>(profile) + sizeof(QObject), provider.get());
            return true;
        } catch (...) {
            return false;
        }
    }
};
class NativeSupportsPlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<SupportsFixture>(uri, 1, 0, "SupportsFixture");
    }
};
#include "fixture.moc"
