#include "print_settings/editor/profile.hpp"
#include <QtCore/QCoreApplication>
#include <QtCore/QDir>
#include <QtCore/QFileInfo>
#include <QtCore/QMetaType>
#include <QtCore/QObject>
#include <QtCore/QUuid>
#include <QtCore/QVariantList>
#include <array>
#include <cstddef>
#include <cstdint>
#include <memory>
#include <string>
#include <vector>

namespace {
struct Profiles {
    const std::byte *begin;
    const std::byte *end;
    const std::byte *capacity;
};
static_assert(sizeof(Profiles) == 24);
using Destroy = void (*)(void *);

bool writableSource(const QString *directory, QString &message) {
    if (!directory)
        return true;
    const QFileInfo folder{*directory};
    // The SDK's tryDeleteFile logs failed QFile::remove calls but still returns
    // success. Reject a non-writable folder before it discards registry entries.
    if (folder.isDir() && !folder.isWritable()) {
        message = QCoreApplication::translate(
            "QObject", "Cannot delete print settings: the folder is read-only.");
        return false;
    }
    return true;
}

using preform::editor::copyProfile;

template <typename Invoke> int taskResult(uintptr_t base, QString &message, Invoke invoke) {
    // expected<RegularVoid, Task::Error>: 56-byte error, success byte +56.
    // Profile/directory mutations and FPS export share this native result.
    alignas(8) std::array<std::byte, 64> result;
    invoke(result.data());
    if (result[56] == std::byte{1})
        return 1;
    if (result[56] != std::byte{0})
        return -1;
    const std::unique_ptr<void, Destroy> owner{
        result.data(), reinterpret_cast<Destroy>(base + preform::offsets::destroy_task_error)};
    using Message = QString (*)(const void *);
    message = reinterpret_cast<Message>(base + preform::offsets::task_error_message)(result.data());
    return 0;
}
} // namespace

extern "C" int preform_editor_uuid_list_type() noexcept {
    try {
        return qRegisterMetaType<QList<QUuid>>();
    } catch (...) {
        return -1;
    }
}

extern "C" int preform_editor_erase_all_profiles(uintptr_t base, QObject *registry, int source,
                                                 const QString *directory,
                                                 QString *message) noexcept {
    if (!base || !registry || !message || source < 0 || source > 1 ||
        !registry->inherits("PreForm::PrintSettings::PrintSettingsRegistry"))
        return -1;
    try {
        message->clear();
        if (!directory && source != 1)
            return 1;
        if (!writableSource(directory, *message))
            return 0;
        const auto path = directory ? directory->toStdString() : std::string{};
        return taskResult(base, *message, [&](void *result) {
            if (directory) {
                using Erase = void (*)(void *, QObject *, const std::string &);
                reinterpret_cast<Erase>(
                    base + preform::offsets::editor_erase_all_directory_profiles)(result, registry,
                                                                                  path);
            } else {
                using Erase = void (*)(void *, QObject *);
                reinterpret_cast<Erase>(base + preform::offsets::editor_erase_all_custom_profiles)(
                    result, registry);
            }
        });
    } catch (...) {
        return -1;
    }
}

