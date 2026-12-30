# Port Peeker

An [Omarchy](https://omarchy.org/) bar plugin for the ports open on your machine: grouped by project, with the noisy apps muted and new or exposed ones pointed out. It can also bring servers on your other machines to `localhost` over SSH.

<img src="preview.png" width="460" alt="The panel, with a project's services grouped together, one of them flagged as new and open to the network">

## What it does

- **Groups by project.** Services from one repository sit together, named for their package: `auth`, `extension`, `sst`. Git worktrees join their main checkout, and Compose containers join their project. Rename a group, or give two the same name to merge them.
- **Mutes the noise.** Browsers, chat apps, editors and coding agents fold into one line, even when they run inside a project. A dev server started from an editor's or agent's terminal still counts as yours.
- **Notices what's new.** A listener it hasn't seen before is marked until you've looked. *Recent* lists what opened and closed.
- **Flags what's worth a look:** dev servers and containers reachable from other machines, databases and debuggers exposed that way, and programs running from a temporary folder. Mark one as fine and it stays quiet.
- **Pins.** A pinned service stays listed when it's down, and tells you if something else took its port.
- **Names system ports** (`sshd`, `cups`, `tailscaled`) without root.
- **Stops** one service or a whole group, with a second press to confirm. If it's still running after five seconds, stopping again forces it.
- **Reaches your other machines.** Lists your servers on them and brings one to `localhost` here with a key press. Off until you [turn it on](#other-machines).

The bar shows how many ports are open. Its dot is red for a serious concern, amber for an exposed port, and the accent color for a new one.

## It never touches your ports

Port Peeker doesn't connect to a port to find out what it is. Everything comes from `ss`, `/proc` and, when Docker has published a port, `docker ps`. Probing breaks things: an HTTP request to workerd's debug port, for one, logs an error on every Vite restart. The only request is your browser's, when you press open. The same goes for [other machines](#other-machines): a tunnel reaches a port only once something here uses it. A test holds a decoy port open and fails if anything connects.

## Install

```
omarchy plugin add https://github.com/aphex/port-peeker.git --enable
```

It needs `python3` and `ss`, and uses `docker`, `wl-copy` and `xdg-terminal-exec` if they're there. [Other machines](#other-machines) also needs `ssh`, and `herdr` if you use its list.

To open it with a key, bind `omarchy-shell aphex.port-peeker toggle`.

To remove it, disconnect any [tunnels](#other-machines) first, then:

```
omarchy plugin remove aphex.port-peeker
rm -r ~/.config/port-peeker ~/.local/state/port-peeker
```

The second line deletes its settings and history.

## Other machines

<img src="machines.png" width="460" alt="The Other machines tab, listing servers on two machines, two of them connected to localhost">

Add this to `~/.config/port-peeker/config.json` to use the machines saved in [herdr](https://herdr.dev), name some yourself, or both:

```json
"machines": { "herdr": true, "hosts": ["me@workstation"] }
```

An *Other machines* tab appears (`Alt+T` switches to it), with a section for each listing your servers there. `Enter` on one opens an SSH tunnel to it and then your browser. It keeps the same port number when that's free here, and otherwise adds 10000, so `:5173` becomes `:15173`.

- It uses your own SSH setup, and needs a login that works without a prompt. The other machine needs `python3` and `ss`; nothing is installed there.
- Machines are contacted only while that tab is showing: when you open it, then every 30 seconds, or when you press `Alt+R`. The tab itself says how many tunnels are open, which it knows without asking them.
- Tunnels listen on localhost only. They reconnect by themselves and last until you disconnect them or log out.
- A server that only listens on its own localhost works too.

## Keys

Click the magnifier to search, or just start typing. The best match is picked, and `Enter` opens it. Letters always type, so shortcuts use `Alt`.

| Key | On a port | On a group |
| --- | --- | --- |
| `↑` `↓` / `Ctrl+K` `Ctrl+J` | Move | Move |
| `Enter` | Open in browser | Fold or unfold |
| `←` `→` | `←` goes up to its group | Fold or unfold |
| `Alt+Y` | Copy its address | |
| `Alt+S` | Open a terminal (shell) in its folder | |
| `Alt+G` | Move to a group | |
| `Alt+N` | Rename | Rename, or merge |
| `Alt+P` | Pin | |
| `Alt+M` | Mute or unmute | Mute |
| `Alt+W` | It's fine, stop warning me (again to undo) | |
| `Alt+X` / `Delete` | Stop, with a second press | Stop everything in it |
| `Alt+C` | On another machine's port: connect or disconnect | |
| `Alt+F` | Search the tab, folded sections too | Same |
| `Esc` | Close the search, then the panel | Same |
| `Alt+T` | Switch between this machine and the others | Same |
| `Alt+R` | Refresh | Same |

## Settings

The panel saves to `~/.config/port-peeker/config.json`, which you can also edit by hand; changes apply right away.

| Key | Default | |
| --- | --- | --- |
| `notify` | `"concerning"` | Notify about new ports: `"all"`, `"concerning"` or `"off"` |
| `showCount` | `true` | Show the number in the bar |
| `refreshSeconds` | `10` | Time between scans while the panel is closed (it's 2 while open) |
| `projects` | `{}` | Project folder → group name |
| `machines` | off | [Other machines](#other-machines) to list |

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
