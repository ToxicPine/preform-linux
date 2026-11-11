import QtQml
import SLog 1.0 as SLog

Timer {
    id: check
    interval: 1
    running: true
    readonly property SLog.ScopedSLogger logger: SLog.ScopedSLogger {}
    readonly property Component temporaryLogger: Component { SLog.ScopedSLogger {} }

    function verify(condition, code) {
        if (!condition) throw code;
    }
    onTriggered: {
        try {
            SLog.SLog.disableLogging();
            // Calls before start and repeated terminal events are ignored by
            // the original wrapper. Arguments must remain reusable Qt values.
            const properties = { text: "Native λ", nested: { count: 3 }, list: [1, "two"] };
            const original = JSON.stringify(properties);
            logger.step("before start", properties);
            logger.succeeded(properties);
            logger.failed();
            logger.canceled();
            for (let repeat = 0; repeat < 64; repeat++) {
                logger.start("linux_scoped_logger_probe", properties);
                logger.step("step with properties", properties);
                logger.step("step without properties");
                logger.succeeded(properties);
                logger.succeeded();
                logger.start("linux_scoped_logger_probe");
                logger.failed(properties);
                logger.start("linux_scoped_logger_probe", properties);
                logger.canceled(properties);
                logger.start("linux_scoped_logger_probe");
                logger.start("linux_scoped_logger_replacement", properties);
                logger.failed();
                logger.start("linux_scoped_logger_probe");
                logger.canceled();
                logger.start("linux_scoped_logger_probe");
                logger.succeeded();
                const abandoned = temporaryLogger.createObject(check);
                verify(abandoned !== null, "temporary_logger_missing");
                abandoned.start("linux_scoped_logger_abandoned", properties);
                abandoned.destroy();
            }
            verify(JSON.stringify(properties) === original, "input_properties_mutated");
            Qt.callLater(function() { gc(); Qt.exit(0); });
        } catch (error) {
            console.error(JSON.stringify({event: "scoped_logger_failed",
                code: typeof error === "string" ? error : "qml_exception",
                line: typeof error === "string" ? 0 : error.lineNumber || 0}));
            Qt.exit(1);
        }
    }
}
