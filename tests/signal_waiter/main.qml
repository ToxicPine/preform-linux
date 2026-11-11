import QtQml
import EventLoop 1.0 as EventLoop

QtObject {
    id: check
    readonly property EventLoop.SignalWaiter waiter: EventLoop.SignalWaiter {}
    readonly property EventLoop.SignalWaiter other: EventLoop.SignalWaiter {}
    readonly property Component factory: Component { EventLoop.SignalWaiter {} }
    property var doomed
    property var events: []
    property bool failed: false
    property string phase: "sequential"
    function verify(ok,code) { if (!ok) throw code; }
    function fail(error) {
        if (failed) return;
        failed=true;
        console.error(JSON.stringify({event:"test_failure",case:"signal_waiter",phase,events,
            code:typeof error === "string" ? error : "qml_exception",
            line:typeof error === "string" ? 0 : error.lineNumber || 0}));
        Qt.exit(1);
    }
    function run() {
        try {
            waiter.release();
            release.start();
            waiter.wait();
            if (failed) return;
            verify(events.join(",") === "release","wait_processes_event_without_latched_release");
            other.release();
            release.start();
            waiter.wait();
            if (failed) return;
            verify(events.join(",") === "release,release","reusable_wait");
            phase="isolation";
            events=[];
            releaseOther.start();
            release.start();
            waiter.wait();
            if (failed) return;
            verify(events.join(",") === "other,release","waiters_are_independent");
            phase="nested";
            events=[];
            nested.start();
            outer.start();
            waiter.wait();
            if (failed) return;
            events.push("outer-return");
            verify(events.join(",") === "inner-enter,release,inner-return,outer-release,outer-return",
                "nested_wait_restores_outer");
            phase="destruction";
            doomed=factory.createObject(null);
            destroyTimer.start();
            doomed.wait();
            if (failed) return;
            verify(doomed === null,"destroyed_waiter_releases_active_loop");
            Qt.exit(0);
        } catch(error) { fail(error); }
    }
    readonly property Timer begin: Timer { interval:1; running:true; onTriggered:check.run() }
    readonly property Timer release: Timer {
        interval:10
        onTriggered: {
            check.events.push("release");
            check.waiter.release();
        }
    }
    readonly property Timer nested: Timer {
        interval:5
        onTriggered: {
            try {
                check.events.push("inner-enter");
                check.release.start();
                check.waiter.wait();
                if (check.failed) return;
                check.events.push("inner-return");
            } catch(error) { check.fail(error); }
        }
    }
    readonly property Timer outer: Timer {
        interval:50
        onTriggered: {
            check.events.push("outer-release");
            check.waiter.release();
        }
    }
    readonly property Timer releaseOther: Timer {
        interval:1
        onTriggered: { check.events.push("other"); check.other.release(); }
    }
    readonly property Timer destroyTimer: Timer { interval:10; onTriggered:check.doomed.destroy() }
    readonly property Timer deadline: Timer { interval:3000; running:true; onTriggered:check.fail("deadline") }
}
