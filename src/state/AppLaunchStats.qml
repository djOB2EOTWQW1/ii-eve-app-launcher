import QtQuick

// Launch statistics sub-object owned by CustomApps.
// Reads/writes LauncherPersist.launchStatsJson.
// `entriesRef` must be set to the CustomApps entries list for recentApps/frequentApps.
QtObject {
    id: root

    // Injected by owner — avoids a circular singleton dependency.
    property var entriesRef: []

    readonly property var launchStatsMap: {
        const al = LauncherPersist
        if (!al) return ({})
        try { return JSON.parse(al.launchStatsJson || "{}") } catch (e) { return ({}) }
    }

    function _write(map) {
        const al = LauncherPersist
        if (!al) return
        al.launchStatsJson = JSON.stringify(map)
    }

    function recordLaunch(path) {
        if (!path) return
        const now = Date.now()
        const map = Object.assign({}, root.launchStatsMap)
        const cur = map[path] || { count: 0, last: 0 }
        map[path] = { count: (cur.count || 0) + 1, last: now, first: cur.first || now }
        root._write(map)
    }

    function touchLast(path) {
        if (!path) return
        const now = Date.now()
        const map = Object.assign({}, root.launchStatsMap)
        const cur = map[path] || { count: 0, last: 0 }
        map[path] = { count: cur.count || 0, last: now, first: cur.first || now }
        root._write(map)
    }

    readonly property int totalLaunches: {
        const map = root.launchStatsMap
        let total = 0
        for (const k in map) total += (map[k]?.count || 0)
        return total
    }

    readonly property double firstLaunchTime: {
        const map = root.launchStatsMap
        let min = 0
        for (const k in map) {
            const f = map[k]?.first || 0
            if (f > 0 && (min === 0 || f < min)) min = f
        }
        return min
    }

    function _statsEntriesList() {
        const map = root.launchStatsMap
        const entries = root.entriesRef
        const out = []
        for (let i = 0; i < entries.length; i++) {
            const e = entries[i]
            if (!e || !e.path) continue
            const st = map[e.path]
            if (!st) continue
            out.push({ name: e.name, path: e.path, icon: e.icon, gpu: (e.gpu || CustomApps.folderGpuForApp(i)),
                kind: e.kind, desktopId: e.desktopId, _originalIndex: i,
                _count: st.count || 0, _last: st.last || 0 })
        }
        return out
    }

    readonly property var recentApps: {
        root.entriesRef; root.launchStatsMap
        const arr = root._statsEntriesList()
        arr.sort((a, b) => (b._last - a._last) || a.name.localeCompare(b.name))
        return arr.slice(0, 12)
    }

    readonly property var frequentApps: {
        root.entriesRef; root.launchStatsMap
        const arr = root._statsEntriesList()
        arr.sort((a, b) => (b._count - a._count) || a.name.localeCompare(b.name))
        return arr.slice(0, 12)
    }

    function topApps(n) {
        const arr = root._statsEntriesList()
        arr.sort((a, b) => (b._count - a._count) || a.name.localeCompare(b.name))
        return arr.slice(0, n ?? 5)
    }
}
