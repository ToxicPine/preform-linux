#include "meta_contract.hpp"
#include <QtCore/QMetaEnum>
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>

class ImportContractFixture : public QObject {
    Q_OBJECT
  public:
    using QObject::QObject;
    Q_INVOKABLE bool save(QObject *controller, const QUrl &url) const {
        if (!controller)
            return false;
        const auto *meta = controller->metaObject();
        auto record = preform::test::metaContract(controller);
        QJsonArray arguments;
        QJsonArray unresolved;
        for (int index = meta->methodOffset(); index < meta->methodCount(); ++index) {
            const auto method = meta->method(index);
            if (method.name() == "targetChanged")
                continue;
            QJsonArray names;
            for (const auto &name : method.parameterNames())
                names.append(QString::fromUtf8(name));
            arguments.append(names);
            const auto unresolvedType = [&](int argument, const QByteArray &type) {
                unresolved.append(
                    QJsonObject{{"method", QString::fromUtf8(method.methodSignature())},
                                {"argument", argument},
                                {"type", QString::fromUtf8(type)}});
            };
            if (!method.returnMetaType().isValid())
                unresolvedType(-1, method.typeName());
            for (int argument = 0; argument < method.parameterCount(); ++argument)
                if (!method.parameterMetaType(argument).isValid())
                    unresolvedType(argument, method.parameterTypes()[argument]);
            if (method.name() == "on_Task_returning")
                record["callback"] =
                    QJsonObject{{"signature", QString::fromUtf8(method.methodSignature())},
                                {"flags", int(method.access()) + (int(method.methodType()) << 2)}};
        }
        record["argument_names"] = arguments;
        record["unresolved_types"] = unresolved;
        QJsonArray enums;
        for (int index = meta->enumeratorOffset(); index < meta->enumeratorCount(); ++index) {
            const auto enumeration = meta->enumerator(index);
            QJsonObject values;
            for (int key = 0; key < enumeration.keyCount(); ++key)
                values[enumeration.key(key)] = enumeration.value(key);
            enums.append(QJsonObject{
                {"name", enumeration.name()},
                {"alias", enumeration.enumName()},
                {"flags", (enumeration.isFlag() ? 1 : 0) | (enumeration.isScoped() ? 2 : 0)},
                {"values", values}});
        }
        record["enums"] = enums;
        const auto property = meta->property(meta->indexOfProperty("currentInteraction"));
        const auto type = property.metaType();
        const auto value = property.read(controller);
        record["enum_type_resolved"] = type.flags().testFlag(QMetaType::IsEnumeration) &&
                                       type.sizeOf() == sizeof(int) && type.metaObject() == meta &&
                                       value.metaType() == type;
        record["enum_value"] = value.toInt();
        record["enum_key"] = value.toString();
        return preform::test::writeContract(record, url);
    }
};
class ImportContractPlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<ImportContractFixture>(uri, 1, 0, "ImportContractFixture");
    }
};
#include "fixture.moc"
