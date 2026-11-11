//! Check the server PIE's local-exec reservation before any native initializer.
extern fn preform_sdk_tls_reserved() callconv(.c) bool;

pub fn verifyReservation() !void {
    if (!preform_sdk_tls_reserved()) return error.NativeTlsReservationMissing;
}
