#include "support/profile.hpp"
#include "native/sdk.hpp"
#include "support_profiles.hpp"
#include <QtCore/QMap>
#include <QtCore/QMetaType>
#include <QtCore/QUuid>
#include <QtCore/QVariant>
#include <array>
#include <cstddef>
#include <dlfcn.h>
#include <memory>
#include <optional>
#include <string>
#include <typeinfo>
#include <vector>

namespace {
namespace offsets = preform::support_profiles;
using Destroy = void (*)(void *);
using Owner = std::unique_ptr<void, Destroy>;
using preform::sdk::function;
constexpr auto providerName = "knobs::SupportSettingsProvider";
QMetaType providerType() {
    const auto type = QMetaType::fromName(providerName);
    if (type.sizeOf() != 200 || type.alignOf() != 8 || !type.isCopyConstructible())
        throw std::bad_cast{};
    return type;
}
bool accepted(uintptr_t base, const std::byte *result, size_t discriminator) {
    if (result[discriminator] == std::byte{1})
        return true;
    if (result[discriminator] != std::byte{0})
        throw std::bad_cast{};
    function<Destroy>(base, offsets::destroy_error)(const_cast<std::byte *>(result));
    return false;
}
const void *method(uintptr_t base, const QObject &factory, size_t slot) {
    const auto target = (*reinterpret_cast<const void *const *const *>(&factory))[slot];
    Dl_info location{};
    if (!target || !dladdr(target, &location) ||
        location.dli_fbase != reinterpret_cast<void *>(base))
        throw std::bad_cast{};
    return target;
}
bool services(uintptr_t base, const QObject *scene, const QObject *manager) {
    return base && scene && manager && scene->inherits("PreForm::SceneManager") &&
           manager->inherits("PreForm::PreFormPluginManager::PluginManager");
}

struct Metadata {
    QUuid id;
    int type{};
    std::string name;
    std::string description;
    std::optional<std::string> feature;
};
static_assert(sizeof(QObject) == 16);
static_assert(sizeof(Metadata) == 128 && offsetof(Metadata, name) == 24 &&
              offsetof(Metadata, feature) == 88);

class Machine {
    QMetaType type = QMetaType::fromName("PreForm::MachineTypeModel");
    alignas(8) std::array<std::byte, 16> storage;

  public:
    Machine(uintptr_t base, const QObject *scene) {
        if (type.sizeOf() != qsizetype(storage.size()) || type.alignOf() != 8)
            throw std::bad_cast{};
        function<void (*)(void *, const QObject *)>(base, offsets::active_machine)(storage.data(),
                                                                                   scene);
    }
    ~Machine() {
        type.destruct(storage.data());
    }
    const void *data() const {
        return storage.data();
    }
    Machine(const Machine &) = delete;
    Machine &operator=(const Machine &) = delete;
};

struct FactoryUnavailable {};
class Context {
  public:
    Machine machine;
    std::unique_ptr<QObject> factory;
    std::unique_ptr<QObject> baseline;
    Context(uintptr_t base, const QObject *scene, const QObject *manager,
            const QObject *defaults = nullptr)
        : machine(base, scene) {
        using Factory = std::unique_ptr<QObject> (*)(const QObject *, const void *);
        factory = function<Factory>(base, offsets::material_factory)(manager, machine.data());
        if (!factory)
            throw FactoryUnavailable{};
        if (!factory->inherits("PreForm::PrintSettings::I_MachineSpecificMaterialFactory"))
            throw std::bad_cast{};
        const auto type = providerType();
        if (defaults) {
            if (!defaults->inherits(providerName))
                throw std::bad_cast{};
            baseline.reset(static_cast<QObject *>(type.create(defaults)));
            return;
        }
        const auto *material =
            function<const QObject *(*)(const QObject *)>(base, offsets::active_knobs)(scene);
        if (!material || !material->inherits("knobs::MaterialProvider"))
            throw std::bad_cast{};
        const auto free = [](void *value) { ::operator delete(value); };
        std::unique_ptr<void, decltype(free)> storage{::operator new(type.sizeOf()), free};
        function<void (*)(void *, const QObject *)>(base, offsets::make_support_knobs)(
            storage.get(), material);
        baseline.reset(static_cast<QObject *>(storage.release()));
    }
};

class AlgorithmResult {
    static constexpr size_t size = 152;
    uintptr_t base;
    std::array<std::byte *, 3> values;

