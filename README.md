# Port Peeker

An [Omarchy](https://omarchy.org/) bar plugin for the ports open on your machine: grouped by project, with the noisy apps muted and new or exposed ones pointed out.

![The panel, with a project's services grouped together](screenshot.png)

## What it does

- **Groups by project.** Services from one repository sit together, named for their package: `auth`, `extension`, `sst`. Git worktrees join their main checkout, and Compose containers join their project. Rename a group, or give two the same name to merge them.
- **Mutes the noise.** Browsers, chat apps, editors and coding agents fold into one line, even when they run inside a project. A dev server started from an editor's or agent's terminal still counts as yours.
- **Notices what's new.** A listener it hasn't seen before is marked until you've looked. *Recent* lists what opened and closed.
- **Flags what's worth a look:** dev servers and containers reachable from other machines, databases and debuggers exposed that way, and programs running from a temporary folder. Mark one as fine and it stays quiet.
- **Pins.** A pinned service stays listed when it's down, and tells you if something else took its port.
- **Names system ports** (`sshd`, `cups`, `tailscaled`) without root.
- **Stops** one service or a whole group, with a second press to confirm. If it's still running after five seconds, stopping again forces it.

The bar shows how many ports are open. Its dot is red for a serious concern, amber for an exposed port, and the accent color for a new one.

## It never touches your ports

Port Peeker doesn't connect to a port to find out what it is. Everything comes from `ss`, `/proc` and, when Docker has published a port, `docker ps`. Probing breaks things: an HTTP request to workerd's debug port, for one, logs an error on every Vite restart. The only request is your browser's, when you press open. A test holds a decoy port open and fails if anything connects.

## Install

```
omarchy plugin add https://github.com/aphex/port-peeker.git --enable
```

It needs `python3` and `ss`, and uses `docker`, `wl-copy` and `xdg-terminal-exec` if they're there.

To open it with a key, bind `omarchy-shell aphex.port-peeker toggle`.

## Keys

| Key | On a port | On a group |
| --- | --- | --- |
| `↑` `↓` / `j` `k` | Move | Move |
| `Enter` | Open in browser | Fold or unfold |
| `y` | Copy its address | |
| `t` | Open a terminal in its folder | |
| `g` | Move to a group | |
| `n` | Rename | Rename, or merge |
| `p` | Pin | |
| `m` | Mute or unmute | Mute |
| `f` | It's fine, stop warning me (again to undo) | |
| `x` | Stop | Stop everything in it |
| `/` | Search everything, folded sections too | |
| `r` | Refresh | |

## Settings

The panel saves to `~/.config/port-peeker/config.json`, which you can also edit by hand; changes apply right away.

| Key | Default | |
| --- | --- | --- |
| `notify` | `"concerning"` | Notify about new ports: `"all"`, `"concerning"` or `"off"` |
| `showCount` | `true` | Show the number in the bar |
| `refreshSeconds` | `10` | Time between scans while the panel is closed (it's 2 while open) |
| `projects` | `{}` | Project folder → group name |

What it has seen is kept in `~/.local/state/port-peeker/state.json`.

## Limits

- "Exposed" means the port listens beyond localhost. Port Peeker can tell that ufw is on but, without root, not what it allows.
- Another user's processes show only that user's name or service.

## Development

```
node --test tests/*.mjs
python3 tests/test_collector.py
```

`bin/port-peeker scan` prints what the collector sees. `Model.js` decides grouping, muting and concerns, `Service.qml` runs once per shell, and `BarWidget.qml` once per monitor. If an edit doesn't show, run `omarchy restart shell`.

## License

MIT
