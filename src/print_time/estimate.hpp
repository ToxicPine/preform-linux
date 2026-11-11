#pragma once

#include <QtCore/QObject>

struct EstimateRequest {
    const void *sceneAndKnobs;
    const void *materialRegistry;
    const void *estimateFunction;
    void (*destroy)(EstimateRequest *);
};

using EstimateFinished = void (*)(QObject *, quint64, int, double);

// Consumes a non-null request with a valid destroy callback on every path.
// Returns 1 when scheduled, -1 on failure (no completion callback).
// Completion status: 1 has an estimate, 0 has none, -1 failed.
extern "C" int preform_start_estimate(QObject *context, EstimateRequest *request, quint64 revision,
                                      EstimateFinished finished) noexcept;
