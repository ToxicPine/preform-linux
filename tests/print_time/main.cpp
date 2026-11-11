#include "print_time/estimate.hpp"

#include <QtCore/QCoreApplication>
#include <QtCore/QSemaphore>
#include <QtCore/QThreadPool>
#include <QtCore/QTimer>
#include <atomic>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <memory>
#include <new>
#include <optional>

namespace {
// Fail only allocations on the submitting thread; worker scheduling is independent.
thread_local int allocationsBeforeFailure = -1;
} // namespace

void *operator new(std::size_t bytes) {
    if (allocationsBeforeFailure == 0) {
        allocationsBeforeFailure = -1;
        throw std::bad_alloc();
    }
    if (allocationsBeforeFailure > 0)
        --allocationsBeforeFailure;
    if (auto *memory = std::malloc(bytes ? bytes : 1))
        return memory;
    throw std::bad_alloc();
}
void operator delete(void *memory) noexcept {
    std::free(memory);
}
void operator delete(void *memory, std::size_t) noexcept {
    std::free(memory);
}

namespace {
QSemaphore releaseEstimate;
std::atomic<int> destroyed = 0;
int callbacks = 0;
int expectedStatus = 1;
bool valid = false;

int fail(const char *code) {
    std::fprintf(stderr, "{\"event\":\"test_failure\",\"case\":\"print_time\",\"code\":\"%s\"}\n",
                 code);
    return 1;
}

std::optional<std::chrono::duration<double>> estimate(const void *, const void *, const void *) {
    releaseEstimate.acquire();
    if (expectedStatus < 0)
        throw 1;
    if (expectedStatus == 0)
        return std::nullopt;
    return std::chrono::duration<double>(3600);
}

EstimateRequest *request() {
    return new EstimateRequest{nullptr, nullptr, reinterpret_cast<const void *>(&estimate),
                               [](EstimateRequest *value) {
                                   ++destroyed;
                                   delete value;
                               }};
}

void finished(QObject *, quint64 revision, int status, double seconds) {
    ++callbacks;
    valid =
        revision == 42 && status == expectedStatus && seconds == (expectedStatus == 1 ? 3600 : 0);
    QCoreApplication::exit(valid ? 0 : 1);
}
} // namespace

int main(int argc, char **argv) {
    QCoreApplication app(argc, argv);
    QObject context;
    QTimer::singleShot(10000, &app, [] { QCoreApplication::exit(1); });
    for (const auto status : {1, 0, -1}) {
        expectedStatus = status;
        valid = false;
        if (preform_start_estimate(&context, request(), 42, finished) != 1)
            return fail("submission");
        releaseEstimate.release();
        if (app.exec() != 0 || !valid)
            return fail("completion");
        QThreadPool::globalInstance()->waitForDone();
    }
    if (destroyed != 3 || callbacks != 3)
        return fail("completion_ownership");

    // Deleting the UI context must cancel delivery while retaining worker inputs.
    auto abandoned = std::make_unique<QObject>();
    if (preform_start_estimate(abandoned.get(), request(), 99, finished) != 1)
        return fail("abandoned_submission");
    abandoned.reset();
    releaseEstimate.release();
    QThreadPool::globalInstance()->waitForDone();
    QCoreApplication::processEvents();
    if (destroyed != 4 || callbacks != 3)
        return fail("abandoned_ownership");

    // A failed shared owner or watcher allocation consumes the request exactly once
    // and delivers no completion. An unscheduled watcher must not remain a child.
    for (const auto successfulAllocations : {0, 1}) {
        auto *input = request();
        allocationsBeforeFailure = successfulAllocations;
        const auto result = preform_start_estimate(&context, input, 99, finished);
        const bool injected = allocationsBeforeFailure == -1;
        allocationsBeforeFailure = -1;
        if (!injected || result != -1 || !context.children().isEmpty())
            return fail("submission_allocation");
    }
    if (preform_start_estimate(nullptr, request(), 99, finished) != -1)
        return fail("missing_context");
    return destroyed == 7 && callbacks == 3 ? 0 : fail("failure_ownership");
}
