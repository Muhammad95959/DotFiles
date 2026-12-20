pragma Singleton
pragma ComponentBehavior: Bound
import QtQuick

QtObject {
    // ── Colors (from bar) ────────────────────────────────────────────
    readonly property color bg: "#1a1b26"
    readonly property color bgAlt: "#1e1e2e"
    readonly property color fg: "#e1e2e7"
    readonly property color accent: "#7aa2f7"
    readonly property color positive: "#9ece6a"
    readonly property color orange: "#ff9e64"
    readonly property color urgent: "#ff757f"
    readonly property color surface: "#24283b"
    readonly property color surfaceHover: "#2a2e44"
    readonly property color border: "#3b4261"
    readonly property color dim: "#55000000"

    // ── Fonts ──────────────────────────────────────────────────────────
    readonly property string nerdFont: "Symbols Nerd Font"
    readonly property string monoFont: "RobotoMono Nerd Font"

    // ── Radius ─────────────────────────────────────────────────────────
    readonly property int radiusSm: 6
    readonly property int radiusMd: 10
    readonly property int radiusLg: 14

    // ── Metrics ────────────────────────────────────────────────────────
    readonly property int barHeight: 24

    // ── Bar widget metrics ────────────────────────────────────────────
    readonly property int pLauncherLeft: 8
    readonly property int mLauncherRight: 8
    readonly property int mWorkspacesOuterPad: 8
    readonly property int pWorkspacesBtnPad: 4
    readonly property int mWorkspacesGap: 4
    readonly property int mSubmapPad: 6
    readonly property int pSubmapInnerPad: 8
    readonly property int mWindowPad: 8
    readonly property int mSepPad: 8
    readonly property int mBandwidthPad: 5
    readonly property int pBandwidthUnitGap: 2
    readonly property int pBandwidthIconGap: 5
    readonly property int mLanguagePad: 5
    readonly property int pLanguageIconGap: 5
    readonly property int mCpuPad: 5
    readonly property int pCpuIconGap: 5
    readonly property int mVolumePad: 5
    readonly property int pVolumeIconGap: 5
    readonly property int mBatteryPad: 5
    readonly property int pBatteryIconGap: 5
    readonly property int mNetworkPad: 5
    readonly property int pNetworkIconGap: 5
    readonly property int mTrayOuterPad: 5
    readonly property int pTrayIconGap: 5
    readonly property int mPowermenuLeft: 5
    readonly property int pPowermenuRight: 8
    readonly property int fontSizeText: 12
    readonly property int fontSizeLauncherIcon: 14
    readonly property int fontSizeWorkspaceIcon: 12
    readonly property int fontSizePowermenuIcon: 14
    readonly property int fontSizeLanguageIcon: 14
    readonly property int fontSizeCpuIcon: 15
    readonly property int fontSizeNetworkIcon: 13
    readonly property int trayIconSize: 14
    readonly property real bandwidthIconVerticalOffset: 0
    readonly property real bandwidthTextVerticalOffset: 0
    readonly property real languageIconVerticalOffset: 0
    readonly property real languageTextVerticalOffset: 0.3
    readonly property real cpuIconVerticalOffset: 1
    readonly property real cpuTextVerticalOffset: 0
    readonly property real volumeIconVerticalOffset: 1
    readonly property real volumeTextVerticalOffset: 0
    readonly property real batteryIconVerticalOffset: 0.6
    readonly property real batteryTextVerticalOffset: 0
    readonly property real networkContainerVerticalOffset: 0.6
    readonly property real networkIconVerticalOffset: 0.5
    readonly property real networkTextVerticalOffset: 0
}
