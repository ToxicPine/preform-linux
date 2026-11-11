#include "native/sdk.hpp"
#include "project/volumes.hpp"
#include <QtCore/QObject>
#include <QtCore/QString>
#include <QtCore/QUrl>
#include <QtGui/QImage>
#include <memory>
#include <optional>
#include <string>
#include <vector>

// The pinned native factories return owning pointer wrappers and accept C++
// containers by value. Keep that template ABI and exception boundary in C++.
using Thumbnails = std::vector<std::optional<QImage>>;
// Common::TypedString<FormFileTag> wraps std::string in this SDK, not QString.
using MakeSaveTask = std::unique_ptr<QObject> (*)(void *, const void *, std::string, Thumbnails);
using MakeHandle = std::unique_ptr<QObject> (*)(std::shared_ptr<QObject>);
using namespace preform::project;

extern "C" QObject *preform_make_project_save_task(uintptr_t base, void *api, const void *project,
                                                   const QUrl *destination, const int *indices,
                                                   size_t count, const QImage *const *images,
                                                   size_t imageCount,
                                                   const QString *projectName) noexcept {
    try {
        std::optional<OwnedProjectContext> selection;
        if (count || projectName) {
            selection.emplace(base, project, indices, count, projectName);
            project = selection->get();
        }
        Thumbnails thumbnails;
        thumbnails.reserve(imageCount);
        for (size_t index = 0; index < imageCount; ++index) {
            if (images[index])
                thumbnails.emplace_back(*images[index]);
            else
                thumbnails.emplace_back(std::nullopt);
        }
        auto task =
            preform::sdk::function<MakeSaveTask>(base, preform::offsets::make_save_project_task)(
                api, project, destination->toLocalFile().toStdString(), std::move(thumbnails));
        if (!task)
            return nullptr;
        auto handle = preform::sdk::function<MakeHandle>(base, preform::offsets::make_task_handle)(
            std::shared_ptr<QObject>(std::move(task)));
        return handle.release();
    } catch (...) {
    }
    return nullptr;
}
