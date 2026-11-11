// Keep C++ thread-start exceptions inside the native ABI boundary.
extern "C" int preform_start_material_loading(void (*start)(void *), void *api) noexcept {
    if (!start || !api)
        return -1;
    try {
        start(api);
        return 1;
    } catch (...) {
        return -1;
    }
}
