#include "sdk_tls.hpp"
#include <cstddef>

// The server PIE's local-exec accesses still address the end of the main
// executable's TLS block. tls.ld puts this zero-initialized reservation there,
// beyond Zig's own TLS (including its alternate signal stack), on every thread.
#if defined(__linux__) && defined(__x86_64__)
extern "C" {
alignas(preform::tls::alignment) thread_local std::byte preform_sdk_tls[preform::tls::size]
    __attribute__((section(".morpfer_sdk_tls"), used, visibility("hidden")));
}
#endif

extern "C" bool preform_sdk_tls_reserved() noexcept {
#if defined(__linux__) && defined(__x86_64__)
    return preform_sdk_tls + sizeof(preform_sdk_tls) == __builtin_thread_pointer();
#else
    return false;
#endif
}
