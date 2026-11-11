import QtQuick
import Task 1.0 as Task
import ".." as Test

Test.SaveWindow {
    id: check
    property var task
    property bool canceled: false
    property real cancelProgress: -1
    onReady: {
        try {
            factory.setProjectName("Live project λ");
            factory.renameBuildVolume(0, "Primary edited");
            verify(factory.duplicateBuildVolume(0) === 1, "save_duplicate_failed");
            factory.renameBuildVolume(1, "Secondary β");
            // Direct SDK writer: no desktop controller or operation broker.
            task = factory.saveProject(destination, [], false);
            task.progressChanged.connect(() => {
                if (!canceled && task.progress === 1) {
                    cancelProgress = task.progress;
                    canceled = true;
                    task.cancel();
                }
            });
            task.returning.connect(status => {
                try {
                    verify(canceled && status === Task.I_Task.Canceled, "native_late_cancel_status");
                    verify(fixture.save({mode:mode, status:status, canceled:canceled,
                        cancel_progress:cancelProgress, frames:frames()}, root), "native_late_cancel_record");
                    Qt.exit(0);
                } catch (error) { fail(error); }
            });
            task.start();
        } catch (error) { fail(error); }
    }
}
