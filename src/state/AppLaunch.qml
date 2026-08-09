import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import qs.modules.common
import qs.services

// Launch routing sub-object owned by CustomApps.
QtObject {
    id: root

    // Injected by owner.
    property bool winePresent: false
    property bool portprotonPresent: false
    property bool gtkLaunchPresent: false
    property var perAppMapRef: ({})
    // Callback so AppLaunch can trigger stats recording without a circular ref.
    property var onLaunched: function(path) {}
    // Callback to resolve running windows (for activate).
    property var runningWindowsFor: function(path) { return [] }

    function shellQuote(s) {
        return "'" + String(s).replace(/'/g, "'\\''") + "'"
    }

    function buildLaunchPrefix(path) {
        const lp = LauncherPersist?.launchParams
        if (!lp) return ""
        const entry = root.perAppMapRef[path] || null
        const useDefaults = entry ? entry.useDefaults !== false : true
        const local = entry ? String(entry.params || "").trim() : ""
        let defaults = ""
        if (useDefaults) {
            const segs = []
            if (lp.defaultsMangohud) {
                const cfg = String(lp.defaultsMangohudConfig || "").trim()
                if (lp.defaultsUseMangohudConfig && cfg.length > 0) {
                    segs.push("MANGOHUD_CONFIG='" + cfg.replace(/'/g, "'\\''") + "'")
                }
                segs.push("mangohud")
            }
            if (lp.defaultsGamemoderun) segs.push("gamemoderun")
            const extra = String(lp.defaultsExtra || "").trim()
            if (extra.length > 0) segs.push(extra)
            defaults = segs.join(" ")
        }
        return [defaults, local].filter(s => s.length > 0).join(" ")
    }

    function launch(entry) {
        if (!entry || !entry.path) return
        Logger.logLaunch(entry.name || entry.path, entry.path, entry.gpu, "")
        const useDGpu = entry.gpu === "dGPU" && GpuInfo.hybrid
        const envList = useDGpu ? GpuInfo.dGpuEnv : []
        const envPrefix = envList.length > 0 ? ["env", ...envList] : []
        const path = entry.path
        const lower = path.toLowerCase()

        if (entry.kind === "desktop" || lower.endsWith('.desktop')) {
            let targetId = entry.desktopId || ""
            if (!targetId && lower.startsWith("desktop://")) {
                targetId = path.substring(10)
            } else if (!targetId && lower.endsWith(".desktop")) {
                targetId = path.split('/').pop()
            }

            let de = null
            if (targetId) {
                const stem = targetId.toLowerCase().endsWith('.desktop') ? targetId.substring(0, targetId.length - 8) : targetId
                const withExt = stem + ".desktop"
                de = DesktopEntries.byId(targetId)
                if (!de) de = DesktopEntries.byId(withExt)
                if (!de) de = DesktopEntries.byId(stem)
                if (!de && DesktopEntries.heuristicLookup) de = DesktopEntries.heuristicLookup(targetId)
                if (!de && DesktopEntries.heuristicLookup) de = DesktopEntries.heuristicLookup(withExt)
                if (!de && DesktopEntries.heuristicLookup) de = DesktopEntries.heuristicLookup(stem)

                if (!de && DesktopEntries.applications?.values) {
                    const all = DesktopEntries.applications.values
                    for (let i = 0; i < all.length; i++) {
                        const e = all[i]
                        if (!e) continue
                        if (e.id === targetId || e.id === withExt || e.id === stem || e.name === targetId || e.name === stem) { de = e; break }
                        if (e.fileName && (e.fileName.endsWith("/" + withExt) || e.fileName.endsWith("/" + targetId))) { de = e; break }
                    }
                }
            }

            const launchId = (de && de.id) ? de.id : targetId

            if (useDGpu && root.gtkLaunchPresent && launchId) {
                Quickshell.execDetached({ command: [...envPrefix, "gtk-launch", launchId] })
                root.onLaunched(path)
                return
            }
            if (de) {
                de.execute()
                root.onLaunched(path)
                return
            }
            if (path.startsWith("/") || path.startsWith("file://")) {
                const realPath = FileUtils.trimFileProtocol(path)
                Quickshell.execDetached({
                    command: [...envPrefix, "bash", "-c",
                        "EXEC=$(awk '/^Exec=/ { sub(/^Exec=/, \"\"); gsub(/%[A-Za-z]/, \"\"); print; exit }' \"$1\"); eval \"exec $EXEC\"",
                        "_", realPath]
                })
                root.onLaunched(path)
                return
            }
            if (launchId && root.gtkLaunchPresent) {
                Quickshell.execDetached({ command: [...envPrefix, "gtk-launch", launchId] })
                root.onLaunched(path)
                return
            }
            console.warn("[CustomApps] cannot launch desktop entry:", path)
            return
        }

        if (lower.endsWith('.exe')) {
            if (root.portprotonPresent) {
                Quickshell.execDetached({ command: [...envPrefix, "portproton", "--launch", path] })
                root.onLaunched(path)
                return
            }
            if (root.winePresent) {
                Quickshell.execDetached({ command: [...envPrefix, "wine", path] })
                root.onLaunched(path)
                return
            }
            console.warn("[CustomApps] cannot launch .exe:", path)
            return
        }

        const prefix = root.buildLaunchPrefix(path)
        const quoted = root.shellQuote(path)
        const dir = root.shellQuote(path.substring(0, path.lastIndexOf('/')) || '/')
        const cmdBody = "exec env " + (prefix.length > 0 ? prefix + " " : "") + quoted
        Quickshell.execDetached({
            command: [...envPrefix, "bash", "-c",
                "chmod +x " + quoted + " 2>/dev/null; cd " + dir + " 2>/dev/null; " + cmdBody]
        })
        root.onLaunched(path)
    }

    function activate(entry) {
        if (!entry || !entry.path) return
        const wins = root.runningWindowsFor(entry.path)
        if (wins.length > 0) {
            Hyprland.dispatch('hl.dsp.focus({window = "address:' + wins[0].address + '"})')
            root.onLaunched(entry.path)
            return
        }
        root.launch(entry)
    }
}
