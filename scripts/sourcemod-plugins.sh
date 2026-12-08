#!/bin/sh
# Copyright 2026 ETF2L Contributors, davenonymous
#
# usage: sourcemod-plugins.sh PLUGINS_FOLDER NAME...
# Leaves enabled exactly the plugins NAME (file names without .smx) of a fresh
# SourceMod release and moves every other one to disabled/. A NAME that is
# neither in PLUGINS_FOLDER nor in disabled/ is an error. Run before smpkg
# installs anything, so that only SourceMod's own plugins are moved.
set -eu

folder=$1
shift
mkdir -p "$folder/disabled"
for name in "$@"; do
	if [ -f "$folder/disabled/$name.smx" ]; then
		mv "$folder/disabled/$name.smx" "$folder/"
	elif [ ! -f "$folder/$name.smx" ]; then
		echo "sourcemod-plugins.sh: SourceMod has no plugin $name.smx" >&2
		exit 1
	fi
done
for plugin in "$folder"/*.smx; do
	name=$(basename "$plugin" .smx)
	case " $* " in
		*" $name "*) ;;
		*) mv "$plugin" "$folder/disabled/" ;;
	esac
done
