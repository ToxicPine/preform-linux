#include "qt/abi.hpp"
#include <QtCore/QAbstractItemModel>
#include <QtCore/QByteArray>
#include <QtCore/QCryptographicHash>
#include <QtCore/QDir>
#include <QtCore/QFileInfo>
#include <QtCore/QItemSelectionModel>
#include <QtCore/QMetaMethod>
#include <QtCore/QMetaObject>
#include <QtCore/QMetaProperty>
#include <QtCore/QObject>
#include <QtCore/QSize>
#include <QtCore/QSortFilterProxyModel>
#include <QtCore/QStandardPaths>
#include <QtCore/QTypeRevision>
#include <QtCore/QUrl>
#include <QtCore/QVariantAnimation>
#include <QtCore/QVariantList>
#include <QtCore/qlogging.h>
#include <QtCore/qmetatype.h>
#include <QtCore/qtmocconstants.h>
#include <QtQml/QQmlEngine>
#include <QtQml/qqmlprivate.h>
#include <QtQuick/QQuickPaintedItem>
#include <QtWebEngineQuick/QQuickWebEngineProfile>
#include <algorithm>
#include <cstring>
#include <libqabstractitemmodel.hxx>
#include <libqobject.hxx>
#include <libqsortfilterproxymodel.hxx>
#include <memory>
#include <new>
#include <private/qmetaobject_p.h>
#include <private/qmetaobjectbuilder_p.h>
#include <private/qobject_p.h>
#include <type_traits>

// The binding's virtual header names these public nested Qt types through
// its C-facing aliases, which its generated translation unit also supplies.
using QQuickItem__ItemChangeData = QQuickItem::ItemChangeData;
using QQuickItem__UpdatePaintNodeData = QQuickItem::UpdatePaintNodeData;
#include <quick/libqquickpainteditem.hxx>

static_assert(QT_VERSION == QT_VERSION_CHECK(6, 11, 1));

extern "C" bool preform_connection_is_valid(const QMetaObject::Connection *connection) noexcept {
    return connection && static_cast<bool>(*connection);
}

// I_SpaceballManager adds exactly one virtual after QObject's twelve slots.
// Keep the binding's QObject overrides; only this SDK-specific slot needs C++.
class SpaceballObject final : public VirtualQObject {
  public:
    using Initialize = bool (*)(QObject *, void *, const char *);
    explicit SpaceballObject(Initialize callback) : initializeCallback(callback) {}
    virtual bool initialize(void *application, const char *name) noexcept {
        return initializeCallback(this, application, name);
    }

  private:
    Initialize initializeCallback;
};

extern "C" QObject *preform_spaceball_object(SpaceballObject::Initialize callback) noexcept {
    try {
        return new SpaceballObject(callback);
    } catch (...) {
        return nullptr;
    }
}

extern "C" int preform_webengine_profile_type() noexcept {
    // String-built bridge metadata needs the pointer interface before the
    // QtWebEngine QML plugin loads; the original MOC supplies it directly.
    return qRegisterMetaType<QQuickWebEngineProfile *>();
}

extern "C" void preform_property_required(QMetaPropertyBuilder *property) noexcept {
    property->setRequired(true);
}

// QMetaObjectBuilder resolves method types globally. MOC can instead retain
// a local enum spelling in the signature and supply its scoped interface.
// Only call this on our owned builder metadata, before QML registration.
static bool setMethodType(QMetaObject *meta, const char *signature, int argument,
                          int typeId) noexcept {
    try {
        static_assert(QMetaObjectPrivate::IntsPerMethod == 6);
        if (!meta || !signature || !meta->d.metaTypes || argument < -1)
            return false;
        const auto index = meta->indexOfMethod(signature);
        if (index < meta->methodOffset())
            return false;
        const auto method = meta->method(index);
        const auto type = QMetaType(typeId);
        if (argument >= method.parameterCount() || !type.isValid())
            return false;
        const auto previous =
            argument < 0 ? method.returnMetaType() : method.parameterMetaType(argument);
        if (previous.isValid())
            return previous == type;
        const auto *header = QMetaObjectPrivate::get(meta);
        if (header->revision != QMetaObjectPrivate::OutputRevision)
            return false;
        const auto *record = meta->d.data + header->methodData +
                             (index - meta->methodOffset()) * QMetaObjectPrivate::IntsPerMethod;
        auto **types = const_cast<const QtPrivate::QMetaTypeInterface **>(meta->d.metaTypes);
        types[record[5] + 1 + argument] = type.iface();
        return (argument < 0 ? method.returnMetaType() : method.parameterMetaType(argument)) ==
               type;
    } catch (...) {
        return false;
    }
}

