#pragma once
#include <algorithm>
#include <atomic>
#include <cstddef>
#include <exception>
#include <mutex>
#include <stdexcept>
#include <thread>
#include <vector>

extern "C" bool preform_sdk_tls_reserved() noexcept;

namespace preform::model_import {
// Each source owns its reader and progress child. Callers store results by
// source index, then adopt them in input order after every worker has joined.
// At most four reads run concurrently, including the calling SDK task thread.
template <typename Stop, typename Read>
void readSources(std::size_t count, const Stop &stop, Read &&read) {
    if (!count || (stop && stop->load()))
        return;
    std::atomic_size_t next = 0;
    std::atomic_bool failed = false;
    std::mutex gate;
    std::exception_ptr failure;
    const auto worker = [&] {
        try {
            if (!preform_sdk_tls_reserved())
                throw std::runtime_error("NativeTlsReservationMissing");
            while (!failed.load() && !(stop && stop->load())) {
                const auto index = next.fetch_add(1);
                if (index >= count)
                    break;
                read(index);
            }
        } catch (...) {
            const std::lock_guard lock(gate);
            if (!failure)
                failure = std::current_exception();
            failed.store(true);
        }
    };
    {
        struct SourceWorkers {
            std::vector<std::thread> threads;
            ~SourceWorkers() {
                for (auto &thread : threads)
                    thread.join();
            }
        } workers;
        const auto workerCount = std::min(count, std::size_t{4});
        workers.threads.reserve(workerCount - 1);
        for (std::size_t index = 1; index < workerCount; ++index)
            workers.threads.emplace_back(worker);
        worker();
    }
    if (failure)
        std::rethrow_exception(failure);
}
} // namespace preform::model_import
