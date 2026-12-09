# ETF2L game servers

**PRE-RELEASE**: The containers and archives are in beta and not yet ready for official match use.

**Use at your own risk**: They are only publicly available for testing and feedback. Expect errors, broken features and missing or outdated documentation.

TF2 servers for ETF2L, ready to run: Docker images and archives of `tf/addons/` with the latest SourceMod and
Metamod:Source of the 1.12 branch and the plugins and extensions a kind of server needs. The plugins are installed and
kept current by [smpkg](https://github.com/ETF2L/sm-pkg) from the ETF2L's package index, which this repository
builds too.

## Contents

- [Using an image](#using-an-image)
- [Using an archive](#using-an-archive)
- [What a container holds](#what-a-container-holds)
- [servers.yml](#serversyml)
- [The package index](#the-package-index)
- [How it updates](#how-it-updates)
- [Building locally](#building-locally)
- [License](#license)

## Using an image

```sh
docker run -it --network host -e RCON_PASSWORD=secret -e SERVER_TOKEN=... ghcr.io/etf2l/gameserver:match
```

The images build on [melkortf's TF2 SourceMod image](https://github.com/melkortf/tf2-servers)
(`ghcr.io/melkortf/tf2-sourcemod/i386`), so its environment variables, ports and command line apply. When
melkortf's image is older than the TF2 version of `versions.json`, the build updates TF2 in it with steamcmd. Its
tickrate plugin is removed, so `TICKRATE` does not change the tickrate. Every container has two tags:

| Tag | Meaning |
|---|---|
| `<container>` | The latest build. |
| `<container>-<release>` | One build, such as `match-20261208.1`, for pinning. The release of the same name lists what it holds. |

## Using an archive

Every [release](https://github.com/ETF2L/gameserver/releases) has `addons-<container>.tar.gz`, the `tf/addons/`
folder of that container's image: SourceMod, Metamod:Source, the extensions and the plugins. On a server without
Docker, stop the server and extract it into the game folder:

```sh
tar -xzf addons-match.tar.gz -C ~/tf2/tf
```

It replaces the files of SourceMod, Metamod and the packages; configuration files that SourceMod and the plugins write
at runtime (in `cfg/sourcemod/`) are not in it. Extracting it over an older SourceMod leaves the SourceMod plugins you
had enabled in `plugins/` in place.

## What a container holds

- **SourceMod and Metamod:Source**: the latest builds of the 1.12 branch, as `versions.json` pins them.
- **SourceMod's own plugins**: only those `servers.yml` enables; every other one is in `plugins/disabled/`.
- **Packages**: the packages `servers.yml` lists for the container and for every container, and their dependencies,
  at the releases `containers/<container>/packages.lock.json` holds, installed by smpkg. smpkg itself and its getopt
  extension come along.

smpkg keeps updating the packages on a running server (its default, `updates: auto`): a server started from an older
image or archive moves to the latest releases with its first check. `configs/smpkg/smpkg.yml` changes that, as
smpkg's [configuration](https://github.com/ETF2L/sm-pkg/blob/main/docs/configuration.md) describes.

## servers.yml

```yaml
# The plugins of the SourceMod release that stay enabled in every container,
# by file name without .smx.
sourcemod-plugins: [admin-flatfile, adminhelp, adminmenu, basechat, basecommands, clientprefs]

# The packages every container installs, besides its own.
shared:
  packages: [f2/logstf]

containers:
  match:
    packages:
      - etf2l/etf2l-sourcetv
  mge:
    packages: [sapphonie/mgemod]
    sourcemod-plugins: [nextmap]     # enabled in this container, besides the ones above
```

| Key | Meaning |
|---|---|
| `sourcemod-plugins` | SourceMod's own plugins that stay enabled in every container. Every other plugin of the SourceMod release goes to `plugins/disabled/`. A name SourceMod does not have fails the build. |
| `shared.packages` | Package ids every container installs, besides its own `packages`. A container must not list one of them again. |
| `containers` | The containers, by name (lower case letters, digits and `-`). The name is the image tag and part of the archive's name. |
| `containers.<name>.packages` | The package ids smpkg installs, as in smpkg's `packages.yml`. Dependencies come along; do not list them. |
| `containers.<name>.sourcemod-plugins` | SourceMod plugins enabled in this container besides the global ones, also those SourceMod ships disabled, such as `mapchooser`. |

To add a container or a package, edit `servers.yml` and push to `main`; the Update workflow locks and builds it.
`smpkg search` (or `sm_pkg search` on a server) lists the packages the index offers.

## The package index

`index/sources.yml` lists the repositories of the ETF2L's package index. The Update workflow builds `index.json`
from it and publishes it on the release [`index`](https://github.com/ETF2L/gameserver/releases/tag/index), where the
default source of every smpkg installation points. smpkg's
[package-index.md](https://github.com/ETF2L/sm-pkg/blob/main/docs/package-index.md) describes the file and how to
add a project.

## How it updates

`.github/workflows/update.yml` runs every three hours, on pushes to `main` that change the configuration, the
Dockerfile, the scripts or the workflow, and by hand:

1. It builds the index and publishes it when it changed.
2. `scripts/update.sh` writes the latest SourceMod and Metamod builds of the 1.12 branch, the digest of melkortf's
   image (which follows TF2 updates), the latest TF2 version (from Steam's `UpToDateCheck`) and the latest smpkg
   program into `versions.json`, and locks every container's packages against the new index into
   `containers/<container>/packages.lock.json`. What changed is committed to `main`.
3. When something changed (or on a push or a manual run), every container is built: its image is pushed with both
   tags, and its archive goes into a new release named `<YYYYMMDD>.<n>`, whose notes list the versions and every
   container's packages.

So the history of `versions.json` and `containers/` is the history of what the images held.

## Building locally

Needs Docker with buildx, curl, jq and Python 3 with PyYAML.

```sh
scripts/update.sh --index index.json        # versions.json and the locks, against an index file
scripts/build.sh match --tag gameserver:match --archive addons-match.tar.gz
```

`scripts/update.sh` locks against the index file it is given, such as one built with
`smpkg index build index/sources.yml --out index.json`. Both scripts take `--smpkg PATH` to use a local smpkg program
instead of the released one. `build/` holds the build folders.

## License

GPL-3.0; see [LICENSE](LICENSE).
