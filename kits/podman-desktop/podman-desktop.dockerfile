# syntax=docker/dockerfile:1
# The overlay: Podman Desktop and the Electron libraries it needs, landing on
# any base that provides Podman.
#
# Everything is installed here, at build time, so a sandbox starts with Podman
# Desktop already in place: no apt run, no 160 MB download and no install-phase
# network allow list at sandbox creation.
#
# An apt install cannot be relocated into an overlay (the packages want their
# own dpkg database), so the Podman kit's own base becomes a build stage, the
# unmodified install runs there, and the overlay carries out exactly the files
# the new packages own. Those are read from dpkg (`dpkg -L`) rather than
# guessed, and the set of packages is the difference between the package list
# before and after the install, so the transitive libraries come along.
ARG BASE_IMAGE=dhi.io/sbx-templates:shell
FROM ${BASE_IMAGE} AS build

ARG TARGETARCH
ARG DEBIAN_FRONTEND=noninteractive

# Bump the version and both checksums together, and `provides` in
# podman-desktop.yaml. The checksums are the sha256 digests GitHub shows for
# each release asset.
ARG PD_VERSION=1.31.0
ARG PD_SHA256_AMD64=9805871c4a5e4124b1bc0a7a7e411c2814214751a9dc7054d908add9ed405aa8
ARG PD_SHA256_ARM64=6eaecf04899a858ca81e769298e7c928080335bff5834bfef07dd7f553035d5f

USER root

# Podman Desktop is an Electron app: it needs GTK, NSS and friends, plus a
# session bus (dbus-run-session comes with dbus-x11's dependencies). nftables
# is the `nft` binary netavark runs to set up a bridge network; without it
# `podman run` fails with "unable to execute nft". The Podman kit installs it
# too, and it is repeated here so the mixin does not depend on that.
# ca-certificates and curl are already on the template; they are named so the
# build does not depend on that either.
RUN <<'EOF'
set -eu
dpkg-query -W -f='${Package}:${Architecture}\n' | sort > /tmp/pkgs.before
touch /tmp/install.marker
apt-get update
apt-get install -y --no-install-recommends \
    ca-certificates curl dbus-x11 fonts-dejavu-core nftables xdg-utils \
    libasound2t64 libatk-bridge2.0-0t64 libcups2t64 libgbm1 \
    libgtk-3-0t64 libnspr4 libnss3 libxkbcommon0 libxss1 libxtst6
