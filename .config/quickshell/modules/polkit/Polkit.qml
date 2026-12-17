pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts

import Quickshell
import Quickshell.Services.Polkit

import "../common"

Scope {
    id: root

    readonly property var flow: agent.flow
    readonly property bool active: agent.isActive && agent.flow !== null
    readonly property string errorText: {
        const f = root.flow;
        if (!f)
            return "";
        if (f.supplementaryMessage.length > 0)
            return f.supplementaryMessage;
        if (f.failed)
            return "Authentication failed. Please try again.";
        return "";
    }
    readonly property bool errorActive: !!root.flow && (root.flow.supplementaryIsError || root.flow.failed)

    property var _screen: null

    function cancel() {
        if (root.flow)
            root.flow.cancelAuthenticationRequest();
    }

    function refreshScreen() {
        if (agent.isActive && agent.flow !== null) {
            if (!_screen)
                _screen = Screens.focusedScreen();
        } else {
            _screen = null;
        }
    }

    PolkitAgent {
        id: agent
        path: "/org/quickshell/PolkitAuth"

        onAuthenticationRequestStarted: {
            root._screen = Screens.focusedScreen();
        }
        onFlowChanged: root.refreshScreen()
        onIsActiveChanged: root.refreshScreen()
    }

    LazyLoader {
        active: root.active

        Variants {
            model: root._screen ? [root._screen] : []

            Modal {
                id: modal
                required property var modelData
                screen: modelData
                visible: root.active
                namespace: "quickshell-polkit"
                dismissOnClick: false

                component ActionButton: Rectangle {
                    id: button
                    property string label: ""
                    property bool primary: false
                    property bool available: true
                    signal clicked

                    implicitWidth: primary ? 118 : 96
                    implicitHeight: 36
                    radius: Theme.radiusMd
                    color: primary ? (area.containsMouse && available ? Qt.lighter(Theme.accent, 1.08) : Theme.accent) : (area.containsMouse ? Theme.surfaceHover : Theme.surface)
                    border.width: 1
                    border.color: primary ? Theme.accent : Theme.border
                    opacity: primary && !available ? 0.45 : 1

                    Text {
                        anchors.centerIn: parent
                        text: button.label
                        color: button.primary ? Theme.bg : Theme.fg
                        font.family: Theme.monoFont
                        font.pixelSize: 12
                        font.bold: button.primary
                    }
                    MouseArea {
                        id: area
                        anchors.fill: parent
                        hoverEnabled: true
                        enabled: button.available
                        cursorShape: button.available ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onClicked: button.clicked()
                    }
                }

                Rectangle {
                    id: card
                    anchors.centerIn: parent
                    width: Math.min(460, parent.width - 48)
                    height: Math.min(parent.height - 48, content.implicitHeight + 48)
                    radius: Theme.radiusLg
                    color: Theme.bg
                    border.width: 1
                    border.color: root.errorActive ? Qt.alpha(Theme.urgent, 0.75) : Theme.border
                    clip: true
                    focus: true

                    Behavior on border.color {
                        ColorAnimation {
                            duration: 120
                        }
                    }

                    Keys.onEscapePressed: event => {
                        root.cancel();
                        event.accepted = true;
                    }

                    function focusPassword(clear) {
                        if (clear)
                            passwordInput.text = "";
                        Qt.callLater(() => {
                            if (card && card.visible && passwordInput)
                                passwordInput.forceActiveFocus();
                        });
                    }

                    Connections {
                        target: agent
                        function onAuthenticationRequestStarted() {
                            card.focusPassword(true);
                        }
                    }

                    Connections {
                        target: root.flow
                        function onIsResponseRequiredChanged() {
                            if (root.flow && root.flow.isResponseRequired)
                                card.focusPassword(true);
                        }
                        function onFailedChanged() {
                            if (root.flow && root.flow.failed)
                                card.focusPassword(true);
                        }
                        function onSelectedIdentityChanged() {
                            if (root.flow)
                                card.focusPassword(true);
                        }
                    }

                    function submitInput() {
                        const f = root.flow;
                        if (!f || !f.isResponseRequired || passwordInput.text.length === 0)
                            return;
                        const value = passwordInput.text;
                        passwordInput.text = "";
                        f.submit(value);
                    }

                    onVisibleChanged: if (visible)
                        focusPassword(true)

                    Component.onCompleted: if (visible)
                        focusPassword(true)

                    Flickable {
                        id: flick
                        anchors.fill: parent
                        anchors.margins: 24
                        contentWidth: width
                        contentHeight: content.implicitHeight
                        boundsBehavior: Flickable.StopAtBounds
                        interactive: contentHeight > height
                        clip: true

                        ColumnLayout {
                            id: content
                            width: flick.width
                            spacing: 14

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 14

                                Rectangle {
                                    Layout.alignment: Qt.AlignTop
                                    implicitWidth: 44
                                    implicitHeight: 44
                                    radius: Theme.radiusMd
                                    color: Theme.surface
                                    border.width: 1
                                    border.color: Theme.border

                                    readonly property string iconSource: root.flow && root.flow.iconName.length > 0 ? Quickshell.iconPath(root.flow.iconName, true) : ""

                                    Image {
                                        id: flowIcon
                                        anchors.centerIn: parent
                                        width: 26
                                        height: 26
                                        source: parent.iconSource
                                        sourceSize.width: 52
                                        sourceSize.height: 52
                                        fillMode: Image.PreserveAspectFit
                                        visible: status === Image.Ready
                                    }
                                    Text {
                                        anchors.centerIn: parent
                                        visible: !flowIcon.visible
                                        text: "󰌾"
                                        color: Theme.accent
                                        font.family: Theme.nerdFont
                                        font.pixelSize: 22
                                    }
                                }

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 4

                                    Text {
                                        text: "AUTHENTICATION REQUIRED"
                                        color: Theme.accent
                                        font.family: Theme.monoFont
                                        font.pixelSize: 10
                                        font.bold: true
                                        font.letterSpacing: 1
                                    }
                                    Text {
                                        Layout.fillWidth: true
                                        text: root.flow ? root.flow.message : ""
                                        color: Theme.fg
                                        font.family: Theme.monoFont
                                        font.pixelSize: 15
                                        font.bold: true
                                        wrapMode: Text.Wrap
                                        lineHeight: 1.15
                                    }
                                }
                            }

                            Text {
                                visible: text.length > 0
                                Layout.fillWidth: true
                                text: root.errorText
                                color: root.errorActive ? Theme.urgent : Qt.alpha(Theme.fg, 0.72)
                                font.family: Theme.monoFont
                                font.pixelSize: 12
                                wrapMode: Text.Wrap
                            }

                            ColumnLayout {
                                visible: !!root.flow && root.flow.identities.length > 1
                                Layout.fillWidth: true
                                spacing: 6

                                Text {
                                    text: "Authenticate as"
                                    color: Qt.alpha(Theme.fg, 0.55)
                                    font.family: Theme.monoFont
                                    font.pixelSize: 11
                                }

                                ListView {
                                    id: identitiesList
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: Math.min(count * 34 + Math.max(0, count - 1) * 6, 170)
                                    spacing: 6
                                    clip: true
                                    boundsBehavior: Flickable.StopAtBounds
                                    model: root.flow ? root.flow.identities : []

                                    delegate: Rectangle {
                                        id: identityRow
                                        required property var modelData
                                        readonly property bool selected: !!root.flow && !!root.flow.selectedIdentity
                                            && root.flow.selectedIdentity.id === modelData.id
                                            && root.flow.selectedIdentity.isGroup === modelData.isGroup

                                        width: identitiesList.width
                                        height: 34
                                        radius: Theme.radiusSm
                                        color: selected ? Theme.surfaceHover : Theme.surface
                                        border.width: 1
                                        border.color: selected ? Theme.accent : Theme.border

                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                if (root.flow)
                                                    root.flow.selectedIdentity = identityRow.modelData;
                                            }
                                        }

                                        RowLayout {
                                            anchors.fill: parent
                                            anchors.leftMargin: 10
                                            anchors.rightMargin: 10
                                            spacing: 8

                                            Text {
                                                Layout.fillWidth: true
                                                text: identityRow.modelData.displayName || identityRow.modelData.string
                                                color: Theme.fg
                                                font.family: Theme.monoFont
                                                font.pixelSize: 12
                                                font.bold: identityRow.selected
                                                elide: Text.ElideRight
                                            }
                                            Text {
                                                text: identityRow.modelData.isGroup ? "group" : "user"
                                                color: Qt.alpha(Theme.fg, 0.5)
                                                font.family: Theme.monoFont
                                                font.pixelSize: 10
                                            }
                                        }
                                    }
                                }
                            }

                            Rectangle {
                                id: passwordBox
                                Layout.fillWidth: true
                                implicitHeight: 42
                                radius: Theme.radiusMd
                                color: Theme.surface
                                border.width: 1
                                border.color: passwordInput.activeFocus ? Qt.alpha(Theme.fg, 0.45) : Theme.border
                                opacity: root.flow && root.flow.isResponseRequired ? 1 : 0.6

                                Behavior on border.color {
                                    ColorAnimation {
                                        duration: 120
                                    }
                                }

                                TextInput {
                                    id: passwordInput
                                    anchors.fill: parent
                                    anchors.leftMargin: 14
                                    anchors.rightMargin: 14
                                    verticalAlignment: TextInput.AlignVCenter
                                    color: Theme.fg
                                    font.family: Theme.monoFont
                                    font.pixelSize: 14
                                    selectByMouse: true
                                    readOnly: !(root.flow && root.flow.isResponseRequired)
                                    echoMode: root.flow && root.flow.responseVisible ? TextInput.Normal : TextInput.Password
                                    passwordCharacter: "•"
                                    onAccepted: card.submitInput()
                                    Keys.onEscapePressed: event => {
                                        root.cancel();
                                        event.accepted = true;
                                    }

                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: parent.width
                                        visible: passwordInput.text.length === 0
                                        text: root.flow && root.flow.inputPrompt.length > 0 ? root.flow.inputPrompt : "Password"
                                        color: Qt.alpha(Theme.fg, 0.45)
                                        font.family: Theme.monoFont
                                        font.pixelSize: 14
                                        elide: Text.ElideRight
                                    }
                                }
                            }

                            RowLayout {
                                Layout.fillWidth: true
                                Layout.topMargin: 2
                                spacing: 10

                                Item {
                                    Layout.fillWidth: true
                                }

                                ActionButton {
                                    label: "Cancel"
                                    onClicked: root.cancel()
                                }
                                ActionButton {
                                    label: "Authenticate"
                                    primary: true
                                    available: !!root.flow && root.flow.isResponseRequired && passwordInput.text.length > 0
                                    onClicked: card.submitInput()
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
