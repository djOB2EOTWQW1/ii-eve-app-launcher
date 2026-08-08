pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import qs.services
import qs.modules.common
import qs.modules.common.functions

Singleton {
    id: root

    readonly property string logFilePath: "/tmp/applauncher.log"
    readonly property string version: "1.3.5"
    property string distroName: "Linux"
    property string distroId: "linux"
    property string username: ""
    property string desktopEnv: ""
    property string waylandDisplay: ""
    property bool initialized: false
    property string copyStatusText: ""
    readonly property var logBuffer: []

    signal logAdded(string line)

    function toBase64(str) {
        try {
            return Qt.btoa(unescape(encodeURIComponent(str)))
        } catch(e) {
            return Qt.btoa(str)
        }
    }

    Timer {
        id: copyStatusTimer
        interval: 3000
        repeat: false
        onTriggered: root.copyStatusText = ""
    }

    Process {
        id: appendProc
        function appendLine(line) {
            const b64 = root.toBase64(line + "\n")
            Quickshell.execDetached({
                command: ["bash", "-c",
                    "echo \"$1\" | base64 -d >> /tmp/applauncher.log; " +
                    "if [ $(wc -c < /tmp/applauncher.log 2>/dev/null || echo 0) -gt 2097152 ]; then " +
                    "tail -n 500 /tmp/applauncher.log > /tmp/applauncher.log.tmp && mv /tmp/applauncher.log.tmp /tmp/applauncher.log; fi",
                    "_", b64]
            })
        }
    }

    FileView {
        id: osReleaseFile
        path: "/etc/os-release"
    }

    Process {
        id: userInfoProc
        running: true
        command: ["bash", "-c", "echo $USER,$XDG_CURRENT_DESKTOP,$WAYLAND_DISPLAY,$HYPRLAND_INSTANCE_SIGNATURE"]
        stdout: StdioCollector {
            id: userCollector
            onStreamFinished: {
                const parts = (userCollector.text || "").trim().split(",")
                root.username = parts[0] || "user"
                root.desktopEnv = parts[1] || "Unknown"
                root.waylandDisplay = parts[2] || (parts[3] ? "Hyprland" : "")
                root._initHeader()
            }
        }
    }

    function _initHeader() {
        if (root.initialized) return
        root.initialized = true

        const osText = osReleaseFile.text()
        const prettyMatch = osText.match(/^PRETTY_NAME="(.+?)"/m)
        const nameMatch = osText.match(/^NAME="(.+?)"/m)
        root.distroName = prettyMatch ? prettyMatch[1] : (nameMatch ? nameMatch[1] : "Linux")

        const idMatch = osText.match(/^ID="?(.+?)"?$/m)
        root.distroId = idMatch ? idMatch[1] : "linux"

        const timestamp = new Date().toISOString()
        const gpus = (GpuInfo && GpuInfo.summary && GpuInfo.summary.length > 0)
            ? GpuInfo.summary
            : (GpuInfo && GpuInfo.dGpuVendor ? `Hybrid (${GpuInfo.dGpuVendor})` : "Standard System GPU")

        const header = [
            "================================================================================",
            `ii-eve-app-launcher log session started at ${timestamp}`,
            `Version: ${root.version}`,
            `Distro: ${root.distroName} (${root.distroId})`,
            `User: ${root.username}`,
            `Session: ${root.desktopEnv} (${root.waylandDisplay || "Wayland"})`,
            `GPU Devices: ${gpus}`,
            `Log File: ${root.logFilePath}`,
            "================================================================================"
        ].join("\n")

        const b64 = root.toBase64(header + "\n\n")
        Quickshell.execDetached({
            command: ["bash", "-c", "echo \"$1\" | base64 -d >> /tmp/applauncher.log", "_", b64]
        })
    }

    function log(level, category, message) {
        if (!root.initialized) root._initHeader()
        const now = new Date()
        const pad = (n) => String(n).padStart(2, '0')
        const timeStr = `${now.getFullYear()}-${pad(now.getMonth() + 1)}-${pad(now.getDate())} ${pad(now.getHours())}:${pad(now.getMinutes())}:${pad(now.getSeconds())}`
        const line = `[${timeStr}] [${level}] [${category}] ${message}`
        root.logBuffer.push(line)
        if (root.logBuffer.length > 500) root.logBuffer.shift()
        appendProc.appendLine(line)
        root.logAdded(line)
    }

    function logInfo(category, message) { root.log("INFO", category, message) }
    function logWarn(category, message) { root.log("WARN", category, message) }
    function logError(category, message) { root.log("ERROR", category, message) }

    function logAddAttempt(mode, itemIdOrPath, itemName, targetFolder) {
        root.logInfo("ADD_ATTEMPT", `Mode: ${mode} | Item: "${itemName}" (id/path: ${itemIdOrPath}) | TargetFolder: "${targetFolder || ""}"`)
    }

    function logAddSuccess(appId, name, path, icon, kind, targetFolder) {
        root.logInfo("ADD_SUCCESS", `AppId: ${appId} | Name: "${name}" | Path: ${path} | Icon: ${icon} | Kind: ${kind} | TargetFolder: "${targetFolder || ""}"`)
    }

    function logAddRejected(itemIdOrPath, reason) {
        root.logWarn("ADD_REJECTED", `Item: ${itemIdOrPath} | Reason: ${reason}`)
    }

    function logLaunch(name, path, gpu, cmdLine) {
        root.logInfo("LAUNCH", `Name: "${name}" | Path: ${path} | GPU: ${gpu || "auto"} | Command: ${cmdLine || "default"}`)
    }

    function logRemove(type, identifier) {
        root.logInfo("REMOVE", `Type: ${type} | Identifier: ${identifier}`)
    }

    function extractLogs() {
        if (!root.initialized) root._initHeader()
        const timestamp = new Date().toISOString()
        const osText = osReleaseFile.text()
        const prettyMatch = osText.match(/^PRETTY_NAME="(.+?)"/m)
        const nameMatch = osText.match(/^NAME="(.+?)"/m)
        const dName = prettyMatch ? prettyMatch[1] : (nameMatch ? nameMatch[1] : "Linux")
        const idMatch = osText.match(/^ID="?(.+?)"?$/m)
        const dId = idMatch ? idMatch[1] : "linux"
        const gpus = (GpuInfo && GpuInfo.summary && GpuInfo.summary.length > 0)
            ? GpuInfo.summary
            : (GpuInfo && GpuInfo.dGpuVendor ? `Hybrid (${GpuInfo.dGpuVendor})` : "Standard System GPU")

        const header = [
            "================================================================================",
            `ii-eve-app-launcher log extracted at ${timestamp}`,
            `Version: ${root.version}`,
            `Distro: ${dName} (${dId})`,
            `User: ${root.username}`,
            `Session: ${root.desktopEnv} (${root.waylandDisplay || "Wayland"})`,
            `GPU Devices: ${gpus}`,
            `Log File: ${root.logFilePath}`,
            "================================================================================"
        ].join("\n")

        const eventsText = root.logBuffer.length > 0
            ? "\n--- [SESSION LOG EVENTS] ---\n" + root.logBuffer.join("\n") + "\n"
            : "\n--- [SESSION LOG EVENTS: None recorded yet] ---\n"

        const appsDump = JSON.stringify(CustomApps?.entries || [], null, 2)
        const foldersDump = JSON.stringify(CustomApps?.folders || [], null, 2)
        const persistDump = JSON.stringify({
            iconSize: LauncherPersist?.iconSize,
            windowSize: LauncherPersist?.windowSize
        }, null, 2)

        const dumpText = [
            "\n--- [DIAGNOSTIC SNAPSHOT AT " + timestamp + "] ---",
            "Custom Apps Count: " + (CustomApps?.entries ? CustomApps.entries.length : 0),
            "Custom Apps Entries:\n" + appsDump,
            "Folders Count: " + (CustomApps?.folders ? CustomApps.folders.length : 0),
            "Folders:\n" + foldersDump,
            "Persist Settings:\n" + persistDump,
            "----------------------------------------------------\n"
        ].join("\n")

        const fullLogContent = header + "\n" + eventsText + dumpText
        const b64 = root.toBase64(fullLogContent)

        Quickshell.execDetached({
            command: ["bash", "-c", "echo \"$1\" | base64 -d > /tmp/applauncher.log", "_", b64]
        })

        root.copyStatusText = (typeof Translation !== 'undefined' && Translation.tr)
            ? Translation.tr("Saved to /tmp/applauncher.log")
            : "Saved to /tmp/applauncher.log"
        copyStatusTimer.restart()
    }
}
