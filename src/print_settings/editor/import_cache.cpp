#include "print_settings/editor/profile.hpp"
#include <QtCore/QStringList>
#include <array>
#include <string>

namespace {
using Destroy = void (*)(void *);
}

extern "C" int preform_editor_load_profile(uintptr_t base, const QObject *api,
                                           const void *sceneManager, const QString *path,
                                           QObject **profile, QString *message) noexcept {
    if (!base || !api || !sceneManager || !path || !profile || !message ||
        !api->inherits("PreForm::PrintSettings::I_PrintSettingsApi"))
        return -1;
    *profile = nullptr;
    try {
        message->clear();
        // expected<PrintSetting, Task::Error>: value 40, error 56, success +56.
        alignas(8) std::array<std::byte, 64> result;
        using Load = void (*)(void *, const QObject *, const std::string &);
        reinterpret_cast<Load>(base + preform::offsets::editor_load_profile)(result.data(), api,
                                                                             path->toStdString());
        if (result[56] == std::byte{0}) {
            const std::unique_ptr<void, Destroy> error{
                result.data(),
                reinterpret_cast<Destroy>(base + preform::offsets::destroy_task_error)};
            using Message = QString (*)(const void *);
            *message = reinterpret_cast<Message>(base + preform::offsets::task_error_message)(
                result.data());
            return 0;
        }
        if (result[56] != std::byte{1})
            return -1;
        const std::unique_ptr<void, Destroy> setting{
            result.data(),
            reinterpret_cast<Destroy>(base + preform::offsets::destroy_print_setting)};
        auto wrapper = preform::editor::copyProfile(base, sceneManager, result.data());
        if (!wrapper)
            return -1;
        *profile = wrapper.release();
        return 1;
    } catch (...) {
        return -1;
    }
}

extern "C" int preform_editor_import_warnings(uintptr_t base, const QObject *api,
                                              const QObject *profile,
                                              QStringList *result) noexcept {
    if (!base || !api || !profile || !result ||
        !api->inherits("PreForm::PrintSettings::I_PrintSettingsApi") ||
        !profile->inherits("PreForm::PrintSettings::QmlPrintSetting"))
        return -1;
    try {
        // Keep vector<KnobDiagnostic> and its nontrivial elements in the SDK.
        alignas(8) std::array<std::byte, 24> diagnostics;
        using Diagnose = void (*)(void *, const QObject *, const void *, int);
        reinterpret_cast<Diagnose>(base + preform::offsets::editor_knob_diagnostics)(
            diagnostics.data(), api, reinterpret_cast<const std::byte *>(profile) + sizeof(QObject),
            0);
        const std::unique_ptr<void, Destroy> owner{
            diagnostics.data(),
            reinterpret_cast<Destroy>(base + preform::offsets::editor_destroy_knob_diagnostics)};
        using Format = QStringList (*)(const void *);
        *result = reinterpret_cast<Format>(base + preform::offsets::editor_format_knob_diagnostics)(
            diagnostics.data());
        return 1;
    } catch (...) {
        return -1;
    }
}
