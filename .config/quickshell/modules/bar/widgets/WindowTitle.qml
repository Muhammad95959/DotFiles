pragma ComponentBehavior: Bound
import QtQuick
import Quickshell.Hyprland

import "../../common"
import ".."

Row {
    id: root
    property var monitor: null
    property int maxWidth: 260
    property var rewrites: ({
            "brave-hnpfjngllnobngcgfapefoaidbinmjnm-Default": "whatsapp-web",
            "brave-translate.google.com.eg__-Default": "brave-translate"
        })

    spacing: 0
    anchors.verticalCenter: parent.verticalCenter
    Item {
        width: Theme.mWindowPad
        height: 1
    }
    Rectangle {
        property var screenToplevel: {
            BarState._hyprTick;
            const mon = root.monitor;
            const ws = mon ? mon.activeWorkspace : null;
            if (!ws)
                return null;
            const toplevels = ws.toplevels.values;
            for (let i = 0; i < toplevels.length; i++) {
                const t = toplevels[i];
                if (t.activated)
                    return t;
            }
            return toplevels.length > 0 ? toplevels[0] : null;
        }
        width: Math.min(windowTitle.implicitWidth, root.maxWidth)
        height: Theme.barHeight
        color: "transparent"
        Text {
            id: windowTitle
            anchors.centerIn: parent
            property string rawClass: {
                const t = parent.screenToplevel;
                if (!t)
                    return "";
                const obj = t.lastIpcObject || {};
                return obj.class || obj.initialClass || (t.wayland ? t.wayland.appId : "") || "";
            }
            text: {
                let c = rawClass;
                if (c === "")
                    return "Desktop";
                if (root.rewrites[c])
                    return root.rewrites[c];
                return c;
            }
            color: Theme.fg
            font.family: Theme.monoFont
            font.pixelSize: Theme.fontSizeText
            font.bold: true
            elide: Text.ElideRight
            width: Math.min(implicitWidth, root.maxWidth)
        }
        MouseArea {
            cursorShape: Qt.PointingHandCursor
            hoverEnabled: true
            anchors.fill: parent
            acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
            onClicked: mouse => {
                if (mouse.button === Qt.RightButton || mouse.button === Qt.MiddleButton) {
                    const t = parent.screenToplevel;
                    if (t)
                        Hyprland.dispatch("hl.dsp.window.close({ address = \"" + t.address + "\" })");
                    else
                        Hyprland.dispatch("hl.dsp.window.close()");
                }
            }
        }
    }
    Item {
        width: Theme.mWindowPad
        height: 1
    }
}
