# ETF2L game servers

**PRE-RELEASE**: The containers and archives are in beta and not yet ready for official match use.

**Use at your own risk**: They are only publicly available for testing and feedback. Expect errors, broken features and missing or outdated documentation.

TF2 servers for ETF2L, ready to run: Docker images and archives of `tf/addons/` with the latest SourceMod and
Metamod:Source of the 1.12 branch and the plugins and extensions a kind of server needs. The plugins are installed and
kept current by [smpkg](https://github.com/ETF2L/sm-pkg) from the ETF2L's
[package index](https://github.com/ETF2L/sm-pkg-index).

## Contents

- [Using an image](#using-an-image)
- [Building on the TF2 images](#building-on-the-tf2-images)
- [The test image](#the-test-image)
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

The images build on this repository's TF2 image `ghcr.io/etf2l/tf2` (see [Building on the TF2
images](#building-on-the-tf2-images)): Debian 13 with the 32-bit TF2 dedicated server, started on `cp_badlands`.
Its environment variables, ports and command line are those of
[melkortf's TF2 images](https://github.com/melkortf/tf2-servers), which the images built on before, except
`TICKRATE`:

| Variable | Default | Meaning |
|---|---|---|
| `RCON_PASSWORD` | `123456` | `rcon_password`. Set your own. |
| `SERVER_TOKEN` | | A game server login token (`sv_setsteamaccount`); without one the server logs on anonymously. |
| `SERVER_HOSTNAME` | `A Team Fortress 2 server` | `hostname` |
| `SERVER_PASSWORD` | | `sv_password` |
| `IP` | `0.0.0.0` | `-ip` |
| `PORT` | `27015` | `-port`, also RCON's TCP port |
| `CLIENT_PORT` | `27016` | `+clientport` |
| `STEAM_PORT` | `27018` | `-steamport` |
| `STV_PORT` | `27020` | `+tv_port` |
| `STV_NAME` | `Source TV` | `tv_name` |
| `STV_TITLE` | `A Team Fortress 2 server Source TV` | `tv_title` |
| `STV_PASSWORD` | | `tv_password` |
| `DOWNLOAD_URL` | `https://fastdl.serveme.tf/` | `sv_downloadurl` |
| `ENABLE_FAKE_IP` | `0` | `1` adds `-enablefakeip` (Steam Datagram Relay). |
| `HEALTHCHECK_STEAM` | `0` | `1` makes the healthcheck also require a connection to Steam and VAC; see below. |

At every start the entrypoint writes every `*.template` below `tf/cfg/` with these variables filled in, among them
`server.cfg`, and runs `srcds_run -game tf -secured -strictportbind -norestart` with the ports above and the
container's arguments, by default `+sv_pure 1 +map cp_badlands +maxplayers 24`. TF2 is not updated inside a running
container: a new TF2 version comes as a new image. `docker stop` makes the server quit over RCON.

The healthcheck asks the server over RCON for `status` and checks that every plugin of the image's plugin list runs
(the gameserver images list all of their plugins). With `HEALTHCHECK_STEAM=1` it also requires a Steam ID, from the
token or an anonymous one, and VAC; both fail on LAN servers and while Steam is unreachable, so they are off by
default.

Every container has two tags:

| Tag | Meaning |
|---|---|
| `<container>` | The latest build. |
| `<container>-<release>` | One build, such as `match-20261208.1`, for pinning. The release of the same name lists what changed since the previous release and what it holds. |

## Building on the TF2 images

The TF2 images come from [tf2/Dockerfile](tf2/Dockerfile) and work on their own, without SourceMod:

| Image | Content |
|---|---|
| `ghcr.io/etf2l/tf2-base:<build>` | Debian 13 slim with the 32-bit runtime libraries of srcds, Perl with Games::TF2::Demo (whose RCON client the entrypoint and the healthcheck use) and Getopt::Pad, and the TF2 dedicated server at the TF2 build `<build>`, without the 64-bit binaries and without any map but `cp_badlands`. |
| `ghcr.io/etf2l/tf2:<build>` | A base image plus the update to the TF2 build `<build>`, the entrypoint, the healthcheck and `server.cfg.template`. |

An image built on `ghcr.io/etf2l/tf2` can name the plugins that must run in
`/home/tf2/server/healthcheck-plugins.txt`, one per line, and the healthcheck checks them:

```
sourcemod:basechat.smx
metamod:addons/sourcemod/bin/sourcemod_mm
```

`sourcemod:` names a plugin file below `addons/sourcemod/plugins/`, `metamod:` a Metamod plugin file below `tf/`
without its suffix. [tf2/healthcheck.pl](tf2/healthcheck.pl) describes the checks.

`versions.json` pins both images by digest. A TF2 update does not ship TF2 anew: [scripts/tf2-delta.pl](scripts/tf2-delta.pl)
computes the files that turn the base's TF2 into the new build, and `ghcr.io/etf2l/tf2:<build>` adds only those to the
base. For the large VPK files of `tf/tf2_misc` and `hl2/hl2_misc` that is a rewritten directory file and one new chunk
with the changed entries, instead of every chunk Valve rewrote: about 140 MB to pull instead of about 1.3 GB for a
typical update. Once the update would pass 1 GB, the base is built anew from the current TF2 build, and the next
pull of an image takes the whole base again.

## The test image

`ghcr.io/etf2l/gameserver:mini` is a TF2 server for automated tests: CI jobs that start a real TF2 server, run a
SourceMod plugin or a test client against it, and throw it away. It is not a container of `servers.yml` and holds no
plugins of the ETF2L.

Do not use the test image for servers intended for playing the game. It is missing a lot of things required for real
clients to work without issues. It is only useful for headless testing.

It is the TF2 image `ghcr.io/etf2l/tf2` with Metamod:Source and SourceMod added, at the versions `versions.json`
pins, and without the files a dedicated server does not need: model render data, shaders and unused bot navigation
meshes. It adds two maps and can download more when the container starts.

|                            | `ghcr.io/etf2l/tf2` | `ghcr.io/etf2l/gameserver:mini`                      |
|----------------------------|---------------------|------------------------------------------------------|
| Download size (compressed) | 1.4 GiB             | 0.47 GiB (zstd)                                      |
| Size on disk (unpacked)    | 3.42 GB             | 1.36 GB                                              |
| Maps                       | `cp_badlands`       | `cp_badlands`, `koth_product_final`, `pl_bloodwater` |
| Entrypoint                 | `./entrypoint.sh`   | `./mini-entrypoint.sh`, downloads maps and then runs `./entrypoint.sh` |
| SourceMod                  | None                | Metamod:Source and SourceMod with the plugins of their release |
| `./rcon`                   | None                | `./rcon -H 127.0.0.1 -p 27015 -P <password> <command>` |
| `wget`                     | None                | Installed                                            |
| Image layers               | Many                | One                                                  |

Everything else works as in the TF2 image: environment variables, command line, ports, paths, healthcheck (see
[Using an image](#using-an-image)). The `tf2_misc` and `hl2_misc` game archives are replaced by loose files under
`tf/` and `hl2/`. The image is the 32-bit server; its layer is zstd-compressed, so pulling it needs Docker 23 or
newer. As it is a single layer, every new build is pulled whole.

```
docker run -d --name tf2 -p 27015:27015/udp -p 27015:27015/tcp ghcr.io/etf2l/gameserver:mini
docker inspect --format '{{.State.Health.Status}}' tf2    # "healthy" once the map is loaded
docker rm -f tf2
```

| Tag | Meaning |
|---|---|
| `mini` | The latest build. |
| `mini-<TF2 version>.<n>` | One build, such as `mini-11345174.1`, for pinning. `<n>` counts the builds for that TF2 version: a new SourceMod or Metamod:Source build gives the next one. |

`EXTRA_MAPS` names maps to download before the server starts, without `.bsp`, separated by spaces or commas
(`EXTRA_MAPS="cp_sunshine,koth_viaduct"`). They come from `${DOWNLOAD_URL}/maps/<map>.bsp` and go to
`/home/tf2/server/tf/maps/`; a map already there is not downloaded again, and a map that cannot be downloaded stops
the container.

In GitHub Actions, the action in [mini/](mini/README.md) starts the image, waits until the server is ready and
installs `tfmini` to control it:

```yaml
- uses: ETF2L/gameserver/mini@<commit or release>
  with:
    plugins: build/*.smx
- run: tfmini rcon sm plugins list
```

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

- **TF2**: the TF2 image `ghcr.io/etf2l/tf2` at the TF2 version `versions.json` pins; see [Building on the TF2
  images](#building-on-the-tf2-images).
- **SourceMod and Metamod:Source**: the latest builds of the 1.12 branch, as `versions.json` pins them.
- **SourceMod's own plugins**: only those `servers.yml` enables; every other one is in `plugins/disabled/`.
- **Packages**: the packages `servers.yml` lists for the container and for every container, and their dependencies,
  at the releases `containers/<container>/packages.lock.json` holds, installed by smpkg. smpkg itself and its getopt
  extension come along.
- **The healthcheck's plugin list**: every enabled SourceMod plugin and every Metamod plugin of the container.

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

The ETF2L's package index lives in [ETF2L/sm-pkg-index](https://github.com/ETF2L/sm-pkg-index), whose README
describes how to propose a project. Its Index workflow publishes `index.json` there and then starts the Update
workflow of this repository, which locks every container against the new index. The containers' servers read the
index from `https://github.com/ETF2L/sm-pkg-index/releases/download/index/index.json`.

smpkg v1.0.0 and the images and archives published before the index moved read it from this repository's release
[`index`](https://github.com/ETF2L/gameserver/releases/tag/index) instead. The Update workflow copies every new index
there, so these servers keep getting updates.

## How it updates

Nobody has to publish a new server by hand. When anything new appears upstream (a new package index, a SourceMod or
Metamod build, a TF2 update), a workflow builds new servers, tests them and publishes them. Changes to this
repository go through the same path right away.

**Watching for changes.** A plugin release reaches the [package index](https://github.com/ETF2L/sm-pkg-index) first, so
servers running smpkg see it even before any image is rebuilt; the index then starts this workflow. The workflow copies
the index to this repository's release `index` when it changed, then pins the newest versions of everything a server is
made of and commits them. Because every change is a commit, the repository's history is also the history of what each
server contained. When TF2 was updated, or what the TF2 images are built from changed, it builds and pushes new TF2
images and commits their pins as well.

**Testing before publishing.** A server that builds is not necessarily a server that works: a plugin can fail to
load against a new SourceMod, or an extension can break after a TF2 update. So every container is started for real,
and the workflow waits for its healthcheck, which asks the server over RCON whether every plugin it is meant to run is
actually running and whether anything failed to load.

**All or nothing.** Only when every container passes are the images tagged and the release created, so a release
always holds a working set of all containers. When one fails, nothing is published and the servers keep running the
last good release. The failed build is not retried by itself: the next upstream change, push or manual run builds
and tests again.

```mermaid
flowchart TD
    trigger([New index, upstream change, push or manual run]) --> index[Fetch the index of ETF2L/sm-pkg-index]
    index --> indexChanged{Copy in the release 'index' out of date?}
    indexChanged -- yes --> copyIndex[Upload index.json to the release 'index']
    indexChanged -- no --> update
    copyIndex --> update[scripts/update.sh: versions.json and the locks]
    update --> changed{Anything changed?}
    changed -- yes --> commit[Commit to main]
    changed -- no --> decide
    commit --> tf2[scripts/build-tf2.sh: build and push the TF2 images that are not current, commit their pins]
    tf2 --> decide{Push or manual run, new TF2 images, or built-from files differ from the latest release?}
    decide -- no --> done([Nothing to build])
    decide -- yes --> build

    subgraph build [One job per container]
        buildImage[scripts/build.sh: image and archive] --> check[scripts/check-server.sh: start the image, wait for its healthcheck]
        check -- passed --> candidate[Push container-candidate]
    end

    check -- failed --> nothing([Nothing published until the next run passes])
    candidate --> allPassed{Every container passed?}
    allPassed -- no --> nothing
    allPassed -- yes --> tag[Tag the candidates as container and container-release]
    tag --> release[GitHub release YYYYMMDD.n with the archives, notes with the changes since the previous release]
```

So the history of `versions.json` and `containers/` is the history of what the images held.

**The test image.** After the TF2 images, the same run looks at [the test image](#the-test-image): when the TF2
image, SourceMod, Metamod:Source or the files of `mini/` differ from what the published image was built from, the
Test image workflow builds it, runs [mini/smoke.sh](mini/smoke.sh) and the tests of its action against it, and only
then pushes it as `mini-<TF2 version>.<n>` and `mini`. It then starts the CI of
[ETF2L/plugins](https://github.com/ETF2L/plugins) with the TF2 version, so the plugins' end-to-end tests run on the
new image; that start needs the repository secret `PLUGINS_CI_TOKEN`, a token with Actions write access to
ETF2L/plugins. The containers do not wait for the test image, and their release does not depend on it. A push to
`main` that changes `mini/` and a manual run of the Test image workflow build the image in any case.

**Trying a change first.** A manual run of the Update workflow on another branch than `main` does all of the above
except publishing: it does not copy the index, commits nothing, pushes no image, creates no release and does not
start the plugins' CI. Its jobs hand `versions.json`, the locks and, when the TF2 images were due, a TF2 image built
for the run on as artifacts. The test image is always built and tested in such a run.

## Building locally

Needs Docker with buildx, curl, jq and Python 3 with PyYAML.

```sh
scripts/update.sh --index index.json        # versions.json and the locks, against an index file
scripts/build.sh match --tag gameserver:match --archive addons-match.tar.gz
scripts/check-server.sh match gameserver:match  # start the image and wait for its healthcheck
```

`scripts/check-server.sh` leaves the server's output in `build/check-<container>.log`.

`scripts/build.sh` builds on the TF2 image `versions.json` pins. To build the TF2 images yourself (steamcmd downloads
about 15 GB of TF2 for it):

```sh
scripts/build-tf2.sh                        # loads etf2l-local/tf2-base and etf2l-local/tf2 when they are due
scripts/build-tf2.sh --force                # builds etf2l-local/tf2 even when versions.json's is current
scripts/build.sh match --tf2-image etf2l-local/tf2 --tag gameserver:match
```

Without `--push`, `scripts/build-tf2.sh` leaves `versions.json` as it is. [scripts/tf2-delta.pl](scripts/tf2-delta.pl)
runs in the TF2 base image; to run it elsewhere it needs Perl 5.36 or newer with Object::Pad, Feature::Compat::Try,
Readonly and Getopt::Pad (`--help` describes it).

The test image is built on the TF2 image `versions.json` pins, or on a local one, and loaded into the local docker:

```sh
docker pull "$(jq -r .tf2_image.image versions.json)"   # the smoke test compares the image with it
mini/build.sh                               # loads etf2l-local/mini
mini/smoke.sh                               # starts it on the ports 27215 to 27220 and loads every map
mini/build.sh --tf2-image etf2l-local/tf2   # on a TF2 image built with scripts/build-tf2.sh
```

`scripts/update.sh` locks against the index file it is given, such as the published one (`curl -fsSLO
https://github.com/ETF2L/sm-pkg-index/releases/download/index/index.json`) or one built with `smpkg index build
sources.yml --out index.json` in a checkout of ETF2L/sm-pkg-index. Both scripts take `--smpkg PATH` to use a local smpkg
program instead of the released one. `build/` holds the build folders.

## License

GPL-3.0; see [LICENSE](LICENSE).
