//@ pragma UseQApplication
pragma ComponentBehavior: Bound
import QtQuick

import Quickshell

import "modules/ambient"
import "modules/appkiller"
import "modules/bar"
import "modules/braveHistory"
import "modules/clipboard"
import "modules/corners"
import "modules/launcher"
import "modules/appgrid"
import "modules/mpvHistory"
import "modules/notifications"
import "modules/osd"
import "modules/powermenu"
import "modules/redroid"
import "modules/glyphPicker"
import "modules/pass"
import "modules/polkit"
import "modules/qmenu"
import "modules/showkeys"
import "modules/sioyekHistory"
import "modules/systemd"
import "modules/reload"
import "modules/resize"
import "modules/translate"
import "modules/todo"
import "modules/urlMpv"
import "modules/virtManager"
import "modules/wallpaper"

ShellRoot {
    // ── Bar ────────────────────────────────────────────────────────────
    Bar {
        onLauncherRequested: appgrid.toggle()
        onPowermenuRequested: powermenu.toggle()
    }

    // ── Launcher ───────────────────────────────────────────────────────
    Launcher {}

    // ── App Grid (classic) ───────────────────────────────────────────────
    AppGrid {
        id: appgrid
    }

    // ── Power Menu ─────────────────────────────────────────────────────
    PowerMenu {
        id: powermenu
    }

    // ── Reload Popup ───────────────────────────────────────────────────
    ReloadPopup {}

    // ── Wallpaper ──────────────────────────────────────────────────────
    WallpaperLayer {}
    WallpaperChooser {}

    // ── App Killer ─────────────────────────────────────────────────────
    AppKiller {}

    // ── OSD ────────────────────────────────────────────────────────────
    Osd {}

    // ── Clipboard ──────────────────────────────────────────────────────
    Clipboard {}

    // ── Notifications  ─────────────────────────────────────────────────
    Notifications {}

    // ── Mpv History ──────────────────────────────────────────────────
    MpvHistory {}

    // ── Sioyek History ────────────────────────────────────────────────
    SioyekHistory {}

    // ── URL → MPV ──────────────────────────────────────────────────────
    UrlMpv {}

    // ── Translate ──────────────────────────────────────────────────────
    Translate {
        qmenu: qmenu
    }

    // ── Todo ───────────────────────────────────────────────────────────
    Todo {}

    // ── Window Ops ─────────────────────────────────────────────────────
    Resize {}
    Corners {}

    // ── Brave ──────────────────────────────────────────────────────────
    BraveHistory {}

    // ── VirtManager ────────────────────────────────────────────────────
    VirtManager {}

    // ── Redroid ───────────────────────────────────────────────────────
    Redroid {}

    // ── Live Wallpapers ────────────────────────────────────────────────
    LiveWall {}

    // ── Generic Qmenu  ─────────────────────────────────────────────────
    Qmenu {
        id: qmenu
    }

    // ── Glyph Picker (emoji + nerd + unicode) ──────────────────────────
    GlyphPicker {}

    // ── Systemd  ───────────────────────────────────────────────────────
    Systemd {}

    // ── Pass  ──────────────────────────────────────────────────────────
    Pass {}

    // ── Polkit ─────────────────────────────────────────────────────────
    Polkit {}

    // ── Showkeys ───────────────────────────────────────────────────────
    Showkeys {}

    // ── Ambient Audio  ─────────────────────────────────────────────────
    Ambient {}
}
