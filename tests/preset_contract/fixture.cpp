#include "meta_contract.hpp"
#include <QtCore/QMetaContainer>
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>

class PresetContractFixture : public QObject {
    Q_OBJECT
  public:
    explicit PresetContractFixture(QObject *parent = nullptr) : QObject(parent) {}
    Q_INVOKABLE bool save(QObject *object, const QUrl &url) {
        return object && preform::test::writeContract(preform::test::metaContract(object), url);
    }
    Q_INVOKABLE bool sequence(QObject *registry, const QString &name, int count) {
        if (!registry)
            return false;
        const auto *meta = registry->metaObject();
        const auto index = meta->indexOfMethod((name + "()").toUtf8());
        if (index < 0)
            return false;
        const auto type = meta->method(index).returnMetaType();
        if (QByteArray(type.name()) != "QList<PreForm::Presets::QmlPreset*>" ||
            type == QMetaType::fromType<QObjectList>())
            return false;
        QVariant value(type);
        void *arguments[] = {value.data()};
        if (QMetaObject::metacall(registry, QMetaObject::InvokeMetaMethod, index, arguments) >= 0)
            return false;
        const auto objects = value.toList();
        for (const auto &entry : objects)
            if (auto *object = entry.value<QObject *>())
                object->setParent(this);
        const auto iterableType = QMetaType::fromType<QIterable<QMetaSequence>>();
        QIterable<QMetaSequence> iterable(QMetaSequence{},
                                          static_cast<const QObjectList *>(nullptr));
        if (!QMetaType::convert(type, value.constData(), iterableType, &iterable))
            return false;
        const auto element = iterable.metaContainer().valueMetaType();
        if (objects.size() != count ||
            element != QMetaType::fromName("PreForm::Presets::QmlPreset*") ||
            !element.flags().testFlag(QMetaType::PointerToQObject) || !element.metaObject() ||
            qstrcmp(element.metaObject()->className(), "PreForm::Presets::QmlPreset"))
            return false;
        auto copy = value;
        QIterable<QMetaSequence> writable(QMetaSequence{}, static_cast<QObjectList *>(nullptr));
        if (!QMetaType::view(type, copy.data(), iterableType, &writable) ||
            !writable.mutableIterable())
            return false;
        auto *first = objects.isEmpty() ? nullptr : objects.first().value<QObject *>();
        writable.metaContainer().addValueAtEnd(writable.mutableIterable(), &first);
        const auto changed = copy.toList();
        return changed.size() == count + 1 && changed.last().metaType() == element &&
               changed.last().value<QObject *>() == first && value.toList().size() == count;
    }
    Q_INVOKABLE bool discard(QObject *registry, QObject *preset, QObject *result) {
        return registry && preset && result &&
               QMetaObject::invokeMethod(registry, "getDefaultPresets", Qt::DirectConnection) &&
               QMetaObject::invokeMethod(registry, "getWorkingPreset", Qt::DirectConnection) &&
               QMetaObject::invokeMethod(preset, "qml_getPrintSetting", Qt::DirectConnection) &&
               QMetaObject::invokeMethod(result, "value", Qt::DirectConnection);
    }
};
class NativePresetContractPlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<PresetContractFixture>(uri, 1, 0, "PresetContractFixture");
    }
};
#include "fixture.moc"
