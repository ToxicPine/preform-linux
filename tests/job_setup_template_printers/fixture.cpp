#include "meta_contract.hpp"
#include <QtCore/QAbstractItemModel>
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>

class TemplatePrintersFixture : public QObject {
    Q_OBJECT
  public:
    explicit TemplatePrintersFixture(QObject *parent = nullptr) : QObject(parent) {}
    Q_INVOKABLE bool save(QObject *object, const QUrl &url) {
        return object && preform::test::writeContract(preform::test::metaContract(object), url);
    }
    Q_INVOKABLE bool check(QObject *object) {
        if (!object || !object->inherits("PreForm::QtUtils::AssignableListModel"))
            return false;
        const auto *base = object->metaObject()->superClass();
        if (base->methodCount() != base->methodOffset() ||
            base->propertyCount() != base->propertyOffset() ||
            qstrcmp(base->superClass()->className(), "QAbstractListModel") != 0 ||
            base->cast(object) != object)
            return false;
        auto *model = qobject_cast<QAbstractItemModel *>(object);
        if (!model || model->rowCount() != 5 || model->columnCount() != 1 ||
            model->roleNames().size() != 12)
            return false;
        if (model->index(-1, 0).isValid() || model->index(5, 0).isValid() ||
            model->index(0, 1).isValid())
            return false;
        const auto first = model->index(0, 0);
        if (!first.isValid() || first.parent().isValid() || model->rowCount(first) != 0 ||
            model->data(first, 257).toString() != QStringLiteral("Form 4B") ||
            model->data(first, 256).isValid())
            return false;
        return QMetaObject::invokeMethod(object, "getSelectionIndex", Qt::DirectConnection) &&
               QMetaObject::invokeMethod(object, "getSelectedRow", Qt::DirectConnection);
    }
};
class NativeTemplatePrintersPlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<TemplatePrintersFixture>(uri, 1, 0, "TemplatePrintersFixture");
    }
};
#include "fixture.moc"
