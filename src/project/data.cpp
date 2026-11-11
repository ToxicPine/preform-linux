#include <QtCore/QMetaProperty>
#include <QtCore/QObject>
#include <QtCore/QProperty>
#include <QtCore/QUuid>
#include <QtCore/QVariant>
#include <QtQml/qqml.h>
#include <type_traits>

namespace PreForm::Core {
enum class ModelLocking : int;
static const QMetaObject *lockingOwner = nullptr;
inline const QMetaObject *qt_getEnumMetaObject(ModelLocking) noexcept {
    return lockingOwner;
}
inline constexpr const char *qt_getEnumName(ModelLocking) noexcept {
    return "ModelLocking";
}
} // namespace PreForm::Core

// QProperty<T> and its typed QBindable<T> interface are C++ templates missing
// from libqt6zig. MOC supplies the original read-only, bindable property records;
// project traversal, row ownership and updates belong to the Zig model.
#define DISPLAY_PROPERTY(Type, Name)                                                               \
    Q_PROPERTY(Type Name READ default BINDABLE bind_##Name)                                        \
    QProperty<Type> value_##Name{};                                                                \
    QBindable<Type> bind_##Name() {                                                                \
        return &value_##Name;                                                                      \
    }

namespace PreForm::UI {
class BuildVolumeDisplayData : public QObject {
    Q_OBJECT
  public:
    using QObject::QObject;
    DISPLAY_PROPERTY(QString, name)
    DISPLAY_PROPERTY(QString, printerFamilyName)
    DISPLAY_PROPERTY(QString, printerModelName)
    DISPLAY_PROPERTY(QString, materialName)
    DISPLAY_PROPERTY(QString, materialCode)
    DISPLAY_PROPERTY(int, numberOfParts)
    DISPLAY_PROPERTY(int, numberOfVisibleParts)
    DISPLAY_PROPERTY(bool, active)
};

class SceneItemDisplayData : public QObject {
    Q_OBJECT
  public:
    using QObject::QObject;
    enum class SceneItemType { Part, Group, Cage, Frame };
    Q_ENUM(SceneItemType)
    DISPLAY_PROPERTY(QString, name)
    DISPLAY_PROPERTY(SceneItemType, type)
    DISPLAY_PROPERTY(bool, selected)
    DISPLAY_PROPERTY(bool, hidden)
    DISPLAY_PROPERTY(bool, active)
    DISPLAY_PROPERTY(Core::ModelLocking, locking)
    DISPLAY_PROPERTY(QUuid, modelId)
    DISPLAY_PROPERTY(QVariantList, subTreeModelIds)
    DISPLAY_PROPERTY(int, numChildren)
    DISPLAY_PROPERTY(bool, outOfBuildVolume)
    DISPLAY_PROPERTY(bool, hasEdits)
};

class MeshEditDisplayData : public QObject {
    Q_OBJECT
  public:
    using QObject::QObject;
    enum class EditKind { Label, Hole, Hollow, Texture };
    Q_ENUM(EditKind)
    DISPLAY_PROPERTY(QUuid, editId)
    DISPLAY_PROPERTY(EditKind, kind)
    DISPLAY_PROPERTY(QString, text)
    DISPLAY_PROPERTY(QUuid, modelId)
    DISPLAY_PROPERTY(bool, active)
    DISPLAY_PROPERTY(bool, hidden)
    DISPLAY_PROPERTY(bool, isLast)
};
} // namespace PreForm::UI
#undef DISPLAY_PROPERTY

