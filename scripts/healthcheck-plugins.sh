#!/bin/sh
# Copyright 2026 ETF2L Contributors, davenonymous
#
# usage: healthcheck-plugins.sh GAME_FOLDER
# Prints the plugin list of the TF2 images' healthcheck for the addons
# installed in GAME_FOLDER (a tf/ folder): every SourceMod plugin below
# addons/sourcemod/plugins/ outside disabled/, and the plugin file of every
# Metamod .vdf in addons/metamod/ (relative to GAME_FOLDER, without suffix).
# A .vdf without a "file" is an error.
set -eu

game=$1
plugins="$game/addons/sourcemod/plugins"
[ -d "$plugins" ] || { echo "healthcheck-plugins.sh: $plugins is missing" >&2; exit 1; }

(cd "$plugins" && find . -path ./disabled -prune -o -type f -name '*.smx' -print) |
	sed 's|^\./||' | LC_ALL=C sort | sed 's|^|sourcemod:|'

for vdf in "$game"/addons/metamod/*.vdf; do
	[ -f "$vdf" ] || continue
	file=$(sed -n 's/^[[:space:]]*"file"[[:space:]]*"\([^"]*\)".*/\1/p' "$vdf")
	[ -n "$file" ] || { echo "healthcheck-plugins.sh: $vdf names no plugin file" >&2; exit 1; }
	echo "metamod:$file"
done
