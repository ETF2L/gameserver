#!/usr/bin/env bash
# Copyright 2026 ETF2L Contributors, davenonymous
#
# usage: scripts/release-notes.sh RELEASE [PREVIOUS]
# Prints the notes of a release in Markdown: what changed since the release
# PREVIOUS (a git tag), the versions of versions.json and, per container, its
# image tag and the packages of its lock. Without PREVIOUS, for the first
# release, there are no changes.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
. "$ROOT/scripts/lib.sh"

[ $# -eq 1 ] || [ $# -eq 2 ] || die "usage: scripts/release-notes.sh RELEASE [PREVIOUS]"
release=$1
previous=${2:-}
if [ -n "$previous" ]; then
	git -C "$ROOT" rev-parse --quiet --verify "refs/tags/$previous" > /dev/null \
		|| die "there is no tag $previous of the previous release"
fi

# The rows of the versions table: a label and the jq filter of its value in
# versions.json.
VERSION_ROWS=(
	"SourceMod|.sourcemod.version"
	"Metamod:Source|.metamod.version"
	"TF2|.tf2.version"
	"TF2 base image|.tf2_base.image // \"none\" | \"\`\" + . + \"\`\""
	"TF2 image|.tf2_image.image // \"none\" | \"\`\" + . + \"\`\""
	"Games::TF2::Demo|.games_tf2_demo.version // \"none\""
	"Getopt::Pad|.getopt_pad.version // \"none\""
	"smpkg|.smpkg.version // \"none\""
)

# A file of the previous release, or {} when it had none (a container added
# since).
previous_file() {
	if git -C "$ROOT" cat-file -e "refs/tags/$previous:$1" 2> /dev/null; then
		git -C "$ROOT" show "refs/tags/$previous:$1"
	else
		echo '{}'
	fi
}

current_file() {
	if [ -f "$ROOT/$1" ]; then cat "$ROOT/$1"; else echo '{}'; fi
}

# The rows of the versions table whose value changed: | label | before | now |.
version_changes() {
	local before now row label filter old new
	git -C "$ROOT" cat-file -e "refs/tags/$previous:versions.json" 2> /dev/null \
		|| die "the release $previous has no versions.json"
	before=$(git -C "$ROOT" show "refs/tags/$previous:versions.json")
	now=$(cat "$ROOT/versions.json")
	for row in "${VERSION_ROWS[@]}"; do
		label=${row%%|*}
		filter=${row#*|}
		old=$(jq -r "$filter" <<< "$before")
		new=$(jq -r "$filter" <<< "$now")
		[ "$old" != "$new" ] && echo "| $label | $old | $new |"
	done
	return 0
}

# The packages of CONTAINER's lock that changed: one Markdown list item each.
package_changes() {
	local lock="containers/$1/packages.lock.json"
	jq -rn --argjson before "$(previous_file "$lock")" --argjson now "$(current_file "$lock")" '
		($before.packages // {} | map_values(.version)) as $old
		| ($now.packages // {} | map_values(.version)) as $new
		| ($old + $new | keys[]) as $name
		| if $old[$name] == null then "- \($name) \($new[$name]) (added)"
		  elif $new[$name] == null then "- \($name) \($old[$name]) (removed)"
		  elif $old[$name] != $new[$name] then "- \($name) \($old[$name]) -> \($new[$name])"
		  else empty end'
}

# The containers of the previous release and of this one.
containers_of_both() {
	{
		git -C "$ROOT" ls-tree --name-only "refs/tags/$previous:containers/"
		servers_json | jq -r 'keys[]'
	} | sort -u
}

print_changes() {
	local versions container packages any=false
	echo "## Changes since $previous"
	versions=$(version_changes)
	if [ -n "$versions" ]; then
		any=true
		echo
		echo "| | Before | Now |"
		echo "|---|---|---|"
		echo "$versions"
	fi
	for container in $(containers_of_both); do
		packages=$(package_changes "$container")
		[ -n "$packages" ] || continue
		any=true
		echo
		echo "### $container"
		echo
		echo "$packages"
	done
	if [ "$any" = false ]; then
		echo
		echo "No versions changed."
	fi
	echo
}

print_versions() {
	local row
	echo "## Versions"
	echo
	echo "| | Version |"
	echo "|---|---|"
	for row in "${VERSION_ROWS[@]}"; do
		echo "| ${row%%|*} | $(jq -r "${row#*|}" "$ROOT/versions.json") |"
	done
}

print_containers() {
	local container
	for container in $(servers_json | jq -r 'keys[]'); do
		echo
		echo "## $container"
		echo
		echo "Image \`ghcr.io/etf2l/gameserver:$container-$release\`, archive \`addons-$container.tar.gz\`."
		echo
		jq -r '.packages | to_entries[]
			| "- \(.key) \(.value.version)\(if .value.selected then "" else " (dependency)" end)"' \
			"$ROOT/containers/$container/packages.lock.json"
	done
}

if [ -n "$previous" ]; then
	print_changes
fi
print_versions
print_containers
