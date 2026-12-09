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

The images build on [melkortf's TF2 SourceMod image](https://github.com/melkortf/tf2-servers),
so its environment variables, ports and command line apply.

When melkortf's image is older than the current TF2 version, the build updates TF2 in it with steamcmd.

Every container has two tags:

| Tag | Meaning |
|---|---|
| `<container>` | The latest build. |
| `<container>-<release>` | One build, such as `match-20261208.1`, for pinning. The release of the same name lists what it holds. |

## Using an archive

**Note:** If you are thinking of running srcds servers on bare metal: do not. Always expect RCEs to exist for any game servers.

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
image or archive moves to the latest releases with its first check.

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


## The package index

`index/sources.yml` lists the repositories of the ETF2L's package index. The Update workflow builds `index.json`
from it and publishes it on the release [`index`](https://github.com/ETF2L/gameserver/releases/tag/index), where the
default source of every smpkg installation points. smpkg's
[package-index.md](https://github.com/ETF2L/sm-pkg/blob/main/docs/package-index.md) describes the file and how to
add a project.

## How it updates

Nobody has to publish a new server by hand. Every three hours a workflow looks for anything new upstream: a plugin
release, a SourceMod or Metamod build, a TF2 update. When it finds something, it builds new servers, tests them and
publishes them. Changes to this repository go through the same path right away.

**Watching for changes.** The workflow first rebuilds the package index from the plugin repositories it follows, so
servers running smpkg see new plugin releases even before any image is rebuilt. It then pins the newest versions of
everything a server is made of and commits them. Because every change is a commit, the repository's history is also
the history of what each server contained.

**Testing before publishing.** A server that builds is not necessarily a server that works: a plugin can fail to
load against a new SourceMod, or an extension can break after a TF2 update. So every container is started for real,
and the workflow asks it over RCON whether every plugin it is meant to run is actually running and whether anything
failed to load.

**All or nothing.** Only when every container passes are the images tagged and the release created, so a release
always holds a working set of all containers. When one fails, nothing is published and the servers keep running the
last good release. The workflow keeps rebuilding and testing on every scheduled run until a fix upstream, or here,
makes it pass.

```mermaid
flowchart TD
    trigger([Schedule, push or manual run]) --> index[Build the index]
    index --> indexChanged{Index changed?}
    indexChanged -- yes --> publishIndex[Upload index.json to the release 'index']
    indexChanged -- no --> update
    publishIndex --> update[scripts/update.sh: versions.json and the locks]
    update --> changed{Anything changed?}
    changed -- yes --> commit[Commit to main]
    changed -- no --> decide
    commit --> decide{Push or manual run, or built-from files differ from the latest release?}
    decide -- no --> done([Nothing to build])
    decide -- yes --> build

    subgraph build [One job per container]
        buildImage[scripts/build.sh: image and archive] --> check[scripts/check-server.sh: start the image, check over RCON]
        check -- passed --> candidate[Push container-candidate]
    end

    check -- failed --> nothing([Nothing published, retried by the next scheduled run])
    candidate --> allPassed{Every container passed?}
    allPassed -- no --> nothing
    allPassed -- yes --> tag[Tag the candidates as container and container-release]
    tag --> release[GitHub release YYYYMMDD.n with the archives]
```

So the history of `versions.json` and `containers/` is the history of what the images held.

## Building locally

Needs Docker with buildx, curl, jq and Python 3 with PyYAML.

```sh
scripts/update.sh --index index.json        # versions.json and the locks, against an index file
scripts/build.sh match --tag gameserver:match --archive addons-match.tar.gz
scripts/check-server.sh match gameserver:match  # start the image and check its plugins
```

`scripts/check-server.sh` leaves the server's output in `build/check-<container>.log`.

`scripts/update.sh` locks against the index file it is given, such as one built with
`smpkg index build index/sources.yml --out index.json`. Both scripts take `--smpkg PATH` to use a local smpkg program
instead of the released one. `build/` holds the build folders.

## License

GPL-3.0; see [LICENSE](LICENSE).
