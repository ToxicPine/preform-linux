#include "print_time/estimate.hpp"

#include <QtConcurrent/QtConcurrentRun>
#include <QtCore/QFutureWatcher>
#include <chrono>
#include <exception>
#include <memory>
#include <optional>

namespace {
struct Result {
    int status;
    double seconds;
};

Result estimate(const EstimateRequest &request) {
    using Function =
        std::optional<std::chrono::duration<double>> (*)(const void *, const void *, const void *);
    const auto function = reinterpret_cast<Function>(const_cast<void *>(request.estimateFunction));
    const quintptr noCapabilities[3]{};
    try {
        const auto duration =
            function(request.sceneAndKnobs, request.materialRegistry, noCapabilities);
        return duration ? Result{1, duration->count()} : Result{0, 0};
    } catch (...) {
        return {-1, 0};
    }
}
} // namespace

extern "C" int preform_start_estimate(QObject *context, EstimateRequest *raw, quint64 revision,
                                      EstimateFinished finished) noexcept {
    try {
        // shared_ptr consumes the request even if allocating its owner throws.
        const std::shared_ptr<EstimateRequest> request(raw, raw->destroy);
        if (!context || !finished)
            return -1;
        auto watcher = std::make_unique<QFutureWatcher<Result>>(context);
        const auto connection =
            QObject::connect(watcher.get(), &QFutureWatcher<Result>::finished, context,
                             [context, watcher = watcher.get(), revision, finished] {
                                 Result result{-1, 0};
                                 try {
                                     result = watcher->result();
                                 } catch (...) {
                                 }
                                 watcher->deleteLater();
                                 finished(context, revision, result.status, result.seconds);
                             });
        if (!connection)
            return -1;
        watcher->setFuture(QtConcurrent::run([request] { return estimate(*request); }));
        watcher.release(); // QObject context owns the watcher until completion.
        return 1;
    } catch (...) {
        return -1;
    }
}
