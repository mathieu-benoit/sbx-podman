# syntax=docker/dockerfile:1
# The plain `shell` template carries the same platform floor and tooling as
# `shell-docker` (bash, the agent user, git, gh, jq, make, gcc, Python, Node)
# but no Docker engine and no com.docker.sandboxes.start-docker label, so the
# runtime starts no daemon. Podman is daemonless: it runs rootless as the
# `agent` user, with nothing for the runtime to launch.
FROM dhi.io/sbx-templates:shell

USER root

# podman        engine + `podman build` (buildah is built in)
# uidmap        newuidmap/newgidmap, needed for rootless user namespaces
# crun          OCI runtime (lighter than runc; podman's Debian default)
# netavark, aardvark-dns, passt
#               rootless networking (pasta) and container DNS
# nftables      the `nft` binary netavark runs to set up a bridge network
#               (`--network bridge`, `podman network create`, compose
#               projects, Podman Desktop). The default rootless network is
#               pasta and does not need it; without nft a bridge network fails
#               with "netavark: nftables error: unable to execute nft".
# fuse-overlayfs  overlay storage fallback if native rootless overlay is
#               unavailable on the sandbox's filesystem
# podman-compose  `podman compose`-style workflows
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      podman uidmap crun netavark aardvark-dns passt nftables fuse-overlayfs \
      podman-compose \
 && rm -rf /var/lib/apt/lists/* \
 # Rootless user namespaces need a subordinate id range for `agent`.
 && echo 'agent:100000:65536' > /etc/subuid \
 && echo 'agent:100000:65536' > /etc/subgid

# No systemd inside the sandbox: use cgroupfs and file-based events instead
# of looking for a systemd user session. Short image names (`alpine`,
# `python:3`) resolve against Docker Hub, as they do under Docker.
RUN mkdir -p /etc/containers/containers.conf.d /etc/containers/registries.conf.d \
 && printf '[engine]\ncgroup_manager = "cgroupfs"\nevents_logger = "file"\n' \
      > /etc/containers/containers.conf.d/10-sandbox.conf \
 && printf 'unqualified-search-registries = ["docker.io"]\n' \
      > /etc/containers/registries.conf.d/10-docker-hub.conf

# Rootless networking (pasta) needs /dev/net/tun. The sandbox kernel has TUN
# built in but /dev is rebuilt at every boot without the node, so create it
# at shell start. `sudo -n` is passwordless for the agent user. The snippet is
# sourced from profile.d (login shells) and from BASH_ENV (the non-login bash
# the runtime launches agents with).
COPY <<'EOF' /etc/podman-tun.sh
[ -e /dev/net/tun ] || sudo -n sh -c 'mkdir -p /dev/net && mknod -m 0666 /dev/net/tun c 10 200' 2>/dev/null || true
EOF
RUN printf '. /etc/podman-tun.sh\n' > /etc/profile.d/10-podman-tun.sh \
 && printf '. /etc/podman-tun.sh\n' >> /etc/sandbox-persistent.sh

USER agent
ENTRYPOINT ["bash"]
CMD ["-l"]
