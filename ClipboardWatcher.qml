import Quickshell
import Quickshell.Io
import QtQuick
import "StreamGuard.js" as StreamGuard

Item {
  id: root

  required property string mimeType
  required property string captureScript
  required property var processEnvironment
  property bool stopping: false
  property int outputLimit: 262144
  property int lineLimit: 70000

  signal entryCaptured(string line)

  function start() {
    watcher.running = true
  }

  function stop() {
    root.stopping = true
    watcher.running = false
  }

  Process {
    id: watcher
    command: ["/usr/bin/timeout", "--signal=TERM", "--kill-after=1s", "1h", "/usr/bin/setpriv", "--pdeathsig", "TERM", "/usr/bin/wl-paste", "--type", root.mimeType, "--watch", root.captureScript, root.mimeType]
    clearEnvironment: true
    environment: root.processEnvironment
    onStarted: watcherOut.guardState = { offset: watcherOut.text.length, pending: "" }
    onExited: if (!root.stopping) restartTimer.restart()

    stdout: StdioCollector {
      id: watcherOut
      property var guardState: StreamGuard.empty()
      waitForEnd: false
      onDataChanged: {
        var result = StreamGuard.consume(guardState, text, data.byteLength, root.outputLimit, root.lineLimit)
        guardState = result.state
        if (result.overflow) {
          watcher.signal(15)
          return
        }
        for (var i = 0; i < result.lines.length; i++) root.entryCaptured(result.lines[i])
      }
    }
  }

  Timer {
    id: restartTimer
    interval: 1000
    repeat: false
    onTriggered: if (!root.stopping && !watcher.running) watcher.running = true
  }
}
