#include "import/source_jobs.hpp"
#include "native/sdk.hpp"
#include "task/task.hpp"
#include <QtCore/QObject>
#include <QtCore/QString>
#include <QtCore/QUrl>
#include <QtCore/QVariantList>
#include <atomic>
#include <cstddef>
#include <memory>
#include <optional>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>

namespace {
// ModelFileLoader's expected<bool, ModelFileLoadError>. Its nontrivial
// destructor forces the native hidden return pointer even though it is 8B.
struct MultiplicityResult {
    union {
        bool multiple = false;
        int error;
    } value;
    bool valid = false;
    ~MultiplicityResult() {}
};
static_assert(sizeof(MultiplicityResult) == 8);
static_assert(offsetof(MultiplicityResult, valid) == 4);
struct MultiplicityRead {
    std::atomic_bool multiple = false;
};
using ReadOwner = std::shared_ptr<MultiplicityRead>;
} // namespace

extern "C" bool preform_model_sources_need_metadata(uintptr_t base,
                                                    const QVariantList *sources) noexcept {
    try {
        using Format = std::optional<int> (*)(const QString &);
        using Cad = bool (*)(QUrl);
        static_assert(sizeof(std::optional<int>) == 8);
        for (const auto &source : *sources) {
            const auto url = source.toUrl();
            const auto format = preform::sdk::function<Format>(
                base, preform::offsets::parse_model_file_format)(url.toLocalFile());
            if (format == 2 ||
                preform::sdk::function<Cad>(base, preform::offsets::supported_cad_file)(url))
                return true;
        }
    } catch (...) {
    }
    return false;
}

extern "C" void *preform_make_model_multiplicity_task(uintptr_t base, const QVariantList *sources,
                                                      QObject **handle,
                                                      QString *diagnostic) noexcept {
    *handle = nullptr;
    diagnostic->clear();
    try {
        if (!base || !sources || sources->isEmpty())
            throw std::invalid_argument("InvalidModelMetadataSources");
        std::vector<std::string> paths;
        for (const auto &source : *sources) {
            const auto url = source.toUrl();
            const auto path = url.toLocalFile();
            if (!url.isLocalFile() || path.isEmpty() || path.contains(QChar(u'\0')))
                throw std::invalid_argument("InvalidModelMetadataSources");
            paths.push_back(path.toStdString());
        }
        const auto result = std::make_shared<MultiplicityRead>();
        const auto functions = preform::task::callbackTaskFunctions(base);
        const auto failed = reinterpret_cast<preform::task::MakeError>(functions.failed);
        const auto aborted = reinterpret_cast<preform::task::MakeError>(functions.aborted);
        preform::task::NativeCallback read = [base, paths = std::move(paths), result, failed,
                                              aborted](const std::shared_ptr<void> &progress,
                                                       const preform::task::StopFlag &stop) {
            try {
                using Children = std::vector<std::shared_ptr<void>> (*)(void *, size_t);
                const auto children = preform::sdk::function<Children>(
                    base, preform::offsets::make_progress_children)(progress.get(), paths.size());
                if (children.size() != paths.size())
                    throw std::runtime_error("ModelMetadataProgressMismatch");
                using Read =
                    MultiplicityResult (*)(const std::string &, const std::shared_ptr<void> &,
                                           const preform::task::StopFlag &);
                std::vector<unsigned char> multiple(paths.size());
                preform::model_import::readSources(paths.size(), stop, [&](size_t index) {
                    const auto value = preform::sdk::function<Read>(
                        base, preform::offsets::model_file_has_multiple_models)(
                        paths[index], children[index], stop);
                    // Desktop metadata treats unsupported/unreadable files
                    // as false; the subsequent real reader reports errors.
                    multiple[index] = value.valid && value.value.multiple;
                });
                if (stop && stop->load())
                    return preform::task::NativeResult::error(aborted);
                result->multiple.store(std::any_of(multiple.begin(), multiple.end(),
                                                   [](auto value) { return value != 0; }));
                return preform::task::NativeResult{};
            } catch (...) {
                return preform::task::NativeResult::error(
                    failed, QStringLiteral("ModelMetadataReadFailed"));
            }
        };
        auto owner = std::make_unique<ReadOwner>(result);
        std::unique_ptr<QObject> task{preform::task::makeRegular(
            base, QStringLiteral("Loading..."), std::move(read), std::make_unique<QObject>())};
        if (!task)
            throw std::runtime_error("ModelMetadataTaskUnavailable");
        *handle = task.release();
        return owner.release();
    } catch (...) {
        *diagnostic = QStringLiteral("ModelMetadataTaskUnavailable");
    }
    return nullptr;
}

extern "C" bool preform_model_multiplicity(const void *operation) noexcept {
    return (*static_cast<const ReadOwner *>(operation))->multiple.load();
}
extern "C" void preform_destroy_model_multiplicity(void *operation) noexcept {
    delete static_cast<ReadOwner *>(operation);
}
