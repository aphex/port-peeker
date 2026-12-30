import { test } from "node:test"
import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import vm from "node:vm"

const M = {}
vm.runInNewContext(readFileSync(new URL("../Model.js", import.meta.url), "utf8").replace(".pragma library", ""), M)
const plain = value => JSON.parse(JSON.stringify(value))

const ACME = "/home/me/dev/acme-store"
let pid = 100
const listener = extra => ({ proto: "tcp", port: 5173, scope: "local", addresses: ["127.0.0.1"], mine: true, user: "me",
  unit: "", pid: ++pid, start: "1" + pid, since: 0, name: "node", binary: "node", exe: "/usr/bin/node", tool: "vite", cmd: "", cwd: "/", ancestors: [], ...extra })
const auth = extra => listener({ port: 5173, root: ACME, rel: "frontend/auth", ...extra })
const claude = extra => listener({ port: 42789, name: "claude", binary: "claude", tool: "claude", exe: "/usr/lib/claude-code/claude", root: ACME, rel: "", ...extra })
const rowsOf = (listeners, config = M.defaultConfig(), seen = {}, baseline = true) => M.buildRows({ listeners }, config, seen, baseline)
const itemsOf = (rows, config = M.defaultConfig(), query = "", state = M.parseState("")) => M.buildItems(rows, config, state, query)
const headers = items => plain(items.filter(i => i.type === "header").map(i => i.section))

test("a project's services share a group named for its folder", () => {
  const rows = rowsOf([auth(), auth({ port: 5273, rel: "frontend/overlay" }), auth({ port: 13557, rel: "", tool: "sst" })])
  assert.deepEqual(plain(rows.map(r => [r.label, r.group])), [["auth", "acme-store"], ["overlay", "acme-store"], ["sst", "acme-store"]])
})

test("an app started inside a project is still that app, muted, on one row", () => {
  const rows = rowsOf([claude(), claude({ port: 34517, root: "/x" }), auth()])
  const row = rows.find(r => r.id === "app:claude")
  assert.equal(row.muted, true)
  assert.equal(row.group, "")
  assert.equal(row.ports.length, 2)
  assert.deepEqual(headers(itemsOf(rows)), ["group:acme-store", "apps"])
})

test("a helper an app spawned is the app's; a server from its terminal is not", () => {
  assert.equal(rowsOf([auth({ tool: "tsserver", ancestors: ["code"] })])[0].id, "app:code")
  assert.equal(rowsOf([auth({ ancestors: ["pnpm"] })])[0].kind, "project")
})

test("random ports ride on the process's fixed one and leave no trace in the identity", () => {
  const rows = rowsOf([auth({ pid: 7, port: 40001 }), auth({ pid: 7 })])
  assert.equal(rows.length, 1)
  assert.deepEqual(plain(rows[0].ports), [5173, 40001])
  assert.equal(rowsOf([auth({ port: 40001 })])[0].id, rowsOf([auth({ port: 40002 })])[0].id)
})

test("a helper's random port folds into the server that started it", () => {
  const rows = rowsOf([auth({ pid: 7, start: "9" }), auth({ pid: 8, port: 40001, tool: "workerd", name: "workerd", parents: [7] })])
  assert.equal(rows.length, 1)
  assert.deepEqual(plain(rows[0].targets), ["7:9"])
})

test("nothing in the panel or service makes a request", () => {
  for (const file of ["BarWidget.qml", "PortRow.qml", "Service.qml", "Model.js"])
    assert.doesNotMatch(readFileSync(new URL("../" + file, import.meta.url), "utf8"), /XMLHttpRequest|WebSocket|QtNetwork|\bSocket\b|"curl"|"nc"/)
})

test("a random port that is exposed exposes the row, and says which port", () => {
  const [row] = rowsOf([auth({ pid: 7 }), auth({ pid: 7, port: 40001, scope: "any" })])
  assert.equal(row.scopePort, 40001)
  assert.equal(row.concerns[0].code, "exposed")
  assert.equal(M.urlOf(row), "http://localhost:5173")
})

test("concerns", () => {
  const codes = l => plain(rowsOf([l])[0].concerns.map(c => c.code))
  assert.deepEqual(codes(auth()), [])
  assert.deepEqual(codes(auth({ scope: "any" })), ["exposed"])
  assert.deepEqual(codes(listener({ port: 6379, name: "redis-server", scope: "lan" })), ["sensitive"])
  assert.deepEqual(codes(listener({ port: 6379, name: "redis-server" })), [])
  assert.deepEqual(codes(listener({ exe: "/tmp/x" })), ["temp"])
  assert.deepEqual(codes(listener({ exe: "/tmp/.mount_abc/app" })), [])
  assert.deepEqual(codes({ proto: "tcp", port: 22, scope: "any", pid: 0, unit: "sshd", user: "root" }), [])
  assert.deepEqual(codes(listener({ proto: "udp", scope: "any" })), [])
  assert.deepEqual(codes({ proto: "tcp", port: 8080, scope: "any", pid: 0, unit: "docker", container: { id: "a", name: "web", project: "", service: "", image: "nginx" } }), ["container"])
})

