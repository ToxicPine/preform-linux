#pragma once
#include <QtCore/QObject>

extern "C" bool preform_connection_is_valid(const QMetaObject::Connection *connection) noexcept;

extern "C" bool preform_on_signal(QObject *sender, const char *signature, QObject *context,
                                  void (*callback)(void *), void *data) noexcept;
