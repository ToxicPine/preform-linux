import QtQuick
import LibPreForm.Native 1.0 as Native
import PreFormPluginManager 1.0 as Plugins
import UI.JobSetup 1.0 as Job

Item {
    id: check
    readonly property Native.JobSetupStepFactory factory: Native.JobSetupStepFactory {}
    readonly property Component owner: Component { Native.JobSetupStepFactory {} }
    readonly property QtObject foreign: QtObject {}
    property Job.JobSetupSection section
    property Job.BaseJobSetupStep first
    property Job.BaseJobSetupStep second
    property var retained
    property var transientOwner
    property var transientStep
    property var transientSection
    property var transientSectionOwner
    property var retiredSection
    property int selections: 0
    property int memberships: 0
    property int phase: 0
    readonly property string coarse: "0.100\u00a0mm Layer Thickness"
    readonly property string medium: "0.050\u00a0mm Layer Thickness"
    readonly property string fine: "0.025\u00a0mm Layer Thickness"
    property var machine
    Connections {
        target: check.section
        function onSelectionsChanged() { ++check.selections; }
        function onStepsChanged() { ++check.memberships; }
    }
    function verify(condition, code) { if (!condition) throw code; }
    function select(step, thickness) {
        const model = step.layerThicknessSelectionModel;
        const card = model.cardList.find(item => item.title.startsWith(thickness));
        verify(card, "native_thickness_card");
        model.qml_selectCard(card);
    }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "job_setup_section",
            code: typeof error === "string" ? error : "qml_exception", phase: phase,
            factoryCode: factory.error, line: typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    Component.onCompleted: Qt.callLater(() => {
        try {
            machine = Plugins.Manager.qml_getProductNameAndCategorizedMachineIds(Plugins.Manager.machineTypes)
                .find(type => type.name === 0).machineType;
            first = factory.thickness(machine, "FLGPBK05", 0.1, 1);
            second = factory.thickness(machine, "FLGPBK05", 0.05, 2);
            verify(first && second && factory.error === "", "construct_native_steps");
            section = factory.section("Global Settings", [first, second]);
            verify(section && section.title === "Global Settings" && section.summaryText === coarse + ", " + medium,
                "upstream_comma_separated_summary");
            retained = section.stepList;
            verify(retained.length === 2 && retained[0] === first && retained[1] === second,
                "typed_step_order");
            select(first, "0.025");
            verify(selections === 1 && memberships === 0 && section.summaryText === fine + ", " + medium,
                "live_summary_notification");
            select(first, "0.025");
            verify(selections === 1, "unchanged_summary_is_silent");
            factory.setVisible(first, false);
            verify(section.stepList.length === 2 && section.summaryText === fine + ", " + medium,
                "section_does_not_refilter_controller_membership");
            verify(factory.configureSection(section, [second, first]) && memberships === 1
                && section.stepList[0] === second && section.summaryText === medium + ", " + fine,
                "controller_reorders_members");
            verify(retained[0] === first && retained[1] === second, "old_list_is_an_owning_snapshot");
            const before = selections;
            verify(factory.configureSection(section, [second, first]) && selections === before && memberships === 1,
                "unchanged_membership_is_silent");
            verify(!factory.configureSection(section, [first, foreign]) && factory.error === "ExpectedJobSetupStep"
                && section.stepList[0] === second && memberships === 1, "invalid_member_is_atomic");
            verify(!factory.configureSection(section, [first, first]) && factory.error === "DuplicateJobSetupStep"
                && section.stepList.length === 2, "duplicate_member_is_atomic");
            verify(factory.configureSection(section, [first]) && factory.error === "" && memberships === 2,
                "remove_member");
            const detached = selections;
            select(second, "0.025");
            verify(selections === detached && section.summaryText === fine, "removed_member_is_disconnected");
            verify(factory.configureThickness(first, machine, "missing", null, 1), "empty_native_choices");
            verify(section.summaryText === "", "empty_summary");
            verify(factory.configureSection(section, [first, second]) && section.summaryText === ", " + fine,
                "empty_summaries_preserve_separator_positions");
            transientOwner = owner.createObject(check);
            transientStep = transientOwner.thickness(machine, "FLGPBK05", 0.1, 3);
            transientSectionOwner = owner.createObject(check);
            transientSection = transientSectionOwner.section("Transient", [first, transientStep]);
            verify(transientSection.summaryText === ", " + coarse, "cross_owner_membership");
            transientOwner.destroy();
            settle.start();
        } catch (error) { fail(error); }
    })
    Timer {
        id: settle
        interval: 100
        onTriggered: {
            try {
                if (check.phase === 0) {
                    check.verify(check.transientOwner === null && check.transientStep === null,
                        "native_step_owner_destroyed");
                    check.verify(check.transientSection.stepList.length === 1
                        && check.transientSection.stepList[0] === check.first
                        && check.transientSection.summaryText === "", "destroyed_step_removed_without_dereference");
                    check.retiredSection = check.transientSection;
                    check.transientSection = null;
                    check.transientSectionOwner.destroy();
                    check.phase = 1;
                    settle.start();
                } else {
                    check.verify(check.retiredSection === null && check.transientSectionOwner === null, "section_destroyed");
                    check.verify(check.factory.configureThickness(check.first, check.machine, "FLGPBK05", 0.1, 1),
                        "restore_native_choices");
                    check.verify(check.factory.error === "" && check.section.summaryText === check.coarse + ", " + check.fine,
                        "surviving_section_keeps_its_own_connections");
                    Qt.exit(0);
                }
            } catch (error) { check.fail(error); }
        }
    }
    Timer { interval: 90000; running: true; onTriggered: check.fail("timeout") }
}
