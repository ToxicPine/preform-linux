#include "project/command.hpp"
#include "project/print_setting.hpp"
#include <QtCore/QMetaObject>
#include <QtCore/QObject>
#include <QtCore/QString>
#include <cstring>
#include <exception>
#include <memory>
#include <optional>
#include <stdexcept>

// The pinned SDK's ProjectCommand vtable is destructor/run/undo/name. Its
// abstract QObject runner adds owning submission and borrowed one-off execution
// at slots 0x60/0x68. Keep C++ ownership and virtual calls at this boundary;
// Zig owns history ordering, branching, notifications, and reentrancy policy.
using CommandAbi = PreForm::ProjectCommand;

using MetaObject = const QMetaObject *(*)(const QObject *);
using Metacast = void *(*)(QObject *, const char *);
using Metacall = int (*)(QObject *, int, int, void **);
using Receive = bool (*)(QObject *, void *, bool);

class HistoryObject final : public PreForm::ProjectCommandRunner {
  public:
    MetaObject meta = nullptr;
    Metacast cast = nullptr;
    Metacall call = nullptr;
    Receive receive = nullptr;
    const QMetaObject *nativeBase;

    explicit HistoryObject(const QMetaObject *base) : nativeBase(base) {}

    const QMetaObject *metaObject() const override {
        return meta ? meta(this) : nativeBase;
    }
    void *qt_metacast(const char *name) override {
        return cast ? cast(this, name) : baseCast(name);
    }
    int qt_metacall(QMetaObject::Call kind, int index, void **args) override {
        return call ? call(this, int(kind), index, args) : QObject::qt_metacall(kind, index, args);
    }
    void *baseCast(const char *name) {
        return std::strcmp(name, nativeBase->className()) == 0 ? this : QObject::qt_metacast(name);
    }
    int baseCall(int kind, int index, void **args) {
        return QObject::qt_metacall(QMetaObject::Call(kind), index, args);
    }
    void submit(std::unique_ptr<CommandAbi> command) override {
        if (!receive(this, command.release(), true))
            throw std::runtime_error("Native project command submission failed");
    }
    void execute(const CommandAbi &command) override {
        if (!receive(this, const_cast<CommandAbi *>(&command), false))
            throw std::runtime_error("Native one-off project command failed");
    }
};

extern "C" QObject *preform_history_object(const QMetaObject *base) noexcept {
    try {
        return new HistoryObject(base);
    } catch (...) {
        return nullptr;
    }
}
extern "C" void preform_history_hooks(QObject *object, MetaObject meta, Metacast cast,
                                      Metacall call, Receive receive) noexcept {
    auto &history = *static_cast<HistoryObject *>(object);
    history.meta = meta;
    history.cast = cast;
    history.call = call;
    history.receive = receive;
}
extern "C" void *preform_history_base_cast(QObject *object, const char *name) noexcept {
    try {
        return static_cast<HistoryObject *>(object)->baseCast(name);
    } catch (...) {
        return nullptr;
    }
}
extern "C" bool preform_history_base_call(QObject *object, int kind, int index, void **args,
                                          int *result) noexcept {
    try {
        *result = static_cast<HistoryObject *>(object)->baseCall(kind, index, args);
        return true;
    } catch (...) {
        return false;
    }
}
extern "C" void preform_destroy_command(void *command) noexcept {
    delete static_cast<CommandAbi *>(command);
}
extern "C" void *preform_make_scene_command(const void *factory, int volume, const void *scene,
                                            QString *label, QString *message) noexcept {
    message->clear();
    try {
        // nn_make_unique forwards int&&, Scene&& and QString&& by reference.
        // Its nontrivial owning result uses the same hidden destination as
        // unique_ptr; let the C++ ABI handle that return and exception cleanup.
        using Make = std::unique_ptr<CommandAbi> (*)(int *, const void *, QString *);
        return reinterpret_cast<Make>(const_cast<void *>(factory))(&volume, scene, label).release();
    } catch (const std::exception &error) {
        *message = QString::fromUtf8(error.what());
    } catch (...) {
        *message = QStringLiteral("UnknownNativeException");
    }
    return nullptr;
}
extern "C" int preform_execute_command(void *command, void *scene, void *projectInfo, bool undo,
                                       const void *notify, QString *message) noexcept {
    message->clear();
    try {
        // ProjectNotificationInterface is ProjectInfoProvider's secondary base
        // at +0x10, confirmed by its native non-virtual adjustment thunks.
        void *notifier = static_cast<char *>(projectInfo) + 0x10;
        if (undo)
            static_cast<CommandAbi *>(command)->undo(scene, notifier);
        else
            static_cast<CommandAbi *>(command)->run(scene, notifier);
        // Removing/restoring an active volume can change its identity while
        // retaining the same numeric index. Publish names from the final
        // project state so QML bindings observe the restored volume's data.
        using Notify = void (*)(void *);
        reinterpret_cast<Notify>(const_cast<void *>(notify))(projectInfo);
        return 1;
    } catch (const std::exception &error) {
        *message = QString::fromUtf8(error.what());
    } catch (...) {
        *message = QStringLiteral("UnknownNativeException");
    }
    return 0;
}
extern "C" int preform_command_name(const void *command, QString *name) noexcept {
    try {
        *name = static_cast<const CommandAbi *>(command)->name();
        return 1;
    } catch (...) {
        return 0;
    }
}

extern "C" int preform_history_volume(const void *function, QObject *runner, int index,
                                      const QString *name, QString *message) noexcept {
    message->clear();
    try {
        if (name) {
            using Rename = void (*)(void *, int, QString);
            reinterpret_cast<Rename>(const_cast<void *>(function))(runner, index, *name);
        } else {
            using Change = void (*)(void *, int);
            reinterpret_cast<Change>(const_cast<void *>(function))(runner, index);
        }
        return 1;
    } catch (const std::exception &error) {
        *message = QString::fromUtf8(error.what());
    } catch (...) {
        *message = QStringLiteral("UnknownNativeException");
    }
    return 0;
}

extern "C" int preform_history_print_setting(const void *function, QObject *runner, int index,
                                             const QObject *profile, QString *message) noexcept {
    message->clear();
    try {
        if (!profile || !profile->inherits("PreForm::PrintSettings::QmlPrintSetting")) {
            *message = QStringLiteral("Expected a native print setting");
            return 0;
        }
        // PrinterLookupPreferences is optional<QString> followed by
        // optional<shared_ptr<I_Printer>>. A disengaged outer optional delegates
        // printer selection to the SDK, without manufacturing a printer.
        using Preferences = preform::project::PrinterPreferences;
        using Change = void (*)(void *, int, const void *, std::optional<Preferences>);
        reinterpret_cast<Change>(const_cast<void *>(function))(
            runner, index, reinterpret_cast<const std::byte *>(profile) + sizeof(QObject),
            std::nullopt);
        return 1;
    } catch (const std::exception &error) {
        *message = QString::fromUtf8(error.what());
    } catch (...) {
        *message = QStringLiteral("UnknownNativeException");
    }
    return 0;
}
