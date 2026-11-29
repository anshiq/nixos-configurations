// Game mode: one switch that frees CPU and RAM for gaming, through the
// `game-mode` desktop command (desktop/scripts/game-mode.sh). Turning it on
// asks for the password once (pkexec + polkit agent) for the root half: CPU
// governor and maintenance timers (the GPU stays on auto: forcing "high"
// hung this Raven APU). Then Docker containers + the
// rootless daemon, a few background services and Hyprland animations are
// stopped, and any apps ticked below are frozen. Off restores exactly that.
//
// The app ticks reset every time the page opens: nothing is frozen unless
// picked for this session. No polling: state is re-read on open, after an
// action and on Refresh.
import QtQuick
import QtQuick.Layouts
import Quickshell
import ".."
import "ServicesModel.js" as Fmt

Page {
    id: page
    title: "Game mode"
    subtitle: {
        if (!loaded)
            return "Loading…";
        if (busy)
            return busyVerb === "on" ? "Turning on…" : "Restoring…";
        if (status.user)
            return "On since " + sinceText;
        if (status.system)
            return "Partly on: CPU governor and system timers not restored yet";
        return "Off";
    }

    property bool loaded: false
    property bool busy: false
    property string busyVerb: ""
    property var status: ({})
    property var preview: null
    property var picked: ({})
    property string errorMessage: ""
    property string statusMessage: ""

    readonly property bool isOn: !!status.on
    readonly property string sinceText: status.since ? Qt.formatTime(new Date(status.since), "hh:mm") : ""
    readonly property var pickedUnits: Object.keys(picked).filter(u => picked[u])
    readonly property real freeable: {
        if (!preview)
            return 0;
        let n = preview.docker.memory || 0;
        for (const s of preview.services)
            n += s.memory || 0;
        for (const a of preview.apps)
            if (picked[a.unit])
                n += a.memory || 0;
        return n;
    }

    function refresh() {
        statusCmd.run(["timeout", "15", "game-mode", "status", "--json"]);
    }

    function turn(on) {
        if (busy)
            return;
        page.errorMessage = "";
        page.statusMessage = "";
        page.busy = true;
        page.busyVerb = on ? "on" : "off";
        let args = ["timeout", "600", "game-mode", on ? "on" : "off"];
        if (on)
            for (const u of pickedUnits)
                args = args.concat(["--freeze", u]);
        action.run(args);
    }

    function togglePick(unit) {
        const p = Object.assign({}, picked);
        p[unit] = !p[unit];
        picked = p;
    }

    // Only the game-mode lines from stderr, without the "game-mode: " prefix.
    function messages(text) {
        return String(text || "").split("\n").map(l => l.replace(/^game-mode(-system)?: /, "").trim()).filter(l => l !== "").join("\n");
    }

    Component.onCompleted: refresh()
    onVisibleChanged: if (visible && !busy)
        refresh()

    // ---- plumbing ---------------------------------------------------------

    Cmd {
        id: statusCmd
        onFinished: (code, out, err) => {
            if (code === 127) {
                page.errorMessage = "The game-mode command is not installed yet. Run nixos-rebuild switch.";
                page.loaded = true;
                return;
            }
            try {
                page.status = JSON.parse(out);
            } catch (e) {
                page.errorMessage = Fmt.clip(err || "Could not read the game mode state.", 300);
            }
            page.loaded = true;
            if (!page.status.on)
                previewCmd.run(["timeout", "20", "game-mode", "preview", "--json"]);
        }
    }

    Cmd {
        id: previewCmd
        onFinished: (code, out) => {
            try {
                page.preview = code === 0 ? JSON.parse(out) : null;
            } catch (e) {
                page.preview = null;
            }
        }
    }

    Cmd {
        id: action
        onFinished: (code, out, err) => {
            const msg = page.messages(err);
            if (code === 0) {
                page.statusMessage = page.busyVerb === "on" ? "Game mode is on." : "Everything is back the way it was.";
                if (msg !== "")
                    page.statusMessage += "\n" + msg;
                clearStatus.restart();
                page.picked = ({});
            } else if (code === 124) {
                page.errorMessage = "game-mode timed out. Run `game-mode status` in a terminal to see where it stopped.";
            } else {
                page.errorMessage = msg !== "" ? Fmt.clip(msg, 600) : `game-mode ${page.busyVerb} failed (exit ${code}).`;
            }
            page.busy = false;
            page.busyVerb = "";
            page.refresh();
        }
    }

    Timer {
        id: clearStatus
        interval: 6000
        onTriggered: page.statusMessage = ""
    }

    // ---- UI ---------------------------------------------------------------

    headerTrailing: [
        Btn {
            text: "Refresh"
            icon: Icons.refresh
            enabled: !page.busy
            busy: statusCmd.running || previewCmd.running
            onClicked: page.refresh()
        }
    ]

    Banner {
        text: page.statusMessage
        kind: "info"
    }
    Banner {
        text: page.errorMessage
        kind: "error"
    }
    Banner {
        text: page.preview && !page.preview.pkexec ? "pkexec is not installed yet, so game mode cannot get root. Run nixos-rebuild switch (desktop/game-mode.nix enables it)." : ""
        kind: "error"
    }

    Card {
        SettingRow {
            first: true
            icon: Icons.gamepad
            iconColor: page.isOn ? Theme.accent : Theme.foreground
            title: "Game mode"
            subtitle: {
                if (page.busy)
                    return page.busyVerb === "on" ? "Enter your password in the dialog, then Docker and background services are stopped…" : "Starting Docker containers and services again…";
                if (page.status.user) {
                    const parts = [];
                    const c = (page.status.containers || []).length;
                    if (c > 0)
                        parts.push(`${c} container${c === 1 ? "" : "s"} stopped`);
                    const s = (page.status.services || []).length;
                    if (s > 0)
                        parts.push(`${s} service${s === 1 ? "" : "s"} stopped`);
                    const f = (page.status.frozen || []).length;
                    if (f > 0)
                        parts.push(`${f} app${f === 1 ? "" : "s"} frozen`);
                    parts.push(page.status.system ? "performance CPU" : "CPU unchanged");
                    return parts.join("  ·  ");
                }
                if (page.status.system)
                    return "Turn off to restore the CPU governor and system timers (asks for the password).";
                return page.freeable > 0 ? `Frees about ${Fmt.formatBytes(page.freeable)} of RAM. Asks for your password.` : "Asks for your password.";
            }
            Toggle {
                checked: page.isOn
                busy: page.busy
                enabled: page.loaded && !statusCmd.running
                onToggled: page.turn(!page.isOn)
            }
        }
    }

    // What turning it on will do (shown while off).
    SectionLabel {
        visible: !page.isOn && page.preview !== null
        text: "When on"
    }
    Card {
        visible: !page.isOn && page.preview !== null
        SettingRow {
            first: true
            icon: Icons.server
            title: "Docker"
            subtitle: {
                const d = page.preview ? page.preview.docker : null;
                if (!d || !d.active)
                    return "Not running - nothing to stop";
                const n = d.containers.length;
                return `Stop ${n} container${n === 1 ? "" : "s"} and the daemon` + (d.memory > 0 ? `  ·  ${Fmt.formatBytes(d.memory)}` : "") + (n > 0 ? "\n" + d.containers.join(", ") : "");
            }
        }
        SettingRow {
            icon: Icons.cog
            title: "Background services"
            subtitle: {
                const s = page.preview ? page.preview.services : [];
                if (s.length === 0)
                    return "None running";
                const mem = s.reduce((a, x) => a + (x.memory || 0), 0);
                return s.map(x => Fmt.displayName(x.unit).replace(/\.service$/, "").replace(/^app-org\.kde\.kdeconnect\.daemon@autostart$/, "KDE Connect")).join(", ") + (mem > 0 ? `  ·  ${Fmt.formatBytes(mem)}` : "");
            }
        }
        SettingRow {
            icon: Icons.rocket
            title: "CPU"
            subtitle: "Performance CPU governor (the GPU stays on automatic clocks); nix-gc, nix-optimise, fstrim, fwupd and logrotate paused. Needs the password."
        }
        SettingRow {
            icon: Icons.display
            title: "Hyprland"
            subtitle: "Animations off (blur and shadows are already off in hyprland.lua)"
        }
    }

    // Apps to freeze, picked fresh each time (nothing by default).
    SectionLabel {
        visible: !page.isOn && page.preview !== null && page.preview.apps.length > 0
        text: "Also freeze (this time only)"
    }
    Card {
        visible: !page.isOn && page.preview !== null && page.preview.apps.length > 0
        Repeater {
            model: page.preview ? page.preview.apps : []
            delegate: SettingRow {
                required property var modelData
                required property int index
                first: index === 0
                title: modelData.name
                subtitle: [Fmt.formatBytes(modelData.memory), modelData.name === "Ghostty terminal" ? "freezes everything running in this terminal" : ""].filter(s => s !== "").join("  ·  ")
                Toggle {
                    checked: !!page.picked[modelData.unit]
                    enabled: !page.busy
                    onToggled: page.togglePick(modelData.unit)
                }
            }
        }
    }
    Label {
        visible: !page.isOn && page.preview !== null && page.preview.apps.length > 0
        Layout.fillWidth: true
        Layout.leftMargin: 4
        wrapMode: Text.Wrap
        color: Theme.textDim
        font.pixelSize: Theme.fsSmall
        text: "Frozen apps keep their windows and memory (the kernel can move it to swap) and continue where they were when game mode is turned off."
    }
}
