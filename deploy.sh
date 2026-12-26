#!/bin/sh
# Copy the plugin to the Kindle over Wi-Fi. KOReader's SSH server must be running.
# Usage: deploy.sh [kindle-ip]    The default address is read from ~/.config/kindle-deck/kindle-ip.
set -eu
cd "$(dirname "$(readlink -f "$0")")/kindledeck.koplugin"
ip=${1:-$(cat ~/.config/kindle-deck/kindle-ip)}
plugins=/mnt/us/koreader/plugins
for f in *.lua; do luajit -bl "$f" >/dev/null; done
luajit test_logic.lua
files="_meta.lua main.lua kindledeck_layouts.lua icons"
sums=$(find $files -type f -exec sha256sum {} +)
# The new copy is unpacked next to the live plugin and swapped in only when every checksum matches.
# config.lua stays on the Kindle. The previous version is kept in /mnt/us/kindledeck-previous.
tar -cf - $files | ssh -i ~/.ssh/kindle_deck_ed25519 -o IdentitiesOnly=yes -o BatchMode=yes \
    -o ConnectTimeout=10 -p 2222 "root@$ip" "set -e
        new=/mnt/us/kindledeck-new; old=/mnt/us/kindledeck-previous; live=$plugins/kindledeck.koplugin
        rm -rf \$new; mkdir \$new; cd \$new; tar -xf -
        echo '$sums' | sha256sum -c - >/dev/null
        cp \$live/config.lua \$new/config.lua
        cd /; rm -rf \$old; mv \$live \$old; mv \$new \$live; sync; ls \$live"
echo "OK. Restart KOReader to load it."
