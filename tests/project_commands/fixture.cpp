#include "meta_contract.hpp"
#include "project_commands.hpp"
#include "scene/object.hpp"
#include <QtCore/QDir>
#include <QtCore/QObject>
#include <QtCore/QUuid>
#include <QtCore/QVariant>
#include <QtGui/QColor>
#include <QtQml/QQmlExtensionPlugin>
#include <QtQml/qqml.h>
#include <cstring>
#include <dlfcn.h>

extern "C" int preform_project_command_native(uintptr_t, QObject *, QObject *, int, int,
                                              void **) noexcept;

class ProjectCommandsFixture : public QObject {
    Q_OBJECT
  public:
    using QObject::QObject;
    Q_INVOKABLE QString itemColor(QObject *scene, const QUuid &id) const {
        const auto *core = preform::scene::core(scene);
        Dl_info library{};
        if (!core || !dladdr(scene->metaObject(), &library))
            return {};
        using Find = const void *(*)(const void *, QUuid);
        const auto find = reinterpret_cast<Find>(reinterpret_cast<uintptr_t>(library.dli_fbase) +
                                                 preform::offsets::project_find_item);
        const auto *item = static_cast<const std::byte *>(find(core, id));
        if (!item)
            return {};
        // SceneItem's pinned 72-byte constructor stores optional<Color> at
        // +0x2c: RGB bytes, then its engaged byte. Mesh colors are separate.
        unsigned char color[4];
        std::memcpy(color, item + 0x2c, sizeof(color));
        return color[3] == 1 ? QColor(color[0], color[1], color[2]).name() : QString{};
    }
    Q_INVOKABLE bool save(QObject *object, const QUrl &root) const {
        if (!object || !root.isLocalFile())
            return false;
        auto contract = preform::test::metaContract(object);
        QJsonArray parameters;
        const auto *meta = object->metaObject();
        for (int i = meta->methodOffset(); i < meta->methodCount(); ++i) {
            QJsonArray names;
            for (const auto &name : meta->method(i).parameterNames())
                names.append(QString::fromUtf8(name));
            parameters.append(names);
        }
        contract["parameter_names"] = parameters;
        return preform::test::writeContract(
            contract, QUrl::fromLocalFile(QDir(root.toLocalFile()).filePath("contract.json")));
    }
    Q_INVOKABLE bool rejectsInvalid(QObject *runner, QObject *provider) {
        void *args[]{nullptr};
        Dl_info library{};
        if (!provider || !dladdr(provider->metaObject(), &library))
            return false;
        const auto base = reinterpret_cast<uintptr_t>(library.dli_fbase);
        const auto method = int(preform::commands::Method::groupSelectedModels);
        return preform_project_command_native(0, runner, provider, method, 0, args) == -1 &&
               preform_project_command_native(base, nullptr, provider, method, 0, args) == -1 &&
               preform_project_command_native(base, runner, this, method, 0, args) == -1 &&
               preform_project_command_native(base, runner, provider, -1, 0, args) == -1 &&
               preform_project_command_native(base, runner, provider, 999, 0, args) == -1 &&
               preform_project_command_native(base, runner, provider, method, 0, nullptr) == -1;
    }
};
class NativeProjectCommandsPlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
  public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<ProjectCommandsFixture>(uri, 1, 0, "ProjectCommandsFixture");
    }
};
#include "fixture.moc"
