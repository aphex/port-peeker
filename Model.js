.pragma library

// Everything Port Peeker decides, as pure functions: whose a listener is,
// which group it belongs to, whether it's worth a look, and what the panel
// lists. No QML here, so tests/ can run it in Node.

// Desktop programs that open ports for their own use. Muted until the user
// says otherwise; anything not listed can be muted from the panel.
var APPS = ["1password", "antigravity", "beekeeper-studio", "brave", "chrome", "chromium", "claude", "code", "code-oss",
  "codex", "copilot", "cursor", "das-keyboard-q", "discord", "dropbox", "element-desktop", "figma-linux", "firefox",
  "gemini", "google-chrome", "helium", "jetbrains-toolbox", "kdeconnectd", "localsend", "msedge", "obs", "obsidian",
  "opencode", "opera", "signal-desktop", "slack", "spotify", "steam", "steamwebhelper", "superwhisper", "syncthing",
  "teams-for-linux", "telegram-desktop", "thunderbird", "vesktop", "vivaldi-bin", "webcord", "webstorm", "windsurf",
  "zed", "zed-editor", "zen", "zen-bin", "zoom"]

var RUNTIMES = ["node", "bun", "deno", "python", "python3", "ruby", "java", "php", "perl", "electron", "dotnet"]

// Things that hand out data or a shell to whoever connects, so being
// reachable from another machine matters more than it does for a dev server.
var SENSITIVE_PORTS = { 2375: "Docker API", 3306: "MySQL", 5432: "PostgreSQL", 6379: "Redis", 9200: "Elasticsearch",
  9222: "Chrome DevTools", 9229: "Node inspector", 11211: "Memcached", 27017: "MongoDB", 5984: "CouchDB",
  8086: "InfluxDB", 5900: "VNC", 3389: "RDP" }
var SENSITIVE_NAMES = { "redis-server": "Redis", "valkey-server": "Valkey", "postgres": "PostgreSQL", "mysqld": "MySQL",
  "mariadbd": "MariaDB", "mongod": "MongoDB", "memcached": "Memcached" }

// The units the collector runs tunnels in. They're listed with the machine
// they lead to, not as something listening here.
var TUNNEL_UNIT = "port-peeker-tunnel-"

var FOLDED = { apps: true, system: true, muted: true, recent: true }

function has(map, key) { return !!map && Object.prototype.hasOwnProperty.call(map, key) }
function dict(value) { return value && typeof value === "object" && !Array.isArray(value) ? value : {} }
function basename(path) { return String(path || "").replace(/\/+$/, "").split("/").pop() }
function isApp(name) { return APPS.indexOf(String(name || "").toLowerCase()) !== -1 }
function isExposed(row) { return row.scope === "any" || row.scope === "lan" }

function defaultConfig() {
  return { version: 1, notify: "concerning", showCount: true, refreshSeconds: 10,
    projects: {}, assign: {}, names: {}, mute: {}, trust: {}, pins: {}, machines: { herdr: false, hosts: [] } }
}

// null when the text is there but isn't a config, so the caller can leave
// the user's file alone rather than write defaults over a typo.
function parseConfig(text) {
  var config = defaultConfig()
  if (!String(text || "").trim()) return config
  var raw
  try { raw = JSON.parse(text) } catch (e) { return null }
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) return null
  for (var key in raw) if (!has(config, key)) config[key] = raw[key]
  if (["off", "concerning", "all"].indexOf(raw.notify) !== -1) config.notify = raw.notify
  if (typeof raw.showCount === "boolean") config.showCount = raw.showCount
  if (Number(raw.refreshSeconds) > 0) config.refreshSeconds = Math.max(3, Math.min(300, Number(raw.refreshSeconds)))
  var maps = ["projects", "assign", "names", "mute", "trust", "pins"]
  for (var i = 0; i < maps.length; i++) config[maps[i]] = dict(raw[maps[i]])
  var machines = dict(raw.machines)
  config.machines = { herdr: machines.herdr === true,
    hosts: Array.isArray(machines.hosts) ? machines.hosts.filter(function(h) { return typeof h === "string" && h }).slice(0, 20) : [] }
  return config
}

