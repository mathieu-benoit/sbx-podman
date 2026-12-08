# podman-desktop

> **Experimental.** This kit depends on `--display`, an experimental sbx
> feature gated behind a feature flag. See [Prerequisites](#prerequisites) and
> [Status](#status).

A mixin that installs [Podman Desktop](https://podman-desktop.io/) and opens it
as a native window on the host desktop, connected to the sandbox's rootless
Podman. Whatever the agent does with `podman run` or `podman build` shows up in
the window, and what you start from the window is visible to `podman` in the
sandbox, because both use the same engine as the same `agent` user.

It is the Podman counterpart of the
[`vscode`](https://github.com/djs55/sbx-kits-contrib/tree/feat/vscode-mixin/vscode)
mixin, and layers onto the [Podman kit](../sbx-podman) in this repository (see
the [main README](../../README.md)).

This Podman Desktop only manages the Podman inside the sandbox. It is not your
host's Podman Desktop.

## Prerequisites

This is a **v3 kit**. Use an `sbx` build that supports v3 kits and the
experimental `--display` option. The kit requires a base that provides `podman`,
which the Podman kit does (`providesFrom: podman`); a base without Podman is
refused.

Podman Desktop renders to the host compositor via `--display`, which requires
enabling a feature flag:

```console
$ sbx settings set platform.allowExperimentalFeatures true
$ sbx settings set feature.sandbox-display true
```

## Usage

The kit is published, for `linux/amd64` and `linux/arm64`, as
`ghcr.io/mathieu-benoit/sbx-podman-desktop:latest`:

```console
$ sbx run --name podman-desktop ghcr.io/mathieu-benoit/sbx-podman:latest \
    --kit ghcr.io/mathieu-benoit/sbx-podman-desktop:latest --display .
```

`sbx` only runs kits from allowed sources (`kit.allowedSources`); both images
come from `ghcr.io/mathieu-benoit/`.

From a checkout of this repository:

```console
$ sbx run --name podman-desktop ghcr.io/mathieu-benoit/sbx-podman:latest \
    --kit ./kits/podman-desktop --display .
```

To load it directly from Git, replace `<commit-sha>` with the full 40-character
SHA of a commit containing this kit:

```console
$ sbx run --name podman-desktop ghcr.io/mathieu-benoit/sbx-podman:latest \
    --kit "git+https://github.com/mathieu-benoit/sbx-podman.git#ref=<commit-sha>&dir=kits/podman-desktop" \
    --display .
```

The Podman Desktop window appears on your host desktop. The sandbox's `bash`
session runs concurrently, so `podman ps` in the terminal and the Containers
page in the window show the same thing. You can add an agent mixin with another
`--kit`, as in the [main README](../../README.md#add-a-coding-agent).

## First install

On the first `sbx run`/`sbx create` with this kit, the Electron libraries are
installed from the Debian mirrors and Podman Desktop is downloaded from its
GitHub release (about 160 MB) and checked against a pinned sha256. Subsequent
starts reuse it. The install phase needs `deb.debian.org`, `dhi.io`,
`github.com` and `release-assets.githubusercontent.com`; they are closed before
the sandbox runs. At runtime the kit allows only `registry.podman-desktop.io`,
Podman Desktop's extension catalog.

To bump the version, edit `PD_VERSION` and the two `PD_SHA256` values in
`podman-desktop.yaml` together (and `provides`). GitHub shows each asset's sha256 digest
on the release page.

## How it works

- **Display.** `--display` provisions a Wayland socket inside the microVM
  and connects it to the host compositor. Podman Desktop starts with
  `--ozone-platform=wayland`, and the kit also declares `display@1` as an
  optional request.
- **Engine.** Podman Desktop looks for the Podman API socket at
  `$XDG_RUNTIME_DIR/podman/podman.sock`. There is no systemd in the sandbox to
  socket-activate it, so the launcher runs `podman system service --time=0`
  first, as the `agent` user. A startup hook creates `/run/user/1000` for it at
  every boot.
- **Egress.** Podman Desktop's update check (`api.github.com`), telemetry
  (`api.segment.io`), website (`podman-desktop.io`) and Chromium's component
  updater (`redirector.gvt1.com`) are refused by the sandbox's deny-by-default
  policy, so expect some errors about them in its logs. `sbx policy log
  <sandbox>` lists them. Registries for images are governed by the Podman kit's
  allow list.

## Status

The window opens on a Windows 11 host with `sbx` v0.55.0 and `--display`, after
the feature flag above is set. The descriptor passes
`sbx kit validate ./kits/podman-desktop`, and builds with the kit frontend for
`linux/amd64` and `linux/arm64`. Not checked on macOS or Linux hosts, and these
are still unverified:

- Pulling the published image and loading it with `--kit ghcr.io/...`, and
  loading the kit from a `git+https` reference.
- Podman Desktop detecting the engine through the socket alone, without a
  systemd user session.
- The Electron library list on Debian trixie, and the tarball layout (the
  install step looks for the `podman-desktop` binary rather than assuming a
  path).
- `display@1` being honored by your `sbx` build; if not, pass `--display`.
- Rootless containers started from the window getting `/dev/net/tun` (the
  launcher sources the Podman kit's `/etc/podman-tun.sh`).
- `podman` in a shell and the service using the same runtime directory.

## Troubleshooting

**The window doesn't appear**

Check that you passed `--display` and that `feature.sandbox-display` is
enabled:

```console
$ sbx settings get feature.sandbox-display
```

Then run the launcher in a sandbox terminal to see its error, which is hidden
when it runs as a background startup hook:

```console
$ podman-desktop
```

**The window was closed: how to reopen it**

```console
$ podman-desktop &
```

**Podman Desktop says Podman isn't running**

Check that the socket exists and answers:

```console
$ ls -l /run/user/1000/podman/podman.sock
$ curl --unix-socket /run/user/1000/podman/podman.sock http://d/_ping
```
