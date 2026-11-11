#include "printers/provider.hpp"
#include <QtCore/QJsonObject>
#include <QtCore/QMetaType>
#include <QtCore/QObject>
#include <QtCore/QPointer>
#include <QtCore/QVariant>
#include <QtQml/QQmlEngine>
#include <QtQml/QQmlExtensionPlugin>
#include <dlfcn.h>
#include <memory>
#include <string>

class QueueFixture : public QObject {
    Q_OBJECT
    Q_PROPERTY(QString error READ error NOTIFY errorChanged)
  public:
    explicit QueueFixture(QObject *parent = nullptr) : QObject(parent) {}
    ~QueueFixture() override {
        remove();
    }
    QString error() const {
        return error_;
    }
    Q_INVOKABLE QObject *create(QObject *provider, const QString &serial,
                                const QVariantMap &state) {
        try {
            if (queue_ || !provider ||
                !provider->inherits("PreForm::Printer::I_PrinterListProvider"))
                return fail("FixtureInvalidProvider");
            Dl_info info{};
            if (!dladdr(reinterpret_cast<const void *>(provider->metaObject()->d.static_metacall),
                        &info))
                return fail("FixtureSdkBaseUnavailable");
            base_ = reinterpret_cast<uintptr_t>(info.dli_fbase);
            if (!preform::printers::finder(base_, provider))
                return fail("FixtureProviderContractMismatch");
            const auto type = QMetaType::fromName("PreForm::SerialNumber");
            if (type.sizeOf() != 40 || type.alignOf() != 8)
                return fail("FixtureSerialTypeMismatch");
            // SerialNumber's audited 40-byte value has a GNU string prefix
            // and trivial validation state. QMetaType initializes/destructs it.
            static_assert(sizeof(std::string) == 32);
            QVariant name{type};
            *reinterpret_cast<std::string *>(name.data()) = serial.toStdString();
            using Create = void (*)(void *, const void *, const void *);
            reinterpret_cast<Create>(base_ + preform::offsets::create_cloud_queue)(
                &queue_, nullptr, name.constData());
            if (!queue_ || !queue_->inherits("PreForm::CloudQueue::Device::CloudQueueRemoteDevice"))
                return fail("FixtureQueueTypeMismatch");
            using Update = void (*)(QObject *, QJsonObject);
            reinterpret_cast<Update>(base_ + preform::offsets::update_cloud_queue)(
                queue_.get(), QJsonObject::fromVariantMap(state));
            using Change = void (*)(QObject *, std::shared_ptr<QObject>);
            reinterpret_cast<Change>(base_ + preform::offsets::provider_add_printer)(provider,
                                                                                     queue_);
            provider_ = provider;
            QQmlEngine::setObjectOwnership(queue_.get(), QQmlEngine::CppOwnership);
            clearError();
            return queue_.get();
        } catch (...) {
            return fail("FixtureCreateFailed");
        }
    }
    Q_INVOKABLE bool update(const QVariantMap &state) {
        if (!queue_) {
            fail("FixtureQueueUnavailable");
            return false;
        }
        try {
            using Update = void (*)(QObject *, QJsonObject);
            reinterpret_cast<Update>(base_ + preform::offsets::update_cloud_queue)(
                queue_.get(), QJsonObject::fromVariantMap(state));
            clearError();
            return true;
        } catch (...) {
            fail("FixtureUpdateFailed");
            return false;
        }
    }
    Q_INVOKABLE bool remove() noexcept {
        try {
            if (queue_ && provider_) {
                using Change = void (*)(QObject *, std::shared_ptr<QObject>);
                reinterpret_cast<Change>(base_ + preform::offsets::provider_remove_printer)(
                    provider_, queue_);
            }
            provider_.clear();
            queue_.reset();
            clearError();
            return true;
        } catch (...) {
            fail("FixtureRemoveFailed");
            return false;
        }
    }
  signals:
    void errorChanged();

  private:
    void clearError() {
        if (!error_.isEmpty()) {
            error_.clear();
            emit errorChanged();
        }
    }
    QObject *fail(const char *code) {
        error_ = QString::fromLatin1(code);
        emit errorChanged();
        return nullptr;
    }
    QString error_;
    uintptr_t base_{};
    QPointer<QObject> provider_;
    std::shared_ptr<QObject> queue_;
};

class NativeQueuePlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<QueueFixture>(uri, 1, 0, "QueueFixture");
    }
};
#include "fixture.moc"
