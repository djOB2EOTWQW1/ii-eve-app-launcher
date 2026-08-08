import QtQuick
import Quickshell.Io
import qs.modules.common
import qs.modules.common.functions
import qs.services

// App-entry storage sub-object owned by CustomApps.
// Handles add/remove/rename/reorder of entries and stable appId assignment.
QtObject {
    id: root

    property var entriesRef: []
    property var foldersRef: []
    property var writeEntries: function(e) {}
    property var writeFolders: function(f) {}
    property var suspendReads: function(fn) { fn() }
    property var onChanged: function() {}
    // Icon callbacks — delegated to AppIconQueue
    property var guessIconFor: function(path) { return "application-x-executable" }
    property var enqueueExeIcon: function(path, outPath) {}
    property var enqueueSiblingExeLookup: function(path) {}
    property var exeIconCachePath: function(path) { return "" }
    property var onRejected: function(reason) {}

    readonly property var binaryExtensions: [
        "appimage", "exe", "sh", "bash", "zsh", "fish",
        "bin", "run", "py", "pl", "rb", "lua", "js",
        "x86_64", "x86_32", "x86", "arm64", "aarch64",
        "love", "jar", "desktop"
    ]

    readonly property var binaryDirPrefixes: [
        "/usr/bin/", "/usr/local/bin/", "/usr/sbin/",
        "/bin/", "/sbin/", "/opt/"
    ]

    function _newAppId() {
        return "app_" + Date.now() + "_" + Math.floor(Math.random() * 100000)
    }

    function upgradeAppIds() {
        const next = Array.from(root.entriesRef)
        let changed = false
        for (let i = 0; i < next.length; i++) {
            if (!next[i].appId) {
                next[i] = Object.assign({}, next[i], { appId: root._newAppId() })
                changed = true
            }
        }
        if (changed) { root.writeEntries(next); root.onChanged() }
    }

    function indexOfPath(path) {
        const trimmed = FileUtils.trimFileProtocol(path)
        const entries = root.entriesRef
        for (let i = 0; i < entries.length; i++) {
            if (entries[i].path === trimmed) return i
        }
        return -1
    }

    readonly property var nonBinaryExtensions: [
        "txt", "md", "json", "xml", "html", "css", "png", "jpg", "jpeg",
        "gif", "svg", "webp", "pdf", "zip", "tar", "gz", "xz", "7z", "rar",
        "mp3", "flac", "wav", "ogg", "mp4", "mkv", "avi", "webm", "iso"
    ]

    function isLikelyBinary(path) {
        if (!path) return false
        const s = String(path)
        const basename = s.split('/').pop()
        if (basename.length === 0) return false
        const dot = basename.lastIndexOf('.')
        if (dot === 0) return false
        if (dot < 0) return true
        const ext = basename.substring(dot + 1).toLowerCase()
        for (let i = 0; i < root.nonBinaryExtensions.length; i++) {
            if (root.nonBinaryExtensions[i] === ext) return false
        }
        for (let i = 0; i < root.binaryExtensions.length; i++) {
            if (root.binaryExtensions[i] === ext) return true
        }
        return true
    }

    function addApp(filePath) {
        const path = FileUtils.trimFileProtocol(filePath)
        if (!path || path.length === 0) return false
        if (root.indexOfPath(path) !== -1) return true
        if (path.toLowerCase().endsWith('.desktop')) return root._addDesktopFromFile(path)
        if (!root.isLikelyBinary(path)) {
            root.onRejected(path)
            return false
        }
        const basename = path.split('/').pop()
        const d = basename.lastIndexOf('.')
        const name = (d > 0) ? basename.substring(0, d) : basename
        const icon = root.guessIconFor(path)
        const next = Array.from(root.entriesRef)
        next.push({ appId: root._newAppId(), name: name, path: path, icon: icon })
        root.writeEntries(next)
        root.onChanged()
        if (path.toLowerCase().endsWith('.exe')) {
            root.enqueueExeIcon(path, root.exeIconCachePath(path))
        } else if (icon === "application-x-executable") {
            root.enqueueSiblingExeLookup(path)
        }
        return true
    }

    function addDesktopApp(target) {
        if (!target) return false
        let de = null
        let id = ""

        if (typeof target === "string") {
            id = String(target || "").trim()
            if (id.length === 0) return false
            de = DesktopEntries.byId(id)
            if (!de && DesktopEntries.heuristicLookup) de = DesktopEntries.heuristicLookup(id)
            const stem = id.toLowerCase().endsWith('.desktop') ? id.substring(0, id.length - 8) : id
            if (!de) de = DesktopEntries.byId(stem)
            if (!de && DesktopEntries.heuristicLookup) de = DesktopEntries.heuristicLookup(stem)
        } else if (typeof target === "object") {
            de = target
            id = String(de.id || de.name || "").trim()
            if (id.length === 0) return false
        } else {
            return false
        }

        const finalId = (de && de.id) ? de.id : id
        const path = "desktop://" + finalId
        if (root.indexOfPath(path) !== -1) return true

        const next = Array.from(root.entriesRef)
        next.push({
            appId: root._newAppId(),
            name: (de && de.name) ? de.name : finalId,
            path: path,
            icon: (de && de.icon) ? de.icon : "application-x-executable",
            kind: "desktop",
            desktopId: finalId
        })
        root.writeEntries(next)
        root.onChanged()
        return true
    }

    function _addDesktopFromFile(path) {
        const base = String(path).split('/').pop()
        const stem = base.toLowerCase().endsWith('.desktop')
            ? base.substring(0, base.length - 8) : base
        let de = DesktopEntries.byId(stem)
        if (!de && DesktopEntries.heuristicLookup) de = DesktopEntries.heuristicLookup(stem)
        if (de && de.id) return root.addDesktopApp(de.id)
        const next = Array.from(root.entriesRef)
        next.push({
            appId: root._newAppId(),
            name: stem,
            path: path,
            icon: "application-x-executable",
            kind: "desktop",
            desktopId: ""
        })
        root.writeEntries(next)
        root.onChanged()
        return true
    }

    function removeAppAt(index) {
        const entries = root.entriesRef
        if (index < 0 || index >= entries.length) return false
        const nextEntries = Array.from(entries)
        nextEntries.splice(index, 1)
        const nextFolders = Array.from(root.foldersRef)
        for (let i = 0; i < nextFolders.length; i++) {
            const f = Object.assign({}, nextFolders[i])
            const appIndices = Array.from(f.appIndices || [])
            const patched = []
            for (let j = 0; j < appIndices.length; j++) {
                const v = appIndices[j]
                if (v === index) continue
                patched.push(v > index ? v - 1 : v)
            }
            f.appIndices = patched
            nextFolders[i] = f
        }
        root.suspendReads(function() {
            root.writeEntries(nextEntries)
            root.writeFolders(nextFolders)
        })
        root.onChanged()
        return true
    }

    function renameAppAt(index, newName) {
        const entries = root.entriesRef
        if (index < 0 || index >= entries.length) return false
        const trimmed = String(newName || "").trim()
        if (trimmed.length === 0) return false
        const next = Array.from(entries)
        next[index] = Object.assign({}, next[index], { name: trimmed })
        root.writeEntries(next)
        root.onChanged()
        return true
    }

    function setEntryGpu(index, gpu) {
        const entries = root.entriesRef
        if (index < 0 || index >= entries.length) return false
        const next = Array.from(entries)
        const e = Object.assign({}, next[index])
        if (gpu === "dGPU" || gpu === "iGPU") e.gpu = gpu
        else delete e.gpu
        next[index] = e
        root.writeEntries(next)
        root.onChanged()
        return true
    }

    function moveAppInEntries(fromIdx, toIdx) {
        const entries = root.entriesRef
        if (fromIdx < 0 || fromIdx >= entries.length) return false
        if (toIdx < 0 || toIdx >= entries.length) return false
        if (fromIdx === toIdx) return false
        if (root._isEntryInAnyFolder(fromIdx)) return false
        const nextEntries = Array.from(entries)
        const [item] = nextEntries.splice(fromIdx, 1)
        nextEntries.splice(toIdx, 0, item)
        const lo = Math.min(fromIdx, toIdx)
        const hi = Math.max(fromIdx, toIdx)
        const dir = (fromIdx < toIdx) ? -1 : +1
        const nextFolders = Array.from(root.foldersRef)
        for (let i = 0; i < nextFolders.length; i++) {
            const f = Object.assign({}, nextFolders[i])
            const arr = Array.from(f.appIndices || [])
            for (let j = 0; j < arr.length; j++) {
                const v = arr[j]
                if (v >= lo && v <= hi) arr[j] = v + dir
            }
            f.appIndices = arr
            nextFolders[i] = f
        }
        root.writeEntries(nextEntries)
        root.writeFolders(nextFolders)
        root.onChanged()
        return true
    }

    function _buildFolderMemberSet() {
        const inFolder = new Set()
        const folders = root.foldersRef
        for (let i = 0; i < folders.length; i++) {
            const indices = folders[i].appIndices || []
            for (let j = 0; j < indices.length; j++) inFolder.add(indices[j])
        }
        return inFolder
    }

    function _isEntryInAnyFolder(entryIndex) {
        return root._buildFolderMemberSet().has(entryIndex)
    }

    function rootEntriesList() {
        const inFolder = root._buildFolderMemberSet()
        const entries = root.entriesRef
        const out = []
        for (let i = 0; i < entries.length; i++) {
            if (inFolder.has(i)) continue
            const e = entries[i]
            out.push({
                name: e.name, path: e.path, icon: e.icon,
                gpu: e.gpu, kind: e.kind, desktopId: e.desktopId,
                _originalIndex: i
            })
        }
        return out
    }
}