function parseState(text) {
  var raw = {}
  try { raw = dict(JSON.parse(text)) } catch (e) {}
  return { baseline: raw.baseline === true, seen: dict(raw.seen), folded: dict(raw.folded),
    recent: Array.isArray(raw.recent) ? raw.recent.slice(0, 40) : [] }
}

// ------------------------------------------------------------ one listener

function isEphemeral(port, range) { return port >= range[0] && port <= range[1] }

// The desktop app a listener belongs to, or "". A helper an app spawned for
// itself (a language server, an MCP server) counts as that app; a dev server
// typed into its terminal doesn't, because the collector's ancestor walk
// stops at the shell in between.
function appOwner(l) {
  if (!l.pid) return ""
  if (isApp(l.name)) return l.name
  if (isApp(l.binary)) return l.binary
  var ancestors = l.ancestors || []
  for (var i = 0; i < ancestors.length; i++) if (isApp(ancestors[i])) return ancestors[i]
  if (!l.root && RUNTIMES.indexOf(l.binary) === -1 && /^\/(opt|usr\/lib|usr\/share)\//.test(l.exe || "")) return l.name
  return ""
}

function kindOf(l) {
  if (l.container) return "container"
  if (!l.pid) return "system"
  if (appOwner(l)) return "app"
  return l.root ? "project" : "loose"
}

// A name for the listener that survives restarts: no pid, and no port when
// the port was handed out at random.
function identityOf(l, kind, port) {
  var suffix = port ? ":" + port : ""
  if (l.proto === "udp") suffix += "/udp"
  if (kind === "container") return "container:" + (l.container.project ? l.container.project + "/" + l.container.service : l.container.name) + suffix
  if (kind === "system") return (l.unit ? "unit:" + l.unit : "user:" + l.user) + suffix
  if (kind === "app") return "app:" + appOwner(l)
  if (kind === "project") return "project:" + l.root + "|" + (l.rel || "") + "|" + l.tool + suffix
  return "process:" + l.tool + suffix
}

function labelOf(l, kind) {
  if (kind === "container") return l.container.service || l.container.name
  if (kind === "system") return l.unit || l.user
  if (kind === "app") return appOwner(l)
  return (l.rel ? basename(l.rel) : "") || l.tool || l.name
}

function groupOf(row, config) {
  if (has(config.assign, row.id)) return String(config.assign[row.id])
  if (row.root) return has(config.projects, row.root) ? String(config.projects[row.root]) : basename(row.root)
  if (row.kind === "container") return row.composeProject || "Docker"
  return ""
}

function concernsOf(row, config) {
  var found = []
  var exe = row.exe || ""
  if (!row.root && /^(\/tmp|\/var\/tmp|\/dev\/shm)\/|^\/memfd:/.test(exe) && !/^\/tmp\/(\.mount_|go-build)/.test(exe))
    found.push({ code: "temp", level: 2 })
  var service = SENSITIVE_NAMES[row.name] || SENSITIVE_PORTS[row.scopePort] || ""
  if (row.proto === "tcp" && isExposed(row)) {
    if (service) found.push({ code: "sensitive", level: 2, detail: service })
    else if (row.kind === "container") found.push({ code: "container", level: 1 })
    else if (row.kind !== "system") found.push({ code: "exposed", level: 1 })
  }
  return found.filter(function(c) { return !has(config.trust, row.id + "#" + c.code) })
}

// ---------------------------------------------------------------- the scan

// Listeners become rows. A process's random ports ride along on the row of
// its fixed one, and so do those of a helper it started (the workerd under
// Vite's Cloudflare plugin). An app's ports all share a row.
function buildRows(scan, config, seen, baseline) {
  var range = scan.ephemeral || [32768, 60999]
  var rows = [], byId = {}, fixedByPid = {}
  // TCP first, so a row is named for what it serves; then fixed ports, so a random one finds its process's row waiting.
  var listeners = (scan.listeners || []).filter(function(l) {
    return String(l.unit || "").indexOf(TUNNEL_UNIT) !== 0
  }).sort(function(a, b) {
    return (a.proto === "udp") - (b.proto === "udp") || isEphemeral(a.port, range) - isEphemeral(b.port, range) || a.port - b.port
  })

  for (var i = 0; i < listeners.length; i++) {
    var l = listeners[i]
    var kind = kindOf(l)
    var fixed = !isEphemeral(l.port, range)
    var id = identityOf(l, kind, fixed ? l.port : 0)
    var owner = !fixed && l.pid && kind !== "app" ? [l.pid].concat(l.parents || []).find(function(p) { return fixedByPid[p] }) : 0
    var row = owner ? fixedByPid[owner] : byId[id]
    var target = l.container ? "container:" + l.container.id : (l.pid && l.mine ? l.pid + ":" + l.start : "")
    if (row) {
      if (row.ports.indexOf(l.port) === -1) row.ports.push(l.port)
      // A helper goes when its parent does; stopping it alone just gets it restarted.
      if (target && (!owner || owner === l.pid) && row.targets.indexOf(target) === -1) row.targets.push(target)
      // Exposure anywhere on the row is the row's exposure, named by its port.
      if (scopeRank(l) > scopeRank(row)) { row.scope = l.scope; row.scopePort = l.port }
      continue
    }
    row = {
      id: id, kind: kind, proto: l.proto, port: l.port, ports: [l.port], scope: l.scope, scopePort: l.port,
      address: l.addresses ? l.addresses[0] : "", pid: l.pid || 0, targets: target ? [target] : [],
      since: l.since || 0, name: l.name || "", tool: l.container ? l.container.image : (l.tool || ""),
      cmd: l.cmd || "", cwd: l.cwd || (l.container ? l.container.dir : "") || "", exe: l.exe || "", user: l.user || "",
      root: kind === "app" ? "" : (l.root || ""), rel: l.rel || "", worktree: l.worktree || "",
      composeProject: l.container ? l.container.project : "", autoLabel: labelOf(l, kind)
    }
    byId[id] = row
    if (fixed && l.pid && !fixedByPid[l.pid]) fixedByPid[l.pid] = row
    rows.push(row)
  }

  for (var j = 0; j < rows.length; j++) {
    var r = rows[j]
    r.label = has(config.names, r.id) ? String(config.names[r.id]) : r.autoLabel
    r.group = groupOf(r, config)
    r.muted = has(config.mute, r.id) ? config.mute[r.id] === true
      : (r.group && has(config.mute, "group:" + r.group) ? true : r.kind === "app")
    r.concerns = concernsOf(r, config)
    r.level = r.concerns.reduce(function(max, c) { return Math.max(max, c.level) }, 0)
    r.pinned = has(config.pins, r.id)
    r.isNew = baseline && r.kind !== "app" && !has(seen, seenKey(r))
  }
  return rows
}

// UDP has no listening state, so a wildcard bind is usually just a client.
function scopeRank(l) {
  return l.proto === "udp" ? 0 : { local: 1, multicast: 1, tailnet: 2, lan: 3, any: 4 }[l.scope] || 0
}

// Opening up to the network makes a known listener news again.
function seenKey(row) { return row.id + (row.proto === "tcp" && isExposed(row) ? "!" : "") }

function markSeen(seen, rows, now) {
  var next = {}
  for (var key in seen) next[key] = seen[key]
  for (var i = 0; i < rows.length; i++) next[seenKey(rows[i])] = now
  var keys = Object.keys(next)
  if (keys.length <= 1000) return next
  keys.sort(function(a, b) { return next[b] - next[a] })
  var kept = {}
  for (var j = 0; j < 1000; j++) kept[keys[j]] = next[keys[j]]
  return kept
}

// What opened and closed between two scans, newest first.
function changes(before, after, now) {
  function index(rows) {
    var map = {}
    for (var i = 0; i < rows.length; i++) if (rows[i].kind !== "app") map[rows[i].id] = rows[i]
    return map
  }
  function event(row, opened) {
    return { at: now, opened: opened, id: row.id, label: row.label, group: row.group, port: row.port, proto: row.proto }
  }
  var a = index(before), b = index(after), out = []
  // Muted rows are still compared, so muting one doesn't read as it closing.
  for (var id in b) if (!a[id] && !b[id].muted) out.push(event(b[id], true))
  for (var gone in a) if (!b[gone] && !a[gone].muted) out.push(event(a[gone], false))
  return out
}

// ---------------------------------------------------------- other machines

// remotes: what the collector's `remotes` said, by host. A machine shows the
// user's own services, each with the tunnel to it if there is one, and any
// tunnel whose far end has gone.
function buildMachines(remotes, tunnels, config) {
  var claimed = {}, machines = []
  Object.keys(remotes).forEach(function(host) {
    var remote = remotes[host]
    var machine = { host: host, label: remote.label || host, error: remote.error || "", pending: !remote.scan && !remote.error, rows: [] }
    var name = host.split("@").pop()
    var found = remote.scan ? buildRows({ ephemeral: remote.scan.ephemeral, listeners: remote.scan.listeners.filter(function(l) {
      return l.proto === "tcp" && (l.mine || l.container)
    }) }, config, {}, false) : []
    found.forEach(function(row) {
      // Two users of one machine both see its containers; the first has them.
      if (row.muted || claimed[name + ":" + row.port]) return
      claimed[name + ":" + row.port] = true
      // With no group header above it, "node" alone says nothing.
      if (row.group && RUNTIMES.indexOf(row.label) !== -1) row.label = row.group
      row.id = "remote:" + host + ":" + row.port
      machine.rows.push(asRemote(row, host, tunnels))
    })
    tunnels.forEach(function(t) {
      if (t.host !== host || machine.rows.some(function(row) { return row.port === t.port })) return
      machine.rows.push(asRemote({ id: "remote:" + host + ":" + t.port, port: t.port, ports: [t.port], proto: "tcp", label: ":" + t.port,
        gone: !!remote.scan, address: "", tool: "", group: "", since: 0 }, host, tunnels))
    })
    machine.rows.sort(function(a, b) { return a.port - b.port })
    machines.push(machine)
  })
  return machines
}

function asRemote(row, host, tunnels) {
  row.remote = true
  row.host = host
  row.targets = []
  row.concerns = []
  row.level = 0
  row.pinned = false
  row.isNew = false
  row.tunnel = tunnels.find(function(t) { return t.host === host && t.port === row.port }) || null
  return row
}

// The same port as over there when it's free, since dev servers and logins
// are often set up for one exact localhost address.
function localPortFor(port, scan) {
  var taken = {}
  ;(scan.listeners || []).forEach(function(l) { if (l.proto === "tcp") taken[l.port] = true })
  ;(scan.tunnels || []).forEach(function(t) { taken[t.local] = true })
  if (port > 1023 && !taken[port]) return port
  for (var candidate = port % 10000 + 10000; candidate < 65536; candidate += 10000) if (!taken[candidate]) return candidate
  for (var any = 20000; any < 32768; any++) if (!taken[any]) return any
  return 0
}

// ---------------------------------------------------------------- the panel

function sectionOf(row) {
  if (row.muted) return row.kind === "app" ? "apps" : (row.level > 1 ? "attention" : "muted")
  if (row.kind === "system" && !row.group && !row.pinned) return row.level > 0 ? "attention" : "system"
  return row.group ? "group:" + row.group : "other"
}

function matches(row, query) {
  if (!query) return true
  var text = [row.ports.join(" "), row.label, row.autoLabel, row.group, row.tool, row.name, row.cmd, row.cwd, row.user, row.proto, row.host].join(" ").toLowerCase()
  return query.toLowerCase().split(/\s+/).every(function(word) { return text.indexOf(word.replace(/^:/, "")) !== -1 })
}

function isFolded(section, folded) { return has(folded, section) ? folded[section] === true : FOLDED[section] === true }

// The flat list the panel draws and the cursor walks: headers, rows, pinned
// services that are down, and recent events. Searching opens every fold.
function buildItems(rows, config, state, query, machines) {
  var sections = {}
  function section(key) {
    if (!sections[key]) sections[key] = { key: key, items: [], level: 0, isNew: 0, up: 0, down: 0 }
    return sections[key]
  }

  var live = {}, byPort = {}
  rows.forEach(function(row) {
    live[row.id] = true
    row.ports.forEach(function(port) { byPort[row.proto + port] = row })
    if (!matches(row, query)) return
    var s = section(sectionOf(row))
    s.items.push({ type: "row", key: "row:" + row.id, row: row })
    s.up++
    s.level = Math.max(s.level, row.level)
    if (row.isNew) s.isNew++
  })

  for (var id in config.pins) {
    if (live[id]) continue
    var pin = dict(config.pins[id])
    var down = { id: id, down: true, label: String(has(config.names, id) ? config.names[id] : pin.label || id), port: Number(pin.port) || 0,
      ports: [Number(pin.port) || 0], proto: pin.proto === "udp" ? "udp" : "tcp", root: String(pin.root || ""), kind: String(pin.kind || ""),
      composeProject: String(pin.composeProject || ""), tool: String(pin.tool || ""), rel: String(pin.rel || ""), cwd: String(pin.cwd || ""),
      targets: [], concerns: [], level: 0, pinned: true }
    down.group = groupOf(down, config)
    // Something else sitting on the port is usually why it didn't come up.
    var squatter = byPort[down.proto + down.port]
    down.takenBy = squatter ? squatter.label : ""
    if (!matches(down, query)) continue
    var ds = section(down.group ? "group:" + down.group : "other")
    ds.items.push({ type: "row", key: "row:" + id, row: down })
    ds.down++
  }

  var remote = {}
  ;(machines || []).forEach(function(machine) {
    var shown = machine.rows.filter(function(row) { return matches(row, query) })
    if (query && !shown.length) return
    var ms = section("machine:" + machine.host)
    remote[ms.key] = machine
    shown.forEach(function(row) { ms.items.push({ type: "row", key: "row:" + row.id, row: row }) })
  })

  if (!query && state.recent.length) {
    state.recent.slice(0, 15).forEach(function(event, i) {
      section("recent").items.push({ type: "event", key: "event:" + i, event: event })
    })
  }

  var tail = ["other", "machine", "muted", "apps", "system", "recent"]
  function order(key) { return key === "attention" ? -1 : tail.indexOf(key.split(":")[0]) + 1 }
  var out = []
  Object.keys(sections).sort(function(a, b) {
    return order(a) - order(b) || a.toLowerCase().localeCompare(b.toLowerCase())
  }).forEach(function(key) {
    var s = sections[key]
    s.items.sort(function(a, b) { return a.row && b.row ? a.row.port - b.row.port : 0 })
    var folded = !query && isFolded(key, state.folded)
    var targets = []
    s.items.forEach(function(item) {
      if (item.row) item.row.targets.forEach(function(t) { if (targets.indexOf(t) === -1) targets.push(t) })
    })
    var isGroup = key.indexOf("group:") === 0
    var machine = remote[key]
    out.push({ type: "header", key: "header:" + key, section: key, title: machine ? machine.label : (isGroup ? key.slice(6) : ""),
      status: !machine ? "" : (machine.error || (machine.pending ? "pending" : (s.items.length ? "" : "idle"))), group: isGroup ? key.slice(6) : "", folded: folded,
      up: s.up, down: s.down, level: s.level, isNew: s.isNew, count: s.items.length, targets: isGroup ? targets : [],
      roots: isGroup ? s.items.map(function(i) { return i.row.root }).filter(function(r, i, all) { return r && all.indexOf(r) === i }) : [],
      ids: isGroup ? s.items.map(function(i) { return i.row.id }) : [],
      peek: folded && key !== "recent" ? s.items.map(function(i) { return i.row.label }).filter(function(n, i, all) { return all.indexOf(n) === i }).slice(0, 8).join(", ") : "" })
    if (!folded) out = out.concat(s.items)
  })
  return out
}

// The row a search lands on: the first that Enter can open, or just the first.
function bestMatch(items) {
  var rows = items.filter(function(item) { return item.type === "row" })
  var opens = rows.filter(function(item) { return !item.row.down && item.row.kind !== "system" && item.row.proto === "tcp" })
  var best = opens[0] || rows[0]
  return best ? best.key : ""
}

// The other tab: the machines alone, without this one's pins and history.
function buildMachineItems(machines, config, state, query) {
  return buildItems([], edit(config, function(c) { c.pins = {} }), { folded: state.folded, recent: [] }, query, machines)
}

function summary(rows) {
  var out = { open: 0, isNew: 0, level: 0, exposed: 0 }
  rows.forEach(function(row) {
    var section = sectionOf(row)
    // Muting means it: a muted row only speaks up when it's serious.
    if (row.muted && section !== "attention") {
      if (row.level > 1) out.level = Math.max(out.level, row.level)
      return
    }
    if (section !== "system") out.open++
    if (row.isNew) out.isNew++
    if (row.level > 0) out.exposed++
    out.level = Math.max(out.level, row.level)
  })
  return out
}

// ----------------------------------------------------------------- editing

// Each returns a new config, so a binding on it sees the change.
function edit(config, change) {
  var next = JSON.parse(JSON.stringify(config))
  change(next)
  return next
}

function assignGroup(config, row, name) {
  return edit(config, function(c) {
    if (name) c.assign[row.id] = name
    else delete c.assign[row.id]
  })
}

// Renaming a group to another's name merges the two.
function renameGroup(config, header, name) {
  if (!name || name === header.group) return config
  return edit(config, function(c) {
    header.roots.forEach(function(root) { c.projects[root] = name })
    for (var id in c.assign) if (c.assign[id] === header.group) c.assign[id] = name
    // Rows that got here without a project folder (a container, say) need moving by hand.
    header.ids.forEach(function(id) {
      if (!has(c.assign, id) && !header.roots.some(function(root) { return id.indexOf("project:" + root + "|") === 0 })) c.assign[id] = name
    })
    if (has(c.mute, "group:" + header.group)) {
      delete c.mute["group:" + header.group]
      c.mute["group:" + name] = true
    }
  })
}

function rename(config, row, name) {
  return edit(config, function(c) {
    if (name && name !== row.autoLabel) c.names[row.id] = name
    else delete c.names[row.id]
  })
}

function toggleMute(config, row) {
  return edit(config, function(c) {
    var groupMuted = row.group && has(c.mute, "group:" + row.group)
    if (row.muted && groupMuted && c.mute[row.id] !== true) { delete c.mute["group:" + row.group]; return }
    delete c.mute[row.id]
    var byDefault = row.kind === "app" || !!groupMuted
    if (!row.muted !== byDefault) c.mute[row.id] = !row.muted
  })
}

function muteGroup(config, group) {
  return edit(config, function(c) { c.mute["group:" + group] = true })
}

function togglePin(config, row) {
  return edit(config, function(c) {
    if (has(c.pins, row.id)) delete c.pins[row.id]
    else c.pins[row.id] = { label: row.autoLabel, port: row.port, proto: row.proto, root: row.root, kind: row.kind,
      composeProject: row.composeProject, tool: row.tool, rel: row.rel, cwd: row.cwd }
  })
}

function trust(config, row) {
  return edit(config, function(c) {
    row.concerns.forEach(function(concern) { c.trust[row.id + "#" + concern.code] = true })
  })
}

function hasTrust(config, row) {
  return Object.keys(config.trust).some(function(key) { return key.indexOf(row.id + "#") === 0 })
}

function untrust(config, row) {
  return edit(config, function(c) {
    for (var key in c.trust) if (key.indexOf(row.id + "#") === 0) delete c.trust[key]
  })
}

// ----------------------------------------------------------------- display

function urlOf(row) {
  if (row.remote) return row.tunnel ? "http://localhost:" + row.tunnel.local : ""
  if (row.proto !== "tcp" || !row.port) return ""
  var host = "localhost"
  var address = String(row.address || "").split("%")[0].replace(/^\[|\]$/g, "")
  if ((row.scope === "lan" || row.scope === "tailnet") && row.scopePort === row.port && /^[0-9a-fA-F:.]+$/.test(address))
    host = address.indexOf(":") !== -1 ? "[" + address + "]" : address
  return "http://" + host + ":" + row.port
}

// [amount, unit] of an age, in its largest whole unit.
function age(since, now) {
  var s = Math.max(0, now - since)
  if (s < 60) return [Math.floor(s), "s"]
  if (s < 3600) return [Math.floor(s / 60), "m"]
  if (s < 86400) return [Math.floor(s / 3600), "h"]
  return [Math.floor(s / 86400), "d"]
}

function shortPath(path, home) {
  return home && (path === home || String(path).indexOf(home + "/") === 0) ? "~" + path.slice(home.length) : String(path || "")
}

// For the shell's own components and the notification daemon, whose text may
// be read as markup.
function plain(text) { return String(text || "").replace(/[<>&]/g, " ") }
