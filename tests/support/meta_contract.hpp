#pragma once
#include <QtCore/QFile>
#include <QtCore/QJsonArray>
#include <QtCore/QJsonDocument>
#include <QtCore/QJsonObject>
#include <QtCore/QMetaMethod>
#include <QtCore/QMetaProperty>
#include <QtCore/QObject>
#include <QtCore/QUrl>

namespace preform::test {
inline QJsonObject metaContract(const QMetaObject *meta) {
    QJsonObject result{{"class", meta->className()},
                       {"super", meta->superClass() ? meta->superClass()->className() : ""}};
    QJsonArray properties, methods;
    for (int i = meta->propertyOffset(); i < meta->propertyCount(); ++i) {
        const auto property = meta->property(i);
        // Pinned Qt 6.11 property records contain five words. Original MOC
        // flags include details not exposed by QMetaProperty's public accessors.
        const auto flags = meta->d.data[meta->d.data[7] + 5 * (i - meta->propertyOffset()) + 2];
        properties.append(
            QJsonObject{{"name", property.name()},
                        {"type", property.typeName()},
                        {"type_id", property.metaType().id()},
                        {"flags", static_cast<int>(flags)},
                        {"notify", property.hasNotifySignal()
                                       ? property.notifySignalIndex() - meta->methodOffset()
                                       : -1}});
    }
    for (int i = meta->methodOffset(); i < meta->methodCount(); ++i) {
        const auto method = meta->method(i);
        if (method.access() == QMetaMethod::Private && method.methodType() != QMetaMethod::Signal)
            continue;
        QJsonArray types{method.typeName()};
        for (const auto &type : method.parameterTypes())
            types.append(QString::fromUtf8(type));
        methods.append(
            QJsonObject{{"name", QString::fromUtf8(method.name())},
                        {"types", types},
                        {"flags", static_cast<int>(method.access()) |
                                      (static_cast<int>(method.methodType()) << 2) |
                                      (method.attributes() << 4) | (method.isConst() ? 256 : 0)}});
    }
    result["properties"] = properties;
    result["methods"] = methods;
    return result;
}
inline QJsonObject metaContract(const QObject *object) {
    return metaContract(object->metaObject());
}
inline bool writeContract(const QJsonObject &contract, const QUrl &url) {
    if (!url.isLocalFile())
        return false;
    QFile file(url.toLocalFile());
    const auto bytes = QJsonDocument(contract).toJson(QJsonDocument::Compact);
    return file.open(QIODevice::WriteOnly) && file.write(bytes) == bytes.size();
}
} // namespace preform::test
