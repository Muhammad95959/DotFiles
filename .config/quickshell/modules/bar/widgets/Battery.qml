pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Services.UPower

import "../../common"

Row {
    spacing: 0
    anchors.verticalCenter: parent.verticalCenter
    visible: UPower.displayDevice && UPower.displayDevice.isLaptopBattery
    Item {
        width: Theme.mBatteryPad
        height: 1
    }
    Rectangle {
        id: batRect
        height: Theme.barHeight
        width: batRow.implicitWidth
        color: "transparent"
        property var dev: UPower.displayDevice
        property int pct: dev ? Math.round(dev.percentage * 100) : 0
        property bool charging: dev ? dev.state === UPowerDeviceState.Charging || dev.state === UPowerDeviceState.PendingCharge : false
        Row {
            id: batRow
            anchors.centerIn: parent
            spacing: Theme.pBatteryIconGap
            Text {
                anchors.verticalCenter: parent.verticalCenter
                anchors.verticalCenterOffset: Theme.batteryIconVerticalOffset
                font.family: Theme.nerdFont
                font.pixelSize: Theme.fontSizeText
                color: {
                    if (batRect.charging)
                        return Theme.fg;
                    if (batRect.pct <= 10)
                        return Theme.urgent;
                    return Theme.fg;
                }
                text: {
                    if (batRect.charging) {
                        let ic = "";
                        const p = batRect.pct;
                        if (p < 10)
                            ic = "";
                        else if (p < 40)
                            ic = "";
                        else if (p < 70)
                            ic = "";
                        else if (p < 85)
                            ic = "";
                        else
                            ic = "";
                        return "󱐋  " + ic;
                    }
                    const p = batRect.pct;
                    const idx = Math.min(8, Math.floor(p / 12.5));
                    const icons = ["", "", "", "", "", "", "", "", ""];
                    return icons[idx];
                }
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                anchors.verticalCenterOffset: Theme.batteryTextVerticalOffset
                font.family: Theme.monoFont
                font.pixelSize: Theme.fontSizeText
                font.bold: true
                color: {
                    if (batRect.pct <= 10 && !batRect.charging)
                        return Theme.urgent;
                    return Theme.fg;
                }
                opacity: 0.7
                text: (batRect.pct < 10 ? "0" : "") + batRect.pct + "%"
            }
        }
        MouseArea {
            cursorShape: Qt.PointingHandCursor
            hoverEnabled: true
            anchors.fill: parent
            onClicked: {
                const dev = batRect.dev;
                let state = "";
                if (dev && dev.state === UPowerDeviceState.FullyCharged)
                    state = " (full)";
                else if (dev && (dev.state === UPowerDeviceState.Charging || dev.state === UPowerDeviceState.PendingCharge))
                    state = dev.timeToFull > 0 ? " · " + Math.round(dev.timeToFull / 60) + " min to full" : " (charging)";
                else if (dev && (dev.state === UPowerDeviceState.Discharging || dev.state === UPowerDeviceState.PendingDischarge) && dev.timeToEmpty > 0)
                    state = " · " + Math.round(dev.timeToEmpty / 60) + " min left";
                Quickshell.execDetached(["notify-send", "-t", "5000", "Battery", batRect.pct + "%" + state]);
            }
        }
    }
    Item {
        width: Theme.mBatteryPad
        height: 1
    }
}
