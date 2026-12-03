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

```sh
sbx run ghcr.io/mathieu-benoit/sbx-podman:latest
```

## Build and run from source

Bash / sh:

```sh
docker buildx inspect kit-builder >/dev/null 2>&1 \
  || docker buildx create --name kit-builder --driver docker-container --bootstrap
BUILDX_BUILDER=kit-builder sbx run --name sbx-podman ./kit .
```

PowerShell:

```powershell
docker buildx inspect kit-builder 2>$null | Out-Null
if ($LASTEXITCODE -ne 0) {
  docker buildx create --name kit-builder --driver docker-container --bootstrap
}
$env:BUILDX_BUILDER = "kit-builder"
sbx run --name sbx-podman ./kit .
```

The builder only needs creating once. If you see
`existing instance for "kit-builder" but no append mode`, it already exists:
skip the create step. To stop or remove the sandbox, run
`sbx stop sbx-podman` or `sbx rm sbx-podman` (same in both shells).

Inside the sandbox, as `agent`:

```sh
podman run --rm hello-world
printf 'FROM alpine\nRUN echo built-in-sandbox\n' | podman build -t smoke -
docker run --rm alpine echo hi      # podman-docker shim
```

## What the recipe adds

| Piece | Why |
| --- | --- |
| `podman`, `crun`, `uidmap` | Engine, OCI runtime, rootless user namespaces |
| `/etc/subuid`, `/etc/subgid` | The template has no subordinate id range for `agent` |
| `netavark`, `aardvark-dns`, `passt`, `fuse-overlayfs` | Rootless networking and storage |
| `containers.conf`: `cgroupfs`, `events_logger=file` | No systemd inside the sandbox |
| `registries.conf.d`: `docker.io` | Short names (`alpine`) resolve as they do under Docker |
| `podman-docker`, `podman-compose` | `docker` and compose-style commands keep working |
| `/dev/net/tun` at shell start | Needed by `pasta`. The kernel has TUN built in, but `/dev` is rebuilt at every boot without the node |

## Differences from Docker

- Daemonless: no `/var/run/docker.sock` daemon. Tools that talk to the Docker
  API need `podman system service` and `DOCKER_HOST`.
- Container images and storage live in the `agent` home and are not covered by
  `dockerd@1` persistence; they survive stop/start but not `sbx rm`.
- Run containers as `agent`, not root. Rootless containers cannot bind ports
  below 1024 unless `net.ipv4.ip_unprivileged_port_start` is lowered with sudo.
- Podman prints `"/" is not a shared mount` on each command. It is harmless
  for ordinary runs.
- The egress allow list covers Docker Hub only. Add `quay.io`, `ghcr.io`, etc.
  to `network-policy@1` to pull from other registries.