test("trusting a concern silences that one only", () => {
  const exposed = auth({ scope: "any" })
  const config = M.trust(M.defaultConfig(), rowsOf([exposed])[0])
  assert.equal(rowsOf([exposed], config)[0].level, 0)
  assert.equal(M.hasTrust(config, rowsOf([exposed], config)[0]), true)
  assert.equal(rowsOf([exposed], M.untrust(config, rowsOf([exposed])[0]))[0].level, 1)
})

test("new until seen, and new again once it opens to the network", () => {
  const seen = M.markSeen({}, rowsOf([auth()]), 1)
  assert.equal(rowsOf([auth()])[0].isNew, true)
  assert.equal(rowsOf([auth()], M.defaultConfig(), seen)[0].isNew, false)
  assert.equal(rowsOf([auth({ scope: "any" })], M.defaultConfig(), seen)[0].isNew, true)
  assert.equal(rowsOf([auth()], M.defaultConfig(), {}, false)[0].isNew, false)
  assert.equal(rowsOf([claude()])[0].isNew, false)
})

test("renaming a group sticks to the project, and onto another's name merges them", () => {
  const listeners = [auth(), listener({ port: 3000, root: "/home/me/dev/sdk", rel: "" })]
  const header = itemsOf(rowsOf(listeners)).find(i => i.group === "acme-store")
  let config = M.renameGroup(M.defaultConfig(), header, "Acme")
  assert.equal(config.projects[ACME], "Acme")
  config = M.renameGroup(config, itemsOf(rowsOf(listeners, config), config).find(i => i.group === "sdk"), "Acme")
  assert.deepEqual(headers(itemsOf(rowsOf(listeners, config), config)), ["group:Acme"])
})

test("assigning and naming a listener, and undoing both", () => {
  const loose = listener({ port: 8000, tool: "http.server" })
  const [row] = rowsOf([loose])
  let config = M.rename(M.assignGroup(M.defaultConfig(), row, "Stuff"), row, "files")
  const [changed] = rowsOf([loose], config)
  assert.deepEqual([changed.group, changed.label], ["Stuff", "files"])
  config = M.rename(M.assignGroup(config, changed, ""), changed, "")
  assert.deepEqual(plain(config), plain(M.defaultConfig()))
})

test("muting toggles from either default", () => {
  for (const l of [auth(), claude()]) {
    const before = rowsOf([l])[0]
    const config = M.toggleMute(M.defaultConfig(), before)
    const after = rowsOf([l], config)[0]
    assert.equal(after.muted, !before.muted)
    assert.deepEqual(plain(M.toggleMute(config, after)), plain(M.defaultConfig()))
  }
  const grouped = M.muteGroup(M.defaultConfig(), "acme-store")
  const [row] = rowsOf([auth()], grouped)
  assert.equal(row.muted, true)
  assert.equal(rowsOf([auth()], M.toggleMute(grouped, row))[0].muted, false)
})

test("a pinned service stays listed when it goes down, and names what took its port", () => {
  const config = M.togglePin(M.defaultConfig(), rowsOf([auth()])[0])
  let down = itemsOf(rowsOf([], config), config).find(i => i.type === "row").row
  assert.deepEqual([down.down, down.group, down.takenBy], [true, "acme-store", ""])
  const other = rowsOf([listener({ port: 5173, root: "/home/me/dev/labs", rel: "", tool: "vite" })], config)
  down = itemsOf(other, config).find(i => i.row && i.row.down).row
  assert.equal(down.takenBy, "vite")
})

test("a serious concern gets past muting", () => {
  const config = M.edit(M.defaultConfig(), c => { c.mute["group:db"] = true })
  const rows = rowsOf([listener({ port: 6379, name: "redis-server", scope: "any", root: "/x/db" })], config)
  assert.deepEqual(headers(itemsOf(rows, config)), ["attention"])
  assert.equal(M.summary(rows).level, 2)
})

test("a group header stops only its own processes", () => {
  const items = itemsOf(rowsOf([auth({ pid: 7, start: "9" }), auth({ pid: 7, start: "9", port: 5174 }), claude()]))
  assert.deepEqual(plain(items.find(i => i.group).targets), ["7:9"])
})

test("changes between scans", () => {
  const a = rowsOf([auth()]), b = rowsOf([listener({ port: 3000 })])
  assert.deepEqual(plain(M.changes(a, b, 5).map(e => [e.port, e.opened])), [[3000, true], [5173, false]])
  assert.equal(M.changes(a, rowsOf([auth(), claude()]), 5).length, 0)
  assert.equal(M.changes(a, rowsOf([auth()], M.toggleMute(M.defaultConfig(), a[0])), 5).length, 0)
})

