import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import QtQuick
import QtQuick.Shapes
import QtQuick.Controls as Controls
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "ClipboardHistory.js" as ClipboardHistory


Item {
  id: root

  readonly property string omarchyBin: "/usr/share/omarchy/bin"
  property bool opened: false
  property string filterText: ""
  property int selectedIndex: 0
  property bool cursorActive: false
  property bool clearConfirmOpen: false
  property bool previewVisible: true
  property bool pointerNavigation: false
  property var history: []

  readonly property string pluginDir: decodeURIComponent(Qt.resolvedUrl(".").toString().replace(/^file:\/\//, "").replace(/\/$/, ""))
  readonly property string captureScript: pluginDir + "/capture.sh"
  readonly property string stateHelper: pluginDir + "/clipboard-state"
  readonly property var processEnvironment: ({
    PATH: "/usr/bin:/bin",
    HOME: Quickshell.env("HOME"),
    XDG_STATE_HOME: Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state",
    XDG_RUNTIME_DIR: Quickshell.env("XDG_RUNTIME_DIR"),
    WAYLAND_DISPLAY: Quickshell.env("WAYLAND_DISPLAY"),
    LANG: "C.UTF-8"
  })
  property string pendingState: ""
  property bool captureStarted: false
  property bool stopping: false
  readonly property int finiteOutputLimit: 262144
  readonly property int historyRetentionDays: 30
  readonly property int idleHideMs: 30000
  property int typeIndex: 0

  // Omarchy updates these roles in place on theme changes. Keep the reading
  // surface opaque so desktop text cannot bleed through the clipboard.
  readonly property color background: Util.alpha(Commons.Color.menu.background, 1)
  readonly property color foreground: readable(Commons.Color.menu.text, background)
  readonly property color muted: readable(Util.mix(background, foreground, 0.72), background)
  readonly property color border: Util.mix(background, foreground, 0.19)
  readonly property var borderSpec: Border.flat(Util.mix(background, foreground, 0.32), 1)
  readonly property color scrim: Commons.Color.menu.scrim
  readonly property color accent: readable(Commons.Color.accent, background, 3)
  readonly property color accentInk: readable(background, accent)
  readonly property color danger: readable(Commons.Color.urgent, menuBackground)
  readonly property color dangerInk: readable(background, danger)
  readonly property color menuBackground: background
  readonly property color hoverBackground: tint(accent, 0.09, foreground)
  readonly property color keyBackground: tint(foreground, 0.09, muted)
  readonly property color selectedBackground: Util.mix(background, accent, 0.19)
  readonly property color selectedText: readable(foreground, selectedBackground)
  readonly property color pressedBackground: tint(accent, 0.28, selectedText, selectedBackground)
  readonly property color focusBorder: readable(accent, selectedBackground, 3)

  function contrast(a, b) {
    var x = Util.luminance(a) + 0.05
    var y = Util.luminance(b) + 0.05
    return Math.max(x, y) / Math.min(x, y)
  }

  // Preserve the original hue as far as possible, including on low-contrast themes.
  function readable(preferred, surface, minimum = 4.5) {
    var ink = Util.alpha(preferred, 1)
    if (contrast(ink, surface) >= minimum) return ink
    var end = Util.luminance(surface) > 0.179 ? Qt.rgba(0, 0, 0, 1) : Qt.rgba(1, 1, 1, 1)
    for (var step = 1; step < 10; step++) {
      var candidate = Util.mix(ink, end, step / 10)
      if (contrast(candidate, surface) >= minimum) return candidate
    }
    return end
  }

  function tint(color, weight, ink, fallback = background) {
    var fill = Util.mix(background, color, weight)
    return contrast(ink, fill) >= 4.5 ? fill : fallback
  }
  readonly property int cornerRadius: Style.space(14)
  property string fontFamily: Quickshell.env("OMARCHY_MENU_FONT") || "Noto Sans"
  property int contentMargin: 0
  property int headerHeight: Style.space(54)
  property int footerHeight: Style.space(36)
  property int cardWidth: Math.min(Style.space(root.previewVisible ? 980 : 620), panel.width * 0.9)
  property int cardHeight: Math.min(Style.space(620), panel.height * 0.86)
  property int rowHeight: Math.max(Style.space(44), Style.font.body + Style.space(20))
  property int historyLimit: 300

  function open(payloadJson) {
    root.opened = true
    root.typeIndex = 0
    root.filterText = ""
    root.selectedIndex = 0
    root.cursorActive = true
    root.pointerNavigation = false
    root.disarmPointer()
    root.rebuildDisplay(true)
    pinnedList.positionViewAtBeginning()
    resultList.positionViewAtBeginning()
    idleHideTimer.restart()
    Qt.callLater(function() { keyCatcher.forceActiveFocus() })
  }

  function close() {
    root.pointerNavigation = false
    root.cancelClearHistory()
    root.opened = false
  }

  function toggle() {
    if (root.opened) root.close()
    else root.open("{}")
  }

  function normalizeEntry(value) {
    return ClipboardHistory.normalizeEntry(value)
  }

  function entryKey(entry) {
    return ClipboardHistory.entryKey(entry)
  }

  function loadHistory(raw) {
    var now = Date.now()
    var loaded = ClipboardHistory.parseHistory(raw)
    var changed = false
    for (var i = 0; i < loaded.length; i++) {
      if (loaded[i].storedAt === undefined) {
        loaded[i].storedAt = now
        changed = true
      }
    }
    root.history = ClipboardHistory.expireHistory(loaded, now, root.historyRetentionDays)
    if (root.history.length !== loaded.length) changed = true
    if (changed) root.saveHistory()
    if (root.opened) root.rebuildDisplay()
  }

  function expireHistory() {
    var next = ClipboardHistory.expireHistory(root.history, Date.now(), root.historyRetentionDays)
    if (next.length === root.history.length) return
    root.history = next
    root.saveHistory()
    if (root.opened) root.rebuildDisplay()
  }

  function keepOpen() {
    if (root.opened) idleHideTimer.restart()
  }

  function saveHistory() {
    root.pendingState = JSON.stringify(root.history.slice(0, root.historyLimit))
    root.flushState()
  }

  function flushState() {
    if (stateWriteProc.running || !root.pendingState) return
    stateWriteProc.payload = root.pendingState
    root.pendingState = ""
    stateWriteProc.running = true
  }

  function startCapture() {
    if (root.captureStarted) return
    root.captureStarted = true
    currentProc.running = true
    textWatcher.start()
    imageWatcher.start()
  }

  function addClipboardEntry(entry) {
    var normalized = ClipboardHistory.normalizeEntry(entry)
    if (!normalized) return

    normalized.storedAt = Date.now()
    root.history = ClipboardHistory.addEntry(root.history, normalized, root.historyLimit)
    root.saveHistory()
    if (root.opened) root.rebuildDisplay()
  }

  function addClipboardJson(line) {
    root.addClipboardEntry(ClipboardHistory.parseEntryJson(line))
  }

  function requestClearHistory() {
    if (!root.history.some(function(entry) { return !entry.pinned })) return
    clearConfirm.selectedIndex = 1
    root.clearConfirmOpen = true
  }

  function cancelClearHistory() {
    root.clearConfirmOpen = false
    root.disarmPointer()
    Qt.callLater(function() { keyCatcher.forceActiveFocus() })
  }

  function confirmClearHistory() {
    root.history = ClipboardHistory.clearHistory(root.history)
    root.saveHistory()
    root.selectedIndex = 0
    root.cursorActive = false
    root.disarmPointer()
    root.clearConfirmOpen = false
    root.rebuildDisplay()
    Qt.callLater(function() { keyCatcher.forceActiveFocus() })
  }

  function removeDisplayIndex(index) {
    if (index < 0 || index >= displayModel.count) return

    var row = displayModel.get(index)
    if (row.entryType === "section") return
    root.history = ClipboardHistory.removeEntryAt(root.history, row.historyIndex)
    root.saveHistory()

    if (displayModel.count <= 1) {
      root.selectedIndex = 0
      root.cursorActive = false
    } else if (root.selectedIndex >= displayModel.count - 1) {
      root.selectedIndex = displayModel.count - 2
    }

    root.disarmPointer()
    root.rebuildDisplay()
  }

  function togglePinIndex(index) {
    if (index < 0 || index >= displayModel.count) return
    var target = displayModel.get(index).historyIndex
    if (target < 0) return
    var key = root.entryKey(root.history[target])
    root.history = ClipboardHistory.togglePinAt(root.history, target)
    root.saveHistory()
    root.disarmPointer()
    root.rebuildDisplay()
    for (var i = 0; i < displayModel.count; i++) {
      var source = displayModel.get(i).historyIndex
      if (source >= 0 && root.entryKey(root.history[source]) === key) {
        root.selectedIndex = i
        break
      }
    }
  }

  function movePinnedIndex(index, direction) {
    if (index < 0 || index >= displayModel.count) return
    var row = displayModel.get(index)
    if (!row.pinned) return
    root.history = ClipboardHistory.movePinnedAt(root.history, row.historyIndex, direction)
    root.saveHistory()
    root.rebuildDisplay()
    root.selectedIndex = Math.max(1, Math.min(index + direction, displayModel.count - 1))
  }

  function rebuildDisplay(resetSelection) {
    if (rowMenu.visible) rowMenu.close()
    var rows = ClipboardHistory.displayRows(root.history, root.filterText, root.historyLimit, picker.kinds[root.typeIndex])
    if (resetSelection) root.selectedIndex = ClipboardHistory.firstHistoryIndex(rows)

    displayModel.clear()
    pinnedModel.clear()
    historyModel.clear()
    for (var i = 0; i < rows.length; i++) {
      var row = rows[i]
      var displayRow = {
        entryType: row.entryType,
        fullText: row.fullText,
        previewText: row.previewText,
        previewImage: row.previewImage ? Util.fileUrl(row.previewImage) : "",
        path: row.path,
        mime: row.mime,
        historyIndex: row.index,
        storedAt: row.index >= 0 ? Number(root.history[row.index].storedAt || 0) : 0.0,
        pinned: row.pinned,
        quickNumber: row.quickNumber,
        contentKind: row.contentKind,
        displayIndex: i
      }
      displayModel.append(displayRow)
      if (row.entryType === "section") continue
      if (row.pinned) {
        pinnedModel.append(displayRow)
      } else {
        historyModel.append(displayRow)
      }
    }

    if (displayModel.count === 0) selectedIndex = 0
    else if (selectedIndex >= displayModel.count) selectedIndex = displayModel.count - 1
    else if (selectedIndex < 0) selectedIndex = 0
    if (displayModel.count > 0 && selectedIndex >= 0 && displayModel.get(selectedIndex).entryType === "section") selectedIndex++

    Qt.callLater(function() {
      if (displayModel.count > 0 && root.selectedIndex >= 0) root.positionSelectedIndex()
    })
  }

  function select(delta) {
    if (displayModel.count === 0) return
    root.disarmPointer()
    if (!cursorActive) {
      cursorActive = true
      selectedIndex = delta < 0 ? displayModel.count - 1 : 1
    } else {
      var next = selectedIndex
      var step = delta < 0 ? -1 : 1
      for (var i = 0; i < Math.abs(delta); i++) {
        do next = (next + step + displayModel.count) % displayModel.count
        while (displayModel.get(next).entryType === "section")
      }
      selectedIndex = next
    }
    root.positionSelectedIndex()
  }

  function selectAbsolute(index) {
    if (displayModel.count === 0) return
    root.disarmPointer()
    root.cursorActive = true
    root.selectedIndex = Math.max(0, Math.min(index, displayModel.count - 1))
    if (displayModel.get(root.selectedIndex).entryType === "section") {
      root.selectedIndex = Math.min(root.selectedIndex + 1, displayModel.count - 1)
      if (displayModel.get(root.selectedIndex).entryType === "section") root.selectedIndex = Math.max(0, root.selectedIndex - 1)
    }
    root.positionSelectedIndex()
  }

  function setFilter(nextFilter) {
    root.filterText = nextFilter
    root.selectedIndex = 0
    root.cursorActive = true
    root.disarmPointer()
    root.rebuildDisplay()
  }

  function disarmPointer() {
    pointerGate.reset()
  }

  function selectFromPointer(index, item, mouse) {
    if (!pointerGate.moved(item, mouse)) return
    root.cursorActive = true
    root.selectedIndex = index
  }

  function activateIndex(index) {
    if (index < 0 || index >= displayModel.count) return
    var row = displayModel.get(index)
    if (row.entryType === "section") return
    root.applySelected(row)
  }

  function copyIndex(index) {
    if (index < 0 || index >= displayModel.count) return
    var row = displayModel.get(index)
    if (row.entryType === "section") return
    root.copySelected(row)
  }

  function openIndex(index) {
    if (index < 0 || index >= displayModel.count) return
    var row = displayModel.get(index)
    if (row.entryType === "section") return
    root.openSelected(row)
  }

  function applySelected(row) {
    if (!row) return
    root.opened = false
    if (row.entryType === "image") {
      Quickshell.execDetached([root.omarchyBin + "/omarchy-clipboard-paste-file", row.mime, row.path])
    } else if (row.fullText) {
      Quickshell.execDetached([root.omarchyBin + "/omarchy-clipboard-paste-text", "--shift-insert", "--history-index", String(row.historyIndex)])
    }
  }

  function copySelected(row) {
    if (!row) return
    root.opened = false
    if (row.entryType === "image") {
      Quickshell.execDetached([root.omarchyBin + "/omarchy-clipboard-paste-file", "--copy-only", row.mime, row.path])
    } else if (row.fullText) {
      Quickshell.execDetached([root.omarchyBin + "/omarchy-clipboard-paste-text", "--copy-only", "--history-index", String(row.historyIndex)])
    }
  }

  function openSelected(row) {
    if (!row) return
    root.opened = false
    Quickshell.execDetached([root.omarchyBin + "/omarchy-clipboard-open", "--history-index", String(row.historyIndex)])
  }

  Component.onCompleted: stateReadProc.running = true
  Component.onDestruction: {
    root.stopping = true
    textWatcher.stop()
    imageWatcher.stop()
  }

  ListModel { id: displayModel }
  ListModel { id: pinnedModel }
  ListModel { id: historyModel }

  function positionSelectedIndex() {
    for (var i = 0; i < pinnedModel.count; i++) {
      if (pinnedModel.get(i).displayIndex === root.selectedIndex) {
        pinnedList.positionViewAtIndex(i, ListView.Contain)
        return
      }
    }
    for (var j = 0; j < historyModel.count; j++) {
      if (historyModel.get(j).displayIndex === root.selectedIndex) {
        resultList.positionViewAtIndex(j, ListView.Contain)
        return
      }
    }
  }

  PointerMoveGate {
    id: pointerGate
    referenceItem: card
  }

  Process {
    id: stateReadProc
    property bool overflow: false
    command: ["/usr/bin/timeout", "--signal=TERM", "--kill-after=1s", "3s", "/usr/bin/python3", root.stateHelper, "read"]
    clearEnvironment: true
    environment: root.processEnvironment
    onStarted: overflow = false
    stdout: StdioCollector {
      id: stateReadOut
      waitForEnd: false
      onDataChanged: if (data.byteLength > root.finiteOutputLimit) {
        stateReadProc.overflow = true
        stateReadProc.signal(15)
      }
      onStreamFinished: {
        root.loadHistory(stateReadProc.overflow ? "[]" : text)
        root.startCapture()
      }
    }
  }

  Process {
    id: stateWriteProc
    property string payload: ""
    command: ["/usr/bin/timeout", "--signal=TERM", "--kill-after=1s", "3s", "/usr/bin/python3", root.stateHelper, "write"]
    stdinEnabled: true
    clearEnvironment: true
    environment: root.processEnvironment
    onStarted: {
      write(payload + "\n")
      payload = ""
    }
    onExited: root.flushState()
  }

  Process {
    id: currentProc
    property bool overflow: false
    command: ["/usr/bin/timeout", "--signal=TERM", "--kill-after=1s", "5s", root.captureScript]
    clearEnvironment: true
    environment: root.processEnvironment
    onStarted: overflow = false
    stdout: StdioCollector {
      id: currentOut
      waitForEnd: false
      onDataChanged: if (data.byteLength > root.finiteOutputLimit) {
        currentProc.overflow = true
        currentProc.signal(15)
      }
      onStreamFinished: if (!currentProc.overflow) root.addClipboardJson(text)
    }
  }

  // Keep text and image capture lifecycles identical; each watcher owns its
  // stream guard and restart timer.
  ClipboardWatcher {
    id: textWatcher
    mimeType: "text"
    captureScript: root.captureScript
    processEnvironment: root.processEnvironment
    onEntryCaptured: function(line) { root.addClipboardJson(line) }
  }

  ClipboardWatcher {
    id: imageWatcher
    mimeType: "image/png"
    captureScript: root.captureScript
    processEnvironment: root.processEnvironment
    onEntryCaptured: function(line) { root.addClipboardJson(line) }
  }

  Timer {
    id: idleHideTimer
    running: root.opened
    interval: root.idleHideMs
    repeat: false
    onTriggered: {
      if (root.clearConfirmOpen || picker.menuOpen) restart()
      else root.close()
    }
  }

  Timer {
    interval: 24 * 60 * 60 * 1000
    repeat: true
    running: root.captureStarted && !root.stopping
    onTriggered: root.expireHistory()
  }

  PanelWindow {
    id: panel
    visible: root.opened
    anchors { top: true; bottom: true; left: true; right: true }
    color: "transparent"
    WlrLayershell.namespace: "omarchy-clipboard"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
    exclusionMode: ExclusionMode.Ignore

    Rectangle {
      anchors.fill: parent
      color: root.scrim
    }

    MouseArea {
      anchors.fill: parent
      onClicked: root.close()
    }

    BorderSurface {
      id: card
      width: root.cardWidth
      height: root.cardHeight
      radius: root.cornerRadius
      anchors.centerIn: parent
      color: root.background
      borderSpec: root.borderSpec
      padding: root.contentMargin

      MouseArea { anchors.fill: parent; onClicked: {} }
      HoverHandler { onPointChanged: root.keepOpen() }

      Item {
        id: keyCatcher
        anchors.fill: parent
        z: root.clearConfirmOpen ? 20 : 0
        focus: true

        Keys.priority: Keys.BeforeItem
        Keys.onPressed: function(event) {
          root.pointerNavigation = false
          root.keepOpen()
          if (root.clearConfirmOpen) {
            if (clearConfirm.handleKey(event)) event.accepted = true
            return
          }

          if (event.key === Qt.Key_Tab) {
            root.previewVisible = !root.previewVisible
            event.accepted = true
          } else if (event.key === Qt.Key_Escape) {
            if (root.filterText) root.setFilter("")
            else if (root.typeIndex) { root.typeIndex = 0; root.setFilter("") }
            else root.close()
            event.accepted = true
          } else if (Util.editsFilter(event, root.filterText)) {
            root.setFilter(Util.editedFilter(event, root.filterText))
            event.accepted = true
          } else if (event.key === Qt.Key_Delete) {
            if (event.modifiers & Qt.ShiftModifier) root.requestClearHistory()
            else root.removeDisplayIndex(root.selectedIndex)
            event.accepted = true
          } else if (event.key === Qt.Key_P && (event.modifiers & Qt.ControlModifier)) {
            root.togglePinIndex(root.selectedIndex)
            event.accepted = true
          } else if (event.key === Qt.Key_Up) {
            root.select(-1)
            event.accepted = true
          } else if (event.key === Qt.Key_Down) {
            root.select(1)
            event.accepted = true
          } else if (event.key === Qt.Key_PageUp) {
            root.select(-6)
            event.accepted = true
          } else if (event.key === Qt.Key_PageDown) {
            root.select(6)
            event.accepted = true
          } else if (event.key === Qt.Key_Home) {
            root.selectAbsolute(0)
            event.accepted = true
          } else if (event.key === Qt.Key_End) {
            root.selectAbsolute(displayModel.count - 1)
            event.accepted = true
          } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
            if (root.cursorActive && (event.modifiers & Qt.AltModifier)) root.openIndex(root.selectedIndex)
            else if (root.cursorActive && (event.modifiers & Qt.ShiftModifier)) root.copyIndex(root.selectedIndex)
            else if (root.cursorActive) root.activateIndex(root.selectedIndex)
            else if (displayModel.count > 0) root.cursorActive = true
            event.accepted = true
          } else if (event.text && event.text.length === 1 && event.text.charCodeAt(0) >= 32 && event.text.charCodeAt(0) !== 127) {
            root.setFilter(root.filterText + event.text)
            event.accepted = true
          }
        }

        ConfirmDialog {
          id: clearConfirm

          anchors.fill: parent
          opened: root.clearConfirmOpen
          z: 10
          message: "Delete unpinned clipboard history?"
          confirmText: "Delete"
          background: root.background
          foreground: root.foreground
          scrim: root.scrim
          selectedBackground: root.selectedBackground
          selectedText: root.selectedText
          fontFamily: root.fontFamily
          cornerRadius: root.cornerRadius
          onCanceled: root.cancelClearHistory()
          onConfirmed: root.confirmClearHistory()
        }
      }

      Item {
        id: picker
        readonly property bool menuOpen: rowMenu.visible || types.visible
        anchors.fill: parent
        anchors.margins: 1
        readonly property var current: root.selectedIndex >= 0 && root.selectedIndex < displayModel.count ? displayModel.get(root.selectedIndex) : null
        readonly property bool supportsPreview: panel.width * 0.9 >= Style.space(654)
        readonly property bool split: root.previewVisible && supportsPreview && displayModel.count > 0
        readonly property int inset: Style.space(18)
        readonly property int small: Math.max(Style.font.body, Style.space(13))
        readonly property int body: Math.max(Style.font.body, Style.space(15))
        readonly property var kinds: ["", "TEXT", "URL", "CODE", "FILE", "IMG"]
        readonly property var names: ["All Types", "Text", "Links", "Code", "Files", "Images"]

        component Label: Text {
          textFormat: Text.PlainText
          font.family: root.fontFamily
          font.pixelSize: picker.body
          color: root.foreground
          elide: Text.ElideRight
          verticalAlignment: Text.AlignVCenter
        }

        component Glyph: Item {
          id: symbol
          required property string name
          property color ink: root.foreground
          width: Style.space(20)
          height: width
          // Draw small controls on a 16px grid, list icons on a 20px grid.
          readonly property int gridSize: ["pin", "copy", "preview", "down", "clipboard"].includes(name) ? 16 : 20
          Shape {
            width: symbol.gridSize
            height: width
            anchors.centerIn: parent
            scale: symbol.width / width
            preferredRendererType: Shape.CurveRenderer
            ShapePath {
              strokeColor: symbol.ink
              strokeWidth: symbol.gridSize === 16 ? 1.65 : 1.8
              capStyle: ShapePath.RoundCap
              joinStyle: ShapePath.RoundJoin
              fillColor: "transparent"
              PathSvg {
                path: {
                  switch (symbol.name) {
                  case "search": return "M15 8.5A6.5 6.5 0 1 1 2 8.5A6.5 6.5 0 1 1 15 8.5ZM13.2 13.2L18 18"
                  case "paste": return "M5 4H3V18H11M13 4H16V7M6 2H12V6H6ZM10 12H18M15 9L18 12L15 15"
                  case "open": return "M9 4H5Q3 4 3 6V15Q3 17 5 17H14Q16 17 16 15V11M10 10L17 3M11 3H17V9"
                  case "unpin": return "M3 3L17 17M11 3L17 9M12 5L10 7M15 8L13 10M6 8L3 9L11 17L12 14M7 13L3 17"
                  case "up": return "M10 17V3M4 9L10 3L16 9"
                  case "moveDown": return "M10 3V17M4 11L10 17L16 11"
                  case "trash": return "M3 5H17M7 5V3H13V5M5 5L6 17Q6 18 7 18H13Q14 18 14 17L15 5M8.5 9V14M11.5 9V14"
                  case "check": return "M3 10L8 15L17 5"
                  case "down": return "M4 6L8 10L12 6"
                  case "URL": return "M7 13L13 7M5 8L3.2 9.8A4.95 4.95 0 0 0 10.2 16.8L12 15M8 5L9.8 3.2A4.95 4.95 0 0 1 16.8 10.2L15 12"
                  case "CODE": return "M6 6L2 10L6 14M14 6L18 10L14 14M12 3L8 17"
                  case "FILE": return "M2 6Q2 4 4 4H8L10 6H16Q18 6 18 8V15Q18 17 16 17H4Q2 17 2 15ZM2 9H18"
                  case "IMG": return "M5 2H15Q18 2 18 5V15Q18 18 15 18H5Q2 18 2 15V5Q2 2 5 2ZM2 14L7 9L12 14L15 11L18 14M13 6.5H13.5"
                  case "pin": return "M9 2L14 7M10 3L6 6L4 6L3 7L9 13L10 12L10 10L13 6M6 10L2 14"
                  case "copy": return "M8 6H12Q14 6 14 8V12Q14 14 12 14H8Q6 14 6 12V8Q6 6 8 6ZM3 10Q2 10 2 8V4Q2 2 4 2H8Q10 2 10 3"
                  case "preview": return "M3 2H13Q15 2 15 4V12Q15 14 13 14H3Q1 14 1 12V4Q1 2 3 2ZM9 2V14"
                  case "clipboard": return "M5 3H4Q2.5 3 2.5 5V13Q2.5 15 4.5 15H11.5Q13.5 15 13.5 13V5Q13.5 3 11 3M6 1H10Q11 1 11 2V4H5V2Q5 1 6 1Z"
                  default: return "M5 2H11L16 7V16Q16 18 14 18H5Q3 18 3 16V4Q3 2 5 2ZM11 2V6Q11 7 12 7H16M7 11H12M7 14H10"
                  }
                }
              }
            }
          }
        }

        component PickerScrollBar: Controls.ScrollBar {
          id: bar
          padding: Style.space(2)
          background: null
          contentItem: Rectangle {
            implicitWidth: Style.space(5)
            implicitHeight: Style.space(5)
            radius: Style.space(3)
            color: bar.pressed ? root.accent : root.muted
            opacity: bar.size < 1 && (bar.active || bar.hovered) ? 0.8 : 0
          }
        }

        component PickerMenu: Controls.Menu {
          popupType: Controls.Popup.Item
          padding: Style.space(5)
          margins: Style.space(8)
          modal: true
          dim: false
          onClosed: {
            root.disarmPointer()
            root.keepOpen()
            if (root.opened) keyCatcher.forceActiveFocus()
          }
          enter: Transition {
            NumberAnimation { property: "opacity"; from: 0; to: 1; duration: 90; easing.type: Easing.OutQuad }
          }
          background: Rectangle {
            radius: Style.space(12)
            color: root.menuBackground
            border.color: root.border
            Rectangle {
              z: -1
              anchors.fill: parent; anchors.margins: -2
              anchors.topMargin: 1; anchors.bottomMargin: -4
              radius: parent.radius + 2; color: Qt.rgba(0, 0, 0, Util.luminance(root.background) < 0.18 ? 0.32 : 0.10)
            }
          }
        }

        component MenuRule: Controls.MenuSeparator {
          padding: 0
          implicitHeight: Style.space(9)
          contentItem: Item {
            Rectangle {
              anchors.centerIn: parent; width: parent.width - Style.space(14)
              height: 1; color: root.border
            }
          }
        }

        component MenuAction: Controls.MenuItem {
          id: choice
          property string glyph: ""
          property string hint: ""
          property bool destructive: false
          readonly property bool active: enabled && (highlighted || down)
          readonly property color ink: active ? (destructive ? root.dangerInk : root.accentInk)
                                              : (destructive ? root.danger : root.foreground)
          height: visible ? Style.space(34) : 0
          padding: 0
          hoverEnabled: true
          opacity: enabled ? 1 : 0.45
          indicator: null
          background: Rectangle {
            radius: Style.space(7)
            color: choice.active ? (choice.destructive ? root.danger : root.accent) : "transparent"
          }
          contentItem: Item {
            Glyph {
              id: menuIcon
              anchors.left: parent.left; anchors.leftMargin: Style.space(9); anchors.verticalCenter: parent.verticalCenter
              name: choice.glyph; ink: choice.ink; width: Style.space(16); visible: name !== ""
            }
            Label {
              anchors.left: menuIcon.right; anchors.leftMargin: Style.space(9)
              anchors.right: menuHint.left; anchors.rightMargin: Style.space(6)
              anchors.verticalCenter: parent.verticalCenter
              text: choice.text; color: choice.ink; font.pixelSize: picker.small
              font.weight: Font.Medium
            }
            Label {
              id: menuHint
              anchors.right: parent.right; anchors.rightMargin: Style.space(10); anchors.verticalCenter: parent.verticalCenter
              text: choice.hint; font.pixelSize: picker.small - 1
              color: choice.active || choice.destructive ? choice.ink : root.muted
            }
          }
        }

        component Action: Controls.ToolButton {
          id: action
          property string glyph: ""
          property string shortcut: ""
          property bool primary: false
          focusPolicy: Qt.NoFocus
          Accessible.name: text
          height: root.footerHeight - Style.space(4)
          width: actionContent.implicitWidth + Style.space(14)
          padding: 0
          opacity: enabled ? 1 : 0.45
          background: Rectangle {
            radius: Style.space(7)
            color: action.down || action.hovered ? root.hoverBackground : "transparent"
          }
          contentItem: Item {
            Row {
              id: actionContent
              anchors.centerIn: parent
              spacing: Style.space(5)
              Glyph { visible: action.glyph !== ""; name: action.glyph; width: Style.space(16); anchors.verticalCenter: parent.verticalCenter }
              Label { text: action.text; font.pixelSize: footer.labelSize; font.weight: action.primary ? Font.DemiBold : Font.Medium; anchors.verticalCenter: parent.verticalCenter }
              Rectangle {
                visible: action.shortcut !== ""
                width: keyLabel.implicitWidth + Style.space(10); height: Style.space(18)
                anchors.verticalCenter: parent.verticalCenter
                radius: Style.space(5); color: root.keyBackground
                Label { id: keyLabel; anchors.centerIn: parent; text: action.shortcut; font.pixelSize: footer.labelSize - 1; color: root.muted }
              }
            }
          }
        }

        Item {
          id: header
          width: parent.width; height: root.headerHeight
          Glyph { id: lens; name: "search"; anchors.left: parent.left; anchors.leftMargin: picker.inset; anchors.verticalCenter: parent.verticalCenter; width: Style.space(20); ink: root.muted }
          Label {
            anchors.left: lens.right; anchors.leftMargin: Style.space(14)
            anchors.right: typeButton.left; anchors.rightMargin: picker.inset
            anchors.verticalCenter: parent.verticalCenter
            text: root.filterText || "Type to filter entries…"
            font.pixelSize: Math.max(Style.font.heading, Style.space(17))
            color: root.filterText ? root.foreground : root.muted
            elide: Text.ElideLeft
          }
          Controls.ToolButton {
            id: typeButton
            anchors.right: parent.right; anchors.rightMargin: picker.inset; anchors.verticalCenter: parent.verticalCenter
            width: Math.min(parent.width * 0.36, Style.space(144)); height: Style.space(32)
            focusPolicy: Qt.NoFocus
            text: picker.names[root.typeIndex]
            Accessible.name: "Filter by type: " + text
            onClicked: types.open()
            background: Rectangle { color: typeButton.hovered ? root.hoverBackground : "transparent"; border.color: types.visible ? root.focusBorder : root.border; radius: Style.space(7) }
            contentItem: Item {
              Label { anchors.fill: parent; anchors.leftMargin: Style.space(8); anchors.rightMargin: Style.space(24); text: typeButton.text; font.pixelSize: picker.body - 1 }
              Glyph { anchors.right: parent.right; anchors.rightMargin: Style.space(6); anchors.verticalCenter: parent.verticalCenter; name: "down"; width: Style.space(16) }
            }
            PickerMenu {
              id: types
              y: typeButton.height + 4; width: typeButton.width
              Repeater {
                model: picker.names
                delegate: MenuAction {
                  glyph: checked ? "check" : ""
                  required property int index
                  required property string modelData
                  text: modelData
                  checked: root.typeIndex === index
                  onTriggered: { root.typeIndex = index; root.setFilter(root.filterText) }
                }
              }
            }
          }
        }

        component Heading: Label {
          width: parent.width
          leftPadding: Style.space(9)
          height: Style.space(34)
          font.pixelSize: picker.small
          font.weight: Font.DemiBold
          color: root.muted
        }

        Component {
          id: entryDelegate
          Rectangle {
            id: entry
            required property int displayIndex
            required property string contentKind
            required property string previewText
            required property string previewImage
            required property string mime
            required property real storedAt
            required property bool pinned
            readonly property bool selected: root.cursorActive && displayIndex === root.selectedIndex
            width: ListView.view.width; height: root.rowHeight
            radius: Style.space(8)
            color: "transparent"
            Rectangle {
              id: highlight
              anchors.fill: parent
              radius: entry.radius
              readonly property bool targeted: rowMenu.visible && rowMenu.displayIndex === entry.displayIndex
              readonly property bool hovered: !picker.menuOpen && root.pointerNavigation && mouseArea.containsMouse
              color: mouseArea.pressed || targeted ? root.pressedBackground : entry.selected ? root.selectedBackground : root.hoverBackground
              border.width: targeted || (entry.selected && !root.pointerNavigation) ? 1 : 0
              border.color: root.focusBorder
              opacity: entry.selected || hovered || targeted || mouseArea.pressed ? 1 : 0
              Behavior on opacity {
                enabled: entry.selected || highlight.hovered
                NumberAnimation { duration: 80; easing.type: Easing.OutCubic }
              }
            }
            Item {
              id: leading
              width: Style.space(28); height: width
              anchors.left: parent.left; anchors.leftMargin: Style.space(7); anchors.verticalCenter: parent.verticalCenter
              Glyph { anchors.centerIn: parent; name: entry.contentKind; visible: thumb.status !== Image.Ready; ink: entry.selected ? root.selectedText : root.foreground }
              Image {
                id: thumb
                anchors.fill: parent; source: entry.previewImage
                asynchronous: true; sourceSize: Qt.size(84, 84); fillMode: Image.PreserveAspectFit
              }
            }
            Label {
              anchors.left: leading.right; anchors.leftMargin: Style.space(9)
              anchors.right: parent.right; anchors.rightMargin: Style.space(entry.pinned ? 34 : 12)
              anchors.verticalCenter: parent.verticalCenter
              text: entry.contentKind === "IMG"
                ? entry.mime.split("/").pop().toUpperCase() + " image" + (entry.storedAt ? "   " + Qt.formatDateTime(new Date(entry.storedAt), "dd MMM, HH:mm:ss") : "")
                : entry.previewText
              color: entry.selected ? root.selectedText : root.foreground
              font.weight: entry.selected ? Font.Medium : Font.Normal
            }
            Glyph { name: "pin"; visible: entry.pinned; ink: entry.selected ? root.selectedText : root.accent; width: Style.space(16); anchors.right: parent.right; anchors.rightMargin: Style.space(10); anchors.verticalCenter: parent.verticalCenter }
            MouseArea {
              id: mouseArea
              anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
              acceptedButtons: Qt.LeftButton | Qt.RightButton
              onPositionChanged: function(mouse) {
                if (picker.menuOpen) return
                root.pointerNavigation = true
                root.keepOpen()
                root.selectFromPointer(entry.displayIndex, entry, mouse)
              }
              onClicked: function(mouse) {
                root.keepOpen()
                root.cursorActive = true
                root.selectedIndex = entry.displayIndex
                if (mouse.button === Qt.RightButton) {
                  rowMenu.displayIndex = entry.displayIndex
                  var point = entry.mapToItem(picker, mouse.x, mouse.y)
                  rowMenu.popup(point.x + Style.space(3), point.y + Style.space(3))
                } else root.activateIndex(entry.displayIndex)
              }
            }
          }
        }

        Item {
          id: bodyArea
          anchors.top: header.bottom; anchors.bottom: footer.top
          width: parent.width
          visible: displayModel.count > 0
          Rectangle { width: parent.width; height: 1; color: root.border }
          Item {
            id: sidebar
            width: picker.split ? Math.round(parent.width * 0.39) : parent.width
            height: parent.height
            Column {
              anchors.fill: parent; anchors.margins: Style.space(8)
              Heading { id: pinsTitle; text: "Pinned"; height: pinnedModel.count ? Style.space(34) : 0; visible: height > 0 }
              ListView {
                id: pinnedList
                width: parent.width
                readonly property int available: Math.max(0, parent.height - pinsTitle.height - recentTitle.height)
                readonly property int capacity: Math.max(1, Math.floor(available * 0.48 / root.rowHeight))
                height: Math.min(pinnedModel.count * root.rowHeight, historyModel.count
                  ? Math.min(capacity * root.rowHeight, available / 2) : available)
                model: pinnedModel; delegate: entryDelegate; clip: true
                boundsBehavior: Flickable.StopAtBounds
                Controls.ScrollBar.vertical: PickerScrollBar {}
              }
              Heading { id: recentTitle; text: root.filterText || root.typeIndex ? "Results" : "History"; height: historyModel.count ? Style.space(34) : 0; visible: height > 0 }
              ListView {
                id: resultList
                width: parent.width
                height: Math.max(0, parent.height - pinsTitle.height - pinnedList.height - recentTitle.height)
                model: historyModel; delegate: entryDelegate; clip: true
                boundsBehavior: Flickable.StopAtBounds
                Controls.ScrollBar.vertical: PickerScrollBar {}
              }
            }
          }
          Item {
            id: detail
            visible: picker.split
            anchors.left: sidebar.right; anchors.right: parent.right; height: parent.height
            readonly property var item: visible ? picker.current : null
            readonly property bool hasImage: !!(item && item.previewImage)
            onItemChanged: { preview.contentY = 0; preview.contentX = 0 }
            Rectangle { width: 1; height: parent.height; color: root.border }
            Flickable {
              id: preview
              anchors.fill: parent; anchors.margins: picker.inset; anchors.bottomMargin: info.height + picker.inset
              visible: !detail.hasImage
              clip: true; boundsBehavior: Flickable.StopAtBounds
              readonly property bool code: !!detail.item && detail.item.contentKind === "CODE"
              contentWidth: Math.max(width, full.width); contentHeight: full.implicitHeight
              Label {
                id: full
                text: detail.item ? detail.item.fullText : ""
                width: preview.code ? implicitWidth : preview.width
                font.family: preview.code ? "monospace" : root.fontFamily
                elide: Text.ElideNone; lineHeight: 1.35
                wrapMode: preview.code ? Text.NoWrap : Text.Wrap
              }
              Controls.ScrollBar.vertical: PickerScrollBar {}
              Controls.ScrollBar.horizontal: PickerScrollBar {}
            }
            Image {
              id: photo
              anchors.fill: parent; anchors.leftMargin: 1; anchors.topMargin: 1; anchors.bottomMargin: info.height
              source: detail.hasImage ? detail.item.previewImage : ""
              fillMode: Image.PreserveAspectFit; asynchronous: true
            }
            Label { visible: detail.hasImage && photo.status === Image.Error; anchors.centerIn: photo; text: "Image unavailable"; color: root.muted }
            Column {
              id: info
              anchors.bottom: parent.bottom; width: parent.width
              visible: parent.height > Style.space(260)
              height: visible ? implicitHeight : 0
              Rectangle { height: 1; width: parent.width; color: root.border }
              Heading { text: "Information"; leftPadding: picker.inset; height: Style.space(42); font.pixelSize: picker.body - 1 }
              Repeater {
                model: detail.item ? [
                  ["Content type", ({TEXT:"Plain text", CODE:"Code", URL:"Link", FILE:"File", IMG:"Image"})[detail.item.contentKind] || "Text"],
                  detail.hasImage ? ["Dimensions", photo.status === Image.Ready ? photo.implicitWidth + " × " + photo.implicitHeight : "—"] : ["Characters", String(detail.item.fullText.length)],
                  ["Stored", detail.item.storedAt ? Qt.formatDateTime(new Date(detail.item.storedAt), "dd MMM yyyy, HH:mm") : "—"],
                  ["Retention", detail.item.pinned ? "Until unpinned" : root.historyRetentionDays + " days"]
                ] : []
                delegate: Item {
                  required property var modelData
                  width: info.width; height: Style.space(32)
                  Label { anchors.left: parent.left; anchors.leftMargin: picker.inset; anchors.verticalCenter: parent.verticalCenter; text: parent.modelData[0]; color: root.muted; font.pixelSize: picker.small }
                  Label { anchors.right: parent.right; anchors.rightMargin: picker.inset; anchors.verticalCenter: parent.verticalCenter; width: parent.width * 0.55; horizontalAlignment: Text.AlignRight; text: parent.modelData[1]; font.pixelSize: picker.small }
                  Rectangle { anchors.bottom: parent.bottom; x: picker.inset; width: parent.width - x * 2; height: 1; color: root.border }
                }
              }
              Item { width: 1; height: Style.space(9) }
            }
          }
        }
        Label {
          anchors.centerIn: parent; visible: !displayModel.count
          text: root.history.length ? "No matches. Try a different search or type." : "Copy text or an image to start your history."
          color: root.muted
        }
        Item {
          id: footer
          readonly property int labelSize: Math.max(Style.font.body, Style.space(12))
          width: parent.width; anchors.bottom: parent.bottom; height: root.footerHeight
          Rectangle { width: parent.width; height: 1; color: root.border }
          Row {
            visible: parent.width > actions.width + Style.space(205)
            anchors.left: parent.left; anchors.leftMargin: Style.space(14); anchors.verticalCenter: parent.verticalCenter; spacing: Style.space(7)
            Rectangle {
              width: Style.space(18); height: width; radius: Style.space(5); color: root.accent
              Glyph { anchors.centerIn: parent; name: "clipboard"; width: Style.space(14); ink: root.accentInk }
            }
            Label { text: "Clipboard History"; font.pixelSize: footer.labelSize; color: root.muted; anchors.verticalCenter: parent.verticalCenter }
          }
          Row {
            id: actions
            anchors.right: parent.right; anchors.rightMargin: Style.space(8); anchors.verticalCenter: parent.verticalCenter
            Action { visible: picker.supportsPreview; glyph: "preview"; text: root.previewVisible ? "Hide preview" : "Show preview"; shortcut: "Tab"; onClicked: root.previewVisible = !root.previewVisible }
            Action { enabled: !!picker.current; glyph: "pin"; text: picker.current && picker.current.pinned ? "Unpin" : "Pin"; shortcut: picker.width > Style.space(760) ? "Ctrl+P" : ""; onClicked: root.togglePinIndex(root.selectedIndex) }
            Action { enabled: !!picker.current; glyph: "copy"; text: "Copy"; shortcut: picker.width > Style.space(760) ? "Shift+Enter" : ""; onClicked: root.copyIndex(root.selectedIndex) }
            Action { enabled: !!picker.current; primary: true; text: "Paste"; shortcut: "Enter"; onClicked: root.activateIndex(root.selectedIndex) }
          }
        }

        PickerMenu {
          id: rowMenu
          width: Style.space(230)
          property int displayIndex: -1
          readonly property var target: displayIndex >= 0 && displayIndex < displayModel.count ? displayModel.get(displayIndex) : null
          readonly property bool pinned: !!target && target.pinned

          MenuAction {
            text: "Paste"; glyph: "paste"; hint: "Enter"
            onTriggered: root.activateIndex(rowMenu.displayIndex)
          }
          MenuAction {
            text: "Copy"; glyph: "copy"; hint: "Shift+Enter"
            onTriggered: root.copyIndex(rowMenu.displayIndex)
          }
          MenuAction {
            text: "Open file"; glyph: "open"; hint: "Alt+Enter"
            visible: !!rowMenu.target && rowMenu.target.entryType === "file"
            onTriggered: root.openIndex(rowMenu.displayIndex)
          }
          MenuRule {}
          MenuAction {
            text: rowMenu.pinned ? "Unpin" : "Pin to top"
            glyph: rowMenu.pinned ? "unpin" : "pin"; hint: "Ctrl+P"
            onTriggered: root.togglePinIndex(rowMenu.displayIndex)
          }
          MenuAction {
            text: "Move up"; glyph: "up"
            visible: rowMenu.pinned
            enabled: rowMenu.displayIndex > 1
            onTriggered: root.movePinnedIndex(rowMenu.displayIndex, -1)
          }
          MenuAction {
            text: "Move down"; glyph: "moveDown"
            visible: rowMenu.pinned
            enabled: rowMenu.displayIndex < pinnedModel.count
            onTriggered: root.movePinnedIndex(rowMenu.displayIndex, 1)
          }
          MenuRule {}
          MenuAction {
            text: "Delete"; glyph: "trash"; hint: "Delete"; destructive: true
            onTriggered: root.removeDisplayIndex(rowMenu.displayIndex)
          }
        }
      }
    }
  }
}
