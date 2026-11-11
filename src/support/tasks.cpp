#include "native/sdk.hpp"
#include <QtCore/QObject>
#include <QtCore/QString>
#include <QtCore/QUuid>
#include <stdexcept>

struct SupportTaskFunctions {
    const void *generate;
    const void *existing;
    const void *replace;
    const void *clamp;
    const void *contacts;
    const void *currentContacts;
    const void *supports;
};

namespace {
SupportTaskFunctions supportTaskFunctions(uintptr_t base) {
    SupportTaskFunctions f{};
    f.generate = preform::sdk::address(base, preform::offsets::support_task_generate);
    f.existing = preform::sdk::address(base, preform::offsets::support_task_existing);
    f.replace = preform::sdk::address(base, preform::offsets::support_task_replace);
    f.clamp = preform::sdk::address(base, preform::offsets::support_task_clamp);
    f.contacts = preform::sdk::address(base, preform::offsets::support_future_contacts);
    f.currentContacts =
        preform::sdk::address(base, preform::offsets::support_future_current_contacts);
    f.supports = preform::sdk::address(base, preform::offsets::support_future_supports);
    return f;
}
} // namespace
struct SupportTaskRequest {
    QObject *model;
    QObject *replacement;
    QUuid modelId;
    QObject *knobs;
    QObject *contacts;
    QObject *future;
    QObject *scene;
    QObject *error;
    float threshold;
};
static_assert(sizeof(SupportTaskRequest) == 80);
static_assert(offsetof(SupportTaskRequest, modelId) == 16);

namespace {
template <typename Function> Function function(const void *address) {
    return reinterpret_cast<Function>(const_cast<void *>(address));
}
} // namespace

extern "C" QObject *preform_support_task(uintptr_t base, int operation,
                                         const SupportTaskRequest *request,
                                         QString *message) noexcept {
    const SupportTaskFunctions resolved = supportTaskFunctions(base);
    const SupportTaskFunctions *functions = &resolved;
    message->clear();
    try {
        const auto &r = *request;
        QObject *result = nullptr;
        using Future = QObject *(*)();
        switch (operation) {
        case 0:
        case 1: {
            using Generate = QObject *(*)(QObject *, QUuid, QObject *, QObject *, QObject *,
                                          QObject *, QObject *);
            result = function<Generate>(functions->generate)(
                r.model, r.modelId, r.knobs, r.contacts, r.future, r.scene, r.error);
            break;
        }
        case 2:
        case 3: {
            using Existing =
                QObject *(*)(QObject *, QUuid, QObject *, QObject *, QObject *, QObject *);
            result = function<Existing>(functions->existing)(r.model, r.modelId, r.contacts,
                                                             r.future, r.scene, r.error);
            break;
        }
        case 4: {
            using Replace = QObject *(*)(QObject *, QUuid, QObject *, QObject *, QObject *,
                                         QObject *, QObject *);
            result = function<Replace>(functions->replace)(r.model, r.modelId, r.replacement,
                                                           r.contacts, r.future, r.scene, r.knobs);
            break;
        }
        case 5: {
            using Clamp = QObject *(*)(QObject *, QObject *, QObject *, QObject *);
            result = function<Clamp>(functions->clamp)(r.model, r.contacts, r.future, r.knobs);
            break;
        }
        case 6:
            result = function<Future>(functions->contacts)();
            break;
        case 7:
        case 8: {
            using Current = QObject *(*)(QObject *, float);
            result = function<Current>(functions->currentContacts)(r.model, r.threshold);
            break;
        }
        case 9:
            result = function<Future>(functions->supports)();
            break;
        default:
            throw std::invalid_argument("Unknown support-generation operation");
        }
        if (!result)
            *message = QStringLiteral("The support task could not be created for this scene");
        return result;
    } catch (const std::exception &error) {
        *message = QString::fromUtf8(error.what());
    } catch (...) {
        *message = QStringLiteral("UnknownNativeException");
    }
    return nullptr;
}
