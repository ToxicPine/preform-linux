#include <QtCore/QMetaType>
#include <QtCore/QUrl>
#include <QtCore/QUuid>
#include <QtCore/QVariant>
#include <cstddef>

namespace Core {
using ModelId = QUuid;
}

namespace PreForm::UI {
struct PresetModelData {
    Q_GADGET
    Q_PROPERTY(bool isLoaded MEMBER isLoaded)
    Q_PROPERTY(Core::ModelId modelId MEMBER modelId)
    Q_PROPERTY(QUrl path MEMBER path)
    Q_PROPERTY(QString displayName MEMBER displayName)

  public:
    bool isLoaded = false;
    Core::ModelId modelId;
    QUrl path;
    QString displayName;
};
} // namespace PreForm::UI

using ModelData = PreForm::UI::PresetModelData;
Q_DECLARE_METATYPE(ModelData)

// The original value crosses both Qt's gadget boundary and the native scene API.
static_assert(sizeof(ModelData) == 56 && offsetof(ModelData, modelId) == 4 &&
              offsetof(ModelData, path) == 24 && offsetof(ModelData, displayName) == 32);

extern "C" int preform_preset_model_types() noexcept {
    try {
        qRegisterMetaType<Core::ModelId>("Core::ModelId");
        qRegisterMetaType<ModelData>();
        qRegisterMetaType<QList<ModelData>>();
        return 1;
    } catch (...) {
        return -1;
    }
}

// QVariantList -> QList<T> is the missing template operation in libqt6zig.
extern "C" int preform_preset_model_list(const QVariant *values, QVariant *result) noexcept {
    if (!values || !result || values->metaType() != QMetaType::fromType<QVariantList>())
        return 0;
    try {
        QList<ModelData> models;
        const auto input = values->toList();
        models.reserve(input.size());
        for (const auto &value : input) {
            if (value.metaType() != QMetaType::fromType<ModelData>())
                return 0;
            models.append(value.value<ModelData>());
        }
        *result = QVariant::fromValue(models);
        return 1;
    } catch (...) {
        return -1;
    }
}

#include "model_data.moc"
