#include "meta_contract.hpp"
#include <QtCore/QPointer>
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>

namespace PreForm::Presets {
class QmlPresetsRegistry : public QObject {
    Q_OBJECT
  public:
    QmlPresetsRegistry(QObject *source, bool empty, QObject *parent)
        : QObject(parent), source_(source), empty_(empty) {}
    Q_INVOKABLE QVariantList getDefaultPresets() {
        if (!source_ || empty_)
            return {};
        const auto *meta = source_->metaObject();
        const auto method = meta->method(meta->indexOfMethod("getDefaultPresets()"));
        QVariant result(method.returnMetaType());
        if (!method.invoke(source_, Qt::DirectConnection,
                           QGenericReturnArgument(method.typeName(), result.data())))
            return {};
        const auto values = result.toList();
        for (const auto &value : values)
            if (auto *object = value.value<QObject *>()) {
                ++liveSnapshots_;
                connect(object, &QObject::destroyed, this, [this] { --liveSnapshots_; });
            }
        return values;
    }
    Q_INVOKABLE int liveSnapshots() const {
        return liveSnapshots_;
    }

  private:
    QPointer<QObject> source_;
    bool empty_;
    int liveSnapshots_ = 0;
};
} // namespace PreForm::Presets

class TemplateStepFixture : public QObject {
    Q_OBJECT
  public:
    explicit TemplateStepFixture(QObject *parent = nullptr) : QObject(parent) {}
    Q_INVOKABLE bool save(QObject *object, const QUrl &url) {
        return object && preform::test::writeContract(preform::test::metaContract(object), url);
    }
    Q_INVOKABLE bool same(const QVariant &a, const QVariant &b) {
        return a.metaType() == b.metaType() && a.metaType().equals(a.constData(), b.constData());
    }
    Q_INVOKABLE QObject *registry(QObject *source, bool empty) {
        return source ? new PreForm::Presets::QmlPresetsRegistry(source, empty, this) : nullptr;
    }
    Q_INVOKABLE void retire(QObject *object) {
        if (object && object->parent() == this)
            object->deleteLater();
    }
};
class NativeTemplateStepPlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<TemplateStepFixture>(uri, 1, 0, "TemplateStepFixture");
    }
};
#include "fixture.moc"