extern "C" bool preform_set_method_argument_type(QMetaObject *meta, const char *signature,
                                                 int argument, int typeId) noexcept {
    return argument >= 0 && setMethodType(meta, signature, argument, typeId);
}

extern "C" bool preform_set_method_return_type(QMetaObject *meta, const char *signature,
                                               int typeId) noexcept {
    return setMethodType(meta, signature, -1, typeId);
}

// Owned builder metadata and any extended strings live for the registration's
// process lifetime. This never changes an SDK-owned metaobject.
static uint internMetaString(QMetaObject *meta, QByteArrayView name) {
    const auto *strings = meta->d.stringdata;
    const auto count = strings[0] / (2 * sizeof(uint));
    size_t bytes = 0;
    uint nameIndex = count;
    for (uint index = 0; index < count; ++index) {
        bytes = std::max(bytes, size_t(strings[index * 2]) + strings[index * 2 + 1] + 1);
        if (QByteArrayView(reinterpret_cast<const char *>(strings) + strings[index * 2],
                           strings[index * 2 + 1]) == name)
            nameIndex = index;
    }
    if (nameIndex == count) {
        const auto length = bytes + 2 * sizeof(uint) + name.size() + 1;
        auto extended = std::make_unique<uint[]>((length + sizeof(uint) - 1) / sizeof(uint));
        const auto header = count * 2 * sizeof(uint);
        std::memcpy(extended.get(), strings, header);
        std::memcpy(reinterpret_cast<char *>(extended.get()) + header + 2 * sizeof(uint),
                    reinterpret_cast<const char *>(strings) + header, bytes - header);
        for (uint index = 0; index < count; ++index)
            extended[index * 2] += 2 * sizeof(uint);
        extended[count * 2] = uint(bytes + 2 * sizeof(uint));
        extended[count * 2 + 1] = uint(name.size());
        std::memcpy(reinterpret_cast<char *>(extended.get()) + extended[count * 2], name.data(),
                    name.size());
        reinterpret_cast<char *>(extended.get())[extended[count * 2] + name.size()] = '\0';
        meta->d.stringdata = extended.release();
    }
    return nameIndex;
}

// MOC preserves typedef spellings even for builtin values. Builder metadata
// otherwise canonicalizes ModelId to QUuid, breaking Qt's signature matching.
extern "C" bool preform_set_method_argument_name(QMetaObject *meta, int localMethod, int argument,
                                                 const char *name) noexcept {
    try {
        if (!meta || !name || localMethod < 0 || argument < 0)
            return false;
        const auto *layout = QMetaObjectPrivate::get(meta);
        if (layout->revision != QMetaObjectPrivate::OutputRevision ||
            localMethod >= layout->methodCount)
            return false;
        const auto method = meta->method(meta->methodOffset() + localMethod);
        const auto type = QMetaType::fromName(name);
        if (argument >= method.parameterCount() || !type.isValid() ||
            method.parameterMetaType(argument) != type)
            return false;
        auto *data = const_cast<uint *>(meta->d.data);
        const auto *record =
            data + layout->methodData + localMethod * QMetaObjectPrivate::IntsPerMethod;
        data[record[2] + 1 + argument] =
            QtMocConstants::IsUnresolvedType | internMetaString(meta, name);
        return method.parameterTypes()[argument] == name &&
               method.parameterMetaType(argument) == type;
    } catch (...) {
        return false;
    }
}

