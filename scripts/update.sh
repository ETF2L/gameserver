#!/usr/bin/env bash
# Copyright 2026 ETF2L Contributors, davenonymous
#
# Brings versions.json and every container's packages.lock.json up to date:
#   - the latest builds of SourceMod and Metamod:Source of the 1.12 branch,
#   - the latest TF2 version, as Steam's UpToDateCheck reports it,
#   - the latest CPAN releases of Games::TF2::Demo and Getopt::Pad, which the
#     TF2 base image installs (tf2/Dockerfile),
#   - the latest smpkg program of ETF2L/sm-pkg,
#   - containers/<container>/packages.lock.json: servers.yml's packages,
#     locked by smpkg against INDEX.json at their latest releases.
# The TF2 images of versions.json (tf2_base, tf2_image) are kept as they are:
# scripts/build-tf2.sh pins them. A file is only rewritten when its content
# changes (timestamps aside), so "git status" tells whether anything changed. Locks of containers that
# servers.yml no longer lists are removed.
#
# usage: scripts/update.sh --index INDEX.json [--smpkg PATH]
#   --index  the index to lock against, such as the one the workflow just built
#   --smpkg  a smpkg program to use instead of the latest release; the pinned
#            one in versions.json is then left as it is
# Needs curl, jq, sha256sum and python3 with PyYAML. Set
# GITHUB_TOKEN for GitHub's API rate limit.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
. "$ROOT/scripts/lib.sh"

SOURCEMOD_DROP=https://sm.alliedmods.net/smdrop/1.12
METAMOD_DROP=https://mms.alliedmods.net/mmsdrop/1.12
METACPAN_RELEASE=https://fastapi.metacpan.org/v1/release
SMPKG_REPOSITORY=ETF2L/sm-pkg
# Asked for version 0, Steam reports the latest one as required_version.
TF2_UP_TO_DATE_CHECK='https://api.steampowered.com/ISteamApps/UpToDateCheck/v1/?appid=440&version=0'

index= smpkg=
while [ $# -gt 0 ]; do
	case $1 in
		--index) index=$(realpath "$2"); shift 2 ;;
		--smpkg) smpkg=$(realpath "$2"); shift 2 ;;
		*) die "usage: scripts/update.sh --index INDEX.json [--smpkg PATH]" ;;
	esac
done
[ -n "$index" ] && [ -f "$index" ] || die "--index must name an index file"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
versions="$ROOT/versions.json"
[ -f "$versions" ] || echo '{}' > "$versions"

# A build of a drop folder: {version, url, sha256}; the SHA-256 is only
# downloaded again when the build changed.
drop_build() {
	local drop=$1 key=$2 name url sha256
	name=$(curl -fsSL "$drop/$3") || die "cannot read $drop/$3"
	url="$drop/$name"
	sha256=$(jq -r --arg k "$key" --arg u "$url" 'if .[$k].url == $u then .[$k].sha256 else empty end' "$versions")
	[ -n "$sha256" ] || sha256=$(sha256_of_url "$url")
	jq -n --arg v "$(sed -E 's/^[a-z]+-([0-9.]+-git[0-9]+)-linux.*/\1/' <<< "$name")" --arg u "$url" --arg s "$sha256" \
		'{version: $v, url: $u, sha256: $s}'
}

# The latest smpkg program release: {version, url, sha256}.
smpkg_release() {
	local auth=() release url sha256
	[ -z "${GITHUB_TOKEN:-}" ] || auth=(-H "Authorization: Bearer $GITHUB_TOKEN")
	release=$(curl -fsSL "${auth[@]}" "https://api.github.com/repos/$SMPKG_REPOSITORY/releases/latest") \
		|| die "cannot read the latest release of $SMPKG_REPOSITORY"
	url=$(jq -r '[.assets[] | select(.name | test("^smpkg-.*-linux-x86_64\\.tar\\.gz$"))][0].browser_download_url // empty' \
		<<< "$release")
	[ -n "$url" ] || die "the latest release of $SMPKG_REPOSITORY has no smpkg-*-linux-x86_64.tar.gz"
	sha256=$(jq -r --arg u "$url" 'if .smpkg.url == $u then .smpkg.sha256 else empty end' "$versions")
	[ -n "$sha256" ] || sha256=$(sha256_of_url "$url")
	jq -n --arg v "$(jq -r .tag_name <<< "$release")" --arg u "$url" --arg s "$sha256" \
		'{version: $v, url: $u, sha256: $s}'
}

