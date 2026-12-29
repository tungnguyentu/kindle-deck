# Kindle Deck

A KOReader plugin turns a jailbroken Kindle into a dashboard and button deck for a Linux (Omarchy) PC. The Kindle polls a small Python server on the PC every 30 seconds and sends one POST for each tap. `README.md` has the setup and the user guide.

## Map

| Path | Content |
|---|---|
| `kindledeck.koplugin/main.lua` | Plugin: polling, painting, taps, menu, settings |
| `kindledeck.koplugin/kindledeck_layouts.lua` | Geometry of the seven layouts as plain data |
| `host/server.py` | LAN server with a token: `GET /state?layout=KEY`, `POST /action` |
| `host/editor.py`, `host/editor.html` | Button editor, on 127.0.0.1 only |
| `host/buttons.py` | Validation, storage and commands of the buttons |
| `host/agents.py` | Coding agents in Tern, for the "Bảng agent" layout |
| `host/weather.py` | Weather, fetched in a background thread |
| `host/layouts.json` | Generated from the layouts, do not edit by hand |
| `host/icons.json` | Icon names, Vietnamese labels and search words |
| `tools/` | Draws layouts to PNG and exports `layouts.json` |
| `deploy.sh` | Tests the plugin, then copies it to the Kindle over SSH |

## Checks

Run both suites after every change:

```sh
(cd host && python3 -m unittest)
(cd kindledeck.koplugin && luajit test_logic.lua)
```

After a layout change, also do these steps:

1. Run `luajit tools/export_layouts.lua > host/layouts.json`.
2. Draw all seven layouts in `landscape` and `portrait` with `luajit tools/preview.lua KEY ORIENTATION OUT.png`, look at them, and update `docs/images/`. Add `stress` as the last argument to test long texts.

After a change to `editor.html`, try the page in a browser. Use a temporary button file, not the real one of the user.

## Rules

- The Kindle sends only a button id. An id comes from the action itself, so an old list can never run a different command. Keep it that way.
- Commands run without a shell. The editor stays on 127.0.0.1 and keeps its Host and Origin checks, because a button can hold any command.
- Every layout has its own button list. `Layouts.slots` sets how many buttons it has.
- The agent board sends only the title, folder, kind and state of an agent to the Kindle, never its messages. An `a_NUMBER` id only selects an agent from the live list of Tern.
- A new icon needs a 24x24 black SVG file in `icons/` and a line in `host/icons.json`. Icons must stay readable on a gray e-ink screen.
- Every full repaint flashes the e-ink screen. Repaint only what changed.
- Restore the original screen rotation on every way out of the plugin.
- Keep the Kindle screen clean. The menu opens with a tap on the time and has no visible button. Hints for hidden gestures go in the README, with a picture.
- The user interface is in Vietnamese. Update `README.md` (English) and `README.vi.md` (Vietnamese) together.
- Never commit `config.lua`, the token, real LAN addresses or home paths. Tests and docs use `192.168.1.10`.

## Deploy

- `./deploy.sh` needs the Kindle awake with KOReader open. KOReader loads the plugin at startup. After a deploy, the user must quit KOReader and open it again. If "nothing changed" on the Kindle, check this first: an old plugin does not send `?layout=` in the server log.
- After a change to the Python files, run `systemctl --user restart kindle-deck.service`. `editor.html` is read on every request.
- The live service file is `~/.config/systemd/user/kindle-deck.service`. `systemd/kindle-deck.service` is only a sample.
- The settings of the user are in `~/.config/kindle-deck/` (token, Kindle address, buttons). Do not overwrite them.