// QMetaObjectBuilder only records local notifier indices. MOC represents an
// inherited notifier by its name, which may be absent from the derived table.
// Registration retains both the metaobject and any extended string table for
// process lifetime, like the existing generated Qt registrations.
extern "C" bool preform_set_inherited_notify(QMetaObject *meta, const char *propertyName,
                                             const char *signalSignature) noexcept {
    try {
        if (!meta || !meta->superClass())
            return false;
        const auto property = meta->indexOfProperty(propertyName);
        const auto signal = meta->superClass()->indexOfSignal(signalSignature);
        if (property < meta->propertyOffset() || signal < 0)
            return false;
        const auto name = meta->superClass()->method(signal).name();
        const auto nameIndex = internMetaString(meta, name);
        const auto *layout = QMetaObjectPrivate::get(meta);
        auto *data = const_cast<uint *>(meta->d.data);
        data[layout->propertyData +
             (property - meta->propertyOffset()) * QMetaObjectPrivate::IntsPerProperty + 3] =
            0x70000000U | nameIndex; // Qt's IsUnresolvedSignal encoding.
        return meta->property(property).notifySignalIndex() == signal;
    } catch (...) {
        return false;
    }
}

// QMetaMethodBuilder forces signals public. Restore MOC's private signal
// access on our owned metadata before registering it; no SDK metadata is edited.
extern "C" bool preform_set_private_signal(QMetaObject *meta, const char *signature) noexcept {
    if (!meta || !signature)
        return false;
    const auto index = meta->indexOfSignal(signature);
    if (index < meta->methodOffset())
        return false;
    const auto *layout = QMetaObjectPrivate::get(meta);
    auto *data = const_cast<uint *>(meta->d.data);
    auto &flags = data[layout->methodData +
                       (index - meta->methodOffset()) * QMetaObjectPrivate::IntsPerMethod + 4];
    flags = (flags & ~QtMocConstants::AccessMask) | QtMocConstants::AccessPrivate;
    return meta->method(index).access() == QMetaMethod::Private;
}

extern "C" int preform_url_list_type() noexcept {
    try {
        return QMetaType::fromType<QList<QUrl>>().id();
    } catch (...) {
        return 0;
    }
}

// Qt's generic container conversion does not construct QList<QUrl>.
extern "C" int preform_url_list(const QVariantList *values, QVariant *result) noexcept {
    if (!values || !result)
        return -1;
    try {
        QList<QUrl> urls;
        urls.reserve(values->size());
        for (const auto &value : *values) {
            if (value.metaType() != QMetaType::fromType<QUrl>())
                return 0;
            urls.append(value.value<QUrl>());
        }
        *result = QVariant::fromValue(std::move(urls));
        return 1;
    } catch (...) {
        return -1;
    }
}

// Qt does not convert QVariantList to QObjectList through QMetaType. Keep this
// public Qt template instantiation here; QObject ownership stays with Zig.
extern "C" int preform_qobject_list(const QVariantList *input, QVariant *result) noexcept {
    if (!input || !result)
        return -1;
    try {
        QObjectList objects;
        objects.reserve(input->size());
        for (const auto &value : *input) {
            if (value.metaType() != QMetaType::fromType<QObject *>())
                return 0;
            auto *object = value.value<QObject *>();
            if (!object)
                return 0;
            objects.append(object);
        }
        *result = QVariant::fromValue(objects);
        return 1;
    } catch (...) {
        return -1;
    }
}

namespace PreForm::Camera {
class CameraPose;
}

namespace {
QMetaType cameraPoseType;
using PoseInterpolator = void (*)(void *, const void *, const void *, double);
PoseInterpolator interpolatePose = nullptr;
} // namespace

// The class stays opaque; its actual descriptor comes from the native property.
template <> QMetaType QMetaType::fromType<PreForm::Camera::CameraPose>() {
    return cameraPoseType;
}

