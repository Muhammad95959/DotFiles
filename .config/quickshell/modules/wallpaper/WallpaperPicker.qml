pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts

import Quickshell
import Quickshell.Wayland

import "."
import "../common"

// One picker for both wallpaper kinds. `mode` only changes the collection,
// the delegate layout and the action; search, selection, keyboard handling and
// chrome are shared.
Scope {
  id: root

  property string mode: "static"
  readonly property bool liveMode: mode === "live"

  property bool visible: false
  property string query: ""
  property string selectedCategory: "All"
  property int selectedIndex: 0
  property bool _blockHover: false
  property bool _altHeld: false
  // The panel is built on first open and then kept alive, so reopening never
  // rebuilds the grid and cannot flash page 0 before jumping.
  property bool _built: false
  // True while the picker is resolving the active wallpaper itself, so the grid
  // does not treat that as keyboard navigation and page around.
  property bool _syncing: false
  // The library was not ready when the picker opened; sync once it is.
  property bool _pendingSync: false

  // Tuning knobs. Both panels are sized from their rows; the live width
  // additionally follows an aspect ratio.
  property int staticColumnWidth: 308
  property int staticRowHeight: 176
  property int staticRowsVisible: 3

  property int liveRowHeight: 64
  property int liveRowsVisible: 8
  property real liveAspectRatio: 3 / 4

  readonly property int columns: liveMode ? 1 : 4
  readonly property int rowsVisible: liveMode ? liveRowsVisible : staticRowsVisible
  readonly property int cellHeight: liveMode ? liveRowHeight : staticRowHeight
  // Thumbnails keep a 16:9 box inside the row.
  readonly property int liveThumbHeight: Math.max(16, liveRowHeight - 10)
  readonly property int liveThumbWidth: Math.round(liveThumbHeight * 16 / 9)

  readonly property var collection: liveMode ? WallpaperLibrary.videos : WallpaperLibrary.images
  readonly property string activePath: liveMode
    ? WallpaperState.livePath
    : (WallpaperState.persistedPath !== "" ? WallpaperState.persistedPath : WallpaperState.staticPath)

  // Re-evaluated when a cached frame or thumbnail appears.
  readonly property int framesRevision: WallpaperFrames.revision + (WallpaperFrames.indexed ? 1 : 0)
  readonly property int thumbsRevision: WallpaperThumbs.revision

  readonly property var categories: [
    { key: "All",                label: "All" },
    { key: "Root",               label: "Root" },
    { key: "Arch",               label: "Arch" },
    { key: "Arabic_Calligraphy", label: "Arabic" },
    { key: "Catppuccin",         label: "Catppuccin" }
  ]

  readonly property var categoryAccelerators: {
    const used = {}
    const out = {}
    for (let i = 0; i < categories.length; i++) {
      const cat = categories[i]
      const label = cat.label || ""
      const low = label.toLowerCase()
      let found = -1
      for (let j = 0; j < label.length; j++) {
        const c = low[j]
        if (c === " " || c === "_" || c === "-" || c === "/")
          continue
        if (!/[a-z0-9]/.test(c))
          continue
        if (!used[c]) {
          found = j
          used[c] = true
          break
        }
      }
      out[cat.key] = found
    }
    return out
  }

  function _markKeyboard() { _blockHover = true }

  function categoryHint(label, key) {
    if (!_altHeld)
      return label
    const ai = categoryAccelerators[key]
    if (ai === undefined || ai < 0 || ai >= label.length)
      return label
    return label.slice(0, ai) + "<u>" + label[ai] + "</u>" + label.slice(ai + 1)
  }

  function handleAltCategory(keyCode) {
    let ch = ""
    if (keyCode >= Qt.Key_A && keyCode <= Qt.Key_Z)
      ch = String.fromCharCode(keyCode).toLowerCase()
    else if (keyCode >= Qt.Key_0 && keyCode <= Qt.Key_9)
      ch = String.fromCharCode(keyCode)
    else
      return false
    for (let i = 0; i < categories.length; i++) {
      const cat = categories[i]
      const ai = categoryAccelerators[cat.key]
      if (ai === undefined || ai < 0)
        continue
      const label = cat.label || ""
      if (ai < label.length && label[ai].toLowerCase() === ch) {
        selectedCategory = cat.key
        return true
      }
    }
    return false
  }

  readonly property var filtered: {
    const q = query.toLowerCase().trim()
    const toks = q === "" ? [] : q.split(/\s+/)
    const out = []
    for (let i = 0; i < collection.length; i++) {
      const p = collection[i]
      if (!liveMode && selectedCategory !== "All" && WallpaperLibrary.categoryOf(p) !== selectedCategory)
        continue
      if (toks.length > 0) {
        const hay = (WallpaperLibrary.fileName(p) + " " + p).toLowerCase()
        let ok = true
        for (let t = 0; t < toks.length; t++)
          if (!hay.includes(toks[t])) { ok = false; break }
        if (!ok)
          continue
      }
      out.push(p)
    }
    return out
  }

  function toggle() { visible ? close() : open() }
  function open() {
    _altHeld = false
    query = ""
    selectedCategory = "All"
    selectedIndex = 0
    // Resolve the cursor and build the panel before it is mapped; the grid is
    // therefore already on the right page for its first painted frame.
    _syncSelection()
    _blockHover = true
    _built = true
    visible = true
    WallpaperLibrary.reload()
    _warmThumbs()
  }

  function close() {
    visible = false
    _altHeld = false
    query = ""
    selectedCategory = "All"
    selectedIndex = 0
  }

  function _syncSelection() {
    const list = filtered
    if (list.length === 0) {
      selectedIndex = 0
      _pendingSync = true
      return
    }
    const idx = activePath ? list.indexOf(activePath) : -1
    if (idx >= 0) {
      _syncing = true
      selectedIndex = idx
      _syncing = false
      _pendingSync = false
      return
    }
    _pendingSync = false
    _clampSelection()
  }

  // Keep the cursor inside the list after it shrank or was replaced, without
  // hunting for the active wallpaper again (that would scroll the picker).
  function _clampSelection() {
    const list = filtered
    if (list.length === 0) {
      selectedIndex = 0
      return
    }
    if (selectedIndex >= list.length)
      selectedIndex = list.length - 1
    else if (selectedIndex < 0)
      selectedIndex = 0
  }

  // Queue the cards around the selection first, then the rest of the library.
  function _warmThumbs() {
    if (liveMode || !visible)
      return
    const list = filtered
    if (list.length > 0) {
      const start = Math.max(0, Math.floor(selectedIndex / columns) * columns - columns)
      const end = Math.min(list.length, start + columns * (rowsVisible + 2))
      for (let i = start; i < end; i++)
        WallpaperThumbs.ensure(list[i], true)
    }
    WallpaperThumbs.warmUp()
  }

  function activateAt(idx) {
    const list = filtered
    if (idx < 0 || idx >= list.length)
      return
    if (liveMode)
      WallpaperState.setLiveFile(list[idx], true, true)
    else
      WallpaperState.setStatic(list[idx], true, true)
    close()
  }

  function setPath(path) {
    if (!path)
      return
    if (liveMode)
      WallpaperState.setLiveFile(path, true, true)
    else
      WallpaperState.setStatic(path, true, true)
    close()
  }

  function previewPath(path) {
    if (!path)
      return
    if (liveMode)
      WallpaperState.setLiveFile(path, true, false)
    else
      WallpaperState.setStatic(path, true, false)
    close()
  }

  function move(delta) {
    _markKeyboard()
    const n = filtered.length
    if (n === 0)
      return
    let ni = selectedIndex + delta
    if (ni < 0) ni = n - 1
    if (ni >= n) ni = 0
    selectedIndex = ni
  }

  function moveNoWrap(delta) {
    _markKeyboard()
    const n = filtered.length
    if (n === 0)
      return
    const ni = selectedIndex + delta
    if (ni < 0 || ni >= n)
      return
    selectedIndex = ni
  }

  // Left/right stay on the current row: the cursor stops at the row's edges
  // instead of hopping into the row above or below.
  function moveInRow(delta) {
    _markKeyboard()
    const n = filtered.length
    if (n === 0)
      return
    const cols = columns
    const col = selectedIndex % cols
    if (delta > 0) {
      if (col === cols - 1 || selectedIndex + delta >= n)
        return
    } else if (col === 0) {
      return
    }
    selectedIndex += delta
  }

  // Reported by the inner GridView (outer functions cannot see its ids).
  property real _gridHeight: 0

  function pageRows() {
    if (_gridHeight > 0 && cellHeight > 0)
      return Math.max(1, Math.floor(_gridHeight / cellHeight))
    return rowsVisible
  }

  function pageMove(dir) {
    _markKeyboard()
    const n = filtered.length
    if (n === 0)
      return
    const cols = columns
    const col = selectedIndex % cols
    const row = Math.floor(selectedIndex / cols)
    const rows = Math.ceil(n / cols)
    let nr = row + dir * pageRows()
    if (nr < 0) nr = 0
    if (nr >= rows) nr = rows - 1
    let ni = nr * cols + col
    if (ni >= n) {
      for (let r = rows - 1; r >= 0; r--) {
        const cand = r * cols + col
        if (cand < n) { ni = cand; break }
      }
      if (ni >= n) ni = n - 1
    }
    selectedIndex = ni
  }

  function goHome() { _markKeyboard(); if (filtered.length > 0) selectedIndex = 0 }
  function goEnd() { _markKeyboard(); if (filtered.length > 0) selectedIndex = filtered.length - 1 }

  onQueryChanged: selectedIndex = 0
  onSelectedCategoryChanged: selectedIndex = 0

  onSelectedIndexChanged: _warmThumbs()

  Connections {
    target: WallpaperLibrary
    function onRevisionChanged() {
      if (!root.visible)
        return
      // A rescan must not move the view: only finish the pending initial sync
      // or clamp a now-out-of-range cursor.
      if (root._pendingSync)
        root._syncSelection()
      else
        root._clampSelection()
      root._warmThumbs()
    }
  }

  LazyLoader {
    active: root._built

    Variants {
      model: Quickshell.screens

      PanelWindow {
        required property var modelData
        screen: modelData
        visible: root.visible
        color: "transparent"
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
        WlrLayershell.namespace: root.liveMode ? "quickshell-livewall" : "quickshell-wallpaper"
        anchors { top: true; bottom: true; left: true; right: true }

        MouseArea { anchors.fill: parent; onClicked: root.close() }
        Rectangle { anchors.fill: parent; color: Theme.dim }

        Rectangle {
          id: container
          // Both panels are exactly tall enough for their rows; the width is
          // the static grid's four columns, or the live aspect ratio.
          readonly property int frame: 32   // 16px on each side of the layout
          width: root.liveMode
            ? Math.min(Math.round(height * root.liveAspectRatio), parent.width - 40)
            : Math.min(root.columns * root.staticColumnWidth + frame, parent.width - 40)
          height: Math.min(content.implicitHeight + frame, parent.height - 40)
          anchors.centerIn: parent
          radius: Theme.radiusLg
          color: Theme.bg
          border.color: Theme.border
          border.width: 1
          focus: true

          Keys.onPressed: event => {
            const hasAlt = (event.modifiers & Qt.AltModifier) || event.key === Qt.Key_Alt
            if (hasAlt)
              root._altHeld = true
            if ((event.modifiers & Qt.AltModifier) && root.handleAltCategory(event.key)) {
              event.accepted = true
              return
            }
            const inSearch = searchField.activeFocus
            if (event.key === Qt.Key_Escape) { root.close(); event.accepted = true }
            else if (event.key === Qt.Key_Slash && !inSearch && !(event.modifiers & Qt.AltModifier)) {
              searchField.forceActiveFocus(); event.accepted = true
            } else if (event.key === Qt.Key_R && !inSearch && !(event.modifiers & Qt.AltModifier)
                       && !(event.modifiers & Qt.ControlModifier)) {
              WallpaperLibrary.reload(); event.accepted = true
            }
          }
          Keys.onReleased: event => {
            if (event.key === Qt.Key_Alt) root._altHeld = false
            else root._altHeld = Boolean(event.modifiers & Qt.AltModifier)
          }

          MouseArea {
            anchors.fill: parent
            hoverEnabled: true
            onPositionChanged: if (root._blockHover) root._blockHover = false
            onClicked: {}
          }

          ColumnLayout {
            id: content
            anchors.fill: parent
            anchors.margins: 16
            spacing: 12

            RowLayout {
              Layout.fillWidth: true
              Layout.preferredHeight: 32
              spacing: 10

              Rectangle {
                width: 32; height: 32; radius: 8
                color: Theme.surface; border.color: Theme.border; border.width: 1
                Text {
                  anchors.centerIn: parent
                  text: root.liveMode ? "\uf03d" : "\uf03e"
                  color: Theme.fg; font.family: Theme.nerdFont; font.pixelSize: 14
                }
              }

              ColumnLayout {
                spacing: 2
                Text {
                  text: root.liveMode ? "Live Wallpaper" : "Wallpaper"
                  color: Theme.fg; font.family: Theme.monoFont; font.pixelSize: 14; font.bold: true
                }
                Text {
                  text: root.filtered.length + (root.liveMode ? " videos" : " wallpapers")
                        + (!root.liveMode && root.selectedCategory !== "All" ? " · " + root.selectedCategory : "")
                  color: Theme.fg; opacity: 0.55; font.family: Theme.monoFont; font.pixelSize: 11
                }
              }

              Item { Layout.fillWidth: true }

              Rectangle {
                visible: root.liveMode
                width: 90; height: 28; radius: 14
                color: WallpaperState.isLiveActive ? Theme.accent : Theme.surface
                border.color: WallpaperState.isLiveActive ? Theme.accent : Theme.border; border.width: 1
                RowLayout {
                  anchors.centerIn: parent; spacing: 6
                  Rectangle {
                    width: 10; height: 10; radius: 5
                    color: WallpaperState.isLiveActive ? Theme.bg : Qt.alpha(Theme.fg, 0.3)
                  }
                  Text {
                    text: WallpaperState.isLiveActive ? "Live" : "Static"
                    color: WallpaperState.isLiveActive ? Theme.bg : Theme.fg
                    font.family: Theme.monoFont; font.pixelSize: 11; font.bold: true
                  }
                }
                MouseArea {
                  anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                  onClicked: root.toggleModeRequested()
                }
              }

              Rectangle {
                width: 28; height: 28; radius: 14
                color: Theme.surface; border.color: Theme.border; border.width: 1
                Text {
                  anchors.centerIn: parent; text: "\uf021"; color: Theme.fg; opacity: 0.6
                  font.family: Theme.nerdFont; font.pixelSize: 11
                }
                MouseArea {
                  anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                  onClicked: WallpaperLibrary.reload()
                }
              }

              Rectangle {
                width: 28; height: 28; radius: 14
                color: Theme.surface; border.color: Theme.border; border.width: 1
                Text {
                  anchors.centerIn: parent; text: "\uf00d"; color: Theme.fg; opacity: 0.55
                  font.family: Theme.nerdFont; font.pixelSize: 11
                }
                MouseArea {
                  anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                  onClicked: root.close()
                }
              }
            }

            Rectangle {
              Layout.fillWidth: true; height: 42; radius: Theme.radiusMd
              color: Theme.surface
              border.color: searchField.activeFocus ? Qt.alpha(Theme.fg, 0.40) : Theme.border
              border.width: 1

              RowLayout {
                anchors.fill: parent; anchors.leftMargin: 12; anchors.rightMargin: 12; spacing: 8
                Text {
                  text: "\uf002"; color: Theme.fg; opacity: 0.55
                  font.family: Theme.nerdFont; font.pixelSize: 14
                }
                TextInput {
                  id: searchField
                  Layout.fillWidth: true
                  color: Theme.fg; font.family: Theme.monoFont; font.pixelSize: 14
                  focus: true; activeFocusOnTab: false
                  onTextChanged: root.query = text
                  onAccepted: root.activateAt(root.selectedIndex)
                  Keys.onPressed: event => {
                    const hasAlt = (event.modifiers & Qt.AltModifier) || event.key === Qt.Key_Alt
                    if (hasAlt)
                      root._altHeld = true
                    if ((event.modifiers & Qt.AltModifier) && root.handleAltCategory(event.key)) {
                      event.accepted = true
                      return
                    }
                    if (event.key === Qt.Key_Escape) { root.close(); event.accepted = true }
                    else if (event.key === Qt.Key_Backtab) { root.move(-1); event.accepted = true }
                    else if (event.key === Qt.Key_Tab) {
                      if (event.modifiers & Qt.ShiftModifier) root.move(-1)
                      else root.move(1)
                      event.accepted = true
                    } else if (event.key === Qt.Key_Down) { root.moveNoWrap(root.columns); event.accepted = true }
                    else if (event.key === Qt.Key_Up) { root.moveNoWrap(-root.columns); event.accepted = true }
                    else if (event.key === Qt.Key_Right) { root.moveInRow(1); event.accepted = true }
                    else if (event.key === Qt.Key_Left) { root.moveInRow(-1); event.accepted = true }
                    else if (event.key === Qt.Key_Home) { root.goHome(); event.accepted = true }
                    else if (event.key === Qt.Key_End) { root.goEnd(); event.accepted = true }
                    else if (event.key === Qt.Key_PageUp) { root.pageMove(-1); event.accepted = true }
                    else if (event.key === Qt.Key_PageDown) { root.pageMove(1); event.accepted = true }
                    else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                      root.activateAt(root.selectedIndex); event.accepted = true
                    }
                  }
                  Keys.onReleased: event => {
                    if (event.key === Qt.Key_Alt) root._altHeld = false
                    else root._altHeld = Boolean(event.modifiers & Qt.AltModifier)
                  }
                  Text {
                    anchors.left: parent.left; anchors.verticalCenter: parent.verticalCenter
                    text: root.liveMode ? "Search live…" : "Search wallpapers…"
                    color: Theme.fg; opacity: 0.45; font.family: Theme.monoFont; font.pixelSize: 14
                    visible: searchField.text === ""
                  }
                }
                Text {
                  visible: searchField.text !== ""; text: "\uf00d"; color: Theme.fg; opacity: 0.55
                  font.family: Theme.nerdFont; font.pixelSize: 12
                  MouseArea {
                    anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                    onClicked: { searchField.text = ""; root.query = "" }
                  }
                }
              }
            }

            Flickable {
              id: catFlick
              visible: !root.liveMode
              Layout.fillWidth: true; height: visible ? 32 : 0
              contentWidth: catRow.width; contentHeight: 32; clip: true
              LayoutMirroring.enabled: false
              flickableDirection: Flickable.HorizontalFlick
              boundsBehavior: Flickable.StopAtBounds

              RowLayout {
                id: catRow
                height: 32; spacing: 8
                x: Math.max(0, (catFlick.width - width) / 2)
                Repeater {
                  model: root.categories
                  Rectangle {
                    required property var modelData
                    height: 28; width: catLabel.width + 22; radius: 14
                    color: root.selectedCategory === modelData.key ? Theme.fg : Theme.surface
                    border.color: root.selectedCategory === modelData.key ? Theme.fg : Theme.border
                    border.width: 1
                    Text {
                      id: catLabel
                      anchors.centerIn: parent
                      text: root.categoryHint(modelData.label, modelData.key)
                      textFormat: root._altHeld ? Text.RichText : Text.PlainText
                      color: root.selectedCategory === modelData.key ? Theme.bg : Theme.fg
                      font.family: Theme.monoFont; font.pixelSize: 11
                      font.bold: root.selectedCategory === modelData.key
                    }
                    MouseArea {
                      anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                      onClicked: root.selectedCategory = modelData.key
                    }
                  }
                }
              }
            }

            Item {
              id: sepContainer
              Layout.fillWidth: true
              Layout.preferredHeight: 6
              Rectangle {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                height: 1
                color: Theme.border
                opacity: 0.6
              }
              Rectangle {
                id: sepThumb
                height: 3
                radius: 1.5
                width: Math.max(32, sepContainer.width * (grid ? grid.visibleArea.heightRatio : 0))
                y: (sepContainer.height - height) / 2
                x: {
                  if (!grid || grid.contentHeight <= grid.height) return 0
                  const maxY = grid.contentHeight - grid.height
                  return (grid.contentY / Math.max(1, maxY)) * (sepContainer.width - width)
                }
                color: sepMouse.containsMouse || sepMouse.drag.active ? Theme.fg : Qt.alpha(Theme.fg, 0.55)
                visible: grid && grid.contentHeight > grid.height
              }
              MouseArea {
                id: sepMouse
                anchors.fill: parent
                hoverEnabled: true
                drag.target: sepThumb
                drag.axis: Drag.XAxis
                drag.minimumX: 0
                drag.maximumX: sepContainer.width - sepThumb.width
                onPositionChanged: if (drag.active) {
                  const ratio = sepThumb.x / Math.max(1, sepContainer.width - sepThumb.width)
                  if (grid) grid.contentY = ratio * (grid.contentHeight - grid.height)
                }
                onPressed: mouse => {
                  if (mouse.x < sepThumb.x || mouse.x > sepThumb.x + sepThumb.width) {
                    const ratio = (mouse.x - sepThumb.width / 2) / Math.max(1, sepContainer.width - sepThumb.width)
                    const clamped = Math.max(0, Math.min(1, ratio))
                    if (grid) grid.contentY = clamped * (grid.contentHeight - grid.height)
                  }
                }
                onWheel: wheel => wheel.accepted = false
              }
            }

            Item {
              id: gridHost
              Layout.fillWidth: true
              Layout.fillHeight: true
              Layout.preferredHeight: root.rowsVisible * root.cellHeight
              clip: true

              GridView {
                id: grid
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                anchors.horizontalCenter: parent.horizontalCenter
                width: root.liveMode ? parent.width
                                     : Math.min(parent.width, root.columns * root.staticColumnWidth)
                clip: true
                cellWidth: root.liveMode ? width : root.staticColumnWidth
                cellHeight: root.cellHeight
                cacheBuffer: root.cellHeight * 2
                model: root.filtered
                currentIndex: root.selectedIndex
                highlightMoveDuration: 80

                // The grid moves in whole pages: the view snaps to the page
                // that holds the cursor instead of scrolling a row at a time.
                function snapPage(idx) {
                  if (idx < 0) return
                  const size = root.pageRows() * root.columns
                  positionViewAtIndex(Math.floor(idx / size) * size, GridView.Beginning)
                }
                // First paint has to be on the right page: the panel is rebuilt
                // on every open, and waiting for the index would show page 0
                // for a frame.
                function positionNow() {
                  const rows = root.pageRows()
                  const cols = root.columns
                  if (rows <= 0 || cols <= 0) return
                  const page = Math.floor(Math.max(0, currentIndex) / (rows * cols))
                  positionViewAtIndex(page * rows * cols, GridView.Beginning)
                }
                Component.onCompleted: positionNow()
                onCountChanged: positionNow()
                onCurrentIndexChanged: {
                  root.selectedIndex = currentIndex
                  if (root._syncing) {
                    if (root.visible) positionNow()
                    return
                  }
                  root._pendingSync = false
                  if (root.visible) snapPage(currentIndex)
                }
                // The panel is mapped once the cursor is on the right page, so
                // the first visible frame is already the correct one.
                Connections {
                  target: root
                  function onVisibleChanged() {
                    if (root.visible) grid.positionNow()
                  }
                }
                onHeightChanged: {
                  root._gridHeight = height
                  positionNow()
                }

                WheelHandler {
                  acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                  onWheel: event => {
                    const delta = event.angleDelta.y
                    if (delta === 0) return
                    const step = root.rowsVisible * grid.cellHeight
                    const dir = delta > 0 ? -1 : 1
                    const maxY = Math.max(0, grid.contentHeight - grid.height)
                    grid.contentY = Math.max(0, Math.min(maxY, grid.contentY + dir * step))
                    event.accepted = true
                  }
                }

                delegate: Rectangle {
                  id: del
                  required property var modelData
                  required property int index
                  readonly property bool isActive: modelData === root.activePath
                  readonly property bool isSelected: root.selectedIndex === index
                  readonly property string thumb: {
                    if (root.liveMode) {
                      root.framesRevision
                      return WallpaperFrames.thumbFor(modelData)
                    }
                    root.thumbsRevision
                    const cached = WallpaperThumbs.thumbFor(modelData)
                    return WallpaperState.fileUrl(cached !== "" ? cached : modelData)
                  }
                  readonly property bool rightEdge: {
                    const row = Math.floor(index / root.columns)
                    const end = Math.min(row * root.columns + root.columns, root.filtered.length) - 1
                    return index === end
                  }

                  width: grid.cellWidth - (rightEdge ? 0 : 8)
                  height: grid.cellHeight - (root.liveMode ? 8 : 8)
                  radius: root.liveMode ? Theme.radiusSm : Theme.radiusMd
                  color: isSelected ? Theme.surfaceHover : Theme.surface
                  border.color: isSelected ? Qt.alpha(Theme.fg, 0.33) : Theme.border
                  border.width: 1
                  clip: true

                  // Live: wide row with a thumbnail.
                  RowLayout {
                    visible: root.liveMode
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 12
                    spacing: 10

                    Rectangle {
                      Layout.preferredWidth: root.liveThumbWidth
                      Layout.preferredHeight: root.liveThumbHeight
                      radius: 6
                      color: Qt.alpha(Theme.fg, 0.06)
                      border.color: Theme.border
                      border.width: 1
                      clip: true

                      Image {
                        anchors.fill: parent
                        source: del.thumb
                        asynchronous: true
                        cache: true
                        mipmap: true
                        fillMode: Image.PreserveAspectCrop
                        visible: del.thumb !== ""
                      }
                      Text {
                        anchors.centerIn: parent
                        visible: del.thumb === ""
                        text: "\uf03d"
                        color: Theme.fg
                        opacity: 0.4
                        font.family: Theme.nerdFont
                        font.pixelSize: 16
                      }
                    }

                    ColumnLayout {
                      Layout.fillWidth: true
                      spacing: 1
                      Text {
                        Layout.fillWidth: true
                        text: WallpaperLibrary.fileName(del.modelData)
                        color: Theme.fg
                        font.family: Theme.monoFont
                        font.pixelSize: 12
                        elide: Text.ElideMiddle
                        font.bold: del.isSelected || del.isActive
                      }
                      Text {
                        Layout.fillWidth: true
                        text: WallpaperLibrary.categoryOf(del.modelData)
                        color: Theme.fg
                        opacity: 0.4
                        font.family: Theme.monoFont
                        font.pixelSize: 10
                      }
                    }

                    Text {
                      visible: del.isActive
                      text: "active"
                      color: Theme.accent
                      font.family: Theme.monoFont
                      font.pixelSize: 10
                      font.bold: true
                    }
                  }

                  // Static: card with a thumbnail and a name bar.
                  Item {
                    visible: !root.liveMode
                    anchors.fill: parent

                    Image {
                      anchors.fill: parent
                      anchors.margins: 4
                      source: del.thumb
                      asynchronous: true
                      cache: true
                      fillMode: Image.PreserveAspectCrop
                      smooth: true
                      sourceSize.width: 460
                      sourceSize.height: 280
                    }

                    Rectangle {
                      anchors.left: parent.left
                      anchors.right: parent.right
                      anchors.bottom: parent.bottom
                      height: 26
                      radius: Theme.radiusMd
                      topLeftRadius: 0
                      topRightRadius: 0
                      bottomLeftRadius: Theme.radiusMd
                      bottomRightRadius: Theme.radiusMd
                      color: del.isSelected ? Theme.fg : Theme.bg
                      opacity: del.isSelected ? 0.92 : 0.78
                      clip: true
                      Text {
                        anchors.centerIn: parent
                        width: parent.width - 8
                        text: WallpaperLibrary.fileName(del.modelData)
                        color: del.isSelected ? Theme.bg : Theme.fg
                        font.family: Theme.monoFont
                        font.pixelSize: 10
                        elide: Text.ElideMiddle
                        horizontalAlignment: Text.AlignHCenter
                      }
                    }

                    Rectangle {
                      visible: del.isActive
                      width: 22; height: 22; radius: 11
                      color: Theme.accent
                      border.color: Theme.bg
                      border.width: 1
                      anchors.top: parent.top
                      anchors.right: parent.right
                      anchors.topMargin: 8
                      anchors.rightMargin: 8
                      Text {
                        anchors.centerIn: parent
                        text: "\uf00c"
                        color: Theme.bg
                        font.family: Theme.nerdFont
                        font.pixelSize: 11
                      }
                    }
                  }

                  MouseArea {
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                      if (root.selectedIndex === del.index)
                        root.activateAt(del.index)
                      else
                        root.selectedIndex = del.index
                    }
                  }
                }

                Text {
                  anchors.centerIn: parent
                  visible: root.filtered.length === 0
                  text: {
                    if (root.query !== "")
                      return "No match"
                    return root.liveMode ? "No live wallpapers in ~/Backgrounds/Live"
                                         : "No wallpapers"
                  }
                  color: Theme.fg
                  opacity: 0.55
                  font.family: Theme.monoFont
                  font.pixelSize: 13
                }
              }
            }

            RowLayout {
              Layout.alignment: Qt.AlignHCenter
              spacing: 10
              Text {
                visible: root.liveMode && WallpaperState.isLiveActive
                text: "auto-pause when any tiled window or fullscreen is open"
                color: Theme.fg; opacity: 0.35
                font.family: Theme.monoFont; font.pixelSize: 10
              }
              Text {
                text: "↵ " + (root.liveMode ? "Set active" : "Set wallpaper")
                color: Theme.fg; opacity: 0.85
                font.family: Theme.monoFont; font.pixelSize: 10; font.bold: true
              }
              Rectangle { width: 1; height: 10; color: Theme.border; opacity: 0.6 }
              Text {
                text: "Esc Close"
                color: Theme.fg; opacity: 0.85
                font.family: Theme.monoFont; font.pixelSize: 10; font.bold: true
              }
            }
          }

          // The panel outlives a close now, so focus has to be handed back to
          // the search field every time it is mapped again.
          Component.onCompleted: searchField.forceActiveFocus()
          Connections {
            target: root
            function onVisibleChanged() {
              if (root.visible)
                searchField.forceActiveFocus()
            }
          }
        }
      }
    }
  }

  function toggleModeRequested() {
    WallpaperState.toggleMode()
  }
}
