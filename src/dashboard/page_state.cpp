#include "server_registry.hpp"
#include <QtCore/QObject>
#include <QtCore/QUrl>
#include <cstdint>

extern "C" int preform_dashboard_login_url(uintptr_t base, QObject *manager,
                                           const QUrl *url) noexcept {
    if (!base || !manager || !url)
        return -1;
    if (!manager->inherits("PreForm::WebDashboard::DashboardConnectionManager"))
        return 0;
    try {
        using Consume = void (*)(QObject *, const QUrl &);
        reinterpret_cast<Consume>(base + preform::offsets::dashboard_login_url)(manager, *url);
        return 1;
    } catch (...) {
        return -1;
    }
}