// These APIs are private Qt facilities not exposed by libqt6zig. Compile this
// bridge against the pinned headers rather than duplicating their ABI in Zig.
namespace {
struct PointerType {
    QtPrivate::QMetaTypeInterface interface{};
    const QMetaObject *metaObject;
    QByteArray name;
};
struct EnumType {
    QtPrivate::QMetaTypeInterface interface{};
    const QMetaObject *metaObject = nullptr;
    QByteArray name;
};
static_assert(std::is_standard_layout_v<EnumType>);
static_assert(offsetof(EnumType, interface) == 0);
const QMetaObject *enumMetaObject(const QtPrivate::QMetaTypeInterface *interface) {
    return reinterpret_cast<const EnumType *>(interface)->metaObject;
}
static_assert(std::is_standard_layout_v<PointerType>);
static_assert(offsetof(PointerType, interface) == 0);

const QtPrivate::QMetaTypeInterface *pointerType(const QMetaObject *meta,
                                                 const QtPrivate::QMetaTypeInterface *existing,
                                                 bool isConst = false) {
    if (existing)
        return existing;
    // QMetaType retains descriptors for the lifetime of the process.
    auto type = std::make_unique<PointerType>();
    type->metaObject = meta;
    type->name = (isConst ? QByteArray("const ") : QByteArray{}) + meta->className() + '*';
    auto &value = type->interface;
    value.revision = QtPrivate::QMetaTypeInterface::CurrentRevision;
    value.alignment = alignof(QObject *);
    value.size = sizeof(QObject *);
    value.flags = QMetaType::PointerToQObject | QMetaType::IsPointer | QMetaType::RelocatableType;
    if (isConst)
        value.flags |= QMetaType::IsConst;
    value.name = type->name.constData();
    value.metaObjectFn = [](const auto *interface) {
        return reinterpret_cast<const PointerType *>(interface)->metaObject;
    };
    value.defaultCtr = [](const auto *, void *memory) {
        *static_cast<QObject **>(memory) = nullptr;
    };
    value.copyCtr = [](const auto *, void *dest, const void *source) {
        std::memcpy(dest, source, sizeof(QObject *));
    };
    value.moveCtr = [](const auto *, void *dest, void *source) {
        std::memcpy(dest, source, sizeof(QObject *));
    };
    type.release();
    return &value;
}

using LogCallback = void (*)(int, const char *, size_t);
LogCallback logCallback = nullptr;
bool debugPlugins = false;
} // namespace

extern "C" int preform_register_const_pointer_type(const QMetaObject *meta) noexcept {
    if (!meta)
        return 0;
    try {
        return QMetaType(pointerType(meta, nullptr, true)).id();
    } catch (...) {
        return 0;
    }
}

extern "C" int preform_register_enum_type(const char *name, bool isUnsigned) noexcept {
    if (!name || !*name)
        return 0;
    try {
        if (const auto existing = QMetaType::fromName(name); existing.isValid())
            return existing.iface()->metaObjectFn == enumMetaObject ? existing.id() : 0;
        auto type = std::make_unique<EnumType>();
        type->name = name;
        auto &value = type->interface;
        const auto *integer = isUnsigned ? QMetaType::fromType<unsigned>().iface()
                                         : QMetaType::fromType<int>().iface();
        value.revision = QtPrivate::QMetaTypeInterface::CurrentRevision;
        value.alignment = alignof(int);
        value.size = sizeof(int);
        value.flags = QMetaType::IsEnumeration | QMetaType::RelocatableType;
        if (isUnsigned)
            value.flags |= QMetaType::IsUnsignedEnumeration;
        value.name = type->name.constData();
        value.metaObjectFn = enumMetaObject;
        value.defaultCtr = integer->defaultCtr;
        value.copyCtr = integer->copyCtr;
        value.moveCtr = integer->moveCtr;
        value.equals = integer->equals;
        value.lessThan = integer->lessThan;
        value.debugStream = integer->debugStream;
        value.dataStreamOut = integer->dataStreamOut;
        value.dataStreamIn = integer->dataStreamIn;
        const auto id = QMetaType(&value).id();
        // Qt retains registered descriptors until process exit.
        type.release();
        return id;
    } catch (...) {
        return 0;
    }
}

extern "C" bool preform_set_enum_owner(int id, const QMetaObject *owner) noexcept {
    const auto type = QMetaType(id);
    if (!owner || !type.isValid() || !type.flags().testFlag(QMetaType::IsEnumeration) ||
        type.iface()->metaObjectFn != enumMetaObject)
        return false;
    auto *descriptor = const_cast<EnumType *>(reinterpret_cast<const EnumType *>(type.iface()));
    descriptor->metaObject = owner;
    return true;
}

