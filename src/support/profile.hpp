#pragma once
#include <QtCore/QObject>
#include <QtCore/QString>
#include <QtCore/QVariantMap>
#include <cstdint>

// 1: success, 0: rejected profile, -1: boundary/ABI failure.
extern "C" int preform_support_profile_capture(uintptr_t, const QObject *, const QObject *,
                                               const QObject *, QString *,
                                               const QObject * = nullptr) noexcept;
extern "C" int preform_support_profile_named_capture(uintptr_t, const QObject *, const QObject *,
                                                     const QObject *, const QString *,
                                                     const QString *, const QString *, QString *,
                                                     const QObject * = nullptr) noexcept;
extern "C" int preform_support_profile_metadata(uintptr_t, const QString *, QVariantMap *) noexcept;
extern "C" int preform_support_profile_restore(uintptr_t, const QObject *, const QObject *,
                                               const QString *, QObject **,
                                               const QObject * = nullptr) noexcept;
extern "C" int preform_support_profile_retarget(uintptr_t, const QObject *, const QObject *,
                                                const QObject *, QObject **,
                                                const QObject * = nullptr) noexcept;