dpkg-query -W -f='${Package}:${Architecture}\n' | sort > /tmp/pkgs.after
comm -13 /tmp/pkgs.before /tmp/pkgs.after > /tmp/pkgs.new
rm -rf /var/lib/apt/lists/*
echo "new packages: $(wc -l < /tmp/pkgs.new)"
EOF

# The files of every new package, as paths relative to /, copied with tar so
# modes, symlinks and ownership survive.
#
# Two sets are carried:
#  - what dpkg says the new packages own (`dpkg -L`), minus man pages, info
#    pages, lintian overrides and package docs (copyright files stay): some of
#    their symlinks point at files of packages the overlay does not carry, and
#    an overlay must not ship a symlink it does not resolve;
#  - what the packages' install scripts generated and dpkg does not list: the
#    compiled GSettings schemas, the gdk-pixbuf and GTK input-method caches,
#    the icon theme caches, the D-Bus machine id and the fontconfig cache.
#    GTK aborts or exits without them. They are found as the files changed in
#    those places since the install started.
#
# Directories are dropped (extraction recreates what it needs). /bin, /sbin,
# /lib and /lib64 are symlinks into /usr on this base, and an overlay that
# carried a real one would replace that symlink on the composed image, so paths
# under them are rewritten to /usr and the build fails if any of the four
# ends up in the overlay. The loop uses shell builtins only: a process per
# file is slow enough to matter when the arm64 image is built under emulation.
RUN <<'EOF'
set -eu
mkdir -p /out
{
  while IFS= read -r pkg; do
    dpkg -L "$pkg"
  done < /tmp/pkgs.new
  find /usr/lib /usr/share/glib-2.0 /usr/share/icons /var/lib/dbus /var/cache/fontconfig \
    \( -type f -o -type l \) -cnewer /tmp/install.marker 2>/dev/null || true
} | sed -E 's#^/(bin|sbin|lib|lib64)/#/usr/\1/#' | while IFS= read -r p; do
  case "$p" in /*) ;; *) continue ;; esac
  if [ -d "$p" ] && [ ! -L "$p" ]; then continue; fi
  if [ ! -e "$p" ] && [ ! -L "$p" ]; then continue; fi
  printf '%s\n' "$p"
done | sed 's#^/##' | sort -u \
  | awk '!/^usr\/share\/(man|info|lintian)\// && (!/^usr\/share\/doc\// || /\/copyright$/)' \
  > /tmp/pkgs.files
tar -C / -cf - --no-recursion -T /tmp/pkgs.files | tar -C /out -xf -
echo "files in the overlay: $(wc -l < /tmp/pkgs.files)"
for d in bin sbin lib lib64; do
  if [ -e "/out/$d" ] || [ -L "/out/$d" ]; then
    echo "podman-desktop: the overlay would carry /$d, which is a symlink on the base" >&2
    exit 1
  fi
done
EOF

# Podman Desktop itself, from its release tarball, checked against the pinned
# sha256. The tarball unpacks to a directory holding the `podman-desktop`
# binary; it is found rather than assumed, so a change of layout fails the
# build instead of shipping an overlay with nothing to launch.
RUN <<'EOF'
set -eu
case "${TARGETARCH:-$(dpkg --print-architecture)}" in
  amd64) pd_arch=x64;   pd_sha256="$PD_SHA256_AMD64" ;;
  arm64) pd_arch=arm64; pd_sha256="$PD_SHA256_ARM64" ;;
  *) echo "podman-desktop: unsupported architecture" >&2; exit 1 ;;
esac
tmp=$(mktemp -d)
curl -fsSL --retry 5 --retry-all-errors -o "$tmp/podman-desktop.tar.gz" \
  "https://github.com/podman-desktop/podman-desktop/releases/download/v${PD_VERSION}/podman-desktop-${PD_VERSION}-${pd_arch}.tar.gz"
echo "${pd_sha256}  $tmp/podman-desktop.tar.gz" | sha256sum -c -
mkdir "$tmp/unpacked"
tar -xzf "$tmp/podman-desktop.tar.gz" -C "$tmp/unpacked"
bin=$(find "$tmp/unpacked" -maxdepth 2 -type f -name podman-desktop | head -n 1)
if [ -z "$bin" ]; then
  echo "podman-desktop: binary not found in the release tarball" >&2
  exit 1
fi
mkdir -p /out/opt
mv "$(dirname "$bin")" /out/opt/podman-desktop
rm -rf "$tmp"
test -x /out/opt/podman-desktop/podman-desktop
EOF

# The launcher: opens the display, serves the Podman API socket and starts
# Podman Desktop. It lives in /usr/local/bin, so it is on every user's PATH
# and the overlay carries no part of /home.
COPY --chmod=0755 files/usr/local/bin/podman-desktop /out/usr/local/bin/podman-desktop

# Build-time gate: every shared library the app asks for must resolve. This
# runs in the stage that installed them, so it proves the install is complete;
# that the overlay carries them all is checked by composing it onto a base.
RUN <<'EOF'
set -eu
missing=$(ldd /out/opt/podman-desktop/podman-desktop 2>&1 | grep 'not found' || true)
if [ -n "$missing" ]; then
  echo "podman-desktop: unresolved libraries:" >&2
  echo "$missing" >&2
  exit 1
fi
EOF

FROM scratch
COPY --from=build /out /
