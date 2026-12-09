pragma ComponentBehavior: Bound
import QtQuick

import Quickshell
import Quickshell.Hyprland
import Quickshell.Io

import "."

// Live wallpaper picker + IPC. The state itself is shared with the static
// side, so only the target name and the mode differ.
Scope {
    id: root

    WallpaperPicker {
        id: picker
        mode: "live"
    }

    IpcHandler {
        target: "liveWall"
        function toggle(): string {
            picker.toggle();
            return picker.visible ? "open" : "closed";
        }
        function open(): string {
            picker.open();
            return "ok";
        }
        function close(): string {
            picker.close();
            return "ok";
        }
        function toggleLive(): string {
            WallpaperState.toggleMode();
            return WallpaperState.isLiveActive ? "live" : "static";
        }
        function set(fileName: string): string {
            WallpaperState.setLiveFile(fileName, true, true);
            return "ok " + fileName;
        }
        function preview(fileName: string): string {
            WallpaperState.setLiveFile(fileName, true, false);
            return "ok " + fileName;
        }
    }

    GlobalShortcut {
        name: "liveWallToggle"
        description: "Toggle live wall"
        onPressed: picker.toggle()
    }
}
