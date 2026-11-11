import QtQuick
import QtQuick.Window
import Form4.Camera 1.0 as Form4Camera
import Pilkington.VideoFeed 1.0 as FuseCamera
import Strickland.VideoFeed 1.0 as RtspCamera

Window {
    id: check
    width: 360
    height: 240
    visible: true
    property var views
    property int creations: 0
    property int destructions: 0
    property int phase: 0
    Component {
        id: fixture
        Item {
            width: check.width
            height: check.height
            // The original panel only reparents a camera into its visible
            // content once an image/feed is available.
            visible: false
            property alias snapshot: snapshot
            property alias video: video
            property alias rtsp: rtsp
            property alias wrappedRtsp: rtspWrapper
            Form4Camera.Form4CameraSnapshot {
                id: snapshot
                anchors.fill: parent
                printer: null
                Component.onCompleted: ++check.creations
                Component.onDestruction: ++check.destructions
            }
            FuseCamera.VideoFeedView {
                id: video
                anchors.fill: parent
                printer: null
                port: 8084
                frameRate: 60
                playVideo: false
                Component.onCompleted: ++check.creations
                Component.onDestruction: ++check.destructions
            }
            RtspCamera.VideoFeedView {
                id: rtsp
                anchors.fill: parent
                printer: null
                port: 8554
                frameRate: 15
                playVideo: false
                Component.onCompleted: ++check.creations
                Component.onDestruction: ++check.destructions
            }
            Loader {
                id: rtspWrapper
                source: "qrc:/VideoFeed/qml/RtspVideoFeedWrapper.qml"
                onLoaded: item.playVideo = false
            }
        }
    }
    function verify(condition, code) { if (!condition) throw code; }
    function fail(error) {
        console.error(JSON.stringify({event: "test_failure", case: "native_camera",
            code: typeof error === "string" ? error : "qml_exception", phase, creations, destructions,
            line: typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    function create() {
        views = fixture.createObject(check.contentItem);
        verify(views && creations === (phase + 1) * 3, "native_views_complete_qml_creation");
        for (const view of [views.snapshot, views.video, views.rtsp]) {
            verify(view.parent === views && view.width === views.width && view.height === views.height,
                "native_quick_item_geometry_and_parentage");
            verify(view.printer === null, "inactive_view_has_no_printer");
            verify(!view.visible, "inactive_view_is_not_rendered");
        }
        verify(views.snapshot.status === Form4Camera.Form4CameraSnapshot.UNAVAILABLE, "snapshot_initially_unavailable");
        verify(views.video.port === 8084 && views.video.frameRate === 60 && !views.video.playVideo
            && !views.video.haveTcpConnection, "native_fuse_view_properties");
        verify(views.rtsp.port === 8554 && views.rtsp.frameRate === 15 && !views.rtsp.playVideo
            && !views.rtsp.haveTcpConnection && !views.rtsp.connecting, "native_rtsp_view_properties");
        verify(views.wrappedRtsp.status === Loader.Ready && views.wrappedRtsp.item.port === 8554
            && views.wrappedRtsp.item.frameRate === 15 && !views.wrappedRtsp.item.playVideo,
            "original_rtsp_wrapper_loads_native_view");
        views.snapshot.qml_refresh();
        verify(views.snapshot.status === Form4Camera.Form4CameraSnapshot.DOWNLOADING,
            "native_refresh_starts_download_state");
        views.destroy();
        settle.start();
    }
    Component.onCompleted: Qt.callLater(() => {
        try { create(); } catch (error) { fail(error); }
    })
    Timer {
        id: settle
        interval: 100
        onTriggered: {
            try {
                check.verify(check.views === null && check.destructions === check.creations,
                    "native_wrappers_preserve_qml_destruction_callbacks");
                if (check.phase === 0) {
                    ++check.phase;
                    check.create();
                } else Qt.exit(0);
            } catch (error) { check.fail(error); }
        }
    }
    Timer { interval: 20000; running: true; onTriggered: check.fail("timeout") }
}