extern "C" int preform_editor_erasure_replacement(uintptr_t base, const QObject *registry,
                                                  const void *sceneManager, const QObject *pending,
                                                  const QObject *removed,
                                                  QObject **result) noexcept {
    if (!base || !registry || !sceneManager || !pending || !removed || !result ||
        !registry->inherits("PreForm::PrintSettings::PrintSettingsRegistry") ||
        !pending->inherits("PreForm::PrintSettings::QmlPrintSetting") ||
        !removed->inherits("PreForm::PrintSettings::QmlPrintSetting"))
        return -1;
    *result = nullptr;
    try {
        const auto machine = pending->property("machineTypeIdAndCapabilities");
        const auto type = QMetaType::fromName("PreForm::MachineType::IdAndCapabilities");
        if (!type.isValid() || type.sizeOf() != 64 || machine.metaType() != type)
            return -1;
        // The original uses the removed profile's BASE identity, preserving its
        // capabilities/material/thickness but substituting the pending machine ID.
        // Linux MaterialIdentifier is 120 bytes and starts with its GCC-ABI string.
        alignas(8) std::array<std::byte, 120> identifier;
        using Identifier = void (*)(void *, const void *);
        reinterpret_cast<Identifier>(base + preform::offsets::editor_base_material_identifier)(
            identifier.data(), reinterpret_cast<const std::byte *>(removed) + sizeof(QObject));
        const std::unique_ptr<void, Destroy> identifierOwner{
            identifier.data(),
            reinterpret_cast<Destroy>(base + preform::offsets::destroy_material_identifier)};
        *reinterpret_cast<std::string *>(identifier.data()) =
            *static_cast<const std::string *>(machine.constData());
        // optional<PrintSetting>: native owning 40-byte value, engagement +40.
        alignas(8) std::array<std::byte, 48> selected;
        using Find = void (*)(void *, const QObject *, const void *);
        reinterpret_cast<Find>(base + preform::offsets::editor_default_material_profile)(
            selected.data(), registry, identifier.data());
        if (selected[40] == std::byte{0})
            return 1;
        if (selected[40] != std::byte{1})
            return -1;
        const std::unique_ptr<void, Destroy> selectedOwner{
            selected.data(),
            reinterpret_cast<Destroy>(base + preform::offsets::destroy_print_setting)};
        auto wrapper = copyProfile(base, sceneManager, selected.data());
        if (!wrapper)
            return -1;
        *result = wrapper.release();
        return 1;
    } catch (...) {
        return -1;
    }
}

extern "C" int preform_editor_profile_action(uintptr_t base, QObject *registry,
                                             const QObject *profile, const QString *directory,
                                             bool erase, QString *message) noexcept {
    if (!base || !registry || !profile || !message ||
        !registry->inherits("PreForm::PrintSettings::PrintSettingsRegistry") ||
        !profile->inherits("PreForm::PrintSettings::QmlPrintSetting"))
        return -1;
    try {
        message->clear();
        if (erase && !writableSource(directory, *message))
            return 0;
        const auto path = directory ? directory->toStdString() : std::string{};
        if (!erase) {
            const auto *value = reinterpret_cast<const std::byte *>(profile) + sizeof(QObject);
            return taskResult(base, *message, [&](void *result) {
                if (directory) {
                    using Store = void (*)(void *, QObject *, const void *, const std::string &);
                    reinterpret_cast<Store>(
                        base + preform::offsets::editor_store_directory_profile)(result, registry,
                                                                                 value, path);
                } else {
                    using Store = void (*)(void *, QObject *, const void *);
                    reinterpret_cast<Store>(base + preform::offsets::store_import_print_setting)(
                        result, registry, value);
                }
            });
        }
        const auto idValue = profile->property("id");
        if (idValue.metaType() != QMetaType::fromType<QUuid>())
            return -1;
        const auto id = idValue.toUuid();
        return taskResult(base, *message, [&](void *result) {
            if (directory) {
                using Erase = void (*)(void *, QObject *, const QUuid &, const std::string &);
                reinterpret_cast<Erase>(base + preform::offsets::editor_erase_directory_profile)(
                    result, registry, id, path);
            } else {
                using Erase = void (*)(void *, QObject *, const QUuid &);
                reinterpret_cast<Erase>(base + preform::offsets::editor_erase_custom_profile)(
                    result, registry, id);
            }
        });
    } catch (...) {
        return -1;
    }
}

extern "C" int preform_editor_directory_action(uintptr_t base, QObject *registry, int action,
                                               const QString *path, QString *message) noexcept {
    if (!base || !registry || !path || !message || action < 0 || action > 2 ||
        !registry->inherits("PreForm::PrintSettings::PrintSettingsRegistry"))
        return -1;
    try {
        message->clear();
        const auto offset = action == 0   ? preform::offsets::editor_add_source_dir
                            : action == 1 ? preform::offsets::editor_sync_source_dir
                                          : preform::offsets::editor_remove_source_dir;
        const auto directory = path->toStdString();
        using Change = void (*)(void *, QObject *, const std::string &);
        return taskResult(base, *message, [&](void *result) {
            reinterpret_cast<Change>(base + offset)(result, registry, directory);
        });
    } catch (...) {
        return -1;
    }
}