extern "C" int preform_register_meta_type(const QtPrivate::QMetaTypeInterface *interface) noexcept {
    if (!interface)
        return 0;
    try {
        QMetaType type(interface);
        type.registerType();
        return type.id();
    } catch (...) {
        return 0;
    }
}

extern "C" int preform_register_native_type(const char *uri, const char *name,
                                            const QMetaObject *meta,
                                            const QtPrivate::QMetaTypeInterface *value,
                                            const QtPrivate::QMetaTypeInterface *pointer) noexcept {
    try {
        QQmlPrivate::RegisterType type{};
        type.structVersion = QQmlPrivate::RegisterType::CurrentVersion;
        type.typeId = QMetaType(pointerType(meta, pointer));
        if (value && value->defaultCtr) {
            type.objectSize = value->size;
            type.create = [](void *memory, void *data) {
                auto *interface = static_cast<const QtPrivate::QMetaTypeInterface *>(data);
                interface->defaultCtr(interface, memory);
            };
            type.userdata = const_cast<QtPrivate::QMetaTypeInterface *>(value);
        }
        type.uri = uri;
        type.version = QTypeRevision::fromVersion(1, 0);
        type.elementName = name;
        type.metaObject = meta;
        type.parserStatusCast = -1;
        type.valueSourceCast = -1;
        type.valueInterceptorCast = -1;
        type.finalizerCast = -1;
        type.revision = QTypeRevision::zero();
        return QQmlPrivate::qmlregister(QQmlPrivate::TypeRegistration, &type);
    } catch (...) {
        return -1;
    }
}

extern "C" int
preform_register_native_singleton(const char *uri, const char *name, QObject *instance,
                                  const QtPrivate::QMetaTypeInterface *pointer) noexcept {
    try {
        QQmlPrivate::RegisterSingletonType type{};
        type.uri = uri;
        type.version = QTypeRevision::fromVersion(1, 0);
        type.typeName = name;
        type.instanceMetaObject = instance->metaObject();
        type.typeId = QMetaType(pointerType(type.instanceMetaObject, pointer));
        type.qObjectApi = [instance](QQmlEngine *, QJSEngine *) {
            QQmlEngine::setObjectOwnership(instance, QQmlEngine::CppOwnership);
            return instance;
        };
        type.revision = QTypeRevision::zero();
        return QQmlPrivate::qmlregister(QQmlPrivate::SingletonRegistration, &type);
    } catch (...) {
        return -1;
    }
}

// Qt's element wrapper runs QML destruction handlers before QObject tears down
// their context. A plain QObject constructor silently loses those handlers.
// The binding owns virtual callbacks. Its QObject subclass alone needs the
// small final-removal patch to permit Qt's element wrapper.
using QmlCallback = void (*)(QObject *);
struct QmlConstructor {
    QmlCallback initialize;
    QmlCallback complete;
};

// QObject's binding supplies its virtual hooks; this additional Qt interface
// gives Zig backends the same post-property construction phase as native QML.
class ParserQObject : public VirtualQObject, public QQmlParserStatus {
  public:
    QmlCallback complete = nullptr;
    void classBegin() override {}
    void componentComplete() override {
        complete(this);
    }
    void *qt_metacast(const char *name) override {
        if (name && !std::strcmp(name, QQmlParserStatus_iid))
            return static_cast<QQmlParserStatus *>(this);
        return VirtualQObject::qt_metacast(name);
    }
};

extern "C" QObject *preform_new_parser_object(QmlCallback complete) noexcept {
    if (!complete)
        return nullptr;
    try {
        auto object = std::make_unique<ParserQObject>();
        object->complete = complete;
        return object.release();
    } catch (...) {
        return nullptr;
    }
}

template <typename T> static void setQmlConstructor(QQmlPrivate::RegisterType &type) {
    type.objectSize = sizeof(QQmlPrivate::QQmlElement<T>);
    type.create = [](void *memory, void *context) {
        auto *object = new (memory) QQmlPrivate::QQmlElement<T>;
        const auto &constructor = *static_cast<const QmlConstructor *>(context);
        if constexpr (std::is_same_v<T, ParserQObject>)
            object->complete = constructor.complete;
        constructor.initialize(object);
    };
    type.parserStatusCast = QQmlPrivate::StaticCastSelector<T, QQmlParserStatus>::cast();
}

