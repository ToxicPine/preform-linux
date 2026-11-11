#include "meta_contract.hpp"
#include <QtCore/QAbstractItemModel>
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>

class FieldFixture : public QObject {
    Q_OBJECT
  public:
    explicit FieldFixture(QObject *parent = nullptr) : QObject(parent) {}
    Q_INVOKABLE bool save(QObject *object, const QUrl &url) {
        return object && preform::test::writeContract(preform::test::metaContract(object), url);
    }
    Q_INVOKABLE QVariantList rows(QAbstractItemModel *model) const {
        QVariantList result;
        if (!model)
            return result;
        const auto roles = model->roleNames();
        for (int row = 0; row < model->rowCount(); ++row) {
            QVariantMap values;
            for (auto role = roles.cbegin(); role != roles.cend(); ++role)
                values[QString::fromUtf8(role.value())] =
                    model->data(model->index(row, 0), role.key());
            result.append(values);
        }
        return result;
    }
    Q_INVOKABLE bool edit(QAbstractItemModel *model, int row, const QString &name,
                          const QVariant &value) const {
        if (!model || row < 0 || row >= model->rowCount())
            return false;
        const auto roles = model->roleNames();
        for (auto role = roles.cbegin(); role != roles.cend(); ++role)
            if (QString::fromUtf8(role.value()) == name)
                return model->setData(model->index(row, 0), value, role.key());
        return false;
    }
    Q_INVOKABLE bool editCell(QAbstractItemModel *model, int row, int column,
                              const QVariant &value) const {
        return model && model->setData(model->index(row, column), value,
                                       model->roleNames().key("value", -1));
    }
    Q_INVOKABLE QVariant cell(QAbstractItemModel *model, int row, int column) const {
        return model ? model->data(model->index(row, column), model->roleNames().key("value", -1))
                     : QVariant{};
    }
    Q_INVOKABLE bool setArray(QObject *model, const QVariantList &values) const {
        return model && model->setProperty("tableData", values);
    }
    Q_INVOKABLE QVariantList arrayValues(QObject *model) const {
        return model ? model->property("tableData").toList() : QVariantList{};
    }
};
class NativeEditorFieldsPlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<FieldFixture>(uri, 1, 0, "FieldFixture");
    }
};
#include "fixture.moc"
