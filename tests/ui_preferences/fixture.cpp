#include "meta_contract.hpp"
#include <QtCore/QMetaClassInfo>
#include <QtCore/QMetaEnum>
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>
#include <cstdio>

class UiPreferencesFixture : public QObject {
    Q_OBJECT
  public:
    using QObject::QObject;
    Q_INVOKABLE bool saveLanguage(QObject *object, const QUrl &url) const {
        return object && preform::test::writeContract(preform::test::metaContract(object), url);
    }
    Q_INVOKABLE QObject *namedControl(QObject *root, const QString &name) const {
        return root ? root->findChild<QObject *>(name) : nullptr;
    }
    Q_INVOKABLE void fail(const QString &code) const {
        const auto data =
            QJsonDocument(
                QJsonObject{{"event", "test_failure"}, {"case", "ui_preferences"}, {"code", code}})
                .toJson(QJsonDocument::Compact);
        std::fwrite(data.constData(), 1, data.size(), stderr);
        std::fputc('\n', stderr);
    }
    Q_INVOKABLE bool save(QObject *object, const QUrl &url) const {
        if (!object)
            return false;
        const auto *meta = object->metaObject();
        auto contract = preform::test::metaContract(object);
        QJsonObject information;
        for (int index = meta->classInfoOffset(); index < meta->classInfoCount(); ++index) {
            const auto item = meta->classInfo(index);
            information[item.name()] = item.value();
        }
        contract["class_info"] = information;
        QJsonArray enumerations;
        for (int index = meta->enumeratorOffset(); index < meta->enumeratorCount(); ++index) {
            const auto item = meta->enumerator(index);
            QJsonObject values;
            for (int key = 0; key < item.keyCount(); ++key)
                values[item.key(key)] = item.value(key);
            enumerations.append(
                QJsonObject{{"name", item.name()},
                            {"alias", item.enumName()},
                            {"flags", (item.isFlag() ? 1 : 0) | (item.isScoped() ? 2 : 0)},
                            {"values", values}});
        }
        contract["enums"] = enumerations;
        const auto property = meta->property(meta->indexOfProperty("dynamicDetailLevel"));
        const auto type = property.metaType();
        const auto value = property.read(object);
        const auto getter = meta->method(meta->indexOfMethod("getDynamicDetailLevel()"));
        const auto setter =
            meta->method(meta->indexOfMethod("setDynamicDetailLevel(DynamicDetailLevel)"));
        const auto budget =
            meta->method(meta->indexOfMethod("budgetForDynamicDetailLevel(DynamicDetailLevel)"));
        contract["enum_types_resolved"] =
            type.flags().testFlag(QMetaType::IsEnumeration) && type.sizeOf() == sizeof(int) &&
            type.metaObject() == meta && value.metaType() == type &&
            getter.returnMetaType() == type && setter.parameterMetaType(0) == type &&
            budget.parameterMetaType(0) == type;
        contract["enum_value"] = value.toInt();
        contract["enum_key"] = value.toString();
        return preform::test::writeContract(contract, url);
    }
};
class UiPreferencesPlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<UiPreferencesFixture>(uri, 1, 0, "UiPreferencesFixture");
    }
};
#include "fixture.moc"