// Matches qml.QtBaseKind across the C boundary.
enum class QtBaseKind {
    Object = 0,
    ListModel = 1,
    PaintedItem = 2,
    SortFilterModel = 3,
    ItemModel = 4
};

extern "C" int preform_register_zig_type(const char *uri, const char *name, const QMetaObject *meta,
                                         QmlCallback initialize, QmlCallback complete,
                                         bool creatable, int baseKind) noexcept {
    try {
        QQmlPrivate::RegisterType type{};
        type.structVersion = QQmlPrivate::RegisterType::CurrentVersion;
        type.typeId = QMetaType(pointerType(meta, nullptr));
        type.parserStatusCast = -1;
        std::unique_ptr<QmlConstructor> constructor;
        if (creatable) {
            if (complete && QtBaseKind(baseKind) != QtBaseKind::Object)
                return -1;
            constructor = std::make_unique<QmlConstructor>(QmlConstructor{initialize, complete});
            type.userdata = constructor.get();
            switch (QtBaseKind(baseKind)) {
            case QtBaseKind::Object:
                if (complete)
                    setQmlConstructor<ParserQObject>(type);
                else
                    setQmlConstructor<VirtualQObject>(type);
                break;
            case QtBaseKind::ListModel:
                setQmlConstructor<VirtualQAbstractListModel>(type);
                break;
            case QtBaseKind::PaintedItem:
                setQmlConstructor<VirtualQQuickPaintedItem>(type);
                break;
            case QtBaseKind::SortFilterModel:
                setQmlConstructor<VirtualQSortFilterProxyModel>(type);
                break;
            case QtBaseKind::ItemModel:
                setQmlConstructor<VirtualQAbstractItemModel>(type);
                break;
            default:
                return -1;
            }
        } else {
            type.noCreationReason = QStringLiteral("This object is created by its factory");
        }
        type.uri = uri;
        type.version = QTypeRevision::fromVersion(1, 0);
        type.elementName = name;
        type.metaObject = meta;
        type.valueSourceCast = -1;
        type.valueInterceptorCast = -1;
        type.finalizerCast = -1;
        const auto id = QQmlPrivate::qmlregister(QQmlPrivate::TypeRegistration, &type);
        if (id >= 0)
            constructor.release(); // Qt retains the factory for process lifetime.
        return id;
    } catch (...) {
        return -1;
    }
}

extern "C" bool preform_install_qt_diagnostics(LogCallback callback) noexcept {
    try {
        logCallback = callback;
        debugPlugins = qEnvironmentVariableIntValue("QT_DEBUG_PLUGINS") != 0;
        qInstallMessageHandler(
            [](QtMsgType level, const QMessageLogContext &, const QString &message) {
                const auto utf8 = message.toUtf8();
                const auto severity = level == QtDebugMsg && debugPlugins ? QtInfoMsg : level;
                logCallback(int(severity), utf8.constData(), size_t(utf8.size()));
            });
        return true;
    } catch (...) {
        return false;
    }
}

extern "C" void *preform_allocate_native(size_t size) noexcept {
    return ::operator new(size, std::nothrow);
}

extern "C" void preform_free_native(void *memory) noexcept {
    ::operator delete(memory);
}

// SDK metatype constructors may throw. Keep construction and validation inside
// C++; ownership passes to Zig only after the native QObject contract is checked.
extern "C" QObject *preform_create_native_qobject(const QtPrivate::QMetaTypeInterface *interface,
                                                  const char *name, size_t size) noexcept {
    try {
        if (!interface || !name)
            return nullptr;
        const QMetaType type(interface);
        const auto *meta = type.metaObject();
        if (type.sizeOf() != qsizetype(size) || !meta ||
            !meta->inherits(&QObject::staticMetaObject) || std::strcmp(meta->className(), name))
            return nullptr;
        return static_cast<QObject *>(type.create());
    } catch (...) {
        return nullptr;
    }
}

