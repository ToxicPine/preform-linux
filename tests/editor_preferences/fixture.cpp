#include "meta_contract.hpp"
#include <QtCore/QSettings>
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>
#include <unordered_set>

class PreferencesFixture : public QObject {
    Q_OBJECT
    Q_PROPERTY(QStringList events READ events NOTIFY eventsChanged)
  public:
    explicit PreferencesFixture(QObject *parent = nullptr) : QObject(parent) {}
    QStringList events() const {
        return events_;
    }
    Q_INVOKABLE void clearEvents() {
        events_.clear();
        emit eventsChanged();
    }
    Q_INVOKABLE bool observe(QObject *object) {
        return object && connect(object, SIGNAL(tagsChanged()), this, SLOT(recordTags())) &&
               connect(object, SIGNAL(expandedCategoriesChanged()), this,
                       SLOT(recordCategories())) &&
               connect(object, SIGNAL(columnWidthsChanged()), this, SLOT(recordWidths()));
    }
    Q_INVOKABLE bool save(QObject *object, const QUrl &url) {
        return object && preform::test::writeContract(preform::test::metaContract(object), url);
    }
    Q_INVOKABLE bool setTags(QObject *object, const QStringList &values) {
        const std::unordered_set<QString> tags(values.begin(), values.end());
        return object &&
               QMetaObject::invokeMethod(object, "setTags", Qt::DirectConnection,
                                         QGenericArgument("std::unordered_set<QString>", &tags));
    }
    Q_INVOKABLE QStringList getTags(QObject *object) {
        std::unordered_set<QString> tags;
        if (!object || !QMetaObject::invokeMethod(
                           object, "getTags", Qt::DirectConnection,
                           QGenericReturnArgument("std::unordered_set<QString>", &tags)))
            return {};
        QStringList values(tags.begin(), tags.end());
        values.sort(Qt::CaseSensitive);
        return values;
    }
    Q_INVOKABLE QVariantMap stored() {
        QSettings settings;
        settings.beginGroup("PrintSettingsEditorPreferencesRegistry");
        QVariantMap result;
        for (const auto &key : settings.childKeys())
            result[key] = settings.value(key);
        return result;
    }
  signals:
    void eventsChanged();
  private slots:
    void recordTags() {
        record("tagsChanged");
    }
    void recordCategories() {
        record("expandedCategoriesChanged");
    }
    void recordWidths() {
        record("columnWidthsChanged");
    }

  private:
    QStringList events_;
    void record(const QString &name) {
        events_.append(name);
        emit eventsChanged();
    }
};
class NativeEditorPreferencesPlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<PreferencesFixture>(uri, 1, 0, "PreferencesFixture");
    }
};
#include "fixture.moc"
