#include "server_registry.hpp"
#include <QtCore/QMetaType>
#include <QtCore/QObject>
#include <cstring>
#include <memory>

extern "C" int preform_cage_set_scene(uintptr_t base, QObject *controller,
                                      const void *scene) noexcept {
    try {
        if (!base || !controller || !scene ||
            !controller->inherits("PreForm::PartCage::PartCageController"))
            return -1;
        using SetScene = void (*)(QObject *, const void *);
        reinterpret_cast<SetScene>(base + preform::offsets::cage_set_scene)(controller, scene);
        return 1;
    } catch (...) {
        return -1;
    }
}

extern "C" int preform_cage_set_knobs(uintptr_t base, QObject *controller,
                                      QObject *knobs) noexcept {
    try {
        if (!base || !controller || !knobs ||
            !controller->inherits("PreForm::PartCage::PartCageController") ||
            !knobs->inherits("knobs::AutoLayout"))
            return -1;
        const auto type = QMetaType::fromName("knobs::AutoLayout");
        if (!type.isValid() || type.sizeOf() != 32 || !type.metaObject() ||
            std::strcmp(type.metaObject()->className(), "knobs::AutoLayout"))
            return -1;
        const auto destroy = [type](void *memory) { type.destroy(memory); };
        const std::unique_ptr<void, decltype(destroy)> copy(type.create(knobs), destroy);
        if (!copy)
            return -1;
        // The pinned GNU ABI passes this nontrivial by-value AutoLayout through
        // an indirect argument. The caller owns/destructs its temporary copy.
        using SetKnobs = void (*)(QObject *, void *);
        reinterpret_cast<SetKnobs>(base + preform::offsets::cage_set_knobs)(controller, copy.get());
        return 1;
    } catch (...) {
        return -1;
    }
}