// Consumes object on success and failure: shared_ptr deletes its input if
// allocating its control block throws. The caller must never delete it again.
extern "C" bool preform_share_qobject(void *storage, QObject *object) noexcept {
    static_assert(sizeof(std::shared_ptr<QObject>) == 2 * sizeof(void *));
    try {
        new (storage) std::shared_ptr<QObject>(object);
        return true;
    } catch (...) {
        return false;
    }
}

extern "C" bool preform_configure_qml_cache(const char *resourcePath) noexcept {
    try {
        if (qEnvironmentVariableIsSet("QML_DISK_CACHE_PATH") ||
            qEnvironmentVariableIsSet("QML_DISABLE_DISK_CACHE"))
            return true;
        const auto path = QFileInfo(QString::fromUtf8(resourcePath)).canonicalFilePath();
        // Reproducible RCC timestamps cannot invalidate Qt's URL/timestamp cache.
        // Nix store paths identify immutable bundles; mutable development bundles
        // must be recompiled when they change.
        if (!path.startsWith("/nix/store/")) {
            return qputenv("QML_DISABLE_DISK_CACHE", "1");
        }
        const auto identity =
            QCryptographicHash::hash(path.toUtf8(), QCryptographicHash::Sha256).toHex();
        const auto cache = QDir(QStandardPaths::writableLocation(QStandardPaths::CacheLocation))
                               .filePath(QStringLiteral("qml/") + QString::fromLatin1(identity));
        return qputenv("QML_DISK_CACHE_PATH", cache.toUtf8());
    } catch (...) {
        return false;
    }
}

extern "C" QObject *preform_object_property(QObject *object, const char *name) noexcept {
    try {
        if (!object || !name)
            return nullptr;
        return object->property(name).value<QObject *>();
    } catch (...) {
        return nullptr;
    }
}

extern "C" bool preform_on_signal(QObject *sender, const char *signature, QObject *context,
                                  void (*callback)(void *), void *data) noexcept {
    try {
        if (!sender || !signature || !context || !callback)
            return false;
        const auto index = sender->metaObject()->indexOfSignal(signature);
        if (index < 0)
            return false;
        auto *slot =
            QtPrivate::makeCallableObject<void (*)()>([callback, data] { callback(data); });
        return bool(QObjectPrivate::connect(sender, index, context, slot, Qt::AutoConnection));
    } catch (...) {
        return false;
    }
}

extern "C" bool preform_on_property_change(QObject *sender, const char *name, QObject *context,
                                           void (*callback)(void *), void *data) noexcept {
    try {
        if (!sender || !name || !context || !callback)
            return false;
        const auto *meta = sender->metaObject();
        const auto index = meta->indexOfProperty(name);
        if (index < 0)
            return false;
        const auto property = meta->property(index);
        if (!property.hasNotifySignal())
            return false;
        auto *slot =
            QtPrivate::makeCallableObject<void (*)()>([callback, data] { callback(data); });
        // This overload accepts a method index and converts it to a signal index.
        return bool(QObjectPrivate::connect(sender, property.notifySignalIndex(), context, slot,
                                            Qt::AutoConnection));
    } catch (...) {
        return false;
    }
}

extern "C" bool preform_register_camera_animation(QObject *camera,
                                                  PoseInterpolator interpolate) noexcept {
    try {
        if (!camera || !interpolate)
            return false;
        const auto *meta = camera->metaObject();
        const auto property = meta->property(meta->indexOfProperty("animationCameraPose"));
        if (!property.isWritable() ||
            property.metaType().name() != QByteArray("PreForm::Camera::CameraPose"))
            return false;
        cameraPoseType = property.metaType();
        interpolatePose = interpolate;
        qRegisterAnimationInterpolator<PreForm::Camera::CameraPose>(
            [](const PreForm::Camera::CameraPose &from, const PreForm::Camera::CameraPose &to,
               qreal progress) -> QVariant {
                void *memory = ::operator new(cameraPoseType.sizeOf());
                interpolatePose(memory, &from, &to, progress);
                const auto destroy = [](void *value) {
                    cameraPoseType.destruct(value);
                    ::operator delete(value);
                };
                const std::unique_ptr<void, decltype(destroy)> pose(memory, destroy);
                return QVariant(cameraPoseType, pose.get());
            });
        return true;
    } catch (...) {
        return false;
    }
}