  public:
    explicit AlgorithmResult(uintptr_t address) : base(address) {
        auto *storage = static_cast<std::byte *>(::operator new(size * 2));
        values = {storage, storage, storage + size * 2};
    }
    // The second vector slot reserves the expected<> discriminator without
    // misrepresenting the allocation size to the SDK's sized delete.
    ~AlgorithmResult() {
        function<Destroy>(base, offsets::destroy_algorithms)(values.data());
    }
    void *data() {
        return values[0];
    }
    bool finish() {
        if (!accepted(base, values[0], size))
            return false;
        values[1] += size;
        return true;
    }
    AlgorithmResult(const AlgorithmResult &) = delete;
    AlgorithmResult &operator=(const AlgorithmResult &) = delete;
};

class Unresolved {
    uintptr_t base;
    alignas(8) std::array<std::byte, 240> storage{};

  public:
    explicit Unresolved(uintptr_t address) : base(address) {
        // Native UnresolvedAlgorithmProfile: Metadata128, optional JSON32,
        // optional string40, flags8, vector<string>24, and QVariantMap8.
        // Only its nonzero default members need construction here. The SDK
        // parser and destructor own all subsequent nontrivial value lifetimes.
        new (storage.data()) Metadata{};
        new (storage.data() + 232) QMap<QString, QVariant>{};
    }
    ~Unresolved() {
        function<Destroy>(base, offsets::destroy_unresolved)(storage.data());
    }
    void *data() {
        return storage.data();
    }
    const Metadata &metadata() const {
        return *reinterpret_cast<const Metadata *>(storage.data());
    }
    Unresolved(const Unresolved &) = delete;
    Unresolved &operator=(const Unresolved &) = delete;
};

std::unique_ptr<QObject> apply(uintptr_t base, const QObject &factory, const void *profile,
                               const QObject *baseline) {
    // expected<SupportSettingsProvider, Task::Error>: provider200 + flag.
    alignas(8) std::array<std::byte, 208> result;
    using Apply = void (*)(void *, const QObject *, const void *, const QObject *);
    reinterpret_cast<Apply>(const_cast<void *>(method(base, factory, 21)))(result.data(), &factory,
                                                                           profile, baseline);
    if (!accepted(base, result.data(), 200))
        return nullptr;
    const auto type = providerType();
    const auto destroy = [type](void *value) { type.destruct(value); };
    const std::unique_ptr<void, decltype(destroy)> owner{result.data(), destroy};
    return std::unique_ptr<QObject>{static_cast<QObject *>(type.create(result.data()))};
}

bool capture(uintptr_t base, const Context &context, const QObject *current,
             AlgorithmResult &profile, Metadata metadata = {}) {
    if (metadata.id.isNull())
        metadata.id = QUuid::createUuid();
    using Capture = void (*)(void *, const QObject *, const QObject *, const QObject *, Metadata);
    reinterpret_cast<Capture>(const_cast<void *>(method(base, *context.factory, 20)))(
        profile.data(), context.factory.get(), current, context.baseline.get(), metadata);
    return profile.finish();
}
std::unique_ptr<QObject> restore(uintptr_t base, const Context &context, const void *profile) {
    auto result = apply(base, *context.factory, profile, context.baseline.get());
    if (!result)
        return nullptr;
    // The pinned SDK resolves density before applying the imported point
    // diameter. Reapply to its first result so density uses the final size.
    return apply(base, *context.factory, profile, result.get());
}

void parse(uintptr_t base, const QString &text, Unresolved &unresolved) {
    // boost::core::string_view stores data before length. storage_ptr's
    // nontrivial by-value argument is passed indirectly by the GCC ABI.
    struct View {
        const char *data;
        size_t size;
    };
    struct Options {
        size_t maxDepth{32};
        std::array<std::byte, 8> flags{};
    };
    uintptr_t storage = 0;
    alignas(8) std::array<std::byte, 24> json;
    const auto bytes = text.toUtf8();
    using Parse = void (*)(void *, View, void *, const Options &);
    function<Parse>(base, offsets::parse_json)(
        json.data(), {bytes.constData(), size_t(bytes.size())}, &storage, Options{});
    const Owner jsonOwner{json.data(), function<Destroy>(base, offsets::destroy_json)};
    void *validator = nullptr;
    function<void (*)(void **)>(base, offsets::create_validator)(&validator);
    if (!validator)
        throw std::bad_cast{};
    const Owner validatorOwner{validator, function<Destroy>(base, offsets::destroy_validator)};
    using Trace = std::vector<std::pair<std::string, std::string>>;
    const Trace trace;
    struct ParsingContext {
        void *validator;
        bool strict{};
    };
    const ParsingContext parsing{validator};
    using ParseFas = void (*)(void *, const void *, const Trace &, const ParsingContext &);
    function<ParseFas>(base, offsets::parse_fas)(unresolved.data(), json.data(), trace, parsing);
}

template <typename Action> int boundary(Action action) noexcept {
    try {
        return action();
    } catch (const FactoryUnavailable &) {
        return 0;
    } catch (const std::bad_alloc &) {
        return -1;
    } catch (const std::bad_cast &) {
        return -1;
    } catch (const std::exception &) {
        return 0;
    } catch (...) {
        return -1;
    }
}
} // namespace

