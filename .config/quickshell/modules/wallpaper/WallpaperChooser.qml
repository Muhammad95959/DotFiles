pragma ComponentBehavior: Bound
import QtQuick

import Quickshell
import Quickshell.Hyprland
import Quickshell.Io

import "."

Scope {
    id: root

    WallpaperPicker {
        id: picker
        mode: "static"
    }

    IpcHandler {
        target: "wallpaper"
        function toggle() {
            picker.toggle();
        }
        function open() {
            picker.open();
        }
        function close() {
            picker.close();
        }
        function set(wallpaperPath: string) {
            picker.setPath(wallpaperPath);
        }
        function preview(wallpaperPath: string) {
            picker.previewPath(wallpaperPath);
        }
        function random() {
            WallpaperManager.setRandomWallpaper();
        }
    }

    GlobalShortcut {
        name: "wallpaperToggle"
        description: "Toggle wallpaper chooser"
        onPressed: picker.toggle()
    }
}
