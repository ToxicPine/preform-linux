#include <QtCore/QDir>
#include <QtCore/QMetaType>
#include <QtCore/QUrl>
#include <QtCore/QVariant>
#include <optional>

namespace PreForm::PrintSettings::Editor {
struct PrintSettingsSourceTab {
    Q_GADGET
    Q_PROPERTY(QString title MEMBER title CONSTANT)
    Q_PROPERTY(QString loggingName MEMBER loggingName CONSTANT)
    Q_PROPERTY(int source MEMBER source CONSTANT)
    Q_PROPERTY(bool isConfigurableSourceDir READ isConfigurableSourceDir CONSTANT)

  public:
    QString title;
    QString loggingName;
    int source = 0;
    std::optional<QDir> directory;

    bool isConfigurableSourceDir() const {
        return directory.has_value();
    }
    Q_INVOKABLE bool qml_equals(const QVariant &other) const;

    friend bool operator==(const PrintSettingsSourceTab &a, const PrintSettingsSourceTab &b) {
        return a.title == b.title && a.loggingName == b.loggingName && a.source == b.source &&
               a.directory == b.directory;
    }
};
} // namespace PreForm::PrintSettings::Editor

using SourceTab = PreForm::PrintSettings::Editor::PrintSettingsSourceTab;
Q_DECLARE_METATYPE(SourceTab)

bool SourceTab::qml_equals(const QVariant &other) const {
    // QVariant::value also supplies the original default value on failed conversion.
    return *this == other.value<SourceTab>();
}

extern "C" int preform_editor_source_value(const QVariant *input, QVariant *result) noexcept {
    if (!input || !result)
        return -1;
    try {
        qRegisterMetaType<SourceTab *>();
        *result = QVariant::fromValue(input->value<SourceTab>());
        return 1;
    } catch (...) {
        return -1;
    }
}

extern "C" int preform_editor_source_tab(const QString *title, const QString *loggingName,
                                         int source, const QDir *directory,
                                         QVariant *result) noexcept {
    if (!title || !loggingName || !result || (source != 0 && source != 1) ||
        (directory && source != 1))
        return 0;
    try {
        qRegisterMetaType<SourceTab *>();
        *result = QVariant::fromValue(
            SourceTab{*title, *loggingName, source,
                      directory ? std::optional<QDir>{*directory} : std::nullopt});
        return 1;
    } catch (...) {
        return -1;
    }
}

extern "C" int preform_editor_source_directory(const QVariant *tab, QVariant *result) noexcept {
    if (!tab || !result || tab->metaType() != QMetaType::fromType<SourceTab>())
        return 0;
    try {
        const auto &directory = static_cast<const SourceTab *>(tab->constData())->directory;
        *result = directory ? QVariant{QUrl::fromLocalFile(directory->absolutePath())} : QVariant{};
        return 1;
    } catch (...) {
        return -1;
    }
}

#include "source_tab.moc"
