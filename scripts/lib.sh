# Copyright 2026 ETF2L Contributors, davenonymous
#
# Shared by update.sh, build.sh and check-server.sh; sourced, not run.

# The URL every container's servers read the index from.
INDEX_URL=https://github.com/ETF2L/sm-pkg-index/releases/download/index/index.json

die() {
	echo "${0##*/}: $*" >&2
	exit 1
}

# servers.yml as JSON (scripts/servers-json).
servers_json() {
	"$ROOT/scripts/servers-json" "$ROOT/servers.yml"
}

# Writes smpkg's configuration of CONTAINER into FOLDER (configs/smpkg/ of a
# game folder): packages.yml from servers.yml, and sources.d/etf2l.yml naming
# the index at URL.
write_smpkg_config() {
	local container=$1 folder=$2 url=$3
	mkdir -p "$folder/sources.d"
	{
		echo "# Written by scripts/update.sh and scripts/build.sh from servers.yml."
		echo "packages:"
		servers_json | jq -r --arg c "$container" '.[$c].packages[] | "  - " + .'
	} > "$folder/packages.yml"
	printf 'name: etf2l\nurl: %s\n' "$url" > "$folder/sources.d/etf2l.yml"
}

# The SHA-256 of the file at URL, downloaded into the temporary folder TMP.
sha256_of_url() {
	local file
	file=$(mktemp -p "$TMP")
	curl -fsSL -o "$file" "$1" || die "cannot download $1"
	sha256sum "$file" | cut -d' ' -f1
}

# Extracts the smpkg program pinned in versions.json into FOLDER and checks
# its archive's SHA-256.
fetch_smpkg() {
	local folder=$1 url sha256 archive
	url=$(jq -r '.smpkg.url // empty' "$ROOT/versions.json")
	sha256=$(jq -r '.smpkg.sha256 // empty' "$ROOT/versions.json")
	[ -n "$url" ] || die "versions.json pins no smpkg program; run scripts/update.sh"
	archive=$(mktemp -p "$TMP")
	curl -fsSL -o "$archive" "$url" || die "cannot download $url"
	echo "$sha256  $archive" | sha256sum -c --quiet - || die "$url does not have the SHA-256 versions.json names"
	mkdir -p "$folder"
	tar -xzf "$archive" -C "$folder" smpkg
}
