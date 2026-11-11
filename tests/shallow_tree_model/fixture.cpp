#include "meta_contract.hpp"
#include <QtCore/QAbstractListModel>
#include <QtCore/QUuid>
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>

class TreeModelFixture : public QObject {
    Q_OBJECT
  public:
    explicit TreeModelFixture(QObject *parent = nullptr) : QObject(parent) {}
    Q_INVOKABLE bool save(QObject *object, const QUrl &directory) {
        if (!object || !directory.isLocalFile())
            return false;
        const auto *meta = object->metaObject();
        while (meta && qstrcmp(meta->className(),
                               "PreForm::PartCostEstimation::ModelStatisticsListModel") != 0)
            meta = meta->superClass();
        for (const auto *file : {"report.json", "tree.json", "assignable.json"}) {
            if (!meta || !preform::test::writeContract(preform::test::metaContract(meta),
                                                       directory.resolved(QUrl{file})))
                return false;
            meta = meta->superClass();
        }
        return meta && qstrcmp(meta->className(), "QAbstractListModel") == 0;
    }
    Q_INVOKABLE QVariantMap inspect(QObject *object) {
        if (!object)
            return {{"code", "missing_object"}};
        for (const auto *name :
             {"PreForm::PartCostEstimation::ModelStatisticsListModel",
              "PreForm::QtUtils::ShallowTreeViewModel", "PreForm::QtUtils::AssignableListModel",
              "QAbstractListModel", "QAbstractItemModel", "QObject"}) {
            if (!object->inherits(name))
                return {{"code", "inherits"}, {"class", name}};
            const auto *meta = object->metaObject();
            while (meta && qstrcmp(meta->className(), name) != 0)
                meta = meta->superClass();
            if (!meta || meta->cast(object) != object)
                return {{"code", "meta_cast"}, {"class", name}};
        }
        const QAbstractItemModel *model = qobject_cast<QAbstractListModel *>(object);
        if (!model)
            return {{"code", "model_cast"}};
        return {{"code", "model"},
                {"rows", model->rowCount()},
                {"columns", model->columnCount()},
                {"valid_index", model->index(0, 0).isValid()},
                {"valid_data", model->data(QModelIndex{}, 258).isValid()}};
    }
    Q_INVOKABLE QVariant uuid(const QString &text) {
        return QVariant::fromValue(QUuid{text});
    }
    Q_INVOKABLE bool invokeExpand(QObject *object, const QVariant &id) {
        if (!object)
            return false;
        const auto index = object->metaObject()->indexOfMethod("qml_expandElement(QVariant)");
        if (index < 0)
            return false;
        QVariant argument{id};
        void *args[] = {nullptr, &argument};
        return QMetaObject::metacall(object, QMetaObject::InvokeMetaMethod, index, args) < 0;
    }
};
class NativeTreeModelPlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<TreeModelFixture>(uri, 1, 0, "TreeModelFixture");
    }
};
#include "fixture.moc"
