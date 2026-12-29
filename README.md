# Kindle Deck

English | [Tiếng Việt](README.vi.md)

Kindle Deck turns a jailbroken Kindle into a second screen for a Linux PC. It shows the time, the weather, the CPU, RAM and disk use, and the current song. You tap its buttons to control the PC over Wi-Fi.

![Large clock layout](docs/images/clock-landscape.png)

The project has two parts:

- `kindledeck.koplugin`: a KOReader plugin that draws the screen and sends a command when you tap a button.
- `host`: a Python service that runs on the PC. It uses only the standard library.

The text on the Kindle screen and on the button page is in Vietnamese. You can give your own buttons any name.

## Layouts

There are seven layouts. Each one has a landscape version and a portrait version. The plugin code drew these images on a PC with `tools/preview.lua` and sample data.

| Layout | Landscape | Portrait |
|---|---|---|
| **Combined**<br>All the data and six buttons | <img src="docs/images/combined-landscape.png" width="400" alt="Combined layout, landscape"> | <img src="docs/images/combined-portrait.png" width="225" alt="Combined layout, portrait"> |
| **Large clock**<br>You can read the time from far away | <img src="docs/images/clock-landscape.png" width="400" alt="Large clock layout, landscape"> | <img src="docs/images/clock-portrait.png" width="225" alt="Large clock layout, portrait"> |
| **Stream Deck**<br>All ten buttons | <img src="docs/images/deck-landscape.png" width="400" alt="Stream Deck layout, landscape"> | <img src="docs/images/deck-portrait.png" width="225" alt="Stream Deck layout, portrait"> |
| **Music player**<br>Large play and volume buttons | <img src="docs/images/music-landscape.png" width="400" alt="Music player layout, landscape"> | <img src="docs/images/music-portrait.png" width="225" alt="Music player layout, portrait"> |
| **Weather**<br>Includes a three-day forecast | <img src="docs/images/weather-landscape.png" width="400" alt="Weather layout, landscape"> | <img src="docs/images/weather-portrait.png" width="225" alt="Weather layout, portrait"> |
| **Dark contrast**<br>Shows the metrics as bars | <img src="docs/images/dark-landscape.png" width="400" alt="Dark contrast layout, landscape"> | <img src="docs/images/dark-portrait.png" width="225" alt="Dark contrast layout, portrait"> |
| **Agent board**<br>Shows which agent waits for you | <img src="docs/images/agents-landscape.png" width="400" alt="Agent board layout, landscape"> | <img src="docs/images/agents-portrait.png" width="225" alt="Agent board layout, portrait"> |

### Change the layout or rotate the screen

The screen has no separate button for this. In any layout, **tap the time** to open the menu:

![Tap the time, then select a layout in the menu](docs/images/change-layout.png)

1. Tap the time.
2. Select one of the seven layouts. The ● mark shows the current layout. The bottom left button rotates the screen, and the bottom right button closes Kindle Deck.

The plugin remembers the layout and the orientation. You can also change the layout from the PC, on the page to edit the buttons.

## Choose your own buttons

To edit the buttons, open `http://127.0.0.1:8771` on the PC. Only that PC can open the page.

![The page to edit the buttons](docs/images/editor.png)

A button does one of four things: control the PC (volume, music, workspaces, screen lock), open an application, open a web page, or run a command. You set the name and the icon, and you drag a button to move it. After you click the save button in the bottom right corner, the Kindle updates in about 30 seconds, and the page tells you when the Kindle has the new buttons.

Each layout has its own buttons. Select a layout in the top row, then edit its buttons. If the Kindle shows a different layout, click the black button above the preview to show this layout on the Kindle. The Kindle changes in about 30 seconds.

There are 240 icons, such as robots, AI and the logos of well-known applications. You can search the functions, the applications and the icons. The page is in Vietnamese, and most icons also have English search words.

- The Stream Deck layout has up to 10 buttons. The other layouts have up to 6. The Agent board has no buttons.
- The Combined layout shows only the button names. The three large buttons of the Music player layout show only the icons.

A command runs directly, not in a shell, so symbols such as `|`, `>` and `&&` have no effect. If you need them, write a script and let the button run the script. The list is saved in `~/.config/kindle-deck/buttons.json`.

## Agent board

This layout shows the coding agents that run in the Tern terminal, in three groups: waiting for you, working and done. The number on the black bar is the total for the group. Below it are up to three cards in landscape and two cards in portrait. Tap a card to open that agent on the PC.

- The board finds Claude Code, Codex and OpenCode. It also finds agents on another computer that the Tern window is connected to. Agents outside Tern do not show.
- The Kindle gets only the task title, folder name, agent type and state. It does not get the conversation.
- The data can be up to about 30 seconds old. The time on a card starts when the agent changes its state. It is empty if the service started after that change.
- The board uses the state that Tern reports. If an agent continues by itself after a background task, Tern still reports it as done.
- OpenCode shows only as working or done, because Tern does not report when OpenCode waits for an answer.

