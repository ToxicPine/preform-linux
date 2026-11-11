pragma Singleton
import QtQml
QtObject {
    function trace(message) { console.debug(String(message)) }
    function debug(message) { console.debug(String(message)) }
    function info(message) { console.info(String(message)) }
    function warn(message) { console.warn(String(message)) }
    function error(message) { console.error(String(message)) }
    function stackFrame(skip) {
        const frames = (new Error()).stack.split("\n")
        const frame = frames[Math.max(0, Number(skip) || 0) + 1] || ""
        const match = /^([^@]*)@(.+):(\d+)(?::\d+)?$/.exec(frame)
        return { "function": match ? match[1] : "", "source": match ? match[2] : "", "line": match ? Number(match[3]) : 0 }
    }
}
