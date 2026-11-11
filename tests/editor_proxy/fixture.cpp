#include "meta_contract.hpp"
#include <QtCore/QAbstractListModel>
#include <QtCore/QMetaContainer>
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>

class ProxyFixture : public QAbstractListModel {
    Q_OBJECT
    Q_PROPERTY(QVariantList rows READ rows WRITE setRows)
  public:
    explicit ProxyFixture(QObject *parent = nullptr) : QAbstractListModel(parent) {}
    QVariantList rows() const {
        return values;
    }
    void setRows(const QVariantList &rows) {
        beginResetModel();
        values = rows;
        endResetModel();
    }
    int rowCount(const QModelIndex &parent = {}) const override {
        return parent.isValid() ? 0 : values.size();
    }
    QVariant data(const QModelIndex &index, int role) const override {
        if (!index.isValid() || index.row() >= values.size() || role != 257)
            return {};
        return values[index.row()];
    }
    QHash<int, QByteArray> roleNames() const override {
        return {{257, "printSetting"}};
    }
    Q_INVOKABLE bool profileSequence(QObject *source) {
        const auto value = source ? source->property("printSettings") : QVariant{};
        if (QByteArray(value.typeName()) != "QList<PreForm::PrintSettings::QmlPrintSetting*>" ||
            !value.canConvert<QIterable<QMetaSequence>>() || value.toList().isEmpty())
            return false;
        const auto iterableType = QMetaType::fromType<QIterable<QMetaSequence>>();
        QIterable<QMetaSequence> iterable(QMetaSequence{},
                                          static_cast<const QObjectList *>(nullptr));
        if (!QMetaType::convert(value.metaType(), value.constData(), iterableType, &iterable))
            return false;
        const auto element = iterable.metaContainer().valueMetaType();
        if (element != QMetaType::fromName("PreForm::PrintSettings::QmlPrintSetting*") ||
            !element.flags().testFlag(QMetaType::PointerToQObject) || !element.metaObject())
            return false;
        const auto count = value.toList().size();
        auto *first = value.toList().first().value<QObject *>();
        if (!first || !first->metaObject()->inherits(element.metaObject()))
            return false;
        auto copy = value;
        QIterable<QMetaSequence> writable(QMetaSequence{}, static_cast<QObjectList *>(nullptr));
        if (!QMetaType::view(copy.metaType(), copy.data(), iterableType, &writable))
            return false;
        if (!writable.mutableIterable())
            return false;
        writable.metaContainer().addValueAtEnd(writable.mutableIterable(), &first);
        const auto objects = copy.toList();
        return objects.size() == count + 1 && objects.first().metaType() == element &&
               objects.last().metaType() == element && objects.last().value<QObject *>() == first &&
               value.toList().size() == count &&
               source->property("printSettings").toList().size() == count;
    }
    Q_INVOKABLE bool saveContract(QObject *object, const QUrl &url) {
        if (!object || !url.isLocalFile())
            return false;
        return preform::test::writeContract(preform::test::metaContract(object), url);
    }

  private:
    QVariantList values;
};

class NativeEditorProxyPlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<ProxyFixture>(uri, 1, 0, "ProxyFixture");
    }
};
#include "fixture.moc"