test("search looks inside folded sections", () => {
  const rows = rowsOf([auth(), claude()])
  assert.deepEqual(headers(itemsOf(rows, M.defaultConfig(), "claude")), ["apps"])
  assert.equal(itemsOf(rows, M.defaultConfig(), ":5173").length, 2)
})

test("a broken config is refused, a partial one filled in", () => {
  assert.equal(M.parseConfig("{oops"), null)
  assert.equal(M.parseConfig('{"mute": [], "notify": "all"}').notify, "all")
  assert.deepEqual(plain(M.parseConfig("")), plain(M.defaultConfig()))
})

test("urls take only plain addresses, and notification text loses its markup", () => {
  assert.equal(M.urlOf({ proto: "tcp", port: 80, scopePort: 80, scope: "lan", address: "[fe80::1]%eth0" }), "http://[fe80::1]:80")
  assert.equal(M.urlOf({ proto: "tcp", port: 80, scopePort: 80, scope: "lan", address: "x;rm" }), "http://localhost:80")
  assert.doesNotMatch(M.plain('<img src="https://example.invalid/t">'), /[<>]/)
})

test("dynamic text never reaches an AutoText sink", () => {
  for (const file of ["BarWidget.qml", "PortRow.qml"]) {
    const source = readFileSync(new URL("../" + file, import.meta.url), "utf8")
    for (const match of source.matchAll(/\bText \{([\s\S]{0,60})/g)) assert.match(match[1], /textFormat: Text\.PlainText/)
  }
})

const remote = (listeners, extra) => ({ label: "studio", scan: { ephemeral: [32768, 60999], listeners }, ...extra })

test("a machine lists the user's services there, with their tunnels, and nothing else", () => {
  const listeners = [auth(), claude(), { proto: "tcp", port: 22, scope: "any", pid: 0, unit: "sshd", user: "root", mine: false }]
  const tunnels = [{ host: "me@studio", port: 5173, local: 15173, up: true }, { host: "me@studio", port: 9999, local: 9999, up: false }]
  const [machine] = M.buildMachines({ "me@studio": remote(listeners) }, tunnels, M.defaultConfig())
  assert.deepEqual(plain(machine.rows.map(r => [r.port, r.label, r.gone === true, r.targets.length])), [[5173, "auth", false, 0], [9999, ":9999", true, 0]])
  assert.equal(M.urlOf(machine.rows[0]), "http://localhost:15173")
})

test("a bare runtime on another machine goes by its project", () => {
  const [machine] = M.buildMachines({ a: remote([auth({ rel: "", tool: "node" })]) }, [], M.defaultConfig())
  assert.equal(machine.rows[0].label, "acme-store")
})

test("an unreachable machine still gets a header saying so", () => {
  const machines = M.buildMachines({ "me@studio": { label: "studio", error: "offline" } }, [], M.defaultConfig())
  const [header] = M.buildItems([], M.defaultConfig(), M.parseState(""), "", machines)
  assert.deepEqual([header.title, header.status, header.targets.length], ["studio", "offline", 0])
})

test("a tunnel is not a local listener, and keeps the port when it can", () => {
  const scan = { listeners: [auth(), listener({ port: 3000, name: "ssh", unit: "port-peeker-tunnel-3000" })], tunnels: [] }
  assert.equal(M.buildRows(scan, M.defaultConfig(), {}, true).length, 1)
  assert.deepEqual([8080, 5173, 3000, 80].map(p => M.localPortFor(p, scan)), [8080, 15173, 13000, 10080])
})

test("other machines are off until asked for", () => {
  assert.deepEqual(plain(M.parseConfig("{}").machines), { herdr: false, hosts: [] })
  assert.deepEqual(plain(M.parseConfig('{"machines":{"herdr":true,"hosts":["a",5]}}').machines), { herdr: true, hosts: ["a"] })
})

test("the machines tab holds machines only, and the main one none", () => {
  const pinned = M.togglePin(M.defaultConfig(), rowsOf([auth()])[0])
  const state = M.parseState('{"recent":[{"label":"x"}]}')
  const machines = M.buildMachines({ a: remote([auth()]) }, [], pinned)
  assert.deepEqual(headers(M.buildMachineItems(machines, pinned, state, "")), ["machine:a"])
  assert.deepEqual(headers(M.buildItems([], pinned, state, "")), ["group:acme-store", "recent"])
})

test("a search lands on the first row Enter can open", () => {
  const item = (key, row) => ({ type: "row", key, row: { proto: "tcp", kind: "project", ...row } })
  const down = item("down", { down: true }), system = item("system", { kind: "system" }), up = item("up")
  assert.equal(M.bestMatch([{ type: "header", key: "h" }, down, system, up]), "up")
  assert.equal(M.bestMatch([{ type: "header", key: "h" }, system]), "system")
  assert.equal(M.bestMatch([]), "")
})
