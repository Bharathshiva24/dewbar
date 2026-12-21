#!/bin/bash
# Removes Dewbar. If you turned on "Open at Login", turn it off in its menu first.
pkill -x Dewbar || true
rm -rf "$HOME/Applications/Dewbar.app"
defaults delete app.dewbar 2>/dev/null || true
echo "Dewbar is gone."