namespace {
using Volume = PreForm::UI::BuildVolumeDisplayData;
using Item = PreForm::UI::SceneItemDisplayData;
using Edit = PreForm::UI::MeshEditDisplayData;
using Locking = PreForm::Core::ModelLocking;

bool isDisplayData(QObject *object) {
    return object && (qobject_cast<Volume *>(object) || qobject_cast<Item *>(object) ||
                      qobject_cast<Edit *>(object));
}
template <typename T> bool assign(QUntypedBindable property, const QVariant &value) {
    QBindable<T> typed{property};
    if (!typed.isValid() || typed.isReadOnly())
        return false;
    typed.setValue(value.value<T>());
    return true;
}
template <typename Operation> bool propertyType(QMetaType type, Operation operation) {
    if (type == QMetaType::fromType<QString>())
        return operation(QString{});
    if (type == QMetaType::fromType<int>())
        return operation(int{});
    if (type == QMetaType::fromType<bool>())
        return operation(bool{});
    if (type == QMetaType::fromType<QUuid>())
        return operation(QUuid{});
    if (type == QMetaType::fromType<QVariantList>())
        return operation(QVariantList{});
    if (type == QMetaType::fromType<Locking>())
        return operation(Locking{});
    if (type == QMetaType::fromType<Item::SceneItemType>())
        return operation(Item::SceneItemType{});
    if (type == QMetaType::fromType<Edit::EditKind>())
        return operation(Edit::EditKind{});
    return false;
}
} // namespace

extern "C" int preform_project_data_register(const QMetaObject *core) noexcept {
    if (!core || qstrcmp(core->className(), "PreForm::Core") != 0)
        return -1;
    try {
        static bool registered = false;
        if (registered)
            return PreForm::Core::lockingOwner == core ? 1 : -1;
        PreForm::Core::lockingOwner = core;
        qRegisterMetaType<Locking>();
        if (qmlRegisterUncreatableType<Volume>("UI", 1, 0, "BuildVolumeDisplayData",
                                               "Project rows own their data") < 0 ||
            qmlRegisterUncreatableType<Item>("UI", 1, 0, "SceneItemDisplayData",
                                             "Project rows own their data") < 0 ||
            qmlRegisterUncreatableType<Edit>("UI", 1, 0, "MeshEditDisplayData",
                                             "Project rows own their data") < 0)
            return -1;
        registered = true;
        return 1;
    } catch (...) {
        return -1;
    }
}

extern "C" QObject *preform_project_data_create(const char *name, QObject *parent) noexcept {
    if (!name)
        return nullptr;
    try {
        if (qstrcmp(name, Volume::staticMetaObject.className()) == 0)
            return new Volume(parent);
        if (qstrcmp(name, Item::staticMetaObject.className()) == 0)
            return new Item(parent);
        if (qstrcmp(name, Edit::staticMetaObject.className()) == 0)
            return new Edit(parent);
        return nullptr;
    } catch (...) {
        return nullptr;
    }
}

extern "C" int preform_project_data_assign(QObject *object, const QVariantMap *fields) noexcept {
    if (!isDisplayData(object) || !fields)
        return -1;
    try {
        const auto *meta = object->metaObject();
        // Validate every field before mutating any bindable. A malformed update
        // must not publish a partially updated row to existing QML delegates.
        for (auto it = fields->cbegin(); it != fields->cend(); ++it) {
            const auto name = it.key().toUtf8();
            const auto index = meta->indexOfProperty(name.constData());
            if (index < meta->propertyOffset())
                return -1;
            const auto property = meta->property(index);
            const auto bindable = property.bindable(object);
            if (!bindable.isValid() || bindable.isReadOnly() ||
                !propertyType(bindable.metaType(), [&](const auto &type) {
                    return it.value().canConvert(
                        QMetaType::fromType<std::decay_t<decltype(type)>>());
                }))
                return -1;
        }
        const QScopedPropertyUpdateGroup group;
        for (auto it = fields->cbegin(); it != fields->cend(); ++it) {
            const auto name = it.key().toUtf8();
            const auto property = meta->property(meta->indexOfProperty(name.constData()));
            const auto bindable = property.bindable(object);
            if (!propertyType(bindable.metaType(), [&](const auto &type) {
                    return assign<std::decay_t<decltype(type)>>(bindable, it.value());
                }))
                return -1;
        }
        return 1;
    } catch (...) {
        return -1;
    }
}

extern "C" int preform_project_data_value(QObject *object, QVariant *result) noexcept {
    if (!object || !result)
        return -1;
    try {
        if (auto *value = qobject_cast<Volume *>(object))
            *result = QVariant::fromValue(value);
        else if (auto *value = qobject_cast<Item *>(object))
            *result = QVariant::fromValue(value);
        else if (auto *value = qobject_cast<Edit *>(object))
            *result = QVariant::fromValue(value);
        else
            return -1;
        return 1;
    } catch (...) {
        return -1;
    }
}

#include "data.moc"
