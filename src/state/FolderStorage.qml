import QtQuick

// Folder CRUD sub-object owned by CustomApps.
// Reads foldersRef/entriesRef; writes via injected callbacks.
QtObject {
    id: root

    property var foldersRef: []
    property var entriesRef: []
    property var writeFolders: function(f) {}
    property var writeEntries: function(e) {}
    property var suspendReads: function(fn) { fn() }
    property var onChanged: function() {}
    // Bound to CustomApps._suspendDerivedReads so appsInFolder can bail out.
    property bool suspendedReads: false

    readonly property var folderColorPalette: [
        "#ef5350", "#ff7043", "#ffb300", "#66bb6a",
        "#26a69a", "#42a5f5", "#7e57c2", "#ec407a"
    ]

    function _folderIndexOfId(id) {
        for (let i = 0; i < root.foldersRef.length; i++) {
            if (root.foldersRef[i].id === id) return i
        }
        return -1
    }

    function folderById(id) {
        const i = root._folderIndexOfId(id)
        return i >= 0 ? root.foldersRef[i] : null
    }

    function createFolder(name) {
        const trimmed = String(name || "").trim()
        if (trimmed.length === 0) return ""
        const id = "folder_" + Date.now() + "_" + Math.floor(Math.random() * 10000)
        const next = Array.from(root.foldersRef)
        next.push({ id: id, name: trimmed, icon: "folder", appIndices: [] })
        root.writeFolders(next)
        root.onChanged()
        Logger.logInfo("FOLDER", `Created folder "${trimmed}" (id: ${id})`)
        return id
    }

    function createDefaultFolder() {
        const base = "New folder"
        let name = base
        let counter = 1
        while (true) {
            let exists = false
            for (let i = 0; i < root.foldersRef.length; i++) {
                if (root.foldersRef[i].name === name) { exists = true; break }
            }
            if (!exists) break
            name = base + "(" + counter + ")"
            counter++
        }
        return root.createFolder(name)
    }

    function removeFolderAt(index) {
        if (index < 0 || index >= root.foldersRef.length) return false
        const folder = root.foldersRef[index]
        if (folder) Logger.logRemove("folder", folder.name || folder.id)
        const next = Array.from(root.foldersRef)
        next.splice(index, 1)
        root.writeFolders(next)
        root.onChanged()
        return true
    }

    function moveFolder(fromIdx, toIdx) {
        if (fromIdx < 0 || fromIdx >= root.foldersRef.length) return false
        if (toIdx < 0 || toIdx >= root.foldersRef.length) return false
        if (fromIdx === toIdx) return false
        const next = Array.from(root.foldersRef)
        const [item] = next.splice(fromIdx, 1)
        next.splice(toIdx, 0, item)
        root.writeFolders(next)
        root.onChanged()
        Logger.logInfo("FOLDER", `Moved folder from index ${fromIdx} to ${toIdx}`)
        return true
    }

    function renameFolder(folderId, newName) {
        const fi = root._folderIndexOfId(folderId)
        if (fi < 0) return false
        const trimmed = String(newName || "").trim()
        if (trimmed.length === 0) return false
        const oldName = root.foldersRef[fi].name
        const next = Array.from(root.foldersRef)
        const f = Object.assign({}, next[fi])
        f.name = trimmed
        next[fi] = f
        root.writeFolders(next)
        root.onChanged()
        Logger.logInfo("FOLDER", `Renamed folder "${oldName}" -> "${trimmed}" (id: ${folderId})`)
        return true
    }

    // Sets (or clears, with "") a folder's accent color.
    function setFolderColor(folderId, color) {
        const fi = root._folderIndexOfId(folderId)
        if (fi < 0) return false
        const next = Array.from(root.foldersRef)
        const f = Object.assign({}, next[fi])
        const c = String(color || "").trim()
        if (c.length > 0) f.color = c
        else delete f.color
        next[fi] = f
        root.writeFolders(next)
        root.onChanged()
        Logger.logInfo("FOLDER", `Set folder color: ${folderId} -> ${c || "default"}`)
        return true
    }

    function setFolderGpu(folderId, gpu) {
        const fi = root._folderIndexOfId(folderId)
        if (fi < 0) return false

        const nextFolders = Array.from(root.foldersRef)
        const f = Object.assign({}, nextFolders[fi])
        if (gpu === "dGPU" || gpu === "iGPU") {
            f.gpu = gpu
        } else {
            delete f.gpu
        }
        nextFolders[fi] = f

        root.writeFolders(nextFolders)
        root.onChanged()
        Logger.logInfo("FOLDER", `Set folder GPU: ${folderId} -> ${gpu || "default"}`)
        return true
    }

    function addAppToFolder(folderId, entryIndex) {
        if (entryIndex < 0 || entryIndex >= root.entriesRef.length) return false
        const nextFolders = Array.from(root.foldersRef)
        let changed = false
        let targetFolder = null
        for (let i = 0; i < nextFolders.length; i++) {
            const f = Object.assign({}, nextFolders[i])
            const appIndices = Array.from(f.appIndices || [])
            const pos = appIndices.indexOf(entryIndex)
            if (f.id === folderId) {
                if (pos < 0) {
                    appIndices.push(entryIndex)
                    changed = true
                }
                targetFolder = f
            } else if (pos >= 0) {
                appIndices.splice(pos, 1)
                changed = true
            }
            f.appIndices = appIndices
            nextFolders[i] = f
        }
        if (!changed) return false

        root.writeFolders(nextFolders)

        root.onChanged()
        Logger.logInfo("FOLDER", `Added app index ${entryIndex} to folder ${folderId}`)
        return true
    }

    function removeAppFromFolder(folderId, entryIndex) {
        const fi = root._folderIndexOfId(folderId)
        if (fi < 0) return false
        const next = Array.from(root.foldersRef)
        const f = Object.assign({}, next[fi])
        const appIndices = Array.from(f.appIndices || [])
        const pos = appIndices.indexOf(entryIndex)
        if (pos < 0) return false
        appIndices.splice(pos, 1)
        f.appIndices = appIndices
        next[fi] = f
        root.writeFolders(next)
        root.onChanged()
        Logger.logInfo("FOLDER", `Removed app index ${entryIndex} from folder ${folderId}`)
        return true
    }

    function moveAppInFolder(folderId, fromPos, toPos) {
        const fi = root._folderIndexOfId(folderId)
        if (fi < 0) return false
        const folder = root.foldersRef[fi]
        const appIndices = folder.appIndices || []
        if (fromPos < 0 || fromPos >= appIndices.length) return false
        if (toPos < 0 || toPos >= appIndices.length) return false
        if (fromPos === toPos) return false

        const newAppIndices = Array.from(appIndices)
        const [item] = newAppIndices.splice(fromPos, 1)
        newAppIndices.splice(toPos, 0, item)

        const nextFolders = Array.from(root.foldersRef)
        const f = Object.assign({}, nextFolders[fi])
        f.appIndices = newAppIndices
        nextFolders[fi] = f
        root.writeFolders(nextFolders)
        root.onChanged()
        return true
    }

    function reorderAppInFolder(folderId, newIndices) {
        const fi = root._folderIndexOfId(folderId)
        if (fi < 0) return false
        const nextFolders = Array.from(root.foldersRef)
        const f = Object.assign({}, nextFolders[fi])
        f.appIndices = Array.from(newIndices)
        nextFolders[fi] = f
        root.writeFolders(nextFolders)
        root.onChanged()
        return true
    }

    function appsInFolder(folderId) {
        if (root.suspendedReads) return []
        const fi = root._folderIndexOfId(folderId)
        if (fi < 0) return []
        const appIndices = root.foldersRef[fi].appIndices || []
        const out = []
        for (let i = 0; i < appIndices.length; i++) {
            const idx = appIndices[i]
            if (idx < 0 || idx >= root.entriesRef.length) continue
            const e = root.entriesRef[idx]
            out.push({
                name: e.name,
                path: e.path,
                icon: e.icon,
                gpu: e.gpu || root.foldersRef[fi].gpu,
                kind: e.kind,
                desktopId: e.desktopId,
                _originalIndex: idx
            })
        }
        return out
    }

    function folderPreviewIcons(folder, maxCount) {
        if (!folder) return []
        const indices = folder.appIndices || []
        const out = []
        const limit = Math.min(maxCount ?? 4, indices.length)
        for (let i = 0; i < limit; i++) {
            const idx = indices[i]
            if (idx < 0 || idx >= root.entriesRef.length) continue
            out.push(root.entriesRef[idx].icon || "")
        }
        return out
    }

    function folderGpuForApp(idx) {
        for (let i = 0; i < root.foldersRef.length; i++) {
            const f = root.foldersRef[i]
            if (f.gpu && (f.appIndices || []).indexOf(idx) >= 0) return f.gpu
        }
        return undefined
    }
}
