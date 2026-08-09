pragma Singleton
pragma ComponentBehavior: Bound

import qs.modules.common
import qs.modules.common.functions
import qs.services
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland

/**
 * Stores user-added binaries/applications (native, .AppImage, .exe, ...) in a
 * dedicated JSON file at ~/.local/state/quickshell/user/customApps.json.
 * Handles launch routing: .exe goes through portproton (preferred) or wine,
 * everything else is exec'd directly.
 */
Singleton {
    id: root

    // Same location ii-eve's shell used (Directories.state exists on both shells), so
    // existing custom apps carry over and it works on shells lacking customAppsPath.
    property string filePath: FileUtils.trimFileProtocol(`${Directories.state}/user/customApps.json`)
    property string iconCacheDir: FileUtils.trimFileProtocol(`${Directories.cache}/customApps/icons`)
    // Bundled script, resolved relative to this file — not the host shell's scripts dir.
    property string exeIconScript: FileUtils.trimFileProtocol(Qt.resolvedUrl("../scripts/icons/extract-exe-icon-venv.sh"))
    property alias entries: customAppsAdapter.entries
    property alias dirs: customAppsAdapter.dirs
    property alias folders: customAppsAdapter.folders
    property bool ready: false
    // Set to true while a multi-write transaction is in flight (e.g.
    // removeAppAt, which has to update entries and folders together).
    // Folder-derived readers should bail out quickly during the window.
    property bool _suspendDerivedReads: false

    property bool winePresent: false
    property bool portprotonPresent: false
    // Used to launch .desktop apps under a dGPU env prefix (execute() can't
    // inject env vars). Absence falls back to DesktopEntry.execute().
    property bool gtkLaunchPresent: false

    property int _changeCount: 0
    onChanged: root._changeCount++

    signal changed()
    signal addRejected(string reason)

    Process {
        id: wineCheck
        running: true
        command: ["bash", "-c", "command -v wine"]
        onExited: (exitCode, exitStatus) => {
            root.winePresent = (exitCode === 0)
        }
    }

    Process {
        id: portprotonCheck
        running: true
        command: ["bash", "-c", "command -v portproton"]
        onExited: (exitCode, exitStatus) => {
            root.portprotonPresent = (exitCode === 0)
        }
    }

    Process {
        id: gtkLaunchCheck
        running: true
        command: ["bash", "-c", "command -v gtk-launch"]
        onExited: (exitCode, exitStatus) => {
            root.gtkLaunchPresent = (exitCode === 0)
        }
    }

    function updateDependencies() {
        wineCheck.running = true
        portprotonCheck.running = true
        gtkLaunchCheck.running = true
    }

    Process {
        running: true
        command: ["mkdir", "-p", root.iconCacheDir]
    }

    // --- Icon extraction queue (delegated to AppIconQueue sub-object) ----------
    AppIconQueue {
        id: iconQueue
        iconCacheDir: root.iconCacheDir
        exeIconScript: root.exeIconScript
        onIconResolved: function(targetPath, iconPath) {
            root._applyExtractedIcon(targetPath, iconPath)
        }
    }

    // Forwarding stubs — keep the public API of CustomApps unchanged.
    function guessIconFor(path) { return iconQueue.guessIconFor(path) }
    function _enqueueExeIcon(p, o, t) { iconQueue.enqueueExeIcon(p, o, t) }
    function _enqueueSiblingExeLookup(p) { iconQueue.enqueueSiblingExeLookup(p) }
    function _exeIconCachePath(p) { return iconQueue._exeIconCachePath(p) }

    // --- App-entry storage (delegated to AppStorage sub-object) ---------------
    AppStorage {
        id: appStorage
        entriesRef: root.entries
        foldersRef: root.folders
        writeEntries: function(e) { customAppsAdapter.entries = e }
        writeFolders: function(f) { customAppsAdapter.folders = f }
        suspendReads: function(fn) {
            root._suspendDerivedReads = true
            try { fn() } finally { root._suspendDerivedReads = false }
        }
        onChanged: function() { root.changed() }
        guessIconFor: function(p) { return iconQueue.guessIconFor(p) }
        enqueueExeIcon: function(p, o) { iconQueue.enqueueExeIcon(p, o) }
        enqueueSiblingExeLookup: function(p) { iconQueue.enqueueSiblingExeLookup(p) }
        exeIconCachePath: function(p) { return iconQueue._exeIconCachePath(p) }
        onRejected: function(reason) { root.addRejected(reason) }
    }

    function _applyExtractedIcon(targetPath, iconPath) {
        const idx = root.indexOfPath(targetPath)
        if (idx < 0) return
        const next = Array.from(root.entries)
        const updated = Object.assign({}, next[idx])
        updated.icon = iconPath
        next[idx] = updated
        customAppsAdapter.entries = next
        root.changed()
    }

    onReadyChanged: if (root.ready) {
        appStorage.upgradeAppIds()
        iconQueue.upgradeExeIcons(root.entries)
        const upgraded = iconQueue.upgradeScriptIcons(root.entries)
        if (upgraded) { customAppsAdapter.entries = upgraded; root.changed() }
    }

    // Forwarding stubs — app-entry storage delegated to AppStorage.
    function indexOfPath(p) { return appStorage.indexOfPath(p) }
    function isLikelyBinary(p) { return appStorage.isLikelyBinary(p) }
    function addApp(p) { return appStorage.addApp(p) }
    function addApps(pathsStr) { return appStorage.addApps(pathsStr) }
    function addDesktopApp(id) { return appStorage.addDesktopApp(id) }
    function addDesktopApps(idsStr) { return appStorage.addDesktopApps(idsStr) }
    function importAllSystemApps() { return appStorage.importAllSystemApps() }

    Component {
        id: dirImportProcess
        Process {
            id: processInst
            property string targetDir: ""
            command: ["bash", "-c", `find "${targetDir}" -maxdepth 1 -type f`]
            stdout: StdioCollector { id: importOut }
            onExited: (exitCode, exitStatus) => {
                if (exitCode === 0 && importOut.text) {
                    const lines = String(importOut.text).split('\n')
                    for (let i = 0; i < lines.length; i++) {
                        const path = lines[i].trim()
                        if (path.length > 0) {
                            appStorage.addApp(path)
                        }
                    }
                }
                processInst.destroy()
            }
        }
    }

    function importDirToGrid(dirPath) {
        let trimmed = FileUtils.trimFileProtocol(dirPath)
        try { trimmed = decodeURIComponent(trimmed) } catch (e) {}
        if (!trimmed) return
        
        if (trimmed.startsWith("~/")) {
            trimmed = Directories.home + trimmed.substring(1)
        }
        
        const p = dirImportProcess.createObject(root, { targetDir: trimmed })
        p.running = true
    }

    function indexOfDir(dirPath) {
        const trimmed = FileUtils.trimFileProtocol(dirPath)
        for (let i = 0; i < root.dirs.length; i++) {
            if (root.dirs[i] === trimmed) return i
        }
        return -1
    }

    function addDir(dirPath) {
        const path = FileUtils.trimFileProtocol(dirPath)
        if (!path || path.length === 0) return false
        if (root.indexOfDir(path) !== -1) return false
        const next = Array.from(root.dirs)
        next.push(path)
        customAppsAdapter.dirs = next
        return true
    }

    function removeDirAt(index) {
        if (index < 0 || index >= root.dirs.length) return false
        const next = Array.from(root.dirs)
        next.splice(index, 1)
        customAppsAdapter.dirs = next
        return true
    }

    function removeAppAt(i) { return appStorage.removeAppAt(i) }
    function renameAppAt(i, n) { return appStorage.renameAppAt(i, n) }
    function setEntryGpu(i, g) { return appStorage.setEntryGpu(i, g) }
    function moveAppInEntries(f, t) { return appStorage.moveAppInEntries(f, t) }
    readonly property var rootEntries: {
        root._changeCount; root.entries; root.folders
        if (root._suspendDerivedReads) return []
        return appStorage.rootEntriesList()
    }

    // Cached parse of LauncherPersist.launchParams.perAppJson.
    // Re-evaluates only when the JSON source string changes, so callers (this
    // service's launch path and the settings UI) can index it as a plain object.
    readonly property var perAppMap: {
        const lp = LauncherPersist?.launchParams
        if (!lp) return ({})
        try { return JSON.parse(lp.perAppJson || "{}") } catch (e) { return ({}) }
    }

    // --- Launch statistics (delegated to AppLaunchStats sub-object) ----------
    AppLaunchStats {
        id: stats
        entriesRef: root.entries
    }

    // Forwarding aliases — keep the public API of CustomApps unchanged so
    // all UI callers continue to work without modification.
    readonly property var launchStatsMap: stats.launchStatsMap
    readonly property int totalLaunches: stats.totalLaunches
    readonly property double firstLaunchTime: stats.firstLaunchTime
    readonly property var recentApps: stats.recentApps
    readonly property var frequentApps: stats.frequentApps
    function topApps(n) { return stats.topApps(n) }
    function _recordLaunch(path) { stats.recordLaunch(path) }
    function _touchLast(path) { stats.touchLast(path) }

    // --- Running detection (delegated to AppRunDetect sub-object) --------------
    AppRunDetect {
        id: runDetect
        entriesRef: root.entries
        perAppMapRef: root.perAppMap
    }

    // Forwarding aliases — keep the public API of CustomApps unchanged so
    // all UI callers continue to work without modification.
    function runningWindowsForPath(path) { return runDetect.runningWindowsForPath(path) }
    function isPathRunning(path) { return runDetect.isPathRunning(path) }

    // --- Launch routing (delegated to AppLaunch sub-object) -------------------
    AppLaunch {
        id: launcher
        winePresent: root.winePresent
        portprotonPresent: root.portprotonPresent
        gtkLaunchPresent: root.gtkLaunchPresent
        perAppMapRef: root.perAppMap
        onLaunched: function(path) { stats.recordLaunch(path) }
        runningWindowsFor: function(path) { return runDetect.runningWindowsForPath(path) }
    }

    // Forwarding stubs — keep the public API of CustomApps unchanged so
    // all UI callers continue to work without modification.
    function launch(entry) { launcher.launch(entry) }
    function activate(entry) { launcher.activate(entry) }
    function shellQuote(s) { return launcher.shellQuote(s) }
    function _buildLaunchPrefix(path) { return launcher.buildLaunchPrefix(path) }

    // --- Folder management (delegated to FolderStorage sub-object) ------------
    FolderStorage {
        id: folderStorage
        foldersRef: root.folders
        entriesRef: root.entries
        suspendedReads: root._suspendDerivedReads
        writeFolders: function(f) { customAppsAdapter.folders = f }
        writeEntries: function(e) { customAppsAdapter.entries = e }
        suspendReads: function(fn) {
            root._suspendDerivedReads = true
            try { fn() } finally { root._suspendDerivedReads = false }
        }
        onChanged: function() { root.changed() }
    }

    // Forwarding stubs — keep the public API of CustomApps unchanged.
    function _folderIndexOfId(id) { return folderStorage._folderIndexOfId(id) }
    function folderById(id) { return folderStorage.folderById(id) }
    function createFolder(name) { return folderStorage.createFolder(name) }
    function createDefaultFolder() { return folderStorage.createDefaultFolder() }
    function removeFolderAt(index) { return folderStorage.removeFolderAt(index) }
    function moveFolder(from, to) { return folderStorage.moveFolder(from, to) }
    function renameFolder(id, name) { return folderStorage.renameFolder(id, name) }
    function setFolderColor(id, c) { return folderStorage.setFolderColor(id, c) }
    function setFolderGpu(id, gpu) { return folderStorage.setFolderGpu(id, gpu) }
    function addAppToFolder(id, idx) { return folderStorage.addAppToFolder(id, idx) }
    function removeAppFromFolder(id, idx) { return folderStorage.removeAppFromFolder(id, idx) }
    function moveAppInFolder(id, from, to) { return folderStorage.moveAppInFolder(id, from, to) }
    function reorderAppInFolder(id, idxs) { return folderStorage.reorderAppInFolder(id, idxs) }
    function appsInFolder(id) { return folderStorage.appsInFolder(id) }
    function folderPreviewIcons(folder, max) { return folderStorage.folderPreviewIcons(folder, max) }
    function folderGpuForApp(idx) { return folderStorage.folderGpuForApp(idx) }
    readonly property var folderColorPalette: folderStorage.folderColorPalette

    Timer { id: writeTimer; interval: 100; repeat: false; onTriggered: fileView.writeAdapter() }
    Timer { id: reloadTimer; interval: 100; repeat: false; onTriggered: fileView.reload() }

    FileView {
        id: fileView
        path: root.filePath
        watchChanges: true
        onFileChanged: reloadTimer.restart()
        onAdapterUpdated: writeTimer.restart()
        onLoaded: root.ready = true
        onLoadFailed: error => {
            if (error == FileViewError.FileNotFound) writeTimer.restart()
        }

        adapter: JsonAdapter {
            id: customAppsAdapter
            property list<var> entries: []
            property list<string> dirs: []
            property list<var> folders: []
        }
    }
}
