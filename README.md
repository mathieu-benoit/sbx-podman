# Podman in a Docker Sandbox

A [Docker Sandboxes](https://docs.docker.com/ai/sandboxes/) kit that gives the
sandbox rootless Podman for building and running containers, with no Docker
engine and no daemon. It is the Podman counterpart of the
[`shell`](https://github.com/docker/sandbox-kit-spec/tree/main/examples/shell)
example in the sandbox kit spec, which ships Docker Engine.

It builds on `dhi.io/sbx-templates:shell` rather than `shell-docker`. Both carry
the same tooling (bash, git, gh, jq, make, gcc, Python, Node); `shell-docker`
adds Docker Engine and the `com.docker.sandboxes.start-docker` label that makes
the runtime start `dockerd`. This kit uses the plain tag, so no daemon starts,
and it declares neither `dockerd@1` nor `privileged@1`.

## Use the published kit

The kit is published, for `linux/amd64` and `linux/arm64`, as
`ghcr.io/mathieu-benoit/sbx-podman:latest`. Run it from the project directory
you want to mount in the sandbox (the same command in sh and PowerShell):

```sh
sbx run --name podman ghcr.io/mathieu-benoit/sbx-podman:latest .
```

`sbx` only runs kits from allowed sources (`kit.allowedSources`). If it refuses
`ghcr.io/mathieu-benoit/`, it prints the `sbx settings set kit.allowedSources`
command that adds the publisher; run that, keeping your existing entries.

Inside the sandbox, Podman is ready to use as the `agent` user:

```sh
podman run --rm hello-world
```

## Add a coding agent

Layer an agent mixin onto the kit with `--kit`. The agent runs in the same
sandbox as Podman, so it can build and run containers without a Docker engine.
These are the prebuilt mixins from the `sbx` organization on Docker Hub
(`docker.io/sbx/...`, so `kit.allowedSources` must include `docker.io/`); the
commands are the same in sh and PowerShell.

Claude Code:

```sh
sbx run --name podman-claude ghcr.io/mathieu-benoit/sbx-podman:latest \
  --kit sbx/claude-mixin:latest .
```

GitHub Copilot CLI:

```sh
sbx run --name podman-copilot ghcr.io/mathieu-benoit/sbx-podman:latest \
  --kit sbx/copilot-mixin:latest .
```

Both at once:

```sh
sbx run --name podman-agents ghcr.io/mathieu-benoit/sbx-podman:latest \
  --kit sbx/claude-mixin:latest --kit sbx/copilot-mixin:latest .
```

(In PowerShell, put the command on one line, or end each line with a backtick
instead of `\`.) The mixins don't replace the shell: the sandbox opens in
`bash`, where you run `claude` or `copilot`, and `podman` is next to them.
Each mixin carries its own network policy and credential declarations. Pin a
release instead of `:latest` with a tag such as `sbx/claude-mixin:2.1.334` or
`sbx/copilot-mixin:1.0.119`.

## Add a Podman Desktop window (experimental)

The [`podman-desktop`](kits/podman-desktop/README.md) mixin installs Podman
Desktop in the sandbox and opens it on your host desktop, connected to the
sandbox's Podman. It is published, for `linux/amd64` and `linux/arm64`, as
`ghcr.io/mathieu-benoit/sbx-podman-desktop:latest`. It needs the experimental
`--display` option of `sbx`; see its README for the prerequisites and its
current status.

```sh
sbx run --name podman-desktop ghcr.io/mathieu-benoit/sbx-podman:latest \
  --kit ghcr.io/mathieu-benoit/sbx-podman-desktop:latest --display .
```

## Repository layout

| Kit | Kind | Published as |
| --- | --- | --- |
| [`kits/sbx-podman`](kits/sbx-podman) | Workload: rootless Podman on the Docker-free shell template | `ghcr.io/mathieu-benoit/sbx-podman` |
| [`kits/podman-desktop`](kits/podman-desktop) | Mixin: Podman Desktop window on the host | `ghcr.io/mathieu-benoit/sbx-podman-desktop` |

The `publish-kit` workflow builds both on every pull request that touches
`kits/`, and publishes `:latest` for each when the change reaches `main`.

## Build and run from source

Bash / sh:

```sh
docker buildx inspect kit-builder >/dev/null 2>&1 \
  || docker buildx create --name kit-builder --driver docker-container --bootstrap
BUILDX_BUILDER=kit-builder sbx run --name sbx-podman ./kits/sbx-podman .
```

PowerShell:

```powershell
docker buildx inspect kit-builder 2>$null | Out-Null
if ($LASTEXITCODE -ne 0) {
  docker buildx create --name kit-builder --driver docker-container --bootstrap
}
$env:BUILDX_BUILDER = "kit-builder"
sbx run --name sbx-podman ./kits/sbx-podman .
```

The builder only needs creating once. If you see
`existing instance for "kit-builder" but no append mode`, it already exists:
skip the create step. To stop or remove the sandbox, run
`sbx stop sbx-podman` or `sbx rm sbx-podman` (same in both shells).

Inside the sandbox, as `agent`:

```sh
podman run --rm hello-world
printf 'FROM alpine\nRUN echo built-in-sandbox\n' | podman build -t smoke -
```

## What the recipe adds

| Piece | Why |
| --- | --- |
| `podman`, `crun`, `uidmap` | Engine, OCI runtime, rootless user namespaces |
| `/etc/subuid`, `/etc/subgid` | The template has no subordinate id range for `agent` |
| `netavark`, `aardvark-dns`, `passt`, `fuse-overlayfs` | Rootless networking and storage |
| `nftables` | The `nft` binary netavark needs for bridge networks (`--network bridge`, `podman network create`, `podman compose`). Containers on the default network (pasta) do not need it |
| `containers.conf`: `cgroupfs`, `events_logger=file` | No systemd inside the sandbox |
| `registries.conf.d`: `docker.io` | Short names (`alpine`) resolve as they do under Docker |
| `podman-compose` | Compose-style workflows through `podman compose` |
| `providesFrom` in the descriptor | Agent mixins state what they need of a base (the Copilot mixin requires `coreutils`, `jq`, `flock`, `sed`, `glibc`, `libgcc` and `libstdcxx`); the kit states those names, at the versions Debian installed, so mixins can resolve against it |
| `/dev/net/tun` at shell start | Needed by `pasta`. The kernel has TUN built in, but `/dev` is rebuilt at every boot without the node |

## Differences from Docker

- Daemonless: no `/var/run/docker.sock` daemon. Tools that talk to the Docker
  API need `podman system service` and `DOCKER_HOST`.
- There is no `docker` command. Use `podman`, which takes the same subcommands
  (`podman build`, `podman run`, `podman ps`). If a script needs `docker`,
  `sudo apt install podman-docker` adds a `docker` wrapper for `podman`
  (`sudo touch /etc/containers/nodocker` silences its notice).
- Container images and storage live in the `agent` home and are not covered by
  `dockerd@1` persistence; they survive stop/start but not `sbx rm`.
- Run containers as `agent`, not root. Rootless containers cannot bind ports
  below 1024 unless `net.ipv4.ip_unprivileged_port_start` is lowered with sudo.
- Podman prints `"/" is not a shared mount` on each command. It is harmless
  for ordinary runs.
- The egress allow list covers Docker Hub and Quay.io (exactly `quay.io` and
  its layer host `cdn01.quay.io`, no wildcard). If a Quay.io pull fails with
  "Approval required for cdnNN.quay.io", add that host. Add `ghcr.io`, etc. to
  `network-policy@1` to pull from other registries.
- Podman resolves some short names through its own alias table, not Docker
  Hub: `podman run hello-world` pulls `quay.io/podman/hello`, which is why
  Quay.io is allowed. Other short names, like `alpine`, resolve to Docker Hub.