extern "C" int preform_editor_export_profile(uintptr_t base, const QObject *api,
                                             const QObject *profile, const QString *path,
                                             QString *message) noexcept {
    if (!base || !api || !profile || !path || !message ||
        !api->inherits("PreForm::PrintSettings::I_PrintSettingsApi") ||
        !profile->inherits("PreForm::PrintSettings::QmlPrintSetting"))
        return -1;
    try {
        message->clear();
        const auto destination = path->toStdString();
        using Export = void (*)(void *, const QObject *, const void *, const std::string &);
        return taskResult(base, *message, [&](void *result) {
            reinterpret_cast<Export>(base + preform::offsets::editor_export_profile)(
                result, api, reinterpret_cast<const std::byte *>(profile) + sizeof(QObject),
                destination);
        });
    } catch (...) {
        return -1;
    }
}

extern "C" int preform_editor_source_dirs(uintptr_t base, const QObject *registry,
                                          QVariantList *result) noexcept {
    if (!base || !registry || !result ||
        !registry->inherits("PreForm::PrintSettings::PrintSettingsRegistry"))
        return -1;
    try {
        using Directories = std::vector<QDir> (*)(const QObject *);
        const auto directories =
            reinterpret_cast<Directories>(base + preform::offsets::editor_source_dirs)(registry);
        QVariantList values;
        values.reserve(static_cast<qsizetype>(directories.size()));
        for (const auto &directory : directories)
            values.append(QVariant::fromValue(directory));
        *result = std::move(values);
        return 1;
    } catch (...) {
        return -1;
    }
}

extern "C" int preform_editor_profiles(uintptr_t base, const QObject *registry,
                                       const void *sceneManager, int source,
                                       const QString *directory, QObject *parent,
                                       QVariantList *result) noexcept {
    if (!base || !registry || !sceneManager || !parent || !result ||
        !registry->inherits("PreForm::PrintSettings::PrintSettingsRegistry") ||
        (source < 0 || source > 2) || (directory && source != 1))
        return -1;
    try {
        Profiles owned{};
        alignas(8) std::array<std::byte, 64> directoryResult;
        const auto destroy =
            reinterpret_cast<Destroy>(base + preform::offsets::destroy_print_settings);
        std::unique_ptr<void, Destroy> owner{nullptr, destroy};
        const Profiles *profiles;
        if (directory) {
            // Unlike the other getters, this returns expected<vector, Error>:
            // a 56-byte union plus success byte +56, not a bare 24-byte vector.
            using Get = void (*)(void *, const QObject *, const std::string &);
            reinterpret_cast<Get>(base + preform::offsets::editor_directory_profiles)(
                directoryResult.data(), registry, directory->toStdString());
            if (directoryResult[56] == std::byte{0}) {
                const std::unique_ptr<void, Destroy> error{
                    directoryResult.data(),
                    reinterpret_cast<Destroy>(base + preform::offsets::destroy_task_error)};
                // Its sole expected error is a directory removed from the
                // registry. Clear that source rather than retain stale rows.
                *result = {};
                return 0;
            }
            if (directoryResult[56] != std::byte{1})
                return -1;
            owner.reset(directoryResult.data());
            profiles = reinterpret_cast<const Profiles *>(directoryResult.data());
        } else if (source != 0) {
            using Get = void (*)(Profiles *, const QObject *);
            // Selector 2 requests the original model's unselected/all-sources
            // state; it is private to this bridge, not a native source enum.
            const auto offset = source == 1 ? preform::offsets::editor_custom_profiles
                                            : preform::offsets::editor_all_profiles;
            reinterpret_cast<Get>(base + offset)(&owned, registry);
            owner.reset(&owned);
            profiles = &owned;
        } else {
            using Get = const Profiles *(*)(const QObject *);
            profiles =
                reinterpret_cast<Get>(base + preform::offsets::editor_default_profiles)(registry);
        }
        // The SDK owns the 40-byte PrintSetting values and their native vector
        // destructor. Material profiles are borrowed; custom/directory snapshots own.
        std::vector<std::unique_ptr<QObject>> wrappers;
        QVariantList values;
        for (auto entry = profiles->begin; entry != profiles->end; entry += 40) {
            auto wrapper = copyProfile(base, sceneManager, entry);
            if (!wrapper)
                return -1;
            values.append(QVariant::fromValue(wrapper.get()));
            wrappers.push_back(std::move(wrapper));
        }
        // Publish only after every native snapshot has been constructed.
        for (auto &wrapper : wrappers) {
            wrapper->setParent(parent);
            wrapper.release();
        }
        *result = std::move(values);
        return 1;
    } catch (...) {
        return -1;
    }
}
