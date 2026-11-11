#include <QtCore/QByteArray>
#include <QtCore/QMetaContainer>
#include <QtCore/QMetaType>
#include <QtCore/QObject>
#include <QtCore/QVariantList>
#include <memory>

namespace {
struct ObjectListType {
    QByteArray name;
    QtPrivate::QMetaTypeInterface interface{};
    QtMetaContainerPrivate::QMetaSequenceInterface sequence;
    ObjectListType(const char *typeName, QMetaType element)
        : name(typeName), sequence(*QMetaSequence::fromContainer<QObjectList>().iface()) {
        const auto *base = QMetaType::fromType<QObjectList>().iface();
        interface.revision = base->revision;
        interface.alignment = base->alignment;
        interface.size = base->size;
        interface.flags = base->flags;
        interface.name = name.constData();
        interface.defaultCtr = base->defaultCtr;
        interface.copyCtr = base->copyCtr;
        interface.moveCtr = base->moveCtr;
        interface.dtor = base->dtor;
        interface.equals = base->equals;
        sequence.valueMetaType = element.iface();
    }
};
static_assert(QT_VERSION == QT_VERSION_CHECK(6, 11, 1));
} // namespace

// QObject-derived pointer lists share Qt's pointer-list storage and operations.
// Preserve each element's genuine descriptor and each list's distinct type.
extern "C" int preform_qobject_sequence_type(const char *listName,
                                             const char *elementName) noexcept {
    if (!listName || !elementName)
        return -1;
    try {
        if (const auto existing = QMetaType::fromName(listName); existing.isValid())
            return qstrcmp(existing.name(), listName) == 0 ? existing.id() : -1;
        const auto element = QMetaType::fromName(elementName);
        if (!element.isValid() || !element.flags().testFlag(QMetaType::PointerToQObject) ||
            element.sizeOf() != sizeof(QObject *) || !element.metaObject())
            return -1;
        auto descriptor = std::make_unique<ObjectListType>(listName, element);
        const QMetaSequence sequence(&descriptor->sequence);
        const QMetaType type(&descriptor->interface);
        // Qt keeps interfaces and converters until process exit.
        descriptor.release();
        const auto id = type.id();
        const auto iterable = QMetaType::fromType<QIterable<QMetaSequence>>();
        if (!QMetaType::registerConverterFunction(
                [sequence](const void *source, void *result) {
                    *static_cast<QIterable<QMetaSequence> *>(result) = QIterable<QMetaSequence>(
                        sequence, static_cast<const QObjectList *>(source));
                    return true;
                },
                type, iterable) ||
            !QMetaType::registerMutableViewFunction(
                [sequence](void *source, void *result) {
                    *static_cast<QIterable<QMetaSequence> *>(result) =
                        QIterable<QMetaSequence>(sequence, static_cast<QObjectList *>(source));
                    return true;
                },
                type, iterable))
            return -1;
        return id;
    } catch (...) {
        return -1;
    }
}

extern "C" int preform_qobject_sequence(const char *listName, const char *elementName,
                                        const QVariantList *values, QVariant *result) noexcept {
    if (!listName || !elementName || !values || !result)
        return -1;
    try {
        const auto type = QMetaType::fromName(listName);
        const auto element = QMetaType::fromName(elementName);
        if (!type.isValid() || !element.isValid())
            return -1;
        QObjectList objects;
        objects.reserve(values->size());
        for (const auto &value : *values) {
            if (!value.canConvert<QObject *>())
                return -1;
            auto *object = value.value<QObject *>();
            if (object && !object->metaObject()->inherits(element.metaObject()))
                return -1;
            objects.append(object);
        }
        *result = QVariant(type, &objects);
        return 1;
    } catch (...) {
        return -1;
    }
}
