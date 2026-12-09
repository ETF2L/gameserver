#!/usr/bin/env bash
# Copyright 2026 ETF2L Contributors, davenonymous
#
# Starts an image of one container of servers.yml and checks over RCON that
# the server runs what the container specifies:
#   - every SourceMod plugin servers.yml enables and every plugin of the
#     container's packages.lock.json reports "Status: running"
#   - no SourceMod plugin or extension is listed as failed
#   - Metamod:Source runs SourceMod and the plugin file of every Metamod .vdf
#     of the lock, and lists no failed plugin
# Extensions are not required to be loaded: SourceMod loads most of them only
# when a plugin requires them.
#
# usage: scripts/check-server.sh CONTAINER IMAGE [--timeout SECONDS]
#   --timeout  how long the server may take to answer RCON (default 300)
# Needs docker, jq and python3 with PyYAML.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
. "$ROOT/scripts/lib.sh"

usage="usage: scripts/check-server.sh CONTAINER IMAGE [--timeout SECONDS]"
[ $# -ge 2 ] || die "$usage"
container=$1 image=$2
shift 2
timeout=300
while [ $# -gt 0 ]; do
	case $1 in
		--timeout) timeout=$2; shift 2 ;;
		*) die "$usage" ;;
	esac
done
[[ $timeout =~ ^[1-9][0-9]*$ ]] || die "--timeout takes a number of seconds"

servers_json | jq -e --arg c "$container" 'has($c)' > /dev/null || die "servers.yml has no container $container"
lock="$ROOT/containers/$container/packages.lock.json"
[ -f "$lock" ] || die "containers/$container/packages.lock.json is missing; run scripts/update.sh"

# The plugin files the server must run, relative to addons/sourcemod/plugins/.
expected_plugins=$(
	{
		servers_json | jq -r --arg c "$container" '.[$c]["sourcemod-plugins"][] + ".smx"'
		jq -r '.packages[].files[] | select(.kind == "plugin" and .os != "windows") | .path
			| select(startswith("addons/sourcemod/plugins/")) | ltrimstr("addons/sourcemod/plugins/")' "$lock"
	} | sort -u
)
# The .vdf files of the lock's Metamod plugins, relative to tf/.
metamod_vdfs=$(jq -r '.packages[].files[] | select(.os != "windows") | .path
	| select(test("^addons/metamod/[^/]+\\.vdf$"))' "$lock" | sort -u)

name="check-$container-$$"
cleanup() {
	docker logs "$name" > "$ROOT/build/check-$container.log" 2>&1 || true
	docker rm -f "$name" > /dev/null 2>&1 || true
}
mkdir -p "$ROOT/build"
trap cleanup EXIT
password=$(head -c 18 /dev/urandom | base64 | tr -d '+/=')
docker run -d --name "$name" -e RCON_PASSWORD="$password" "$image" > /dev/null

rcon() {
	docker exec "$name" sh -c 'exec "$SERVER_DIR/rcon" -H 127.0.0.1 -p "$PORT" -P "$RCON_PASSWORD" "$1"' rcon "$1"
}

echo "Waiting up to ${timeout}s for $image to answer RCON" >&2
deadline=$((SECONDS + timeout))
until rcon "sm version" 2> /dev/null | grep -q "SourceMod Version"; do
	[ "$(docker inspect -f '{{.State.Running}}' "$name")" = true ] \
		|| die "the server stopped before it answered RCON; its output is in build/check-$container.log"
	[ $SECONDS -lt $deadline ] \
		|| die "the server did not answer RCON within ${timeout}s; its output is in build/check-$container.log"
	sleep 5
done

failures=()

plugin_list=$(rcon "sm plugins list")
echo "$plugin_list"
if echo "$plugin_list" | grep -q '^Errors:'; then
	failures+=("SourceMod lists failed plugins")
fi
for plugin in $expected_plugins; do
	rcon "sm plugins info $plugin" | grep -q "Status: running" || failures+=("plugin $plugin is not running")
done

extension_list=$(rcon "sm exts list")
echo "$extension_list"
if echo "$extension_list" | grep -q '<FAILED>'; then
	failures+=("SourceMod lists failed extensions")
fi

metamod_list=$(rcon "meta list")
echo "$metamod_list"
if echo "$metamod_list" | grep -q '^ *\[[0-9]*\] <'; then
	failures+=("Metamod:Source lists failed plugins")
fi
# The files of the running Metamod plugins, which Metamod names with the
# suffix it added (such as _i486.so), relative to tf/.
running_metamod_files=$(
	for id in $(echo "$metamod_list" | sed -n 's/^ *\[0*\([0-9][0-9]*\)\].*/\1/p'); do
		rcon "meta info $id" | awk -v id="$id" '
			$0 == "Plugin " id " is running." { running = 1 }
			running && sub(/^File: .*\/tf\//, "") { print }'
	done
)
metamod_file_of_vdf() {
	docker exec "$name" sh -c 'cat "$SERVER_DIR/tf/$1"' vdf "$1" | sed -n 's/^[[:space:]]*"file"[[:space:]]*"\([^"]*\)".*/\1/p'
}
expected_metamod_files="addons/sourcemod/bin/sourcemod_mm"
for vdf in $metamod_vdfs; do
	file=$(metamod_file_of_vdf "$vdf")
	[ -n "$file" ] || die "$vdf names no plugin file"
	expected_metamod_files+=$'\n'"$file"
done
for file in $expected_metamod_files; do
	grep -q -F -x -e "$file.so" -e "${file}_i486.so" <<< "$running_metamod_files" \
		|| failures+=("Metamod plugin $file is not running")
done

if [ ${#failures[@]} -gt 0 ]; then
	printf '%s\n' "${failures[@]/#/check-server.sh: }" >&2
	die "$image does not run what container $container specifies; its output is in build/check-$container.log"
fi
echo "$image runs every plugin of container $container" >&2