# The latest CPAN release of a distribution: {version, url, sha256}; the
# SHA-256 is only downloaded again when the release changed.
cpan_release() {
	local distribution=$1 key=$2 release url sha256
	release=$(curl -fsSL "$METACPAN_RELEASE/$distribution") || die "cannot read the latest release of $distribution"
	url=$(jq -r '.download_url // empty' <<< "$release")
	[ -n "$url" ] || die "MetaCPAN names no download of $distribution"
	sha256=$(jq -r --arg k "$key" --arg u "$url" 'if .[$k].url == $u then .[$k].sha256 else empty end' "$versions")
	[ -n "$sha256" ] || sha256=$(sha256_of_url "$url")
	jq -n --arg v "$(jq -r .version <<< "$release")" --arg u "$url" --arg s "$sha256" \
		'{version: $v, url: $u, sha256: $s}'
}

# The latest TF2 version: {version}, the PatchVersion of tf/steam.inf.
tf2_release() {
	local version
	version=$(curl -fsSL "$TF2_UP_TO_DATE_CHECK" | jq -r '.response.required_version // empty') \
		|| die "cannot read $TF2_UP_TO_DATE_CHECK"
	[[ $version =~ ^[0-9]+$ ]] || die "$TF2_UP_TO_DATE_CHECK reports no TF2 version"
	jq -n --argjson v "$version" '{version: $v}'
}

sourcemod=$(drop_build "$SOURCEMOD_DROP" sourcemod sourcemod-latest-linux)
metamod=$(drop_build "$METAMOD_DROP" metamod mmsource-latest-linux)
tf2=$(tf2_release)
games_tf2_demo=$(cpan_release Games-TF2-Demo games_tf2_demo)
getopt_pad=$(cpan_release Getopt-Pad getopt_pad)
if [ -n "$smpkg" ]; then
	smpkg_pin=$(jq '.smpkg // {}' "$versions")
else
	smpkg_pin=$(smpkg_release)
fi
jq --argjson sm "$sourcemod" --argjson mm "$metamod" --argjson tf2 "$tf2" \
	--argjson demo "$games_tf2_demo" --argjson getopt "$getopt_pad" --argjson smpkg "$smpkg_pin" \
	'{sourcemod: $sm, metamod: $mm, tf2: $tf2, games_tf2_demo: $demo, getopt_pad: $getopt,
		tf2_base: (.tf2_base // {}), tf2_image: (.tf2_image // {}), smpkg: $smpkg} | with_entries(select(.value != {}))' \
	"$versions" > "$TMP/versions.json"
cmp -s "$TMP/versions.json" "$versions" || cp "$TMP/versions.json" "$versions"

if [ -z "$smpkg" ]; then
	fetch_smpkg "$TMP/smpkg"
	smpkg="$TMP/smpkg/smpkg"
fi

containers=$(servers_json | jq -r 'keys[]')
for container in $containers; do
	game="$TMP/game-$container"
	config="$game/addons/sourcemod/configs/smpkg"
	write_smpkg_config "$container" "$config" "file://$index"
	"$smpkg" --game "$game" update >&2
	"$smpkg" --game "$game" lock >&2
	lock="$config/packages.lock.json"
	outside=$(jq -r '.packages[] | .files[] | select(.kind == "content" or (.path | startswith("addons/") | not))
		| .path' "$lock")
	[ -z "$outside" ] || die "$container installs files outside addons/, which its archive would miss: $outside"
	target="$ROOT/containers/$container/packages.lock.json"
	if [ ! -f "$target" ] || [ "$(jq -S 'del(.generated)' "$lock")" != "$(jq -S 'del(.generated)' "$target")" ]; then
		mkdir -p "$ROOT/containers/$container"
		cp "$lock" "$target"
		echo "updated containers/$container/packages.lock.json" >&2
	fi
done
for folder in "$ROOT"/containers/*/; do
	[ -d "$folder" ] || continue
	name=$(basename "$folder")
	grep -qx "$name" <<< "$containers" || { rm -r "$folder"; echo "removed containers/$name" >&2; }
done
