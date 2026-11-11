import QtQml
import LibPreForm.Native 1.0 as Native
import MaterialRegistry 1.0 as Materials
import PreFormPluginManager 1.0 as Plugins

Timer {
    id: check
    interval: 1
    running: true
    readonly property Native.PrintSettingResolver resolver: Native.PrintSettingResolver {}
    readonly property Native.PresetFactory presetFactory: Native.PresetFactory {}
    readonly property Timer deadline: Timer {
        interval: 90000
        running: true
        onTriggered: {
            console.error("Timed out resolving print settings");
            Qt.exit(1);
        }
    }
    property string initialId
    property string initialMachine
    property var templates: []
    property int current: 0
    property int latticeRejected: 0
    property int breakawayRejected: 0
    property string expectedDecimalPoint: ""
    property var firstPresetData
    property var firstPresetProfile
    property var lifetimeResult
    readonly property Timer lifetimeCheck: Timer {
        interval: 20
        repeat: true
        onTriggered: {
            try {
                if (lifetimeResult.value() !== null)
                    return;
                verify(lifetimeResult.succeeded(), "Destroying a preset changed its creation result");
                stop();
                Qt.exit(0);
            } catch (error) {
                console.error(error.message);
                Qt.exit(1);
            }
        }
    }

    function canonical(value) {
        value = JSON.parse(JSON.stringify(value));
        function sorted(item) {
            if (Array.isArray(item))
                return item.map(sorted);
            if (item !== null && typeof item === "object") {
                const object = {};
                for (const key of Object.keys(item).sort())
                    object[key] = sorted(item[key]);
                return object;
            }
            return item;
        }
        return JSON.stringify(sorted(value));
    }

    function rejectedPreset(data, profile) {
        const result = presetFactory.make(data, profile);
        verify(result && !result.succeeded() && result.value() === null && result.error().length > 0,
            "Invalid preset construction succeeded");
    }

    function rejectedAutomaticPreset(data) {
        const result = presetFactory.resolve(data);
        verify(result && !result.succeeded() && result.value() === null && result.error().length > 0,
            "Invalid automatic preset resolution succeeded");
    }

    function verifyPreset(data, profile, machineId) {
        if (expectedDecimalPoint.length > 0)
            verify(Qt.locale().decimalPoint === expectedDecimalPoint, "SDK operations changed the desktop locale");
        const input = JSON.parse(JSON.stringify(data));
        const result = presetFactory.make(input, profile);
        verify(result && result.succeeded() && result.error() === "", "Cannot create desktop preset: " + (result ? result.error() : "null result"));
        const preset = result.value();
        verify(preset && result.value() === preset, "Creation result did not retain its preset identity");
        verify(preset.id === data.id.toLowerCase() && preset.templateId === data.templateId.toLowerCase(), "Preset UUID normalization differs");
        verify(preset.name === data.name && preset.description === data.description, "Preset display metadata differs");
        verify(String(preset.imageUrl) === data.imageUrl && preset.machineType === machineId, "Preset image or machine ID differs");
        verify(canonical(preset.data) === canonical(data), "Preset document was changed during construction");
        verify(preset.qml_bp2Optimized() === (data.GlobalSettings.bp2_optimized || false), "Preset lost BP2 selection");
        input.name = "Changed by caller";
        input.GlobalSettings.machine_type = "Changed by caller";
        if (input.ModelSettings.support_settings)
            input.ModelSettings.support_settings.density = 999;
        verify(canonical(preset.data) === canonical(data), "Preset retained mutable caller data");
        const copy = preset.data;
        copy.name = "Changed returned map";
        verify(preset.data.name === data.name, "Returned preset data changed the stored document");
        try {
            preset.name = "Changed readonly metadata";
        } catch (error) {}
        verify(preset.name === data.name, "Readonly preset metadata was writable");
        const first = preset.qml_getPrintSetting();
        const second = preset.qml_getPrintSetting();
        verify(first && second && first !== second && first !== profile
            && String(first.id) === String(profile.id) && String(second.id) === String(profile.id),
            "Preset did not return fresh native print-setting snapshots");
        const rows = preset.overview;
        verify(rows.length === 5 && rows[0].title === "Resin:" && rows[1].title === "Thickness:"
            && rows[2].title === "Print Settings:" && rows[3].title === "Orientation:" && rows[4].title === "Printer Type:",
            "Preset overview rows differ");
        verify(rows[0].value === profile.materialNameWithVersion && rows[2].value === profile.name
            && rows[4].value === data.GlobalSettings.machine_type, "Preset overview metadata differs");
        const thickness = profile.isAdaptiveThickness ? "Adaptive"
            : Number(profile.layerThicknessAsDouble).toFixed(3).replace(".", Qt.locale().decimalPoint) + "\u00a0mm";
        verify(rows[1].value === thickness, "Preset overview thickness differs: " + rows[1].value);
        const orientation = data.ModelSettings.orientation;
        const tilt = orientation && orientation.tilt_user_deg ? Math.fround(orientation.tilt_user_deg[2]) : 0;
        const expectedDirection = orientation && orientation.normalize
            ? (tilt === 90 || tilt === -90 ? "Vertical" : (tilt === 0 ? "Flat" : "Tilted")) : "None";
        verify(rows[3].value === expectedDirection, "Preset orientation overview differs");
        const legacy = {density: -123, pointSize: -456, arbitrary: {keep: true}};
        const source = resolver.supportKnobs(profile);
        const original = canonical(source.getKeyValuePairs());
        const applied = preset.qml_applySupportSettingsOverrides(source);
        const changed = preset.qml_applyLegacySupportSettingsOverrides(legacy);
        if (data.ModelSettings.support_settings === undefined) {
            verify(applied === source && canonical(changed) === canonical(legacy), "Absent preset overrides changed caller settings");
        } else {
            const resolved = resolver.resolveSupportOverrides(profile, data.ModelSettings.support_settings);
            verify(applied !== source && canonical(changed) === canonical(resolver.applyLegacySupportOverrides(resolved, legacy)),
                "Preset did not apply its cached support overrides");
            const expected = resolver.applySupportOverrides(source, resolved, preset.qml_bp2Optimized());
            verify(canonical(applied.getKeyValuePairs()) === canonical(expected.getKeyValuePairs()),
                "Preset did not apply its cached native support values or BP2 flag");
        }
        verify(canonical(source.getKeyValuePairs()) === original, "Preset mutated its native input provider");
        rejectedPreset(data, null);
        const invalid = JSON.parse(JSON.stringify(data));
        delete invalid.id;
        rejectedPreset(invalid, profile);
        invalid.id = "invalid";
        rejectedPreset(invalid, profile);
    }

    function finishPresetChecks() {
        for (const type of ["Preset", "PresetCreationResult"]) {
            let rejected = false;
            try {
                const object = Qt.createQmlObject("import QtQml\nimport LibPreForm.Native 1.0 as Native\nNative." + type + " {}", check);
                object.destroy();
            } catch (error) {
                rejected = String(error).indexOf("factory") >= 0;
            }
            verify(rejected, "An incomplete " + type + " could be constructed directly");
        }
        verifyReferencedSettings();
        const copy = () => JSON.parse(JSON.stringify(firstPresetData));
        for (const id of ["invalid", "{00000000-0000-0000-0000-000000000000}", "{ed3fb8e7-d321-4a13-9c3d-f0a96a0a25c7}"]) {
            const invalid = copy();
            invalid.GlobalSettings.material = {uuid: id};
            rejectedAutomaticPreset(invalid);
        }
        const wrongMachine = copy();
        wrongMachine.GlobalSettings.machine_type = "Form 2";
        wrongMachine.GlobalSettings.material = {uuid: String(firstPresetProfile.id)};
        rejectedAutomaticPreset(wrongMachine);
        const detected = copy();
        detected.GlobalSettings.machine_type = "Detected";
        rejectedAutomaticPreset(detected);
        const badCode = copy();
        badCode.GlobalSettings.material.print_setting = "F4_FAST_ARCHES\u0000ignored";
        rejectedAutomaticPreset(badCode);
        let data = copy();
        data.GlobalSettings.bp2_optimized = true;
        verifyPreset(data, firstPresetProfile, resolver.machineId(firstPresetProfile));
        for (const tilt of [0, 45, 90, -90, 90.0000001]) {
            data = copy();
            data.ModelSettings.orientation = {normalize: true, type: "arch", tilt_user_deg: [0, 0, tilt]};
            verifyPreset(data, firstPresetProfile, resolver.machineId(firstPresetProfile));
        }
        data = copy();
        data.ModelSettings.orientation = {normalize: false, type: "arch", tilt_user_deg: [0, 0, 90]};
        verifyPreset(data, firstPresetProfile, resolver.machineId(firstPresetProfile));
        lifetimeResult = presetFactory.make(firstPresetData, firstPresetProfile);
        verify(lifetimeResult.succeeded(), "Cannot create preset for lifetime verification");
        const preset = lifetimeResult.value();
        preset.destroy();
        lifetimeCheck.start();
    }

    function verifyReferencedSettings() {
        for (const references of [[true, true], [true, false], [false, true]]) {
            const document = JSON.parse(JSON.stringify(firstPresetData));
            const global = JSON.parse(JSON.stringify(document.GlobalSettings));
            const model = JSON.parse(JSON.stringify(document.ModelSettings));
            if (references[0])
                document.GlobalSettings = "settings/global.json";
            if (references[1])
                document.ModelSettings = "settings/model.json";
            document.extension = {label: "Preserve file references and extension fields"};
            rejectedPreset(document, firstPresetProfile);
            const expectedDocument = canonical(document);
            const result = presetFactory.makeResolved(document, firstPresetProfile, global, model);
            verify(result && result.succeeded() && result.error() === "",
                "Resolved preset construction failed: " + (result ? result.error() : "null result"));
            const preset = result.value();
            verify(canonical(preset.data) === expectedDocument, "Resolving settings replaced the original preset document");
            verify(preset.overview[4].value === global.machine_type
                && preset.qml_bp2Optimized() === (global.bp2_optimized || false),
                "Resolved global settings were ignored");
            const input = {density: -123, pointSize: -456, extension: true};
            const expected = model.support_settings === undefined ? input
                : resolver.applyLegacySupportOverrides(resolver.resolveSupportOverrides(firstPresetProfile, model.support_settings), input);
            verify(canonical(preset.qml_applyLegacySupportSettingsOverrides(input)) === canonical(expected),
                "Resolved model settings were ignored");
            global.machine_type = "Changed after resolution";
            model.support_settings = {density: 999};
            document.name = "Changed original document";
            verify(canonical(preset.data) === expectedDocument
                && canonical(preset.qml_applyLegacySupportSettingsOverrides(input)) === canonical(expected),
                "Resolved preset retained mutable input settings");
            const invalid = JSON.parse(JSON.stringify(firstPresetData.GlobalSettings));
            invalid.machine_type = 42;
            const rejected = presetFactory.makeResolved(firstPresetData, firstPresetProfile, invalid, firstPresetData.ModelSettings);
            verify(rejected && !rejected.succeeded() && rejected.value() === null && rejected.error().length > 0,
                "Invalid resolved settings bypassed native schema validation");
        }
    }

    function verify(condition, message) {
        if (!condition)
            throw new Error(message);
    }

    function reject(identifier, code) {
        const result = code === undefined ? resolver.resolve(identifier) : resolver.resolve(identifier, code);
        verify(!result && resolver.error.length > 0, "Invalid request selected a print setting");
    }

    function verifySupportDefaults(setting) {
        const defaults = resolver.supportDefaults(setting);
        verify(resolver.error === "", "Cannot obtain material support defaults: " + resolver.error);
        const numbers = ["density", "referenceFlatSpacing_mm", "pointSize", "slopeMultiplier",
            "raftThickness", "heightAboveRaft", "compressionCorrection", "earlyLayerUnioningHeight"];
        const booleans = ["internalSupports", "bundledSupports", "labelRaft", "useBreakawaySupports"];
        for (const key of numbers)
            verify(typeof defaults[key] === "number" && Number.isFinite(defaults[key]), "Invalid native support value: " + key);
        for (const key of booleans)
            verify(typeof defaults[key] === "boolean", "Invalid native support flag: " + key);
        verify([0, 1, 2].includes(defaults.raftType), "Invalid native raft enum");
        verify(defaults.pointSize > 0 && defaults.density > 0, "Native support dimensions were lost");
        const original = defaults.pointSize;
        defaults.pointSize = 123456;
        verify(resolver.supportDefaults(setting).pointSize === original, "Caller mutation changed native support defaults");
    }

    function verifySupportOverrides(setting, input) {
        const defaults = resolver.supportDefaults(setting);
        const resolved = resolver.resolveSupportOverrides(setting, input);
        verify(resolver.error === "", "Cannot resolve preset support settings: " + resolver.error);
        const fields = {
            density: "density", touchpoint_size_mm: "pointSize", raft_label_enabled: "labelRaft",
            internal_supports_enabled: "internalSupports", bundled_supports_enabled: "bundledSupports",
            breakaway_structure_enabled: "useBreakawaySupports"
        };
        for (const key of Object.keys(fields)) {
            const target = fields[key];
            const expected = input[key] === undefined ? defaults[target] : input[key];
            verify(typeof expected === "number" ? Math.abs(resolved[target] - expected) < 0.000001
                : resolved[target] === expected, "Incorrect resolved preset support value: " + key);
        }
        verify(resolved.raftType === {FULL_RAFT: 0, MINI_RAFTS: 1, NONE: 2}[input.raft_type],
            "Incorrect preset raft type");
        const dimensions = {raft_thickness_mm: "raftThickness", slope_multiplier: "slopeMultiplier",
            height_above_raft_mm: "heightAboveRaft", z_compression_correction_mm: "compressionCorrection",
            early_layer_merge_mm: "earlyLayerUnioningHeight"};
        for (const key of Object.keys(dimensions)) {
            if (input[key] !== undefined)
                verify(Math.abs(resolved[dimensions[key]] - input[key]) < 0.000001,
                    "Incorrect resolved support dimension: " + key);
        }
        const original = {density: -999, raftType: -999, labelRaft: "replace-me",
            pointSize: -999, internalSupports: "replace-me", bundledSupports: "replace-me",
            useBreakawaySupports: "replace-me", preserved: {unicode: "模型", values: [1, false, "x"]},
            raftThickness: 987, heightAboveRaft: 654};
        const snapshot = JSON.stringify(original);
        const merged = resolver.applyLegacySupportOverrides(resolved, original);
        verify(JSON.stringify(original) === snapshot, "Applying a preset mutated the caller's settings");
        for (const key of ["density", "raftType", "labelRaft", "pointSize", "internalSupports", "bundledSupports", "useBreakawaySupports"])
            verify(merged[key] === resolved[key], "Preset did not replace legacy support setting " + key);
        verify(merged.raftThickness === 987 && merged.heightAboveRaft === 654
            && JSON.stringify(merged.preserved) === JSON.stringify(original.preserved),
            "Applying a preset replaced unrelated legacy settings");
    }

    function rejectSupport(setting, input) {
        const result = resolver.resolveSupportOverrides(setting, input);
        verify(Object.keys(result).length === 0 && resolver.error.length > 0,
            "Invalid support settings were accepted: " + JSON.stringify(input));
    }

    function verifySupportCapabilities(setting) {
        const lattice = resolver.resolveSupportOverrides(setting,
            {raft_type: "FULL_RAFT", support_structure_override: "Lattice"});
        if (resolver.error.length > 0) {
            verify(Object.keys(lattice).length === 0 && resolver.error.indexOf("does not support lattice") >= 0,
                "Unexpected lattice capability failure: " + resolver.error);
            latticeRejected += 1;
        } else {
            verify(lattice.supportStructureOverride === 1, "Lattice structure selection was lost");
        }
        const breakaway = resolver.resolveSupportOverrides(setting,
            {raft_type: "FULL_RAFT", breakaway_structure_enabled: true});
        if (resolver.error.length > 0) {
            verify(Object.keys(breakaway).length === 0 && resolver.error.indexOf("does not support breakaway") >= 0,
                "Unexpected breakaway capability failure: " + resolver.error);
            breakawayRejected += 1;
        } else {
            verify(breakaway.useBreakawaySupports === true, "Breakaway structure selection was lost");
        }
        verifySupportOverrides(setting, {raft_type: "FULL_RAFT", support_structure_override: "None",
            breakaway_structure_enabled: false});
    }

    function verifyNativeKnobs(setting, input) {
        const source = resolver.supportKnobs(setting);
        verify(source && resolver.error === "", "Cannot create native support knobs: " + resolver.error);
        const before = source.getKeyValuePairs();
        const snapshot = JSON.stringify(before);
        const loaded = JSON.stringify(source.getLoadedOverrides());
        const errors = JSON.stringify(source.getErrors());
        const resolved = resolver.resolveSupportOverrides(setting, input);
        verify(resolver.error === "", "Cannot resolve native support overrides: " + resolver.error);
        const expected = JSON.parse(snapshot);
        expected.Material_Supports.touchpointDensity = resolved.density;
        expected.Material_Supports.contactDiameter_mm = resolved.pointSize;
        expected.Material_Supports.breakawaySupports_enabled = resolved.useBreakawaySupports;
        expected.SupportRaft.raftType = ["Full Raft", "Mini Rafts", "None"][resolved.raftType];
        expected.SupportRaft.raftLabel_enabled = resolved.labelRaft;
        expected.SupportGeneration.internalSupports_enabled = resolved.internalSupports;
        expected.SupportGeneration.bundledSupports_enabled = resolved.bundledSupports;
        const applied = resolver.applySupportOverrides(source, resolved, false);
        verify(applied && applied !== source && resolver.error === "", "Cannot apply native support overrides: " + resolver.error);
        verify(JSON.stringify(applied.getKeyValuePairs()) === JSON.stringify(expected),
            "Native support application changed unrelated values or lost preset values");
        verify(JSON.stringify(applied.getErrors()) === errors, "Native support application lost provider errors");
        const bp2 = resolver.applySupportOverrides(source, resolved, true);
        verify(bp2 && resolver.error === "", "Cannot apply BP2 support settings: " + resolver.error);
        const range = expected.Material_Supports.raftThicknessMinMax_mm;
        verify(Array.isArray(range) && range.length === 2, "Missing native raft-thickness range");
        expected.Material_Supports.raftThickness_mm = range[1];
        verify(JSON.stringify(bp2.getKeyValuePairs()) === JSON.stringify(expected),
            "BP2 did not apply its material-specific raft-thickness rule");
        verify(JSON.stringify(source.getKeyValuePairs()) === snapshot
            && JSON.stringify(source.getLoadedOverrides()) === loaded
            && JSON.stringify(source.getErrors()) === errors, "Native support application mutated its source provider");
        verify(resolver.applySupportOverrides(null, resolved, false) === null && resolver.error.length > 0,
            "Missing support provider was accepted");
        verify(resolver.applySupportOverrides(check, resolved, false) === null && resolver.error.length > 0,
            "An unrelated QObject was accepted as a support provider");
        const invalid = Object.assign({}, resolved, {raftType: 0.5});
        verify(resolver.applySupportOverrides(source, invalid, false) === null && resolver.error.length > 0,
            "A fractional raft enum was accepted");
        verify(resolver.applySupportOverrides(source, {}, false) === null && resolver.error.length > 0,
            "Unresolved support settings were applied");
        verify(JSON.stringify(source.getKeyValuePairs()) === snapshot, "Rejected support settings mutated the source");
        verifySupportDefaults(setting);
    }

    function machineModel(name) {
        const aliases = {"Form 4B": "Form 4", "Form 4BL": "Form 4L"};
        const family = aliases[name] || name;
        const matches = Plugins.Manager.machineTypes.filter(model =>
            Plugins.Manager.qml_getMachineTypeMetadata(model).prettyMachineType === family
                && (aliases[name] === undefined
                    || resolver.machineIdentifier(model).required_capabilities.length > 0));
        verify(matches.length === 1, "Ambiguous or unavailable printer: " + name);
        return matches[0];
    }

    function loadNext() {
        if (current === templates.length) {
            try {
                verify(current === 26, "Incomplete shipped-preset coverage");
                verify(latticeRejected > 0 && breakawayRejected > 0,
                    "Material-specific support capability rejection was not exercised");
                verify(String(Native.ProjectInfo.activePrintSetting.id) === initialId
                    && Native.ProjectInfo.activeMachineTypeId === initialMachine,
                    "Looking up a preset changed the active project");
                finishPresetChecks();
            } catch (error) {
                console.error(error.message);
                Qt.exit(1);
            }
            return;
        }
        const name = templates[current];
        const request = new XMLHttpRequest();
        request.onreadystatechange = function () {
            if (request.readyState !== XMLHttpRequest.DONE)
                return;
            try {
                verify(request.status === 200, "Cannot read preset " + name);
                const preset = JSON.parse(request.responseText);
                const data = preset.GlobalSettings;
                const material = data.material;
                const model = machineModel(data.machine_type);
                const identifier = resolver.machineIdentifier(model);
                verify(resolver.error === "", "Cannot identify printer: " + resolver.error);
                if (data.machine_type === "Form 4B" || data.machine_type === "Form 4BL")
                    verify(identifier.required_capabilities.length > 0, "Dental printer capabilities were lost");
                identifier.versioned_material_code = material.type.name + String(material.type.version).padStart(2, "0");
                identifier.layer_thickness_mm = material.thickness_mm;
                const result = material.print_setting === undefined
                    ? resolver.resolve(identifier) : resolver.resolve(identifier, material.print_setting);
                verify(result !== null && result !== undefined, name + ": " + resolver.error);
                verify(resolver.error === "", "Successful resolution retained an error");
                verifySupportDefaults(result);
                if (preset.ModelSettings.support_settings !== undefined)
                    verifySupportOverrides(result, preset.ModelSettings.support_settings);
                verifyNativeKnobs(result, preset.ModelSettings.support_settings || {raft_type: "FULL_RAFT"});
                verify(resolver.machineId(result) === identifier.machine_type_id && resolver.error === "", "Profile machine ID was lost");
                const cloned = resolver.cloneProfile(result);
                verify(cloned && cloned !== result && String(cloned.id) === String(result.id), "Native profile snapshot cloning failed");
                verifyPreset(preset, result, identifier.machine_type_id);
                const loaded = presetFactory.makeFromFile(":/preset_templates/" + name + ".json", result);
                verify(loaded && loaded.succeeded() && loaded.error() === "",
                    "Cannot load shipped preset through QFile: " + (loaded ? loaded.error() : "null result"));
                const loadedPreset = loaded.value();
                verify(canonical(loadedPreset.data) === canonical(preset)
                    && canonical(loadedPreset.overview) === canonical(presetFactory.make(preset, result).value().overview),
                    "File-loaded preset differs from the shipped document");
                for (const automatic of [presetFactory.resolve(preset),
                    presetFactory.resolveFromFile(":/preset_templates/" + name + ".json")]) {
                    verify(automatic && automatic.succeeded() && automatic.error() === "",
                        "Automatic preset resolution failed for " + name + ": " + (automatic ? automatic.error() : "null result"));
                    const resolvedPreset = automatic.value();
                    const resolvedProfile = resolvedPreset.qml_getPrintSetting();
                    verify(String(resolvedProfile.id) === String(result.id)
                        && resolvedPreset.machineType === identifier.machine_type_id
                        && resolvedProfile.qml_supportsMachineTypeModel(model),
                        "Automatic resolution changed the printer, capabilities, or native profile");
                    verify(canonical(resolvedPreset.data) === canonical(preset)
                        && canonical(resolvedPreset.overview) === canonical(loadedPreset.overview),
                        "Automatic resolution changed the preset document or overview");
                }
                const uuidDocument = JSON.parse(JSON.stringify(preset));
                uuidDocument.GlobalSettings.material = {uuid: String(result.id)};
                const uuidResult = presetFactory.resolve(uuidDocument);
                verify(uuidResult && uuidResult.succeeded() && uuidResult.error() === "",
                    "Cannot resolve preset profile UUID: " + (uuidResult ? uuidResult.error() : "null result"));
                const uuidPreset = uuidResult.value();
                verify(String(uuidPreset.qml_getPrintSetting().id) === String(result.id)
                    && canonical(uuidPreset.data) === canonical(uuidDocument),
                    "UUID resolution changed the profile or source document");
                if (current === 0) {
                    firstPresetData = preset;
                    firstPresetProfile = result;
                }
                verifySupportCapabilities(result);
                verify(result.qml_supportsMachineTypeModel(model), "The profile does not support the requested printer variant");
                verify(result.versionedMaterialCode === identifier.versioned_material_code,
                    "Preset resolution substituted the material in " + name);
                if (identifier.layer_thickness_mm === "adaptive")
                    verify(result.isAdaptiveThickness, "Adaptive thickness was lost in " + name);
                else
                    verify(!result.isAdaptiveThickness
                        && Math.abs(result.layerThicknessAsDouble - identifier.layer_thickness_mm) < 0.000001,
                        "Preset resolution substituted the layer thickness in " + name);
                if (material.print_setting !== undefined)
                    verify(result.printSettingCode === material.print_setting,
                        "Preset resolution substituted the profile in " + name);
                current += 1;
                Qt.callLater(loadNext);
            } catch (error) {
                console.error(error.message);
                Qt.exit(1);
            }
        };
        request.open("GET", "qrc:/preset_templates/" + name + ".json");
        request.send();
    }

    onTriggered: {
        try {
            if (expectedDecimalPoint.length > 0)
                verify(Qt.locale().decimalPoint === expectedDecimalPoint, "The requested test locale was not activated");
            Materials.Registry.qml_loadMaterials();
            const seed = Native.ProjectInfo.activePrintSetting;
            initialId = String(seed.id);
            initialMachine = Native.ProjectInfo.activeMachineTypeId;
            const identifier = {
                machine_type_id: initialMachine,
                versioned_material_code: seed.versionedMaterialCode,
                layer_thickness_mm: seed.isAdaptiveThickness ? "adaptive" : seed.layerThicknessAsDouble
            };
            const copy = () => JSON.parse(JSON.stringify(identifier));
            const selected = resolver.resolve(identifier);
            verify(selected && String(selected.id) === initialId && resolver.error === "",
                "Default registry selection differs from the native startup profile");
            const explicit = resolver.resolve(identifier, seed.printSettingCode);
            verify(explicit && String(explicit.id) === initialId, "Explicit native profile was not selected");
            verifySupportDefaults(explicit);
            verify(Object.keys(resolver.supportDefaults(null)).length === 0 && resolver.error.length > 0,
                "Missing profile silently selected support defaults");
            verify(Object.keys(resolver.supportDefaults(check)).length === 0 && resolver.error.length > 0,
                "An unrelated QObject was accepted as a native profile");
            verifySupportDefaults(seed);
            for (const raft of ["NONE", "MINI_RAFTS", "FULL_RAFT"]) {
                verifySupportOverrides(seed, {raft_type: raft});
                verifyNativeKnobs(seed, {raft_type: raft});
            }
            verifyNativeKnobs(seed, {raft_type: "MINI_RAFTS", internal_supports_enabled: false,
                raft_label_enabled: false, bundled_supports_enabled: true, breakaway_structure_enabled: false});
            verifySupportOverrides(seed, {raft_type: "FULL_RAFT", internal_supports_enabled: false,
                raft_label_enabled: false, bundled_supports_enabled: false, breakaway_structure_enabled: false});
            const dimensions = resolver.supportDefaults(seed);
            verifySupportOverrides(seed, {raft_type: "FULL_RAFT", density: dimensions.density,
                touchpoint_size_mm: dimensions.pointSize, raft_thickness_mm: dimensions.raftThickness,
                slope_multiplier: dimensions.slopeMultiplier, height_above_raft_mm: dimensions.heightAboveRaft,
                z_compression_correction_mm: dimensions.compressionCorrection,
                early_layer_merge_mm: dimensions.earlyLayerUnioningHeight, bundled_supports_enabled: true});
            rejectSupport(seed, {});
            rejectSupport(seed, {raft_type: "UNKNOWN"});
            rejectSupport(seed, {raft_type: "FULL_RAFT", density: "1"});
            rejectSupport(seed, {raft_type: "FULL_RAFT", bundled_supports_enabled: "false"});
            rejectSupport(seed, {raft_type: "FULL_RAFT", density: -1});
            rejectSupport(seed, {raft_type: "FULL_RAFT", touchpoint_size_mm: -1});
            rejectSupport(seed, {raft_type: "FULL_RAFT", raft_thickness_mm: -1});
            verifySupportDefaults(seed);
            let notifications = 0;
            resolver.errorChanged.connect(() => { notifications += 1; });
            reject(identifier, "MISSING_PROFILE_FOR_TESTS");
            verify(notifications === 1, "Resolution error did not notify QML");
            reject(identifier, "MISSING_PROFILE_FOR_TESTS");
            verify(notifications === 1, "An unchanged error emitted a redundant notification");
            verify(resolver.resolve(identifier) && resolver.error === "" && notifications === 2,
                "Successful resolution did not clear the error");
            reject(identifier, seed.printSettingCode + "\u0000suffix");
            reject(identifier, "");
            let invalid = copy();
            invalid.machine_type_id = "UNKNOWN_PRINTER_FOR_TESTS";
            reject(invalid);
            invalid = copy();
            invalid.versioned_material_code = "FLXXXX99";
            reject(invalid);
            invalid = copy();
            invalid.layer_thickness_mm = -1;
            reject(invalid);
            invalid = copy();
            invalid.required_capabilities = ["MISSING_CAPABILITY_FOR_TESTS"];
            reject(invalid);
            reject({});
            invalid = copy();
            invalid.layer_thickness_mm = {invalid: true};
            reject(invalid);
            for (let index = 0; index < 20; ++index) {
                verify(resolver.resolve(identifier, seed.printSettingCode) !== null,
                    "A repeated native resolution failed");
                reject(identifier, "MISSING_PROFILE_FOR_TESTS");
            }
            for (const model of Plugins.Manager.machineTypes) {
                const identity = resolver.machineIdentifier(model);
                verify(resolver.error === "" && identity.machine_type_id === model.getId().value,
                    "The extracted machine identity differs from its public native getter");
            }
            const invalidModel = resolver.machineIdentifier({invalid: true});
            verify(Object.keys(invalidModel).length === 0 && resolver.error.length > 0,
                "An invalid machine model was accepted");
            const names = [];
            for (const family of ["F4B", "F4BL", "F3B", "F3BL", "F2"]) {
                for (const indication of ["orthodonticModels", "restorativeModels", "occlusalGuards", "surgicalGuides"])
                    names.push(indication + "_" + family);
                if (family !== "F2")
                    names.push("dentureTeeth_" + family);
                if (family === "F4B" || family === "F4BL")
                    names.push("dentureBases_" + family);
            }
            templates = names;
            loadNext();
        } catch (error) {
            console.error(error.message);
            Qt.exit(1);
        }
    }
}
