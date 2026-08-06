import QtQuick
import Quickshell
import Quickshell.Io
import qs.modules.common
import qs.modules.common.functions
import qs.modules.common.models
import qs.services

// Async icon extraction queue — owned by CustomApps.
// Must be Item (not QtObject) — QtObject has no default property, so
// Process/Timer children would fail to instantiate.
Item {
    id: root
    visible: false

    property string iconCacheDir: ""
    property string exeIconScript: ""
    // Callback: called when an icon is resolved for a target path.
    property var onIconResolved: function(targetPath, iconPath) {}

    property var _iconQueue: []
    property var _currentIconTask: null
    property var _siblingQueue: []
    property var _currentSiblingTask: null

    Process {
        id: iconExtractor
        stdout: StdioCollector { id: iconExtractorOut }
        onExited: (exitCode) => {
            const task = root._currentIconTask
            root._currentIconTask = null
            if (task && exitCode === 0) {
                root.onIconResolved(task.targetPath || task.exePath, task.outPath)
            }
            root._processIconQueue()
        }
    }

    Process {
        id: siblingExeFinder
        stdout: StdioCollector { id: siblingExeFinderOut }
        onExited: (exitCode) => {
            const task = root._currentSiblingTask
            root._currentSiblingTask = null
            if (task && exitCode === 0) {
                const found = String(siblingExeFinderOut.text || "").trim()
                if (found.length > 0) {
                    root.enqueueExeIcon(found, root._exeIconCachePath(found), task.scriptPath)
                }
            }
            root._processSiblingQueue()
        }
    }

    function _hashPath(path) {
        let h = 5381
        const s = String(path)
        for (let i = 0; i < s.length; i++) h = ((h << 5) + h + s.charCodeAt(i)) | 0
        return (h >>> 0).toString(16)
    }

    function _exeIconCachePath(exePath) {
        return root.iconCacheDir + "/" + root._hashPath(exePath) + ".png"
    }

    function _processIconQueue() {
        if (root._currentIconTask) return
        if (root._iconQueue.length === 0) return
        const task = root._iconQueue.shift()
        root._currentIconTask = task
        iconExtractor.command = ["bash", root.exeIconScript, task.exePath, task.outPath]
        iconExtractor.running = true
    }

    function enqueueExeIcon(exePath, outPath, targetPath) {
        root._iconQueue.push({ exePath, outPath, targetPath: targetPath || exePath })
        root._processIconQueue()
    }

    function _processSiblingQueue() {
        if (root._currentSiblingTask) return
        if (root._siblingQueue.length === 0) return
        const task = root._siblingQueue.shift()
        root._currentSiblingTask = task
        const script = 'p="$1"; d="$(dirname "$p")"; b="$(basename "$p")"; s="${b%.*}";' +
            ' if [ -f "$d/$s.exe" ]; then printf %s "$d/$s.exe"; exit 0; fi;' +
            ' find "$d" -maxdepth 1 -type f -iname "*.exe" 2>/dev/null | head -n1'
        siblingExeFinder.command = ["bash", "-c", script, "_", task.scriptPath]
        siblingExeFinder.running = true
    }

    function enqueueSiblingExeLookup(scriptPath) {
        root._siblingQueue.push({ scriptPath })
        root._processSiblingQueue()
    }

    function _iconExists(name) {
        try {
            if (typeof AppSearch !== "undefined" && AppSearch.iconExists) {
                return AppSearch.iconExists(name)
            }
        } catch (e) {}
        return false
    }

    function guessIconFor(path) {
        const basename = path.split('/').pop()
        const d = basename.lastIndexOf('.')
        const stem = (d > 0) ? basename.substring(0, d) : basename
        if (basename.toLowerCase().endsWith('.exe')) {
            if (root._iconExists(stem)) return stem
            const lower = stem.toLowerCase()
            if (root._iconExists(lower)) return lower
            return "wine"
        }
        const entry = DesktopEntries.byId(stem)
        if (entry) return entry.icon
        if (root._iconExists(stem)) return stem
        const lower = stem.toLowerCase()
        if (root._iconExists(lower)) return lower
        const kebab = lower.replace(/\s+/g, "-")
        if (root._iconExists(kebab)) return kebab
        return "application-x-executable"
    }

    function upgradeExeIcons(entries) {
        for (let i = 0; i < entries.length; i++) {
            const e = entries[i]
            if (!e || !e.path) continue
            if (!String(e.path).toLowerCase().endsWith('.exe')) continue
            if (e.icon && String(e.icon).startsWith('/')) continue
            root.enqueueExeIcon(e.path, root._exeIconCachePath(e.path))
        }
    }

    function upgradeScriptIcons(entries) {
        const next = Array.from(entries)
        let changed = false
        for (let i = 0; i < next.length; i++) {
            const e = next[i]
            if (!e || !e.path) continue
            if (e.kind === "desktop") continue
            if (String(e.path).toLowerCase().endsWith('.exe')) continue
            if (e.icon && String(e.icon).startsWith('/')) continue
            const conservative = root.guessIconFor(e.path)
            if (e.icon !== conservative) {
                next[i] = Object.assign({}, e, { icon: conservative })
                changed = true
            }
            if (conservative === "application-x-executable") {
                root.enqueueSiblingExeLookup(e.path)
            }
        }
        return changed ? next : null  // null = no changes needed
    }
}
