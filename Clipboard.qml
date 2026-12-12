import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import QtQuick
import QtQuick.Controls as Controls
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "ClipboardHistory.js" as ClipboardHistory
import "StreamGuard.js" as StreamGuard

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
  property string revealedItemKey: ""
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
  readonly property int watcherOutputLimit: 262144
  readonly property int watcherLineLimit: 70000
  readonly property int historyRetentionDays: 30
  readonly property int idleHideMs: 30000
  readonly property bool compactLayout: cardWidth < Style.space(760) || cardHeight < Style.space(520)
  property color background: Commons.Color.menu.background
  property color foreground: Commons.Color.menu.text
  property color muted: Util.alpha(Commons.Color.menu.text, 0.8)
  property color border: Commons.Color.menu.border
  property color raisedSurface: Commons.Color.popups.background
  property var borderSpec: Border.surfaceSpec("menu", "border", border, 1)
  property color scrim: Commons.Color.menu.scrim
  property color selectedBackground: Commons.Color.menu.selectedBackground
  property color selectedText: Commons.Color.menu.selectedText
  readonly property int cornerRadius: Math.max(Style.cornerRadius, Style.space(8))
  property string fontFamily: Quickshell.env("OMARCHY_MENU_FONT") || "sans-serif"
  property int contentMargin: Style.space(12)
  property int headerHeight: Math.max(Style.space(46), Style.font.body + Style.spacing.controlPaddingY * 2)
  property int contentSpacing: Style.space(8)
  property int cardWidth: Math.min(root.previewVisible ? Style.space(960) : Style.space(760), panel.width * 0.9)
  property int cardHeight: Math.min(Style.space(620), panel.height * 0.86)
  property int rowHeight: Math.max(Style.space(40), Style.font.body + Style.font.caption + Style.space(6))
  property int historyLimit: 300

  function open(payloadJson) {
    root.opened = true
    root.filterText = ""
    root.selectedIndex = 0
    root.cursorActive = true
    root.pointerNavigation = false
    root.revealedItemKey = ""
    root.disarmPointer()
    root.rebuildDisplay(true)
    idleHideTimer.restart()
    Qt.callLater(function() { keyCatcher.forceActiveFocus() })
  }

  function close() {
    root.pointerNavigation = false
    root.revealedItemKey = ""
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
    textWatchProc.running = true
    imageWatchProc.running = true
  }

  function addClipboardEntry(entry) {
    var normalized = ClipboardHistory.normalizeEntry(entry)
    if (!normalized) return

    root.revealedItemKey = ""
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
    root.revealedItemKey = ""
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
    root.revealedItemKey = ""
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
    root.revealedItemKey = ""
    root.history = ClipboardHistory.togglePinAt(root.history, displayModel.get(index).historyIndex)
    root.saveHistory()
    root.selectedIndex = 0
    root.disarmPointer()
    root.rebuildDisplay()
  }

  function movePinnedIndex(index, direction) {
    if (index < 0 || index >= displayModel.count) return
    var row = displayModel.get(index)
    if (!row.pinned) return
    root.revealedItemKey = ""
    root.history = ClipboardHistory.movePinnedAt(root.history, row.historyIndex, direction)
    root.saveHistory()
    root.rebuildDisplay()
    root.selectedIndex = Math.max(1, Math.min(index + direction, displayModel.count - 1))
  }

  function rebuildDisplay(resetSelection) {
    var rows = ClipboardHistory.displayRows(root.history, root.filterText, 50, root.revealedItemKey)
    if (resetSelection) root.selectedIndex = ClipboardHistory.firstHistoryIndex(rows)

    displayModel.clear()
    for (var i = 0; i < rows.length; i++) {
      var row = rows[i]
      displayModel.append({
        entryType: row.entryType,
        fullText: row.fullText,
        previewText: row.previewText,
        previewImage: row.previewImage ? Util.fileUrl(row.previewImage) : "",
        path: row.path,
        mime: row.mime,
        historyIndex: row.index,
        sectionCount: row.sectionCount || 0,
        pinned: row.pinned,
        quickNumber: row.quickNumber,
        itemKey: row.itemKey,
        sensitive: row.sensitive,
        revealed: row.revealed,
        contentKind: row.contentKind
      })
    }

    if (displayModel.count === 0) selectedIndex = 0
    else if (selectedIndex >= displayModel.count) selectedIndex = displayModel.count - 1
    else if (selectedIndex < 0) selectedIndex = 0
    if (displayModel.count > 0 && selectedIndex >= 0 && displayModel.get(selectedIndex).entryType === "section") selectedIndex++

    Qt.callLater(function() {
      if (displayModel.count > 0 && root.selectedIndex >= 0) resultList.positionViewAtIndex(root.selectedIndex, ListView.Contain)
    })
  }

  function select(delta) {
    if (displayModel.count === 0) return
    root.disarmPointer()
    var previousIndex = root.selectedIndex
    if (!cursorActive) {
      cursorActive = true
      selectedIndex = delta < 0 ? displayModel.count - 1 : 0
    } else {
      var next = selectedIndex
      do next = (next + delta + displayModel.count) % displayModel.count
      while (displayModel.get(next).entryType === "section")
      selectedIndex = next
    }
    if (root.selectedIndex !== previousIndex && root.revealedItemKey) {
      root.revealedItemKey = ""
      root.rebuildDisplay()
    }
    resultList.positionViewAtIndex(selectedIndex, ListView.Contain)
  }

  function selectAbsolute(index) {
    if (displayModel.count === 0) return
    var previousIndex = root.selectedIndex
    root.disarmPointer()
    root.cursorActive = true
    root.selectedIndex = Math.max(0, Math.min(index, displayModel.count - 1))
    if (displayModel.get(root.selectedIndex).entryType === "section") {
      root.selectedIndex = Math.min(root.selectedIndex + 1, displayModel.count - 1)
      if (displayModel.get(root.selectedIndex).entryType === "section") root.selectedIndex = Math.max(0, root.selectedIndex - 1)
    }
    if (root.selectedIndex !== previousIndex && root.revealedItemKey) {
      root.revealedItemKey = ""
      root.rebuildDisplay()
    }
    resultList.positionViewAtIndex(root.selectedIndex, ListView.Contain)
  }

  function setFilter(nextFilter) {
    root.revealedItemKey = ""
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
    var selectionChanged = root.selectedIndex !== index
    root.cursorActive = true
    root.selectedIndex = index
    if (selectionChanged && root.revealedItemKey) {
      root.revealedItemKey = ""
      root.rebuildDisplay()
    }
  }

  function toggleRevealSelected() {
    if (root.selectedIndex < 0 || root.selectedIndex >= displayModel.count) return
    var row = displayModel.get(root.selectedIndex)
    if (!row.sensitive) return
    root.revealedItemKey = row.revealed ? "" : row.itemKey
    root.rebuildDisplay()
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
    textWatchProc.running = false
    imageWatchProc.running = false
  }

  ListModel { id: displayModel }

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

  Process {
    id: textWatchProc
    command: ["/usr/bin/timeout", "--signal=TERM", "--kill-after=1s", "1h", "/usr/bin/setpriv", "--pdeathsig", "TERM", "/usr/bin/wl-paste", "--type", "text", "--watch", root.captureScript, "text"]
    clearEnvironment: true
    environment: root.processEnvironment
    onStarted: textWatchOut.guardState = { offset: textWatchOut.text.length, pending: "" }
    onExited: if (!root.stopping) watchRestartTimer.restart()
    stdout: StdioCollector {
      id: textWatchOut
      property var guardState: StreamGuard.empty()
      waitForEnd: false
      onDataChanged: {
        var result = StreamGuard.consume(guardState, text, data.byteLength, root.watcherOutputLimit, root.watcherLineLimit)
        guardState = result.state
        if (result.overflow) {
          textWatchProc.signal(15)
          return
        }
        for (var i = 0; i < result.lines.length; i++) root.addClipboardJson(result.lines[i])
      }
    }
  }

  Process {
    id: imageWatchProc
    command: ["/usr/bin/timeout", "--signal=TERM", "--kill-after=1s", "1h", "/usr/bin/setpriv", "--pdeathsig", "TERM", "/usr/bin/wl-paste", "--type", "image/png", "--watch", root.captureScript, "image/png"]
    clearEnvironment: true
    environment: root.processEnvironment
    onStarted: imageWatchOut.guardState = { offset: imageWatchOut.text.length, pending: "" }
    onExited: if (!root.stopping) watchRestartTimer.restart()
    stdout: StdioCollector {
      id: imageWatchOut
      property var guardState: StreamGuard.empty()
      waitForEnd: false
      onDataChanged: {
        var result = StreamGuard.consume(guardState, text, data.byteLength, root.watcherOutputLimit, root.watcherLineLimit)
        guardState = result.state
        if (result.overflow) {
          imageWatchProc.signal(15)
          return
        }
        for (var i = 0; i < result.lines.length; i++) root.addClipboardJson(result.lines[i])
      }
    }
  }

  // A watcher that dies takes clipboard history with it, silently: copying still
  // works, the picker still opens, and the old entries are all still there, so
  // nothing recorded until the next shell reload. Bring it back instead.
  Timer {
    id: watchRestartTimer
    interval: 1000
    repeat: false
    onTriggered: {
      if (!root.stopping && !textWatchProc.running) textWatchProc.running = true
      if (!root.stopping && !imageWatchProc.running) imageWatchProc.running = true
    }
  }

  Timer {
    id: idleHideTimer
    running: root.opened
    interval: root.idleHideMs
    repeat: false
    onTriggered: {
      if (root.clearConfirmOpen) restart()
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

      Column {
        anchors.fill: parent
        anchors.topMargin: card.contentTopInset
        anchors.rightMargin: card.contentRightInset
        anchors.bottomMargin: card.contentBottomInset
        anchors.leftMargin: card.contentLeftInset
        spacing: root.contentSpacing

        Rectangle {
          width: parent.width
          height: root.headerHeight
          radius: root.cornerRadius
          color: root.raisedSurface

          Row {
            anchors.fill: parent
            anchors.leftMargin: Style.space(16)
            anchors.rightMargin: Style.space(16)
            spacing: Style.space(12)

            Text {
              id: searchIcon
              anchors.verticalCenter: parent.verticalCenter
              text: "⌕"
              color: root.muted
              font.family: root.fontFamily
              font.pixelSize: Style.font.heading
            }

            Text {
              id: searchText
              textFormat: Text.PlainText
              width: Math.max(0, parent.width - searchIcon.width - searchShortcut.width - previewToggle.width - parent.spacing * 3)
              anchors.verticalCenter: parent.verticalCenter
              text: root.filterText || "Search clipboard…"
              color: root.filterText ? root.foreground : root.muted
              font.family: root.fontFamily
              font.pixelSize: Style.font.heading
              elide: Text.ElideRight
            }

            Text {
              id: searchShortcut
              anchors.verticalCenter: parent.verticalCenter
              text: root.cardWidth < Style.space(560) ? "Enter · Ctrl+P · Tab" : "Enter paste · Ctrl+P pin · Tab preview"
              color: root.muted
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
            }

            Text {
              id: previewToggle
              anchors.verticalCenter: parent.verticalCenter
              text: root.previewVisible ? "Hide preview" : "Show preview"
              color: root.foreground
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              Accessible.role: Accessible.Button
              Accessible.name: text

              MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                  root.previewVisible = !root.previewVisible
                  root.keepOpen()
                }
              }
            }
          }
        }

        Item {
          width: parent.width
          height: parent.height - root.headerHeight - root.contentSpacing

          Grid {
            anchors.fill: parent
            columns: root.compactLayout || !root.previewVisible ? 1 : 2
            columnSpacing: root.contentSpacing
            rowSpacing: root.contentSpacing

            Rectangle {
              id: listSurface
              width: root.previewVisible && !root.compactLayout ? (parent.width - parent.columnSpacing) * 0.6 : parent.width
              height: root.previewVisible && root.compactLayout ? (parent.height - parent.rowSpacing) / 2 : parent.height
              clip: true
              radius: root.cornerRadius
              color: "transparent"

              ListView {
                id: resultList
                anchors.fill: parent
                anchors.margins: Style.space(8)
                model: displayModel
                clip: true
                spacing: Style.space(4)
                boundsBehavior: Flickable.StopAtBounds

                delegate: Rectangle {
                  id: row
                  required property int index
                  required property string entryType
                  required property int sectionCount
                  required property string previewText
                  required property string fullText
                  required property string previewImage
                  required property bool pinned
                  required property int quickNumber
                  required property string itemKey
                  required property bool sensitive
                  required property bool revealed
                  required property string contentKind

                  readonly property bool hasCursor: root.cursorActive && index === root.selectedIndex
                  property bool hovered: false
                  readonly property bool showActions: hasCursor || (root.pointerNavigation && hovered)

                  width: ListView.view.width
                  height: entryType === "section" ? Style.space(28) : root.rowHeight
                  radius: root.cornerRadius
                  color: entryType === "section"
                    ? "transparent"
                    : (hasCursor ? root.selectedBackground : (root.pointerNavigation && hovered ? Util.alpha(root.foreground, 0.06) : "transparent"))

                  Row {
                    anchors.fill: parent
                    anchors.leftMargin: Style.space(8)
                    anchors.rightMargin: Style.space(8)
                    anchors.topMargin: Style.space(4)
                    anchors.bottomMargin: Style.space(4)
                    spacing: Style.space(8)

                    Text {
                      visible: parent.parent.entryType === "section"
                      width: visible ? Style.space(16) : 0
                      anchors.verticalCenter: parent.verticalCenter
                      text: parent.parent.previewText === "PINNED" ? "P" : "H"
                      color: root.muted
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      font.weight: Font.DemiBold
                      horizontalAlignment: Text.AlignHCenter
                    }

                    Image {
                      visible: parent.parent.previewImage.length > 0
                      width: visible ? parent.height : 0
                      height: parent.height
                      source: parent.parent.previewImage
                      fillMode: Image.PreserveAspectFit
                      asynchronous: true
                      smooth: true
                    }

                    Text {
                      visible: parent.parent.entryType !== "section"
                      width: visible ? Style.space(24) : 0
                      anchors.verticalCenter: parent.verticalCenter
                      text: String(parent.parent.quickNumber)
                      color: parent.parent.hasCursor ? root.foreground : root.muted
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.body
                      font.weight: Font.DemiBold
                      horizontalAlignment: Text.AlignHCenter
                    }

                    Text {
                      visible: parent.parent.entryType !== "section"
                      width: visible ? Style.space(42) : 0
                      anchors.verticalCenter: parent.verticalCenter
                      text: parent.parent.sensitive ? "SENS" : parent.parent.contentKind
                      color: root.muted
                      font.family: parent.parent.contentKind === "CODE" ? Style.font.family : root.fontFamily
                      font.pixelSize: Style.font.caption
                      font.weight: Font.DemiBold
                      horizontalAlignment: Text.AlignHCenter
                    }

                    Text {
                      textFormat: Text.PlainText
                      width: parent.width
                        - (parent.parent.entryType === "section" ? Style.space(16) + parent.spacing : 0)
                        - (sectionCountPill.visible ? sectionCountPill.width + parent.spacing : 0)
                        - (parent.parent.previewImage.length > 0 ? parent.height + parent.spacing : 0)
                        - (parent.parent.entryType !== "section" ? Style.space(66) + parent.spacing * 2 : 0)
                        - (pinMark.visible ? pinMark.width + parent.spacing : 0)
                        - (copyButton.visible ? copyButton.width + parent.spacing : 0)
                        - (pinButton.visible ? pinButton.width + parent.spacing : 0)
                        - (deleteButton.visible ? deleteButton.width + parent.spacing : 0)
                      height: parent.height
                      text: parent.parent.previewText
                      color: parent.parent.entryType === "section"
                        ? root.muted
                        : root.foreground
                      font.family: root.fontFamily
                      font.pixelSize: parent.parent.entryType === "section" ? Style.font.caption : Style.font.title
                      font.weight: parent.parent.entryType === "section" ? Font.DemiBold : Font.Normal
                      font.capitalization: parent.parent.entryType === "section" ? Font.AllUppercase : Font.MixedCase
                      font.letterSpacing: parent.parent.entryType === "section" ? 1.6 : 0
                      opacity: parent.parent.entryType === "image" || parent.parent.entryType === "file" ? 0.72 : 1.0
                      elide: Text.ElideRight
                      wrapMode: Text.NoWrap
                      verticalAlignment: Text.AlignVCenter
                    }

                    Text {
                      id: pinMark
                      visible: parent.parent.pinned
                      text: "P"
                      color: root.muted
                      opacity: 1
                      font.pixelSize: Style.font.body
                      anchors.verticalCenter: parent.verticalCenter
                    }

                    Rectangle {
                      id: sectionCountPill
                      visible: parent.parent.entryType === "section"
                      width: visible ? sectionCountText.implicitWidth + Style.space(12) : 0
                      height: Style.space(20)
                      radius: height / 2
                      color: Util.alpha(root.foreground, 0.06)
                      anchors.verticalCenter: parent.verticalCenter

                      Text {
                        id: sectionCountText
                        anchors.centerIn: parent
                        text: String(parent.parent.parent.sectionCount)
                        color: root.muted
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.caption
                      }
                    }
                  }

                  MouseArea {
                    anchors.fill: parent
                    enabled: row.entryType !== "section"
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    onPositionChanged: function(mouse) {
                      root.pointerNavigation = true
                      root.keepOpen()
                      root.selectFromPointer(row.index, row, mouse)
                    }
                    onEntered: {
                      row.hovered = true
                      root.pointerNavigation = true
                      root.keepOpen()
                    }
                    onExited: row.hovered = false
                    onClicked: function(mouse) {
                      root.pointerNavigation = true
                      root.keepOpen()
                      root.cursorActive = true
                      var selectionChanged = root.selectedIndex !== row.index
                      root.selectedIndex = row.index
                      if (selectionChanged && root.revealedItemKey) {
                        root.revealedItemKey = ""
                        root.rebuildDisplay()
                      }
                      if (mouse.button === Qt.RightButton) {
                        rowMenu.displayIndex = row.index
                        var point = row.mapToItem(card, mouse.x, mouse.y)
                        rowMenu.x = point.x
                        rowMenu.y = point.y
                        rowMenu.open()
                      } else {
                        root.activateIndex(row.index)
                      }
                    }
                  }

                  Controls.ToolButton {
                    id: deleteButton
                    z: 2
                    visible: row.entryType !== "section" && row.showActions
                    width: Style.space(48)
                    height: Style.space(30)
                    anchors.right: row.right
                    anchors.verticalCenter: row.verticalCenter
                    text: "Delete"
                    Accessible.name: "Delete clipboard entry"
                    onClicked: {
                      root.keepOpen()
                      root.removeDisplayIndex(row.index)
                    }
                    background: Rectangle {
                      radius: root.cornerRadius / 2
                      color: deleteButton.hovered ? Util.alpha(root.foreground, 0.08) : "transparent"
                      border.width: deleteButton.hovered ? 1 : 0
                      border.color: root.border
                    }
                    contentItem: Text {
                      text: deleteButton.text
                      color: deleteButton.hovered ? root.foreground : root.muted
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      font.weight: Font.DemiBold
                      horizontalAlignment: Text.AlignHCenter
                      verticalAlignment: Text.AlignVCenter
                    }
                  }

                  Controls.ToolButton {
                    id: pinButton
                    z: 2
                    visible: row.entryType !== "section" && row.showActions
                    width: Style.space(44)
                    height: Style.space(28)
                    anchors.right: deleteButton.left
                    anchors.rightMargin: visible ? Style.space(2) : 0
                    anchors.verticalCenter: row.verticalCenter
                    text: row.pinned ? "Unpin" : "Pin"
                    Accessible.name: row.pinned ? "Unpin clipboard entry" : "Pin clipboard entry"
                    onClicked: root.togglePinIndex(row.index)
                    background: Rectangle {
                      radius: root.cornerRadius / 2
                      color: pinButton.hovered ? Util.alpha(root.foreground, 0.06) : "transparent"
                    }
                    contentItem: Text {
                      text: pinButton.text
                      color: pinButton.hovered ? root.foreground : root.muted
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      horizontalAlignment: Text.AlignHCenter
                      verticalAlignment: Text.AlignVCenter
                    }
                  }

                  Controls.ToolButton {
                    id: copyButton
                    z: 2
                    visible: row.entryType !== "section" && row.showActions
                    width: Style.space(44)
                    height: Style.space(28)
                    anchors.right: pinButton.left
                    anchors.rightMargin: visible ? Style.space(2) : 0
                    anchors.verticalCenter: row.verticalCenter
                    text: "Copy"
                    Accessible.name: "Copy clipboard entry"
                    onClicked: root.copyIndex(row.index)
                    background: Rectangle {
                      radius: root.cornerRadius / 2
                      color: copyButton.hovered ? Util.alpha(root.foreground, 0.06) : "transparent"
                    }
                    contentItem: Text {
                      text: copyButton.text
                      color: copyButton.hovered ? root.foreground : root.muted
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      horizontalAlignment: Text.AlignHCenter
                      verticalAlignment: Text.AlignVCenter
                    }
                  }

                }
              }
            }

            Rectangle {
              id: previewSurface
              visible: root.previewVisible
              width: root.compactLayout ? parent.width : (parent.width - parent.columnSpacing) * 0.4
              height: root.compactLayout ? (parent.height - parent.rowSpacing) / 2 : parent.height
              clip: true
              radius: root.cornerRadius
              color: "transparent"

              property var activeRow: displayModel.count > 0 && root.selectedIndex >= 0 && root.selectedIndex < displayModel.count ? displayModel.get(root.selectedIndex) : null

              Text {
                visible: parent.activeRow && parent.activeRow.entryType !== "section"
                anchors.left: parent.left
                anchors.top: parent.top
                anchors.margins: Style.space(14)
                text: parent.activeRow && parent.activeRow.sensitive ? "SENSITIVE" : (parent.activeRow ? parent.activeRow.contentKind : "")
                color: root.muted
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                font.weight: Font.DemiBold
              }

              Controls.ToolButton {
                id: previewCopyButton
                visible: previewSurface.activeRow && previewSurface.activeRow.entryType !== "section"
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: Style.space(10)
                text: "Copy"
                Accessible.name: "Copy clipboard entry"
                onClicked: root.copyIndex(root.selectedIndex)
              }

              Controls.ToolButton {
                id: previewRevealButton
                visible: previewSurface.activeRow && previewSurface.activeRow.sensitive
                anchors.right: previewCopyButton.left
                anchors.rightMargin: Style.space(4)
                anchors.top: parent.top
                anchors.topMargin: Style.space(10)
                text: previewSurface.activeRow && previewSurface.activeRow.revealed ? "Hide" : "Reveal"
                Accessible.name: previewSurface.activeRow && previewSurface.activeRow.revealed ? "Hide sensitive content" : "Reveal sensitive content"
                onClicked: root.toggleRevealSelected()
              }

              Flickable {
                id: previewFlickable
                visible: previewSurface.activeRow && !previewSurface.activeRow.previewImage
                anchors.fill: parent
                anchors.leftMargin: Style.space(16)
                anchors.rightMargin: Style.space(16)
                anchors.topMargin: Style.space(48)
                anchors.bottomMargin: Style.space(44)
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                property bool codeText: previewSurface.activeRow && previewSurface.activeRow.contentKind === "CODE"
                contentWidth: codeText ? Math.max(width, previewContent.implicitWidth) : width
                contentHeight: previewContent.implicitHeight
                flickableDirection: codeText ? Flickable.HorizontalAndVerticalFlick : Flickable.VerticalFlick

                Text {
                  id: previewContent
                  textFormat: Text.PlainText
                  width: previewFlickable.codeText ? implicitWidth : previewFlickable.width
                  text: previewSurface.activeRow ? previewSurface.activeRow.fullText : ""
                  color: root.foreground
                  font.family: previewFlickable.codeText ? Style.font.family : root.fontFamily
                  font.pixelSize: Style.font.body
                  wrapMode: previewFlickable.codeText ? Text.NoWrap : Text.WrapAnywhere
                }

                Controls.ScrollBar.vertical: Controls.ScrollBar { policy: Controls.ScrollBar.AsNeeded }
                Controls.ScrollBar.horizontal: Controls.ScrollBar { policy: Controls.ScrollBar.AsNeeded }
              }

              Image {
                visible: parent.activeRow && parent.activeRow.previewImage
                anchors.fill: parent
                anchors.margins: Style.space(16)
                anchors.topMargin: Style.space(48)
                anchors.bottomMargin: Style.space(44)
                source: parent.activeRow ? parent.activeRow.previewImage : ""
                fillMode: Image.PreserveAspectFit
                verticalAlignment: Image.AlignTop
                asynchronous: true
                smooth: true
              }

              Text {
                visible: parent.activeRow && parent.activeRow.entryType !== "section"
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.margins: Style.space(18)
                text: parent.activeRow && parent.activeRow.sensitive && !parent.activeRow.revealed
                  ? "SENSITIVE CONTENT HIDDEN"
                  : (parent.activeRow && parent.activeRow.pinned ? "PINNED · KEPT" : "AUTO-CLEARS IN " + root.historyRetentionDays + " DAYS")
                color: root.muted
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
              }

              Text {
                visible: !parent.activeRow || parent.activeRow.entryType === "section"
                anchors.centerIn: parent
                text: "Select an item to preview"
                color: root.muted
                font.family: root.fontFamily
                font.pixelSize: Style.font.body
              }
            }
          }

          Controls.Menu {
            id: rowMenu
            property int displayIndex: -1

            Controls.MenuItem {
              text: "Paste"
              enabled: rowMenu.displayIndex >= 0 && displayModel.get(rowMenu.displayIndex).entryType !== "section"
              onTriggered: root.activateIndex(rowMenu.displayIndex)
            }
            Controls.MenuItem {
              text: "Copy"
              enabled: rowMenu.displayIndex >= 0 && displayModel.get(rowMenu.displayIndex).entryType !== "section"
              onTriggered: root.copyIndex(rowMenu.displayIndex)
            }
            Controls.MenuItem {
              text: "Open file"
              enabled: rowMenu.displayIndex >= 0 && displayModel.get(rowMenu.displayIndex).entryType === "file"
              onTriggered: root.openIndex(rowMenu.displayIndex)
            }
            Controls.MenuSeparator {}

            Controls.MenuItem {
              text: rowMenu.displayIndex >= 0 && displayModel.get(rowMenu.displayIndex).pinned ? "Unpin" : "Pin to top"
              onTriggered: root.togglePinIndex(rowMenu.displayIndex)
            }
            Controls.MenuItem {
              text: "Move up"
              enabled: rowMenu.displayIndex > 1 && displayModel.get(rowMenu.displayIndex).pinned
              onTriggered: root.movePinnedIndex(rowMenu.displayIndex, -1)
            }
            Controls.MenuItem {
              text: "Move down"
              enabled: rowMenu.displayIndex >= 1
                && rowMenu.displayIndex + 1 < displayModel.count
                && displayModel.get(rowMenu.displayIndex).pinned
                && displayModel.get(rowMenu.displayIndex + 1).pinned
              onTriggered: root.movePinnedIndex(rowMenu.displayIndex, 1)
            }
            Controls.MenuItem {
              text: "Delete"
              onTriggered: root.removeDisplayIndex(rowMenu.displayIndex)
            }
          }

          Column {
            anchors.centerIn: parent
            spacing: Style.space(8)
            visible: displayModel.count === 0

            Text {
              text: "CLIPBOARD"
              color: root.selectedText
              opacity: 0.8
              font.family: root.fontFamily
              font.pixelSize: Style.font.displayLarge
              horizontalAlignment: Text.AlignHCenter
              width: parent.width
            }

            Text {
              textFormat: Text.PlainText
              text: root.history.length === 0 ? "Clipboard is empty" : "No matches for “" + root.filterText + "”"
              color: root.foreground
              opacity: 0.7
              font.family: root.fontFamily
              font.pixelSize: Style.font.title
              horizontalAlignment: Text.AlignHCenter
              width: parent.width
            }
          }
        }
      }
    }
  }
}
