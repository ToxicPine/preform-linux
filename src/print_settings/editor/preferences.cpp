#include <QtCore/QMetaMethod>
#include <QtCore/QMetaType>
#include <QtCore/QStringList>
#include <QtCore/QVariant>
#include <QtCore/private/qmetaobject_p.h>
#include <unordered_set>

namespace {
using Tags = std::unordered_set<QString>;
static_assert(QT_VERSION == QT_VERSION_CHECK(6, 11, 1));
} // namespace

extern "C" int preform_editor_preferences_meta(QMetaObject *meta) noexcept {
    if (!meta || qstrcmp(meta->className(),
                         "PreForm::PrintSettings::Editor::PrintSettingsPreferencesRegistry"))
        return -1;
    const auto *layout = QMetaObjectPrivate::get(meta);
    if (layout->methodCount != 19 || layout->signalCount != 3)
        return -1;
    constexpr const char *names[] = {"tagsChanged", "expandedCategoriesChanged",
                                     "columnWidthsChanged"};
    for (int i = 0; i < 3; ++i) {
        const auto method = meta->method(meta->methodOffset() + i);
        if (method.methodType() != QMetaMethod::Signal || method.name() != names[i])
            return -1;
    }
    // QMetaMethodBuilder::setAccess deliberately ignores signals. The original
    // MOC metadata makes these signals private. Adjust only our writable,
    // freshly built metadata, before registration creates any Qt/QML caches.
    auto *data = const_cast<uint *>(meta->d.data);
    for (int i = 0; i < 3; ++i)
        data[layout->methodData + QMetaObjectPrivate::IntsPerMethod * i + 4] &= ~3u;
    return 1;
}

// The desktop exposes this C++ container in two invokable signatures. Keep its
// actual metatype and construction here; preferences and persistence live in Zig.
extern "C" int preform_editor_register_tags() noexcept {
    try {
        return qRegisterMetaType<Tags>("std::unordered_set<QString>");
    } catch (...) {
        return 0;
    }
}
extern "C" int preform_editor_read_tags(const void *value, QVariant *result) noexcept {
    if (!value || !result)
        return -1;
    try {
        const auto &tags = *static_cast<const Tags *>(value);
        QStringList list(tags.begin(), tags.end());
        list.sort(Qt::CaseSensitive);
        *result = list;
        return 1;
    } catch (...) {
        return -1;
    }
}
extern "C" int preform_editor_write_tags(const QVariant *value, void *result) noexcept {
    if (!value || !result || value->metaType() != QMetaType::fromType<QStringList>())
        return -1;
    try {
        const auto list = value->toStringList();
        *static_cast<Tags *>(result) = Tags(list.begin(), list.end());
        return 1;
    } catch (...) {
        return -1;
    }
}