## Mocks

The first HTML mocks are in `docs/mock-combined.html` and `docs/mock-layouts.html`.

## Requirements

- A jailbroken Kindle with a 600 × 800 screen and KOReader. The project was written for the Kindle Basic 3 (KT4) and KOReader v2026.07.1. The layouts have fixed sizes, so they do not fit other screens.
- A PC with [Omarchy](https://omarchy.org) (Hyprland) and Python 3.10 or later. On a different Linux system, change the commands in `COMMANDS` in `host/server.py`.
- The two devices must be on the same Wi-Fi network.

## Installation

In the commands below, `192.168.1.10` is the address of the PC and `192.168.1.20` is the address of the Kindle. Replace them with your addresses. Reserve both addresses in your router, because the setup stops working if they change.

### 1. PC

Download the project to your home folder and create an access token:

```sh
git clone https://github.com/tungnguyentu/kindle-deck.git ~/kindle-deck
mkdir -p ~/.config/kindle-deck
(umask 077; python3 -c 'import secrets; print(secrets.token_urlsafe(32))' > ~/.config/kindle-deck/token)
```

Copy the sample service file, set `--bind` to the address of the PC, and start the service:

```sh
mkdir -p ~/.config/systemd/user
cp ~/kindle-deck/systemd/kindle-deck.service ~/.config/systemd/user/
nano ~/.config/systemd/user/kindle-deck.service
systemctl --user daemon-reload
systemctl --user enable --now kindle-deck
```

If the PC uses `ufw`, open the port for the Kindle only:

```sh
sudo ufw allow from 192.168.1.20 to any port 8770 proto tcp
```

### 2. Kindle

On the PC, create `config.lua` with the address of the PC and the access token. This file holds a secret and is listed in `.gitignore`.

```sh
(umask 077; printf 'return {\n    base_url = "http://192.168.1.10:8770",\n    token = "%s",\n}\n' \
    "$(cat ~/.config/kindle-deck/token)" > ~/.config/kindle-deck/config.lua)
```

Exit KOReader, connect the Kindle by USB, and copy the plugin and `config.lua`:

```sh
cp -r ~/kindle-deck/kindledeck.koplugin /run/media/$USER/Kindle/koreader/plugins/
cp ~/.config/kindle-deck/config.lua /run/media/$USER/Kindle/koreader/plugins/kindledeck.koplugin/
```

Eject the Kindle and open KOReader again. In the "More tools" menu, select "Kindle Deck".

### 3. Updates over Wi-Fi (optional)

While the Kindle is connected by USB, create a separate SSH key and copy the public key to the Kindle:

```sh
ssh-keygen -t ed25519 -N '' -f ~/.ssh/kindle_deck_ed25519
mkdir -p /run/media/$USER/Kindle/koreader/settings/SSH
cat ~/.ssh/kindle_deck_ed25519.pub >> /run/media/$USER/Kindle/koreader/settings/SSH/authorized_keys
echo 192.168.1.20 > ~/.config/kindle-deck/kindle-ip
```

In KOReader, open "Network", then "SSH server". Turn on "Login with key only", then start the server.

The command below runs the tests and copies the new version to the Kindle. It needs `luajit` on the PC. After the copy, restart KOReader.

```sh
~/kindle-deck/deploy.sh
```

The previous version stays on the Kindle in `/mnt/us/kindledeck-previous`.

## Security and external services

- The service listens only on loopback or private addresses, and every request must have the access token.
- The Kindle sends only the ID of a button. The PC looks for it in the list that you saved and does not use a shell. The Kindle cannot see or change the commands.
- The button page listens only on `127.0.0.1` and refuses requests from other web sites. It has no password, so every program and every user account on the PC can open it. If you share the PC, remove `--editor-port` from the service file after you edit the buttons.
- The connection is plain HTTP without encryption. Use it only on a network that you trust.
- With `--weather`, the PC gets its location from `geo.omarchy.org`, or uses the place that you set in the Omarchy weather panel. It sends the coordinates to Open-Meteo every 15 minutes. To turn this off, remove `--weather`.

## Development

```sh
(cd host && python3 -m unittest)
(cd kindledeck.koplugin && luajit test_logic.lua)
luajit tools/preview.lua clock landscape /tmp/clock.png
```

The last command draws one layout to a PNG file. It needs Pillow, `rsvg-convert` and the Noto Sans font. The sizes of all layouts are in `kindledeck.koplugin/kindledeck_layouts.lua`. After you change that file, run `luajit tools/export_layouts.lua > host/layouts.json`, so that the button page draws the new layout.

Most icons are from [Tabler Icons](https://tabler.io/icons), under the MIT license (`kindledeck.koplugin/icons/LICENSE-tabler-icons`). The logos belong to their owners. To add an icon, put a 24x24 SVG file in `kindledeck.koplugin/icons/`, add a line to `host/icons.json`, and run `./deploy.sh`.