extern "C" int preform_support_profile_capture(uintptr_t base, const QObject *scene,
                                               const QObject *manager, const QObject *current,
                                               QString *output, const QObject *defaults) noexcept {
    return preform_support_profile_named_capture(base, scene, manager, current, nullptr, nullptr,
                                                 nullptr, output, defaults);
}
extern "C" int preform_support_profile_named_capture(uintptr_t base, const QObject *scene,
                                                     const QObject *manager, const QObject *current,
                                                     const QString *id, const QString *name,
                                                     const QString *description, QString *output,
                                                     const QObject *defaults) noexcept {
    if (!services(base, scene, manager) || !current || !current->inherits(providerName) || !output)
        return -1;
    output->clear();
    return boundary([&] {
        Metadata metadata;
        if (id && !id->isEmpty()) {
            metadata.id = QUuid::fromString(*id);
            if (metadata.id.isNull())
                return 0;
        }
        if (name)
            metadata.name = name->toStdString();
        if (description)
            metadata.description = description->toStdString();
        Context context{base, scene, manager, defaults};
        AlgorithmResult profile{base};
        if (!capture(base, context, current, profile, std::move(metadata)))
            return 0;
        // FasFile::toJson returns expected<JSON,Task::Error>, not bare JSON24.
        alignas(8) std::array<std::byte, 64> json;
        function<void (*)(void *, const void *)>(base, offsets::to_json)(json.data(),
                                                                         profile.data());
        if (!accepted(base, json.data(), 56))
            return 0;
        const Owner jsonOwner{json.data(), function<Destroy>(base, offsets::destroy_json)};
        struct Options {
            bool allowInfinityAndNan{};
        };
        using Serialize = std::string (*)(const void *, const Options &);
        const auto text =
            function<Serialize>(base, offsets::serialize_json)(json.data(), Options{});
        *output = QString::fromUtf8(text.data(), qsizetype(text.size()));
        return 1;
    });
}

extern "C" int preform_support_profile_restore(uintptr_t base, const QObject *scene,
                                               const QObject *manager, const QString *text,
                                               QObject **output, const QObject *defaults) noexcept {
    if (!services(base, scene, manager) || !text || !output)
        return -1;
    *output = nullptr;
    return boundary([&] {
        Context context{base, scene, manager, defaults};
        Unresolved unresolved{base};
        parse(base, *text, unresolved);
        AlgorithmResult profile{base};
        using Resolve = void (*)(void *, const QObject *, const void *, const void *);
        reinterpret_cast<Resolve>(const_cast<void *>(method(base, *context.factory, 18)))(
            profile.data(), context.factory.get(), unresolved.data(), context.machine.data());
        if (!profile.finish())
            return 0;
        auto result = restore(base, context, profile.data());
        if (!result)
            return 0;
        *output = result.release();
        return 1;
    });
}

extern "C" int preform_support_profile_retarget(uintptr_t base, const QObject *scene,
                                                const QObject *manager, const QObject *source,
                                                QObject **output,
                                                const QObject *defaults) noexcept {
    if (!services(base, scene, manager) || !source || !source->inherits(providerName) || !output)
        return -1;
    *output = nullptr;
    return boundary([&] {
        Context context{base, scene, manager, defaults};
        AlgorithmResult profile{base};
        if (!capture(base, context, source, profile))
            return 0;
        auto result = restore(base, context, profile.data());
        if (!result)
            return 0;
        *output = result.release();
        return 1;
    });
}

extern "C" int preform_support_profile_metadata(uintptr_t base, const QString *text,
                                                QVariantMap *output) noexcept {
    if (!base || !text || !output)
        return -1;
    output->clear();
    return boundary([&] {
        Unresolved unresolved{base};
        parse(base, *text, unresolved);
        const auto &metadata = unresolved.metadata();
        if (metadata.id.isNull())
            return 0;
        *output = {
            {QStringLiteral("id"), metadata.id.toString()},
            {QStringLiteral("name"), QString::fromStdString(metadata.name)},
            {QStringLiteral("description"), QString::fromStdString(metadata.description)},
        };
        return 1;
    });
}
