import QtQml
import DataCollectionConsent 1.0 as Consent
import Common 1.0 as Common
import SLog 1.0 as SLog

Timer {
    id: test
    interval: 1
    running: true
    readonly property var registry: Consent.QmlDataCollectionConsent
    readonly property bool allowedBinding: registry.allowedToCollectAnalyticsAndDiagnosticData
    readonly property bool neededBinding: registry.userAnswerNeeded
    property int answerSignals: 0
    readonly property Connections notifications: Connections {
        target: test.registry
        function onAnswerChanged() { test.answerSignals++; }
    }

    function argument(name) {
        const args = Qt.application.arguments;
        const index = args.indexOf(name);
        if (index < 0 || index + 1 === args.length)
            throw new Error("Missing argument: " + name);
        return args[index + 1];
    }

    function verify(condition, message) {
        if (!condition)
            throw new Error(message);
    }

    onTriggered: {
        try {
            verify(registry.currentVersion === Common.BuildVersion.versionNumberString(),
                "Consent did not use the native upstream version");
            registry.currentVersion = argument("--test-version");
            const phase = argument("--test-phase");
            const before = answerSignals;
            if (phase === "fresh") {
                verify(!registry.answered && !registry.gotUserAnswer() && neededBinding,
                    "Fresh profile does not require an answer");
                verify(!allowedBinding && !registry.modelLoggingAllowed(), "Defaults granted collection before an answer");
                verify(registry.dataCollectionDefault() && !registry.modelLoggingDefault(), "Consent defaults differ from upstream");
                verify(registry.dataCollectionCheckBoxEnabled() && registry.modelLoggingCheckBoxEnabled(), "Public-release choices are forced");
                verify(!registry.modelCollectionForced && !registry.analyticsAndDiagnosticCollectionForced,
                    "Public-release forced consent properties are wrong");
                const info = registry.getPreFormInformation();
                verify(info.computerid === SLog.SLog.getComputerId() && info.computerid.length > 0,
                    "Consent metadata does not use the SDK computer ID");
                verify(info.preformversion === Common.BuildVersion.userFacingVersionString()
                    && info.preformbuildnumber === Common.BuildVersion.buildNumberString()
                    && info.preformrevision === Common.BuildVersion.buildGitCommit(),
                    "Consent metadata differs from the native build information");
                verify(info.preformbuildtype === "release" && info.preformoperatingsystem.length > 0,
                    "Consent build type or operating system is missing");
            } else if (phase === "refuse") {
                registry.setUserAnswer(false, false);
                verify(answerSignals === before + 1 && registry.answered && !neededBinding,
                    "Refusal was not finalized and notified");
                verify(!allowedBinding && !registry.allowedToCollectModelData, "Refused collection is enabled");
            } else if (phase === "restore_refusal") {
                verify(registry.answered && !neededBinding && !allowedBinding && !registry.modelLoggingAllowed(),
                    "Refusal did not survive a restart");
                registry.setUserAnswer(false, false);
                verify(answerSignals === before, "Repeating the same answer emitted a notification");
            } else if (phase === "upgrade") {
                verify(registry.answered && neededBinding && registry.shouldShowOptOutDialog(),
                    "A refused device-data answer was not renewed for a new version");
                registry.setUserAnswer(false, true);
                verify(!neededBinding && !allowedBinding && registry.allowedToCollectModelData,
                    "Independent model-data consent was lost");
            } else if (phase === "separate") {
                registry.updateUserAnswer(true, false, true);
                verify(!allowedBinding && registry.modelLoggingAllowed() && !neededBinding,
                    "Analytics and diagnostic answers were not kept independent");
            } else if (phase === "accept") {
                verify(!registry.dataCollectionPreviouslyAllowed(), "Previous collection state ignored diagnostic refusal");
                registry.setUserAnswer(true, false);
                verify(allowedBinding && registry.dataCollectionAllowed() && !registry.modelLoggingAllowed(),
                    "Accepting device data incorrectly enabled model data");
                verify(answerSignals === before + 1, "Acceptance did not notify QML bindings");
            } else if (phase === "accept_upgrade") {
                verify(allowedBinding && !neededBinding && !registry.modelLoggingAllowed(),
                    "An accepted device-data choice or refused model-data choice was lost on upgrade");
                registry.setUserAnswer(true, false);
                verify(answerSignals === before + 1, "Answer version update was not published");
            } else if (phase === "corrupt") {
                verify(!registry.answered && neededBinding && !allowedBinding,
                    "A corrupt persisted status was treated as consent");
            } else {
                throw new Error("Unknown phase: " + phase);
            }
            Qt.exit(0);
        } catch (error) {
            console.error(error.message);
            Qt.exit(1);
        }
    }
}
