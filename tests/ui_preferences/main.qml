import QtQml
import UI 1.1 as UI
import NativeUiPreferencesFixture 1.0

Timer {
    id: check
    running: true
    interval: 1
    readonly property var preferences: UI.UiPreferencesRegistry
    readonly property UiPreferencesFixture fixture: UiPreferencesFixture {}
    readonly property int boundInterval: preferences.autoSaveIntervalMinutes
    property int intervalChanges: 0
    property int toleranceChanges: 0
    property int workspaceChanges: 0
    property int outsideChanges: 0
    function verify(condition, code) { if (!condition) throw code; }
    function mode() {
        return Qt.application.arguments[Qt.application.arguments.indexOf("--mode") + 1];
    }
    onTriggered: {
        try {
            const p = preferences;
            const args = Qt.application.arguments;
            verify(fixture.save(p, args[args.indexOf("--contract") + 1]), "native_contract_saved");
            p.autoSaveIntervalMinutesChanged.connect(function() { intervalChanges++; });
            p.chordalToleranceUmChanged.connect(function() { toleranceChanges++; });
            p.workspaceChanged.connect(function() { workspaceChanges++; });
            p.allowModelsOutsideBuildChanged.connect(function() { outsideChanges++; });
            verify(p.minEmbeddedServerPort === 1024 && p.maxEmbeddedServerPort === 65535,
                "port_limits");
            const detail = UI.UiPreferencesRegistry.DynamicDetailLevel;
            verify(detail.Low === 0 && detail.Medium === 1 && detail.High === 2 && detail.Max === 3,
                "detail_enum");
            verify(p.budgetForDynamicDetailLevel(detail.Low) === 3000000
                && p.budgetForDynamicDetailLevel(detail.Medium) === 10000000
                && p.budgetForDynamicDetailLevel(detail.High) === 30000000
                && p.budgetForDynamicDetailLevel(detail.Max) === 50000000
                && p.budgetForDynamicDetailLevel(-1) === 10000000, "detail_budget");
            if (mode() === "write") {
                verify(p.chordalToleranceUm === 10 && p.getChordalToleranceUm() === 10
                    && p.angleToleranceDeg === 5 && p.getAngleToleranceDeg() === 5, "mesh_defaults");
                verify(p.workspace === 0 && !p.hasSeenWorkspacePrompt
                    && !p.hasSeenLocalNetworkPermissionPrompt, "prompt_defaults");
                verify(p.autoSaveEnabled && boundInterval === 2 && !p.autoHotReload
                    && p.dynamicSceneRenderingEnabled && p.dynamicDetailLevel === detail.Medium,
                    "workflow_defaults");
                verify(p.embeddedServerPort === 44388 && !p.embeddedServerAutoStart, "server_defaults");
                verify(p.slaPrintDetailsOverlayExpandedMode && p.slsPrintDetailsOverlayExpandedMode
                    && !p.slsPrintDetailsOverlayCostInExpandedMode, "overlay_defaults");
                p.autoSaveIntervalMinutes = 7;
                p.setAutoSaveIntervalMinutes(7);
                verify(boundInterval === 7 && p.getAutoSaveIntervalMinutes() === 7
                    && intervalChanges === 1, "interval_notifications");
                p.chordalToleranceUm = 12.5;
                p.setChordalToleranceUm(12.5 + 1e-13);
                verify(toleranceChanges === 1, "fuzzy_tolerance_notifications");
                p.angleToleranceDeg = 3;
                p.setAngleToleranceDeg(0);
                p.setAngleToleranceDeg(NaN);
                verify(p.angleToleranceDeg === 3, "invalid_tolerance_accepted");
                p.embeddedServerPort = 65535;
                p.setEmbeddedServerPort(1023);
                p.setEmbeddedServerPort(65536);
                verify(p.embeddedServerPort === 65535, "invalid_port_accepted");
                p.dynamicDetailLevel = detail.High;
                p.setDynamicDetailLevel(-1);
                verify(p.getDynamicDetailLevel() === detail.High, "invalid_detail_accepted");
                const outside = p.allowModelsOutsideBuild;
                p.workspace = 1;
                verify(p.getWorkspace() === 1 && !p.getAllowModelsOutsideBuild()
                    && workspaceChanges === 1 && outsideChanges === (outside ? 1 : 0),
                    "workspace_default_and_notification");
                p.setAllowModelsOutsideBuild(true);
                verify(p.allowModelsOutsideBuild, "positioning_override");
                p.setHasSeenWorkspacePrompt(true);
                p.setHasSeenLocalNetworkPermissionPrompt(true);
                p.toggleSlaPrintDetailsOverlayMode();
                p.toggleSlsPrintDetailsOverlayCostMode();
                p.autoHotReload = true;
                p.toggleIsDarkMode();
                p.toggleLoginScreenOnStart();
                p.dismissLoginScreenFor90Days();
            } else {
                verify(boundInterval === 7 && p.workspace === 1 && p.allowModelsOutsideBuild
                    && p.hasSeenWorkspacePrompt && p.hasSeenLocalNetworkPermissionPrompt,
                    "settings_not_persisted");
                verify(!p.slaPrintDetailsOverlayExpandedMode && p.slsPrintDetailsOverlayCostInExpandedMode
                    && p.autoHotReload && p.isDarkMode && !p.loginScreenOnStart, "toggles_not_persisted");
                if (mode() === "read") {
                    verify(p.chordalToleranceUm === 12.5 && p.angleToleranceDeg === 3
                        && p.embeddedServerPort === 65535 && p.dynamicDetailLevel === detail.High,
                        "scalar_persistence");
                } else {
                    verify(p.chordalToleranceUm === 10 && p.angleToleranceDeg === 5
                        && p.embeddedServerPort === 44388 && p.dynamicDetailLevel === detail.Medium,
                        "invalid_storage_fallback");
                }
            }
            Qt.exit(0);
        } catch (error) {
            fixture.fail(typeof error === "string" ? error : "qml_exception");
            Qt.exit(1);
        }
    }
}
