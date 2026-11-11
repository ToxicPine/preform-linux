#include "project/preview.hpp"
#include "native/sdk.hpp"
#include <QtCore/QtGlobal>
#include <QtGui/QImage>
#include <array>
#include <cstddef>
#include <exception>

// ThumbnailPreviewSettings is a trivial 92-byte value in the pinned SDK.
// C++ handles its by-value call and QImage return without exposing either ABI
// to the Zig caller. Context management and preview policy remain in Zig.
using preform::project::ThumbnailSettings;
using RenderThumbnail = QImage (*)(const void *, ThumbnailSettings);
extern "C" int preform_render_thumbnail(uintptr_t base, const void *scene,
                                        const ThumbnailSettings *settings, QImage *image) noexcept {
    try {
        *image = preform::sdk::function<RenderThumbnail>(base, preform::offsets::render_thumbnail)(
            scene, *settings);
        return image->isNull() ? 0 : 1;
    } catch (const std::exception &error) {
        qWarning("Cannot render thumbnail: %s", error.what());
    } catch (...) {
        qWarning("Cannot render thumbnail: unknown native exception");
    }
    return -1;
}
