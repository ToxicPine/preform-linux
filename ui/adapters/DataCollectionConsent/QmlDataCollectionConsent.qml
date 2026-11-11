pragma Singleton
import QtQml
import Common 1.0 as Common
import SLog 1.0 as SLog
import DataCollectionConsent.Native 1.0 as Native
import UI 1.1 as UI

Native.ConsentSettings {
    currentVersion: Common.BuildVersion.versionNumberString()
    Component.onCompleted: observeUiPreferences(UI.UiPreferencesRegistry)

    function getPreFormInformation() {
        return {
            computerid: SLog.SLog.getComputerId(),
            preformversion: Common.BuildVersion.userFacingVersionString(),
            preformbuildnumber: Common.BuildVersion.buildNumberString(),
            preformrevision: Common.BuildVersion.buildGitCommit(),
            preformbuildtype: "release",
            preformoperatingsystem: operatingSystem
        };
    }
}
