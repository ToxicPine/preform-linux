// Guard recovered upstream metadata layouts and registration ABI against Qt.
#include <QtCore/QString>
#include <QtCore/qmetatype.h>
#include <QtQml/qqmlprivate.h>
#include <chrono>
#include <cstddef>
#include <memory>
#include <optional>
static_assert(QT_VERSION == QT_VERSION_CHECK(6, 11, 1));
static_assert(sizeof(void *) == 8);
static_assert(sizeof(QtPrivate::QMetaTypeInterface) == 112);
static_assert(offsetof(QtPrivate::QMetaTypeInterface, defaultCtr) == 32);
static_assert(sizeof(QQmlPrivate::RegisterType) == 184);
static_assert(offsetof(QQmlPrivate::RegisterType, create) == 32);
static_assert(offsetof(QQmlPrivate::RegisterType, metaObject) == 104);
static_assert(offsetof(QQmlPrivate::RegisterType, finalizerCast) == 172);
static_assert(sizeof(std::shared_ptr<QObject>) == 16);
static_assert(sizeof(std::optional<QString>) == 32);
static_assert(sizeof(std::optional<std::shared_ptr<QObject>>) == 24);
static_assert(sizeof(std::_Sp_counted_deleter<QObject *, std::default_delete<QObject>,
                                              std::allocator<void>, __gnu_cxx::_S_atomic>) == 24);
static_assert(sizeof(std::optional<std::chrono::duration<double>>) == 16);

int main() {}
