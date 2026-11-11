#include "server_registry.hpp"
#include <QtCore/QObject>
#include <QtCore/QString>
#include <cstdint>

extern "C" int preform_history_send_vote(uintptr_t base, QObject *manager, const QString *guid,
                                         const QString *serial, const QString *vote) noexcept {
    if (!base || !manager || !guid || !serial || !vote ||
        !manager->inherits("PreForm::WebDashboard::DashboardConnectionManager"))
        return -1;
    try {
        // The SDK takes three owning QString values. Let C++ construct and
        // destroy the indirect by-value arguments at this ABI boundary.
        using Send = void (*)(QObject *, QString, QString, QString);
        reinterpret_cast<Send>(base + preform::offsets::history_send_vote)(manager, *guid, *serial,
                                                                           *vote);
        return 1;
    } catch (...) {
        return -1;
    }
}
