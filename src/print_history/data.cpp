#include "server_registry.hpp"
#include <QtCore/QMetaObject>
#include <QtCore/QMetaType>
#include <QtCore/QUrl>
#include <QtCore/QVariant>
#include <cstddef>
#include <cstdint>
#include <optional>
#include <string>

namespace PreForm::UI::PrintHistory {
// Zig supplies the enum values and its gadget metadata through libqt6zig.
// This distinct C++ type preserves the original global enum's Qt identity.
enum class PrintStatus : int {};
static const QMetaObject *statusOwner = nullptr;
inline const QMetaObject *qt_getEnumMetaObject(PrintStatus) noexcept {
    return statusOwner;
}
inline constexpr const char *qt_getEnumName(PrintStatus) noexcept {
    return "PrintStatus";
}

struct PrintData {
    Q_GADGET
    Q_PROPERTY(QString jobName MEMBER jobName CONSTANT)
    Q_PROPERTY(QString materialName MEMBER materialName CONSTANT)
    Q_PROPERTY(double layerThickness_mm MEMBER layerThickness_mm CONSTANT)
    Q_PROPERTY(QString printSettingsName MEMBER printSettingsName CONSTANT)
    Q_PROPERTY(int totalPrintTime_ms MEMBER totalPrintTime_ms CONSTANT)
    Q_PROPERTY(int layerCount MEMBER layerCount CONSTANT)
    Q_PROPERTY(QString printStartedAt MEMBER printStartedAt CONSTANT)
    Q_PROPERTY(QString printFinishedAt MEMBER printFinishedAt CONSTANT)
    Q_PROPERTY(QString printerSerial MEMBER printerSerial CONSTANT)
    Q_PROPERTY(QString userName MEMBER userName CONSTANT)
    Q_PROPERTY(QUrl thumbnailUrl MEMBER thumbnailUrl CONSTANT)
    Q_PROPERTY(PreForm::UI::PrintHistory::PrintStatus printStatus MEMBER printStatus)
    Q_PROPERTY(QUrl feedbackUrl READ feedbackUrl)

  public:
    QString guid;
    QString jobName;
    QString materialName;
    double layerThickness_mm = 0;
    QString printSettingsName;
    int layerCount = 0;
    int totalPrintTime_ms = 0;
    QString section;
    QString printStartedAt;
    QString printFinishedAt;
    QString printerSerial;
    QString userName;
    int userId = 0;
    QUrl thumbnailUrl;
    PrintStatus printStatus = static_cast<PrintStatus>(2); // Original NoVote default.
    std::optional<QUrl> feedback;

    QUrl feedbackUrl() const {
        return feedback.value_or(QUrl{});
    }
};
} // namespace PreForm::UI::PrintHistory

using Data = PreForm::UI::PrintHistory::PrintData;
using Status = PreForm::UI::PrintHistory::PrintStatus;
Q_DECLARE_METATYPE(Data)
Q_DECLARE_METATYPE(Status)
static_assert(sizeof(Data) == 0x110 && offsetof(Data, layerThickness_mm) == 0x48 &&
              offsetof(Data, userId) == 0xe8 && offsetof(Data, printStatus) == 0xf8 &&
              offsetof(Data, feedback) == 0x100);

extern "C" int preform_history_data_types(const QMetaObject *owner) noexcept {
    if (!owner)
        return -1;
    try {
        PreForm::UI::PrintHistory::statusOwner = owner;
        qRegisterMetaType<Status>();
        qRegisterMetaType<Data>();
        return 1;
    } catch (...) {
        return -1;
    }
}

// QVariantMap -> Q_GADGET is a C++ template boundary absent from the binding.
// Parsing, model updates, filtering and all application policy remain in Zig.
extern "C" int preform_history_data_value(const QVariantMap *fields, QVariant *result) noexcept {
    if (!fields || !result)
        return -1;
    try {
        Data value;
        value.guid = fields->value(QStringLiteral("guid")).toString();
        value.jobName = fields->value(QStringLiteral("jobName")).toString();
        value.materialName = fields->value(QStringLiteral("materialName")).toString();
        value.layerThickness_mm = fields->value(QStringLiteral("layerThickness_mm")).toDouble();
        value.printSettingsName = fields->value(QStringLiteral("printSettingsName")).toString();
        value.layerCount = fields->value(QStringLiteral("layerCount")).toInt();
        value.totalPrintTime_ms = fields->value(QStringLiteral("totalPrintTime_ms")).toInt();
        value.section = fields->value(QStringLiteral("section")).toString();
        value.printStartedAt = fields->value(QStringLiteral("printStartedAt")).toString();
        value.printFinishedAt = fields->value(QStringLiteral("printFinishedAt")).toString();
        value.printerSerial = fields->value(QStringLiteral("printerSerial")).toString();
        value.userName = fields->value(QStringLiteral("userName")).toString();
        value.userId = fields->value(QStringLiteral("userId")).toInt();
        value.thumbnailUrl = fields->value(QStringLiteral("thumbnailUrl")).toUrl();
        value.printStatus =
            static_cast<Status>(fields->value(QStringLiteral("printStatus")).toInt());
        const auto feedback = fields->constFind(QStringLiteral("feedbackUrl"));
        if (feedback != fields->cend() && !feedback->isNull())
            value.feedback = feedback->toUrl();
        *result = QVariant::fromValue(std::move(value));
        return 1;
    } catch (...) {
        return -1;
    }
}

extern "C" int preform_history_user_id(const QVariant *value) noexcept {
    if (!value || value->metaType() != QMetaType::fromType<Data>())
        return 0; // The original proxy uses a default PrintData on failed conversion.
    return static_cast<const Data *>(value->constData())->userId;
}

extern "C" int preform_history_default_name(uintptr_t base, QString *result) noexcept {
    if (!base || !result)
        return -1;
    try {
        const auto &name = *reinterpret_cast<const std::string *>(
            base + preform::offsets::default_print_setting_name);
        *result = QString::fromUtf8(name.data(), qsizetype(name.size()));
        return 1;
    } catch (...) {
        return -1;
    }
}

#include "data.moc"
