import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons as Commons
import "Model.js" as Model

// One per shell, whatever the number of monitors: it scans, remembers and
// notifies, and every bar's widget reads from it.
Item {
  id: root

  property var shell: null
  property var manifest: null

  readonly property string home: Quickshell.env("HOME")
  readonly property string configDir: (Quickshell.env("XDG_CONFIG_HOME") || home + "/.config") + "/port-peeker"
  readonly property string stateDir: (Quickshell.env("XDG_STATE_HOME") || home + "/.local/state") + "/port-peeker"
  readonly property string configPath: configDir + "/config.json"
  readonly property string collector: String(Qt.resolvedUrl("bin/port-peeker")).replace(/^file:\/\//, "")

  property var config: Model.defaultConfig()
  // The file is there but doesn't parse. Nothing is saved over it until it does.
  property bool configBroken: false
  property var stored: Model.parseState("")
  property var scan: ({ listeners: [] })
  property string scanText: ""
  property bool scanned: false
  property bool scanFailed: false
  property int openPanels: 0
  // How many panels are showing the machines tab.
  property int machineViews: 0
  property real now: Date.now() / 1000

  // target -> when it was asked to stop, in seconds.
  property var stopping: ({})
  property string notice: ""
  property var notified: ({})

  // host -> what the last look at that machine found.
  property var remotes: ({})
  readonly property bool hasMachines: config.machines.herdr || config.machines.hosts.length > 0
  readonly property var machines: hasMachines ? Model.buildMachines(remotes, scan.tunnels || [], config) : []
  // The tunnel to open in the browser once it's up.
  property var opening: null
  signal tunnelOpened()

  readonly property var rows: Model.buildRows(scan, config, stored.seen, stored.baseline)
  readonly property var summary: Model.summary(rows)
  property var previousRows: null

  function refresh() {
    if (ready && !scanProcess.running) scanProcess.running = true
  }

  readonly property bool lookingAround: remoteProcess.running
  readonly property int connected: (scan.tunnels || []).length

  // Other machines are only contacted while their tab is showing.
  function refreshRemotes() {
    if (ready && hasMachines && machineViews > 0 && !remoteProcess.running) remoteProcess.running = true
  }
  onHasMachinesChanged: { remotes = {}; refreshRemotes() }

  function setRemote(line) {
    var result
    try { result = JSON.parse(line) } catch (e) { return }
    var next = {}
    if (Array.isArray(result.machines)) {
      result.machines.forEach(function(m) { next[m.host] = remotes[m.host] || { label: m.label } })
    } else {
      for (var host in remotes) next[host] = remotes[host]
      next[result.host] = result
    }
    if (JSON.stringify(next) !== JSON.stringify(remotes)) remotes = next
  }

  function connectTunnel(row, open) {
    if (tunnelProcess.running) return
    var local = row.tunnel ? row.tunnel.local : Model.localPortFor(row.port, scan)
    if (!local) { say("tunnel"); return }
    opening = { local: local, open: open, until: Date.now() + 12000 }
    if (row.tunnel) return
    tunnelProcess.command = [collector, "connect", row.host, row.address || "", String(row.port), String(local)]
    tunnelProcess.running = true
  }

  function disconnectTunnel(row) {
    if (!row.tunnel || tunnelProcess.running) return
    opening = null
    tunnelProcess.command = [collector, "disconnect", String(row.tunnel.local)]
    tunnelProcess.running = true
  }

  function checkOpening() {
    if (!opening) return
    var asked = opening
    if ((scan.tunnels || []).some(function(t) { return t.local === asked.local && t.up })) {
      opening = null
      if (!asked.open) return
      Quickshell.execDetached(["xdg-open", "http://localhost:" + asked.local])
      tunnelOpened()
    } else if (Date.now() > asked.until) {
      opening = null
      say("tunnel")
    }
  }

  function machinesShown() { machineViews++; refreshRemotes() }
  function machinesHidden() { machineViews = Math.max(0, machineViews - 1) }

  function panelOpened() { openPanels++; refresh() }
  function panelClosed() {
    openPanels = Math.max(0, openPanels - 1)
    if (openPanels === 0) acknowledge()
  }

  // What the user has had in front of them isn't new any more.
  function acknowledge() {
    if (!rows.some(function(row) { return row.isNew })) return
    save({ seen: Model.markSeen(stored.seen, rows, Math.floor(Date.now() / 1000)) })
  }

  function save(changes) {
    var next = {}
    for (var key in stored) next[key] = stored[key]
    for (var changed in changes) next[changed] = changes[changed]
    stored = next
    stateFile.setText(JSON.stringify(next) + "\n")
  }

  function setConfig(next) {
    if (configBroken) { say("configBroken"); return }
    config = next
    configFile.setText(JSON.stringify(next, null, 2) + "\n")
  }

  function setFolded(section, folded) {
    var next = {}
    for (var key in stored.folded) next[key] = stored.folded[key]
    next[section] = folded
    save({ folded: next })
  }

  function say(code) { notice = code; noticeTimer.restart() }

  // "" while running normally, "stopping" after a stop, "stuck" once it has
  // had long enough to go, when the next stop is a kill.
  function stopState(targets) {
    var asked = 0
    for (var i = 0; i < targets.length; i++) if (stopping[targets[i]]) asked = Math.max(asked, stopping[targets[i]])
    return !asked ? "" : (now - asked > 5 ? "stuck" : "stopping")
  }

  property var stopQueue: []
  function stop(targets, force) {
    if (!targets.length) return
    var next = {}
    for (var key in stopping) next[key] = stopping[key]
    now = Date.now() / 1000
    for (var i = 0; i < targets.length; i++) next[targets[i]] = now
    stopping = next
    stopQueue = stopQueue.concat([[collector, "stop"].concat(force ? ["--force"] : [], targets)])
    runStops()
  }

  function runStops() {
    if (stopProcess.running || !stopQueue.length) return
    stopProcess.command = stopQueue[0]
    stopQueue = stopQueue.slice(1)
    stopProcess.running = true
  }

  function forgetStops(keep) {
    var next = {}
    for (var target in stopping) if (keep(target)) next[target] = stopping[target]
    if (Object.keys(next).length !== Object.keys(stopping).length) stopping = next
  }

  function applyScan(text) {
    now = Date.now() / 1000
    if (text === scanText && scanned) return
    var result
    try { result = JSON.parse(text) } catch (e) { scanFailed = true; return }
    if (!result || !Array.isArray(result.listeners)) { scanFailed = true; return }
    scanFailed = false
    scanText = text
    scan = result

    var stamp = Math.floor(now)
    if (!stored.baseline) {
      // Everything already open on day one is the baseline, not news.
      save({ baseline: true, seen: Model.markSeen(stored.seen, rows, stamp) })
    } else if (previousRows) {
      var events = Model.changes(previousRows, rows, stamp)
      if (events.length) save({ recent: events.concat(stored.recent).slice(0, 40) })
    }
    previousRows = rows
    scanned = true

    var alive = {}
    rows.forEach(function(row) { row.targets.forEach(function(target) { alive[target] = true }) })
    forgetStops(function(target) { return alive[target] })
    notifyNew()
  }

  function notifyNew() {
    if (config.notify === "off" || openPanels > 0) return
    var fresh = rows.filter(function(row) {
      return row.isNew && !notified[row.id] && (!row.muted || row.level > 1) && (config.notify === "all" || row.level > 0)
    })
    if (!fresh.length) return
    fresh.forEach(function(row) { notified[row.id] = true })
    var first = fresh[0]
    var title = fresh.length > 1 ? strings.tn("notify.many", fresh.length).arg(Commons.I18n.formatNumber(fresh.length))
      : strings.t(first.level > 0 ? "notify.exposed" : "notify.new")
    var body = fresh.slice(0, 4).map(function(row) {
      return ":" + (row.level > 0 ? row.scopePort : row.port) + "  " + Model.plain(row.label) + (row.group ? "  ·  " + Model.plain(row.group) : "")
    }).join("\n")
    Quickshell.execDetached(["omarchy-notification-send", "--app-name", "Port Peeker", "-g", "󰐷", title, body])
  }

  property bool ready: false

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  Process {
    running: true
    command: ["mkdir", "-p", root.configDir, root.stateDir]
    onExited: { root.ready = true; root.refresh() }
  }

  FileView {
    id: configFile
    path: root.configPath
    blockLoading: true
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: {
      var parsed = Model.parseConfig(text())
      root.configBroken = parsed === null
      if (parsed) root.config = parsed
    }
  }

  FileView {
    id: stateFile
    path: root.stateDir + "/state.json"
    blockLoading: true
    printErrors: false
    onLoaded: root.stored = Model.parseState(text())
  }

  Process {
    id: scanProcess
    command: [root.collector, "scan"]
    stdout: StdioCollector { onStreamFinished: root.applyScan(text) }
    onExited: function(code) { if (code !== 0) root.scanFailed = true }
  }

  Process {
    id: remoteProcess
    command: [root.collector, "remotes"].concat(root.config.machines.herdr ? ["--herdr"] : [], root.config.machines.hosts)
    stdout: SplitParser { onRead: function(line) { root.setRemote(line) } }
  }

  Process {
    id: tunnelProcess
    stdout: StdioCollector {
      onStreamFinished: if (text.indexOf('"error"') !== -1) { root.opening = null; root.say("tunnel") }
    }
    onExited: root.refresh()
  }

  Timer {
    interval: 300
    running: root.opening !== null
    repeat: true
    onTriggered: { root.checkOpening(); root.refresh() }
  }

  Timer { interval: 30000; running: root.machineViews > 0 && root.hasMachines; repeat: true; onTriggered: root.refreshRemotes() }

  Process {
    id: stopProcess
    stdout: StdioCollector {
      onStreamFinished: {
        var results = {}
        try { results = JSON.parse(text) } catch (e) {}
        var denied = Object.keys(results).filter(function(target) { return results[target] === "denied" || results[target] === "invalid" })
        if (denied.length) {
          root.forgetStops(function(target) { return denied.indexOf(target) === -1 })
          root.say("denied")
        }
      }
    }
    onExited: { settle.restart(); root.runStops() }
  }

  // Give what was stopped a moment to let go of its port.
  Timer { id: settle; interval: 400; onTriggered: root.refresh() }
  Timer { id: noticeTimer; interval: 4000; onTriggered: root.notice = "" }

  // A collector that hangs (a wedged Docker daemon) must not end the scanning for good.
  Timer { interval: 15000; running: scanProcess.running; onTriggered: scanProcess.running = false }

  Timer {
    interval: root.openPanels > 0 ? 2000 : root.config.refreshSeconds * 1000
    running: root.ready
    repeat: true
    onTriggered: { root.now = Date.now() / 1000; root.refresh() }
  }
}
