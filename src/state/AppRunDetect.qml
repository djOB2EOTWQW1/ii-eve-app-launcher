import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import qs.services

// Running-window detection sub-object owned by CustomApps.
// Must be Item (not QtObject) — QtObject has no default property, so
// Process/Timer/Connections children would fail to instantiate.
Item {
    id: root
    visible: false

    // Injected by owner.
    property var entriesRef: []
    property var perAppMapRef: ({})

    property var _winProcMap: ({})
    // Bumped on every refresh so isPathRunning bindings re-evaluate reactively.
    property int _winProcGen: 0

    Process {
        id: winProcScanner
        stdout: StdioCollector { id: winProcScannerOut }
        onExited: root._parseWinProc(String(winProcScannerOut.text || ""))
    }

    Timer {
        id: winProcDebounce
        interval: 150
        repeat: false
        onTriggered: root._scanWinProc()
    }

    Connections {
        target: HyprlandData
        ignoreUnknownSignals: true
        function onWindowListChanged() { winProcDebounce.restart() }
    }

    Connections {
        target: LauncherState
        function onAppLauncherOpenChanged() {
            if (LauncherState.appLauncherOpen) winProcDebounce.restart()
        }
    }

    Component.onCompleted: winProcDebounce.restart()

    function _norm(s) { return String(s || "").trim().toLowerCase() }

    function _scanWinProc() {
        // Re-arm rather than overlap an in-flight scan.
        if (winProcScanner.running) { winProcDebounce.restart(); return }
        const wins = HyprlandData?.windowList || []
        const pids = []
        for (let i = 0; i < wins.length; i++) {
            const p = wins[i]?.pid
            if (p && p > 0 && pids.indexOf(p) < 0) pids.push(p)
        }
        if (pids.length === 0) { root._winProcMap = ({}); root._winProcGen++; return }
        // One tab-separated record per pid:  pid \t cmdline(NUL->space) \t cwd
        const script =
            'for p in "$@"; do' +
            ' c=$(tr "\\0" " " < /proc/$p/cmdline 2>/dev/null);' +
            ' d=$(readlink /proc/$p/cwd 2>/dev/null);' +
            ' printf "%s\\t%s\\t%s\\n" "$p" "$c" "$d";' +
            ' done'
        winProcScanner.command = ["bash", "-c", script, "_"].concat(pids.map(p => String(p)))
        winProcScanner.running = true
    }

    function _parseWinProc(text) {
        const map = ({})
        const lines = String(text).split("\n")
        for (let i = 0; i < lines.length; i++) {
            const line = lines[i]
            if (line.length === 0) continue
            const parts = line.split("\t")
            const pid = parseInt(parts[0])
            if (!(pid > 0)) continue
            map[pid] = { cmdline: String(parts[1] || "").toLowerCase(),
                         cwd: String(parts[2] || "").toLowerCase() }
        }
        root._winProcMap = map
        root._winProcGen++
    }

    function _matchWindowsByClass(wins, candidates) {
        const out = []
        if (!candidates || candidates.length === 0) return out
        for (let i = 0; i < wins.length; i++) {
            const w = wins[i]
            const fields = [root._norm(w.class), root._norm(w.initialClass), root._norm(w.title)]
            let matched = false
            for (let c = 0; c < candidates.length && !matched; c++) {
                const cand = candidates[c]
                if (!cand || cand.length === 0) continue
                for (let f = 0; f < fields.length; f++) {
                    const fv = fields[f]
                    if (fv.length > 0 && (fv === cand || fv.indexOf(cand) >= 0)) { matched = true; break }
                }
            }
            if (matched) out.push(w)
        }
        return out
    }

    // Open Hyprland windows that belong to `path`. Desktop entries and a manual
    // `matchClass` override match by window class; everything else matches by
    // the window process' /proc cmdline + cwd (see _scanWinProc).
    function runningWindowsForPath(path) {
        if (!path) return []
        root._winProcGen  // reactive subscription
        const wins = HyprlandData.windowList || []
        const entries = root.entriesRef
        const perAppMap = root.perAppMapRef
        let entry = null
        for (let i = 0; i < entries.length; i++) {
            if (entries[i]?.path === path) { entry = entries[i]; break }
        }
        const override = perAppMap[path]?.matchClass
        const isDesktop = !!entry && (entry.kind === "desktop"
            || String(path).toLowerCase().endsWith(".desktop"))
        if ((override && String(override).trim().length > 0) || isDesktop) {
            const candidates = []
            if (override && String(override).trim().length > 0) {
                candidates.push(root._norm(override))
            } else {
                const de = entry?.desktopId ? DesktopEntries.byId(entry.desktopId) : null
                const sc = de?.startupClass
                if (sc) candidates.push(root._norm(sc))
                if (entry?.desktopId) candidates.push(root._norm(entry.desktopId))
                if (entry?.name) candidates.push(root._norm(entry.name))
            }
            return root._matchWindowsByClass(wins, candidates)
        }
        // File-path entry: match by the launched process command line / cwd.
        const lowerPath = String(path).toLowerCase()
        const slash = lowerPath.lastIndexOf('/')
        const dir = slash > 0 ? lowerPath.substring(0, slash) : ""
        // MIN_DIR_LEN: exclude empty string and bare "/" — any real directory
        // component is at least 2 characters (e.g. "/a").
        const MIN_DIR_LEN = 2
        const out = []
        for (let i = 0; i < wins.length; i++) {
            const w = wins[i]
            const rec = root._winProcMap[w.pid]
            if (!rec) continue
            const cmd = rec.cmdline
            let matched = false
            if (lowerPath.length > 0 && cmd.indexOf(lowerPath) >= 0) matched = true
            else if (dir.length >= MIN_DIR_LEN && cmd.indexOf(dir) >= 0) matched = true
            else if (dir.length >= MIN_DIR_LEN && rec.cwd === dir) matched = true
            if (matched) out.push(w)
        }
        return out
    }

    function isPathRunning(path) {
        return root.runningWindowsForPath(path).length > 0
    }
}
