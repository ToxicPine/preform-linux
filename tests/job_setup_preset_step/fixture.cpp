#include "meta_contract.hpp"
#include <QtCore/QPointer>
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>

// A test-only registry proxy exercises weak ownership independently of the
// process-owned singleton. Catalog contents still come from the real registry.
namespace PreForm::Presets {
class QmlPresetsRegistry : public QObject {
    Q_OBJECT
  public:
    explicit QmlPresetsRegistry(QObject *source, QObject *parent)
        : QObject(parent), source_(source) {}
    Q_INVOKABLE QVariantList getCustomPresets() {
        if (!source_)
            return {};
        const auto meta = source_->metaObject();
        const auto method = meta->method(meta->indexOfMethod("getCustomPresets()"));
        QVariant result(method.returnMetaType());
        if (!method.invoke(source_, Qt::DirectConnection,
                           QGenericReturnArgument(method.typeName(), result.data())))
            return {};
        const auto values = result.toList();
        for (const auto &value : values) {
            if (auto *object = value.value<QObject *>()) {
                ++liveSnapshots_;
                connect(object, &QObject::destroyed, this, [this] { --liveSnapshots_; });
            }
        }
        return values;
    }
    Q_INVOKABLE int liveSnapshots() const {
        return liveSnapshots_;
    }

  private:
    QPointer<QObject> source_;
    int liveSnapshots_ = 0;
};
} // namespace PreForm::Presets

class PresetStepFixture : public QObject {
    Q_OBJECT
  public:
    explicit PresetStepFixture(QObject *parent = nullptr) : QObject(parent) {}
    Q_INVOKABLE bool save(QObject *object, const QUrl &url) {
        return object && preform::test::writeContract(preform::test::metaContract(object), url);
    }
    Q_INVOKABLE QObject *registry(QObject *source) {
        return source ? new PreForm::Presets::QmlPresetsRegistry(source, this) : nullptr;
    }
    Q_INVOKABLE void retire(QObject *object) {
        if (object && object->parent() == this)
            object->deleteLater();
    }
};
class NativePresetStepPlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<PresetStepFixture>(uri, 1, 0, "PresetStepFixture");
    }
};
#include "fixture.moc"
