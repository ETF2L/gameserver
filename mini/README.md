# The mini server action

`ETF2L/gameserver/mini` starts a container of [the test image](../README.md#the-test-image)
`ghcr.io/etf2l/gameserver:mini` in a CI job and waits until it has loaded its map. Later steps control the server with `tfmini`, which the action puts on the `PATH`. By default it also installs
the tools of [tf-demo-parser-cpp](https://github.com/davenonymous/tf-demo-parser-cpp) (`tfdemo`, `tfplayer`,
`tfsourcetv`) and prepares the server for them (see [Demo tools](#demo-tools)).

Give it a commit or a release of this repository as its version (`<ref>` below); there is no `v1` to follow.

This folder also holds what the image is built from: [Dockerfile](Dockerfile), [build.sh](build.sh) and
[smoke.sh](smoke.sh). The [Test the mini server action](../.github/workflows/mini-action-test.yml) workflow tests the
action.

Runs on GitHub-hosted Linux x64 runners only (`ubuntu-latest` and the like). It fails on macOS, Windows, ARM runners
and in container jobs (`container:`). The server uses the runner's host network, so it is reachable on `127.0.0.1`.

```yaml
steps:
  - uses: actions/checkout@v4
  - run: ./build.sh                       # builds build/myplugin.smx
  - uses: ETF2L/gameserver/mini@<ref>
    id: tf2
    with:
      extra-maps: koth_viaduct
      plugins: build/*.smx
      files: test/cfg/test.cfg => tf/cfg/test.cfg
  - run: ./run-tests.sh 127.0.0.1 ${{ steps.tf2.outputs.port }} ${{ steps.tf2.outputs.rcon-password }}
  - if: failure()
    run: tfmini logs > server.log
  - if: failure()
    uses: actions/upload-artifact@v4
    with:
      name: server-log
      path: server.log
```

## Inputs

| Input | Default | Meaning |
|---|---|---|
| `image` | `ghcr.io/etf2l/gameserver:mini` | Image to start |
| `name` | `tf2` | Container name; `tfmini` selects servers by it. Each server of a job needs its own |
| `map` | `cp_badlands` | Start map (`+map`) |
| `maxplayers` | `24` | Player slots (`+maxplayers`); a Mann vs. Machine map needs 32 |
| `args` | `+sv_pure 1` | Further command line, split at spaces |
| `extra-maps` | | Maps to download before the server starts (`EXTRA_MAPS`) |
| `plugins` | | Globs of `.smx` files, separated by spaces or lines, copied to `tf/addons/sourcemod/plugins` |
| `files` | | Lines `host path => server path`; the server path is relative to `/home/tf2/server`. Files or directories |
| `env` | | Further environment variables of the image, one `VAR=value` per line. The ports, `RCON_PASSWORD` and `EXTRA_MAPS` have their own inputs |
| `volumes` | | Lines `host path => container path`, bind-mounted into the server; the container path is absolute. A missing host directory is created with mode 1777, as the server runs as uid 1000. Several servers of a job can share a directory this way |
| `rcon-password` | | RCON password; empty for a random one. Masked in the log either way |
| `port` | `27015` | Game and RCON port (`PORT`) |
| `client-port` | `27016` | `CLIENT_PORT` |
| `steam-port` | `27018` | `STEAM_PORT` |
| `stv-port` | `27020` | SourceTV port (`STV_PORT`) |
| `wait` | `true` | `false` starts the server in the background and returns at once; call `tfmini wait` before using it |
| `timeout` | `300` | Seconds until the server must be ready, for the action and `tfmini wait` |
| `install-tools` | `true` | Install tf-demo-parser-cpp: `true` for the latest release, a version such as `1.3.0`, or `false` |

`plugins` and `files` must exist when the action runs, also with `wait: false`. Maps come from
`${DOWNLOAD_URL}/maps` (default `https://fastdl.serveme.tf/maps`); set `DOWNLOAD_URL` with `env` to use another
FastDL server.

## Outputs

| Output | Value |
|---|---|
| `container` | Container name |
| `rcon-password` | RCON password |
| `host` | `127.0.0.1`, for RCON and the game port |
| `port`, `client-port`, `steam-port`, `stv-port` | The ports |
| `address` | The runner's own IPv4 address, for `tfsourcetv` and `tfplayer` |
| `tables` | Path of a SourceTV demo of this server, for `--tables`; empty with `install-tools: false` |
| `tools-version` | Installed tf-demo-parser-cpp version; empty with `install-tools: false` |
| `tools-path` | Install prefix of tf-demo-parser-cpp (`bin`, `include`, `lib`, `share`); empty with `install-tools: false` |

## Starting in the background

The image pull and the boot take a while. With `wait: false` they run while the job does other work:

```yaml
  - uses: ETF2L/gameserver/mini@<ref>
    with:
      wait: false
  - run: ./build.sh
  - run: tfmini wait && tfmini plugin build/myplugin.smx
```

A failed start is reported by `tfmini wait`.

## tfmini

```
tfmini [--name NAME] <command> [arguments]
```

Without `--name`, `tfmini` controls the server the action started last (`TFMINI_NAME`). Every command prints the
server log when it fails because of the server.

| Command | Does |
|---|---|
| `wait [--timeout S]` | Waits until the server answers RCON with a map, then records the `tables` demo if it does not exist yet. Default: the action's `timeout` |
| `rcon <command...>` | Runs an RCON command and prints the answer |
| `map <map> [--timeout S]` | Downloads the map from FastDL if the server does not have it, changes to it and waits until it is loaded (default 120 s) |
| `plugin <file.smx...>` | Copies the plugins in and reloads them, or loads them if they are not loaded; fails if SourceMod cannot load one |
| `reset` | Replaces the container with a fresh one with the same settings, then waits. The fresh server has the action's plugins, files and volumes, the plugins added with `tfmini plugin` and all maps downloaded so far (without downloading them again) |
| `logs` | Prints the server log |
| `stop` | Removes the container |

`reset` starts on the action's `map`; a fresh container boots in about 7 s. It keeps the `tables` demo: the same
image has the same send tables.

## Demo tools

With `install-tools` (default `true`) the action installs a release of tf-demo-parser-cpp before it starts the server:

- It downloads the `linux-x86_64` archive with the job's `github.token`, checks it against the release's
  `SHA256SUMS`, unpacks it to `${RUNNER_TEMP}/tf-demo-parser-cpp` and puts its `bin` on the `PATH`. A second server in
  the same job reuses the installation.
- It runs each tool with `--help` and fails if one does not run. The 1.3.0 tools need glibc 2.38: `ubuntu-24.04`
  (`ubuntu-latest`) has it, `ubuntu-22.04` does not.
- The server gets `+tv_enable 1 +tv_maxrate 0 +sv_lan 1` before `args`, so `args` can override them, except
  `+tv_enable 0`: without SourceTV the tables demo cannot be recorded and the start fails. SourceTV takes
  a player slot (a `SourceTV` bot in `status`); `tv_maxrate 0` lets `tfsourcetv` get its first frames at once;
  `tfplayer` only joins servers on `sv_lan 1`.
- Only the job's first server gets `sv_lan 1`. With `sv_lan 1` the engine opens a LAN discovery port (26900 and up),
  and the image's `-strictportbind` makes a second such server quit. Later servers run without it, with a notice in
  the log, and `tfplayer` cannot join them.
- After the server is ready, `tfmini wait` records a one-second SourceTV demo and copies it to the `tables` output.
  Both tools need such a demo of the same server build for `--tables`.

The server ignores packets from `127.0.0.1`, so the tools connect to the runner's own address:

```yaml
  - uses: ETF2L/gameserver/mini@<ref>
    id: tf2
  - run: |
      tfsourcetv ${{ steps.tf2.outputs.address }}:${{ steps.tf2.outputs.stv-port }} \
        --tables ${{ steps.tf2.outputs.tables }} --seconds 5
      tfplayer ${{ steps.tf2.outputs.address }}:${{ steps.tf2.outputs.port }} \
        --tables ${{ steps.tf2.outputs.tables }} --team red --class soldier wait:3000 quit
```

## Server log on failure

If the start fails, the action prints the server log and uploads it as the artifact `tf2-server-<name>.log`. Failures
in later steps do not upload anything by themselves; add the `if: failure()` steps of the example above.

## Without the action: a service container

A job that needs a server with fixed settings and no files from the repository can use the image as a service
container. The command line is set with `command`; the server is reachable through the mapped ports only:

```yaml
jobs:
  test:
    runs-on: ubuntu-latest
    services:
      tf2:
        image: ghcr.io/etf2l/gameserver:mini
        command: +sv_pure 1 +map koth_product_final +maxplayers 24
        env:
          RCON_PASSWORD: test
        ports:
          - 27015:27015/tcp
          - 27015:27015/udp
    steps:
      - run: docker exec ${{ job.services.tf2.id }} ./rcon -H 127.0.0.1 -p 27015 -P test status
```

Service containers start before the first step, so plugins built in the job have to be copied in afterwards
(`docker cp`, then `sm plugins load`).
