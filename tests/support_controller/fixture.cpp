#include "meta_contract.hpp"
#include "server_registry.hpp"
#include <QtCore/QMetaType>
#include <QtCore/QMimeData>
#include <QtGui/QClipboard>
#include <QtGui/QGuiApplication>
#include <QtQml/QQmlEngine>
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>
#include <dlfcn.h>
#include <memory>

extern "C" int preform_support_clipboard_available(uintptr_t, bool *) noexcept;
class SupportControllerFixture : public QObject {
    Q_OBJECT
    static constexpr auto format = "application/x-preform-support-settings-fas-v1";

  public:
    using QObject::QObject;
    Q_INVOKABLE bool save(QObject *object, const QUrl &url) const {
        return object && preform::test::writeContract(preform::test::metaContract(object), url);
    }
    Q_INVOKABLE void setPayload(const QString &text, bool fas) const {
        auto *data = new QMimeData;
        data->setText(text);
        if (fas)
            data->setData(format, text.toUtf8());
        QGuiApplication::clipboard()->setMimeData(data);
    }
    Q_INVOKABLE QString payload() const {
        return QString::fromUtf8(QGuiApplication::clipboard()->mimeData()->data(format));
    }
    Q_INVOKABLE QString plainText() const {
        return QGuiApplication::clipboard()->text();
    }
    Q_INVOKABLE bool coreClipboardAvailable(QObject *scene) const {
        Dl_info library{};
        bool result = false;
        return scene && dladdr(scene->metaObject(), &library) &&
               preform_support_clipboard_available(reinterpret_cast<uintptr_t>(library.dli_fbase),
                                                   &result) == 1 &&
               result;
    }
    Q_INVOKABLE QObject *edited(QObject *source, double point) const {
        if (!source || !source->inherits("knobs::SupportSettingsProvider"))
            return nullptr;
        Dl_info library{};
        const auto type = QMetaType::fromName("knobs::SupportSettingsProvider");
        if (type.sizeOf() != 200 || type.alignOf() != 8 || !dladdr(source->metaObject(), &library))
            return nullptr;
        try {
            QVariantMap values;
            if (!QMetaObject::invokeMethod(source, "getKeyValuePairs", Qt::DirectConnection,
                                           Q_RETURN_ARG(QVariantMap, values)))
                return nullptr;
            auto material = values.value("Material_Supports").toMap();
            material.insert("contactDiameter_mm", point);
            values.insert("Material_Supports", material);
            const auto free = [](void *value) { ::operator delete(value); };
            std::unique_ptr<void, decltype(free)> storage{::operator new(type.sizeOf()), free};
            using Construct = void (*)(void *, const QVariantMap &);
            reinterpret_cast<Construct>(reinterpret_cast<uintptr_t>(library.dli_fbase) +
                                        preform::offsets::support_knobs_from_map)(storage.get(),
                                                                                  values);
            auto *result = static_cast<QObject *>(storage.release());
            QQmlEngine::setObjectOwnership(result, QQmlEngine::JavaScriptOwnership);
            return result;
        } catch (...) {
            return nullptr;
        }
    }
};
class NativeSupportControllerPlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<SupportControllerFixture>(uri, 1, 0, "SupportControllerFixture");
    }
};
#include "fixture.moc"
