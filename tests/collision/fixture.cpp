#include "meta_contract.hpp"
#include "server_registry.hpp"
#include <QtCore/QMap>
#include <QtCore/QUuid>
#include <QtGui/QVector3D>
#include <QtQml/QQmlEngine>
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>
#include <array>
#include <cstddef>
#include <cstdint>
#include <dlfcn.h>
#include <memory>

class CollisionFixture : public QObject {
    Q_OBJECT
  public:
    explicit CollisionFixture(QObject *parent = nullptr) : QObject(parent) {}
    Q_INVOKABLE bool save(QObject *object, const QUrl &url) {
        return object && preform::test::writeContract(preform::test::metaContract(object), url);
    }
    Q_INVOKABLE bool watch(QObject *future) {
        QObject::disconnect(dataConnection);
        QObject::disconnect(finishedConnection);
        notifications.clear();
        if (!future)
            return false;
        dataConnection = QObject::connect(future, SIGNAL(dataChanged()), this, SLOT(recordData()));
        finishedConnection =
            QObject::connect(future, SIGNAL(isFinishedChanged()), this, SLOT(recordFinished()));
        return bool(dataConnection) && bool(finishedConnection);
    }
    Q_INVOKABLE QVariantList events() const {
        return notifications;
    }
    Q_INVOKABLE void disposeObject(QObject *object) {
        delete object;
    }
    Q_INVOKABLE bool uuidIds(QObject *object) {
        if (!object)
            return false;
        for (const auto &value : object->property("modelIds").toList())
            if (value.metaType() != QMetaType::fromType<QUuid>())
                return false;
        return true;
    }
    Q_INVOKABLE QObject *positioned(QObject *scene, float separation) noexcept {
        if (!scene || !scene->inherits("PreForm::Core::QmlScene"))
            return nullptr;
        try {
            Dl_info info{};
            if (!dladdr(reinterpret_cast<const void *>(scene->metaObject()->d.static_metacall),
                        &info))
                return nullptr;
            const auto base = reinterpret_cast<uintptr_t>(info.dli_fbase);
            const auto *core = *reinterpret_cast<const void *const *>(
                reinterpret_cast<const std::byte *>(scene) + 24);
            QMap<QUuid, QVector3D> translations;
            const auto ids = scene->property("modelIds").toList();
            for (qsizetype index = 0; index < ids.size(); ++index)
                translations.insert(ids[index].toUuid(),
                                    QVector3D{float(index) * separation, 0, 0});
            alignas(8) std::array<std::byte, 0x218> value;
            // NamedOptional<ModifyPoseOptions> is two integer words in the
            // pinned GCC ABI; all-zero words request the original defaults.
            using Translate =
                void (*)(void *, const void *, const QMap<QUuid, QVector3D> &, uint64_t, uint64_t);
            reinterpret_cast<Translate>(base + preform::offsets::scene_translate_models)(
                value.data(), core, translations, 0, 0);
            using Destroy = void (*)(void *);
            const std::unique_ptr<void, Destroy> valueOwner{
                value.data(),
                reinterpret_cast<Destroy>(base + preform::offsets::destroy_core_scene)};
            alignas(8) std::array<void *, 2> cow;
            using Copy = void (*)(void *, const void *);
            reinterpret_cast<Copy>(base + preform::offsets::construct_scene_cow)(cow.data(),
                                                                                 value.data());
            const std::unique_ptr<void, Destroy> cowOwner{
                cow.data(), reinterpret_cast<Destroy>(base + preform::offsets::destroy_scene_cow)};
            // Pinned QmlScene is 48 bytes, including its intrusive COW payload.
            std::unique_ptr<void, void (*)(void *)> storage{::operator new(48),
                                                            [](void *p) { ::operator delete(p); }};
            using Construct = void (*)(void *, void *, QObject *);
            reinterpret_cast<Construct>(base + preform::offsets::construct_qml_scene)(
                storage.get(), cow.data(), nullptr);
            auto *result = static_cast<QObject *>(storage.get());
            storage.release();
            QQmlEngine::setObjectOwnership(result, QQmlEngine::JavaScriptOwnership);
            return result;
        } catch (...) {
            return nullptr;
        }
    }
  private slots:
    void recordData() {
        notifications.append(QStringLiteral("data"));
    }
    void recordFinished() {
        notifications.append(QStringLiteral("finished"));
    }

  private:
    QVariantList notifications;
    QMetaObject::Connection dataConnection;
    QMetaObject::Connection finishedConnection;
};
class NativeCollisionPlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<CollisionFixture>(uri, 1, 0, "CollisionFixture");
    }
};
#include "fixture.moc"
