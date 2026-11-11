#include "import/source_jobs.hpp"
#include <array>
#include <cstdio>
#include <cstdlib>
#include <memory>
#include <string_view>

namespace {
std::atomic_bool tlsAvailable = true;
std::atomic_uint tlsChecks = 0;
void require(bool condition, const char *code) {
    if (!condition) {
        std::fprintf(stderr,
                     "{\"event\":\"test_failure\",\"case\":\"import_sources\",\"code\":\"%s\"}\n",
                     code);
        std::exit(1);
    }
}
} // namespace
extern "C" bool preform_sdk_tls_reserved() noexcept {
    ++tlsChecks;
    return tlsAvailable.load();
}
int main() {
    const auto stop = std::make_shared<std::atomic_bool>(false);
    std::array<std::atomic_uint, 64> visits{};
    std::array<std::size_t, 64> results{};
    std::atomic_uint entered = 0;
    std::atomic_uint active = 0, maximum = 0, completed = 0;
    preform::model_import::readSources(visits.size(), stop, [&](std::size_t index) {
        const auto concurrent = ++active;
        auto observed = maximum.load();
        while (observed < concurrent && !maximum.compare_exchange_weak(observed, concurrent)) {
        }
        if (index < 4) {
            ++entered;
            while (entered.load() < 4)
                std::this_thread::yield();
        }
        ++visits[index];
        results[index] = index * index;
        --active;
        ++completed;
    });
    require(maximum == 4 && completed == visits.size() && !active && tlsChecks == 4,
            "worker_bound_or_join");
    for (std::size_t index = 0; index < visits.size(); ++index)
        require(visits[index] == 1 && results[index] == index * index, "source_identity_or_order");
    stop->store(true);
    preform::model_import::readSources(
        64, stop, [](std::size_t) { require(false, "canceled_read_started"); });
    stop->store(false);
    completed = 0;
    preform::model_import::readSources(64, stop, [&](std::size_t) {
        ++completed;
        stop->store(true);
    });
    require(completed > 0 && completed <= 4, "cancellation_did_not_bound_pending_reads");
    stop->store(false);
    active = 0;
    bool caught = false;
    try {
        preform::model_import::readSources(64, stop, [&](std::size_t) {
            struct Running {
                std::atomic_uint &value;
                ~Running() {
                    --value;
                }
            } running{active};
            ++active;
            throw std::runtime_error("ReaderFailure");
        });
    } catch (const std::runtime_error &error) {
        caught = std::string_view(error.what()) == "ReaderFailure";
    }
    require(caught && !active, "exception_before_workers_joined");
    tlsAvailable = false;
    caught = false;
    try {
        preform::model_import::readSources(
            4, stop, [](std::size_t) { require(false, "missing_tls_read_started"); });
    } catch (const std::runtime_error &error) {
        caught = std::string_view(error.what()) == "NativeTlsReservationMissing";
    }
    require(caught, "missing_tls_not_rejected");
    preform::model_import::readSources(0, stop,
                                       [](std::size_t) { require(false, "empty_batch_started"); });
}
