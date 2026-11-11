#include "meta_contract.hpp"
#include "server_registry.hpp"
#include <QtCore/QMetaEnum>
#include <dlfcn.h>
#include <memory>

namespace {
uintptr_t base(QObject *object) {
    Dl_info library{};
    if (!object || !object->inherits("PreForm::WebDashboard::DashboardConnectionManager") ||
        !dladdr(reinterpret_cast<const void *>(object->metaObject()->d.static_metacall), &library))
        return 0;
    return reinterpret_cast<uintptr_t>(library.dli_fbase);
}
class StateObserver : public QObject {
    Q_OBJECT
  public:
    StateObserver(QObject *object, const char *property) : target(object), field(property) {
        setProperty("count", 0);
        setProperty("values", QVariantList{});
    }
  private slots:
    void record() {
        auto values = property("values").toList();
        const auto value = target->property(field);
        values.append(field == "currentState" ? QVariant{value.toInt()}
                                              : QVariant{!value.isNull()});
        setProperty("values", values);
        setProperty("count", values.size());
    }

  private:
    QObject *target;
    QByteArray field;
};
} // namespace

extern "C" int preform_test_page_set_info(QObject *object, const QVariant *value) noexcept {
    try {
        const auto library = base(object);
        if (!library || !value)
            return 0;
        using Set = void (*)(QObject *, const QVariant &);
        reinterpret_cast<Set>(library + preform::offsets::dashboard_set_user_info)(object, *value);
        return 1;
    } catch (...) {
        return -1;
    }
}
extern "C" int preform_test_page_set_token(QObject *object, const QString *value) noexcept {
    try {
        const auto library = base(object);
        if (!library || !value)
            return 0;
        using Set = void (*)(QObject *, const QString &);
        reinterpret_cast<Set>(library + preform::offsets::dashboard_set_access_token)(object,
                                                                                      *value);
        return 1;
    } catch (...) {
        return -1;
    }
}
extern "C" QObject *preform_test_page_observe(QObject *object, const char *signal,
                                              const char *property) noexcept {
    try {
        auto result = std::make_unique<StateObserver>(object, property);
        if (!QObject::connect(object, signal, result.get(), SLOT(record())))
            return nullptr;
        return result.release();
    } catch (...) {
        return nullptr;
    }
}
extern "C" QObject *preform_test_page_watch(QObject *object) noexcept {
    try {
        auto observer = std::make_unique<QObject>();
        observer->setProperty("alive", true);
        QObject::connect(object, &QObject::destroyed, observer.get(),
                         [pointer = observer.get()] { pointer->setProperty("alive", false); });
        return observer.release();
    } catch (...) {
        return nullptr;
    }
}
extern "C" int preform_test_page_contract(QObject *object, const QUrl *url) noexcept {
    try {
        return object && url &&
                       preform::test::writeContract(preform::test::metaContract(object), *url)
                   ? 1
                   : -1;
    } catch (...) {
        return -1;
    }
}
extern "C" int preform_test_page_enum(QObject *object) noexcept {
    try {
        const auto type = object->metaObject()
                              ->property(object->metaObject()->indexOfProperty("currentState"))
                              .metaType();
        const auto *owner = type.metaObject();
        if (!type.flags().testFlag(QMetaType::IsEnumeration) || type.sizeOf() != 4 || !owner ||
            QByteArrayView(type.name()) != "PreForm::LibPreForm::PreFormAppState::PageState" ||
            QByteArrayView(owner->className()) !=
                "PreForm::LibPreForm::PreFormAppState::PageStateEnum" ||
            owner->superClass() || owner->enumeratorCount() != 1)
            return 0;
        const auto values = owner->enumerator(0);
        const char *names[] = {"Home", "Login", "Dashboard", "JobSetup", "PrintSettingsEditor"};
        if (!values.isScoped() || values.isFlag() || values.keyCount() != 5 ||
            values.metaType() != type)
            return 0;
        for (int index = 0; index < 5; ++index)
            if (QByteArrayView(values.key(index)) != names[index] || values.value(index) != index)
                return 0;
        return 1;
    } catch (...) {
        return -1;
    }
}
#include "fixture.moc"
