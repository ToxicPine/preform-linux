#include "meta_contract.hpp"
#include <QtCore/QJsonDocument>
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>

class OnboardingFixture : public QObject {
    Q_OBJECT
  public:
    explicit OnboardingFixture(QObject *parent = nullptr) : QObject(parent) {}
    Q_INVOKABLE bool save(QObject *object, const QUrl &url) {
        if (!object)
            return false;
        const auto *meta = object->metaObject();
        auto contract = preform::test::metaContract(meta);
        QJsonArray enums;
        for (int i = meta->enumeratorOffset(); i < meta->enumeratorCount(); ++i) {
            const auto enumeration = meta->enumerator(i);
            QJsonObject values;
            for (int j = 0; j < enumeration.keyCount(); ++j)
                values[enumeration.key(j)] = enumeration.value(j);
            enums.append(
                QJsonObject{{"name", enumeration.name()},
                            {"alias", enumeration.enumName()},
                            {"flags", int(enumeration.isFlag()) + 2 * int(enumeration.isScoped())},
                            {"values", values}});
        }
        contract["enums"] = enums;
        return preform::test::writeContract(contract, url);
    }
    Q_INVOKABLE QVariantList pages() {
        QFile file{QStringLiteral(":/metadata/onboarding.json")};
        if (!file.open(QIODevice::ReadOnly))
            return {};
        return QJsonDocument::fromJson(file.readAll()).toVariant().toList();
    }
    Q_INVOKABLE bool freshSnapshots(QObject *controller) {
        auto *first = controller->property("currentStep").value<QObject *>();
        auto *second = controller->property("currentStep").value<QObject *>();
        const bool distinct = first && second && first != second;
        delete first;
        if (distinct)
            delete second;
        return distinct;
    }
    Q_INVOKABLE void disposeObject(QObject *object) {
        delete object;
    }
};

class NativeOnboardingPlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<OnboardingFixture>(uri, 1, 0, "OnboardingFixture");
    }
};
#include "fixture.moc"
