pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts

import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Services.Notifications
import Quickshell.Wayland
import Quickshell.Widgets

import "../common"

Scope {
    id: root

    readonly property int notifWidth: 420
    readonly property int maxTracked: 20
    readonly property int outerMargin: 20
    readonly property int paddingV: 12
    readonly property int paddingH: 12
    readonly property int borderSize: 1
    readonly property int borderRadius: 4
    readonly property int maxIconSize: 32
    readonly property int spacingInner: 10
    readonly property int actionSpacing: 8
    readonly property string uiFont: "sans-serif"
    readonly property bool debug: false

    readonly property color bgColor: Qt.alpha(Theme.bg, 0.867)
    readonly property color textColor: Theme.fg
    readonly property color borderDefault: Qt.alpha(Theme.fg, 0.867)
    readonly property color borderUrgent: Qt.alpha(Theme.urgent, 0.867)
    readonly property color progressColor: Qt.alpha(Theme.fg, 0.55)
    readonly property color actionBg: Theme.surface
    readonly property color actionBgHover: Theme.surfaceHover
    readonly property color actionBorder: Qt.alpha(Theme.border, 0.9)
    readonly property color actionBorderHover: Qt.alpha(Theme.fg, 0.9)
    readonly property color actionText: Theme.fg
    readonly property color closeHover: Qt.alpha(Theme.urgent, 0.18)

    property bool dnd: false

    function isCritical(notif): bool {
        return notif.urgency === NotificationUrgency.Critical;
    }

    function borderFor(notif): color {
        return isCritical(notif) ? borderUrgent : borderDefault;
    }

    // Quickshell forwards the D-Bus expire_timeout verbatim in milliseconds even
    // though its docs say seconds (-1 = client default, 0 = never expire). Client
    // defaults and explicit "never" both fall back to a local timeout so cards
    // cannot pile up, and actionable notifications get a grace period.
    function effectiveTimeout(notif): int {
        if (isCritical(notif))
            return 0;
        const t = notif.expireTimeout;
        if (notif.actions.length > 0)
            return t > 0 && t !== 5000 ? t : 30000;
        return t > 0 ? t : 5000;
    }

    function dismissWhere(pred) {
        // values is backed by the live model, so iterate a snapshot: dismissing
        // shrinks it and would otherwise skip every other notification.
        const vals = server.trackedNotifications.values.slice();
        for (let i = 0; i < vals.length; i++)
            if (!pred || pred(vals[i]))
                vals[i].dismiss();
    }

    function dismissAll() {
        dismissWhere(null);
    }

    function dismissByApp(appName: string) {
        dismissWhere(n => n.appName === appName);
    }

    function enforceTrackLimit() {
        const vals = server.trackedNotifications.values.slice();
        for (let i = 0; i < vals.length - maxTracked; i++)
            vals[i].dismiss();
    }

    readonly property string whatsappDesktopEntry: "brave-hnpfjngllnobngcgfapefoaidbinmjnm-Default"
    readonly property string whatsappAppIdShort: "hnpfjngllnobngcgfapefoaidbinmjnm"

    // Chromium/Electron runtimes; individual apps need no listing.
    readonly property var runtimeMarkers: ["chrome", "chromium", "brave", "helium", "electron", "edge", "opera", "vivaldi", "asar", "--app-id"]

    function matchesRuntime(s): bool {
        const v = String(s || "").toLowerCase();
        if (v.length === 0)
            return false;
        for (let i = 0; i < runtimeMarkers.length; i++)
            if (v.includes(runtimeMarkers[i]))
                return true;
        return false;
    }

    function isRuntimeNotification(notif): bool {
        if (matchesRuntime(notif.appName))
            return true;
        if (matchesRuntime(notif.desktopEntry))
            return true;
        if (matchesRuntime(notif.appIcon))
            return true;
        const h = notif.hints || {};
        return matchesRuntime(h["desktop-entry"]) || matchesRuntime(h["desktop_entry"]) || matchesRuntime(h["app-id"]) || matchesRuntime(h["app_id"]);
    }

    // Only sender identity is trusted here; a body that merely mentions WhatsApp
    // must not redirect focus to the Brave PWA.
    function isWhatsappNotification(notif): bool {
        const h = notif.hints || {};
        const probes = [notif.appName, notif.summary, notif.desktopEntry, h["desktop-entry"], h["desktop_entry"], h["app-id"], h["app_id"]];
        for (let i = 0; i < probes.length; i++) {
            const s = probes[i];
            if (s && String(s).toLowerCase().includes("whatsapp"))
                return true;
        }
        return false;
    }

    function hintString(hints, keys): string {
        const h = hints || {};
        for (let i = 0; i < keys.length; i++) {
            const v = h[keys[i]];
            if (v === undefined || v === null)
                continue;
            const s = String(v);
            if (s.length > 0)
                return s;
        }
        return "";
    }

    // Notification images are usually absolute paths, icon strings are usually
    // theme names; both may end up in the same Image.source.
    function resolveIcon(src): string {
        if (!src)
            return "";
        if (src.startsWith("/") || src.startsWith("file:") || src.startsWith("image:") || src.startsWith("data:"))
            return src;
        const p = Quickshell.iconPath(src, true);
        return p && p.length > 0 ? p : src;
    }

    function escapeLuaString(s): string {
        return String(s).replace(/\\/g, "\\\\").replace(/"/g, "\\\"");
    }

    function titleOf(t): string {
        const ipc = t.lastIpcObject || {};
        return ((ipc.title || t.title || "") + "").toLowerCase();
    }

    function toplevelScore(t, lowerDe: string, isWhatsapp: bool): int {
        const ipc = t.lastIpcObject || {};
        const cls = (ipc.class || ipc.initialClass || (t.wayland ? t.wayland.appId : "") || "").toLowerCase();
        const title = titleOf(t);
        if (cls.length === 0 && title.length === 0)
            return -1;
        const shortDe = lowerDe.replace("-default", "");
        const shortCls = cls.replace("-default", "");
        if (cls === lowerDe)
            return 100;
        if (isWhatsapp) {
            if (cls.includes(whatsappAppIdShort))
                return 95;
            if (cls === whatsappDesktopEntry.toLowerCase())
                return 95;
            if (shortDe.includes("hnpfj") && shortCls.includes("hnpfj"))
                return 90;
            if (title.includes("whatsapp"))
                return 85;
        }
        if (shortDe.length > 8 && shortCls.length > 8 && (shortDe.includes(shortCls) || shortCls.includes(shortDe)))
            return 80;
        if (cls.includes(lowerDe) || lowerDe.includes(cls))
            return 70;
        if (title.includes(lowerDe))
            return 60;
        return -1;
    }

    function findBestToplevel(desktopEntry: string, isWhatsapp: bool) {
        const toplevels = Hyprland.toplevels.values;
        const lowerDe = (desktopEntry || "").toLowerCase();
        const whatsappLower = whatsappDesktopEntry.toLowerCase();
        let best = null;
        let bestScore = -1;
        for (let i = 0; i < toplevels.length; i++) {
            const t = toplevels[i];
            let s = toplevelScore(t, lowerDe, isWhatsapp);
            if (isWhatsapp && lowerDe !== whatsappLower) {
                const s2 = toplevelScore(t, whatsappLower, true);
                if (s2 > s)
                    s = s2;
            }
            if (s > bestScore) {
                bestScore = s;
                best = t;
            }
        }
        // A browser "new tab" window scores as the PWA class; prefer the real app window.
        if (isWhatsapp && best && titleOf(best).includes("new tab")) {
            let second = null;
            let secondScore = -1;
            for (let i = 0; i < toplevels.length; i++) {
                const t = toplevels[i];
                if (t === best || titleOf(t).includes("new tab"))
                    continue;
                const s = toplevelScore(t, whatsappLower, true);
                if (s > secondScore) {
                    secondScore = s;
                    second = t;
                }
            }
            if (second && secondScore >= 85)
                return second;
        }
        return bestScore >= 60 ? best : null;
    }

    function dispatchFocus(address: string) {
        Hyprland.dispatch('hl.dsp.focus({ window = "address:' + escapeLuaString(address) + '" })');
        Hyprland.dispatch("hl.dsp.window.bring_to_top()");
    }

    function dispatchMoveToWorkspace(address: string, ws: string) {
        Hyprland.dispatch('hl.dsp.window.move({ window = "address:' + escapeLuaString(address) + '", workspace = "' + escapeLuaString(ws) + '", follow = true })');
    }

    function activeNormalWorkspace(): string {
        const fw = Hyprland.focusedWorkspace;
        if (fw && fw.id > 0)
            return String(fw.id);
        const mon = Screens.monitorFor(Screens.focusedScreen());
        if (mon && mon.activeWorkspace && mon.activeWorkspace.id > 0)
            return String(mon.activeWorkspace.id);
        return "1";
    }

    // Falls back to window focus when no "default" action exists (e.g. WhatsApp Web PWA).
    function focusWindowForDesktopEntry(desktopEntry: string, isWhatsapp: bool) {
        if (!desktopEntry || desktopEntry.length === 0)
            return;
        const candidate = findBestToplevel(desktopEntry, isWhatsapp);
        if (candidate) {
            const ipc = candidate.lastIpcObject || {};
            const wsName = String((candidate.workspace ? candidate.workspace.name : "") || ipc.workspace || "");
            if (wsName.startsWith("special:"))
                dispatchMoveToWorkspace(candidate.address, activeNormalWorkspace());
            dispatchFocus(candidate.address);
            if (root.debug)
                console.log("[notifications] focus", desktopEntry, "->", candidate.address, ipc.class || "", wsName);
            return;
        }
        if (root.debug)
            console.log("[notifications] focus fallback class:", desktopEntry);
        Hyprland.dispatch('hl.dsp.focus({ window = "class:' + escapeLuaString(desktopEntry) + '" })');
    }

    function activateNotification(notif) {
        const isWhatsapp = isWhatsappNotification(notif);
        const isRuntime = isRuntimeNotification(notif);
        if (root.debug) {
            console.log("[notifications] activate", JSON.stringify({
                appName: notif.appName,
                summary: notif.summary,
                body: (notif.body || "").slice(0, 120),
                desktopEntry: notif.desktopEntry,
                hints: notif.hints,
                actions: notif.actions.map(a => a.identifier)
            }));
        }

        for (let i = 0; i < notif.actions.length; i++) {
            if (notif.actions[i].identifier === "default") {
                // invoke() closes the notification unless it is resident.
                notif.actions[i].invoke();
                return;
            }
        }

        let de = notif.desktopEntry || "";
        if (de.length === 0)
            de = hintString(notif.hints, ["desktop-entry", "desktop_entry", "app-id", "app_id"]);
        if (isWhatsapp) {
            if (!de.toLowerCase().includes(whatsappAppIdShort))
                de = whatsappDesktopEntry;
        } else if (de.length === 0 && isRuntime) {
            de = notif.appName;
        }

        if (de.length > 0) {
            focusWindowForDesktopEntry(de, isWhatsapp);
            notif.dismiss();
            return;
        }

        const pid = hintString(notif.hints, ["sender-pid", "sender_pid"]);
        if (pid.length > 0 && pid !== "0") {
            Hyprland.dispatch('hl.dsp.focus({ window = "pid:' + escapeLuaString(pid) + '" })');
            notif.dismiss();
            return;
        }
        notif.dismiss();
    }

    NotificationServer {
        id: server
        keepOnReload: false
        actionsSupported: true
        bodySupported: true
        bodyMarkupSupported: true
        bodyHyperlinksSupported: true
        bodyImagesSupported: true
        imageSupported: true
        actionIconsSupported: false
        persistenceSupported: true
        inlineReplySupported: false

        onNotification: notification => {
            // Bypass DND for notify-send and Chromium/Electron runtimes to prevent silent drops.
            if (root.dnd && notification.appName !== "notify-send" && !root.isRuntimeNotification(notification)) {
                return;
            }

            if (notification.appName === "power")
                root.dismissByApp("power");

            notification.tracked = true;
            // The model only gains this notification after the handler returns.
            Qt.callLater(root.enforceTrackLimit);
        }
    }

    // Newest-first count drives visibility; the list itself consumes the stable
    // model so existing cards (and their dismiss timers) are never recreated.
    readonly property int trackedCount: server.trackedNotifications.values.length

    LazyLoader {
        active: root.trackedCount > 0

        Variants {
            model: Quickshell.screens
            PanelWindow {
                id: win
                required property var modelData
                screen: modelData

                readonly property int availableWidth: Math.max(1, (screen ? screen.width : root.notifWidth) - root.outerMargin * 2)
                readonly property int availableHeight: Math.max(1, (screen ? screen.height : 1080) - Theme.barHeight - root.outerMargin * 2)

                color: "transparent"
                exclusionMode: ExclusionMode.Ignore
                WlrLayershell.layer: WlrLayer.Overlay
                WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
                WlrLayershell.namespace: "quickshell-notifications"

                // Anchored top-right and sized to the notification area so clicks outside pass through.
                anchors {
                    top: true
                    right: true
                }
                margins {
                    top: Theme.barHeight + root.outerMargin
                    right: root.outerMargin
                }
                implicitWidth: Math.min(root.notifWidth, availableWidth)
                implicitHeight: Math.min(list.contentHeight, availableHeight)
                visible: root.trackedCount > 0

                ListView {
                    id: list
                    anchors.fill: parent
                    model: server.trackedNotifications
                    spacing: 10
                    // Oldest first in the model, newest at the visual top.
                    verticalLayoutDirection: ListView.BottomToTop
                    boundsBehavior: Flickable.StopAtBounds
                    interactive: contentHeight > height
                    cacheBuffer: 2000

                    // In BottomToTop, the newest item sits at the model end, which the
                    // view exposes as atYBeginning.
                    property bool followNewest: true
                    onCountChanged: if (followNewest)
                        Qt.callLater(positionViewAtEnd)
                    onMovementStarted: followNewest = false
                    onMovementEnded: followNewest = atYBeginning

                    delegate: NotificationCard {
                        required property Notification modelData
                        notif: modelData
                        maxCardHeight: win.availableHeight
                    }
                }
            }
        }
    }

    component NotificationCard: Rectangle {
        id: cardRoot
        required property Notification notif
        required property int maxCardHeight

        // The server nulls the model entry before the delegate is destroyed, so every
        // binding below has to tolerate a null notification.
        readonly property int timeoutMs: notif ? root.effectiveTimeout(notif) : 0
        readonly property int progressVal: {
            if (!notif)
                return -1;
            let v = notif.hints["value"];
            if (v === undefined)
                v = notif.hints["progress"];
            if (v === undefined)
                return -1;
            const n = parseInt(v);
            if (isNaN(n))
                return -1;
            return Math.max(0, Math.min(100, n));
        }
        readonly property string summaryText: notif ? (notif.summary || "").slice(0, 2000) : ""
        readonly property string bodyText: notif ? (notif.body || "").slice(0, 4000) : ""
        readonly property var visibleActions: notif ? notif.actions.filter(a => a.identifier !== "default") : []
        readonly property string iconSource: notif ? root.resolveIcon(notif.image) || root.resolveIcon(notif.appIcon) : ""

        property double expiresAt: 0

        width: ListView.view ? ListView.view.width : root.notifWidth
        implicitHeight: Math.min(contentCol.implicitHeight + root.paddingV * 2, maxCardHeight)
        radius: root.borderRadius
        color: root.bgColor
        border.width: root.borderSize
        border.color: notif ? root.borderFor(notif) : root.borderDefault
        clip: true

        function armTimer() {
            if (!notif || timeoutMs <= 0) {
                dismissTimer.stop();
                return;
            }
            expiresAt = Date.now() + timeoutMs;
            dismissTimer.interval = timeoutMs;
            dismissTimer.restart();
        }

        function pauseTimer() {
            dismissTimer.stop();
        }

        function resumeTimer() {
            if (!notif || timeoutMs <= 0)
                return;
            const left = expiresAt - Date.now();
            if (left <= 0) {
                notif.expire();
                return;
            }
            dismissTimer.interval = Math.max(1, Math.round(left));
            dismissTimer.restart();
        }

        Component.onCompleted: armTimer()
        onTimeoutMsChanged: {
            if (hover.hovered) {
                expiresAt = Date.now() + timeoutMs;
                dismissTimer.stop();
            } else {
                armTimer();
            }
        }

        Timer {
            id: dismissTimer
            repeat: false
            onTriggered: {
                if (cardRoot.notif)
                    cardRoot.notif.expire();
            }
        }

        // Passive hover tracking: pausing must not compete with the click/action areas.
        HoverHandler {
            id: hover
            onHoveredChanged: hover.hovered ? cardRoot.pauseTimer() : cardRoot.resumeTimer()
        }

        // Card click invokes default action (or window-focus fallback); right-click dismisses.
        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            cursorShape: Qt.PointingHandCursor
            onClicked: mouse => {
                if (!cardRoot.notif)
                    return;
                if (mouse.button === Qt.RightButton)
                    cardRoot.notif.dismiss();
                else
                    root.activateNotification(cardRoot.notif);
            }
        }

        Rectangle {
            width: 18
            height: 18
            radius: 2
            anchors.top: parent.top
            anchors.right: parent.right
            anchors.topMargin: root.paddingV + 2
            anchors.rightMargin: root.paddingH
            color: ca.containsMouse ? root.closeHover : "transparent"
            z: 10
            Text {
                anchors.centerIn: parent
                text: ""
                color: root.textColor
                opacity: ca.containsMouse ? 1 : 0.55
                font.family: Theme.nerdFont
                font.pixelSize: 10
            }
            MouseArea {
                id: ca
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    if (cardRoot.notif)
                        cardRoot.notif.dismiss();
                }
            }
        }

        ColumnLayout {
            id: contentCol
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.topMargin: root.paddingV
            anchors.leftMargin: root.paddingH
            anchors.rightMargin: root.paddingH
            spacing: 6

            RowLayout {
                Layout.fillWidth: true
                spacing: root.spacingInner
                Layout.rightMargin: 26

                IconImage {
                    id: iconImg
                    visible: cardRoot.iconSource.length > 0
                    source: cardRoot.iconSource
                    implicitSize: root.maxIconSize
                    Layout.preferredWidth: root.maxIconSize
                    Layout.preferredHeight: root.maxIconSize
                    Layout.alignment: Qt.AlignTop
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 4
                    Layout.alignment: Qt.AlignTop

                    Text {
                        visible: text.length > 0
                        Layout.fillWidth: true
                        text: cardRoot.summaryText
                        color: root.textColor
                        font.family: root.uiFont
                        font.pixelSize: 15
                        font.bold: true
                        wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                        textFormat: Text.PlainText
                    }

                    Text {
                        visible: text.length > 0
                        Layout.fillWidth: true
                        text: cardRoot.bodyText
                        color: Qt.alpha(root.textColor, 0.92)
                        font.family: root.uiFont
                        font.pixelSize: 14
                        wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                        textFormat: Text.RichText
                        onLinkActivated: link => Qt.openUrlExternally(link)
                    }
                }
            }

            Text {
                visible: (cardRoot.notif ? cardRoot.notif.appName || "" : "").length > 0 && (!cardRoot.notif || cardRoot.notif.appName !== cardRoot.notif.summary)
                Layout.fillWidth: true
                text: cardRoot.notif ? cardRoot.notif.appName || "" : ""
                color: Qt.alpha(root.textColor, 0.55)
                font.family: root.uiFont
                font.pixelSize: 10
                elide: Text.ElideRight
                maximumLineCount: 1
                textFormat: Text.PlainText
            }

            Rectangle {
                visible: cardRoot.progressVal >= 0
                Layout.fillWidth: true
                Layout.preferredHeight: 4
                radius: 2
                color: Qt.alpha(root.progressColor, 0.25)
                clip: true
                Rectangle {
                    height: parent.height
                    radius: 2
                    width: parent.width * (cardRoot.progressVal / 100)
                    color: root.progressColor
                }
            }

            Flow {
                visible: cardRoot.visibleActions.length > 0
                Layout.fillWidth: true
                spacing: root.actionSpacing

                Repeater {
                    model: cardRoot.visibleActions
                    delegate: Rectangle {
                        id: actBtn
                        required property NotificationAction modelData
                        implicitWidth: Math.min(actLabel.implicitWidth + 18, cardRoot.width - root.paddingH * 2)
                        implicitHeight: 26
                        radius: 4
                        color: ma.containsMouse ? root.actionBgHover : root.actionBg
                        border.width: 1
                        border.color: ma.containsMouse ? root.actionBorderHover : root.actionBorder

                        Text {
                            id: actLabel
                            anchors.centerIn: parent
                            width: Math.min(implicitWidth, actBtn.width - 12)
                            text: actBtn.modelData ? actBtn.modelData.text || actBtn.modelData.identifier : ""
                            color: root.actionText
                            font.family: root.uiFont
                            font.pixelSize: 12
                            font.bold: true
                            elide: Text.ElideRight
                        }

                        MouseArea {
                            id: ma
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            // invoke() closes the notification unless it is resident.
                            onClicked: {
                                if (actBtn.modelData)
                                    actBtn.modelData.invoke();
                            }
                        }
                    }
                }
            }
        }

        // Entrance animation.
        OpacityAnimator on opacity {
            from: 0
            to: 1
            duration: 160
            easing.type: Easing.OutCubic
        }
    }

    IpcHandler {
        target: "notifications"
        function dismissAll(): string {
            root.dismissAll();
            return "ok";
        }
        function dismiss(): string {
            root.dismissAll();
            return "ok";
        }
        function dismissApp(appName: string): string {
            if (appName && appName.length > 0)
                root.dismissByApp(appName);
            else
                root.dismissAll();
            return "ok";
        }
        function dismissGroup(group: string): string {
            return dismissApp(group);
        }
        function closeAll(): string {
            return dismissAll();
        }
        function dnd(state: string): string {
            if (state === "toggle")
                root.dnd = !root.dnd;
            else if (state === "on" || state === "1" || state === "true")
                root.dnd = true;
            else if (state === "off" || state === "0" || state === "false")
                root.dnd = false;
            return root.dnd ? "on" : "off";
        }
        function isDnd(): string {
            return root.dnd ? "on" : "off";
        }
        function status(): string {
            return JSON.stringify({
                dnd: root.dnd,
                count: root.trackedCount
            });
        }
    }

    GlobalShortcut {
        name: "notificationsDismissAll"
        description: "Dismiss all notifications"
        onPressed: root.dismissAll()
    }
}
