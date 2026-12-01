#!/bin/sh
# Builds the Arm (aarch64) Linux packages, for a DGX Spark or another Arm machine, on an ordinary x86_64 Linux PC:
#
#   dist/Tokenmeter-<version>-linux-aarch64.tar.gz
#   dist/tokenmeter-service-<version>-linux-aarch64.tar.gz    (and its .sha256)
#
# the same files scripts/package-linux.sh makes on an Arm machine, so scripts/release.sh picks them up from dist/.
# It runs package-linux.sh in Swift's arm64 Docker image, which QEMU runs on this PC (no virtual machine to set
# up). That is 5 to 10 times slower than a build on Arm. The build is kept in .build-arm64/, so a second run only
# compiles what changed.
#
# By default it compiles the files side by side on every core. The service is one Swift module, and the usual
# release build (whole-module optimization, what package-linux.sh does on its own) works through it largely on one
# core: here that took 1.3 cores of 4 and twice as long (444 s against 215 s natively on x86_64; under QEMU the
# whole-module build took 96 min on 4 cores and the parallel one 53). The parallel build leaves out some
# optimizations across files, which a service that mostly waits on the network doesn't notice. --whole-module
# builds the usual way instead.
#
#   scripts/package-linux-arm64.sh                  the download and the service package
#   scripts/package-linux-arm64.sh --service-only   only the service package (what a Spark without a desktop needs)
#   scripts/package-linux-arm64.sh --check          only check that Docker and QEMU are ready, and build nothing
#   scripts/package-linux-arm64.sh --clean          start from an empty .build-arm64/
#   scripts/package-linux-arm64.sh --whole-module   the usual one-module release build (slower here, see above)
#   scripts/package-linux-arm64.sh --jobs 8         at most 8 compiles at once (default: one per core)
#
# APP_VERSION sets the version, as for the other package scripts. SWIFT_IMAGE names another Swift image (default
# swift:6.2-noble, the one the other Linux builds use; mirror.gcr.io/library/swift:6.2-noble when Docker Hub
# refuses for too many downloads).
#
# Needs Docker and QEMU's arm64 emulation. On Arch Linux, once:
#   sudo pacman -S --needed docker qemu-user-static qemu-user-static-binfmt
#   sudo systemctl restart systemd-binfmt
#   sudo systemctl enable --now docker
#   sudo usermod -aG docker "$USER"      (then log out and in, so docker runs without sudo)
# The script says which of these is missing.
set -eu
project_dir=$(cd "$(dirname "$0")/.." && pwd)
image=${SWIFT_IMAGE:-swift:6.2-noble}
mode=all
clean=no
parallel=yes
jobs=

while [ $# -gt 0 ]; do
  case "$1" in
    --service-only) mode=service; shift ;;
    --check) mode=check; shift ;;
    --clean) clean=yes; shift ;;
    --whole-module) parallel=no; shift ;;
    --jobs) [ $# -ge 2 ] && [ "$2" -gt 0 ] 2>/dev/null || { echo "package-linux-arm64.sh: --jobs needs a number" >&2; exit 1; }
            jobs=$2; shift 2 ;;
    -h|--help) sed -n "2,$(grep -n '^set -eu' "$0" | cut -d: -f1)p" "$0" | sed '$d' | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "package-linux-arm64.sh: unknown switch $1 (see --help)" >&2; exit 1 ;;
  esac
done

problems=
problem() { problems="$problems
  $1"; }
arch_linux=no
if [ -r /etc/os-release ] && grep -Eq '^(ID|ID_LIKE)=.*arch' /etc/os-release; then arch_linux=yes; fi
install_hint() {
  if [ "$arch_linux" = yes ]; then echo "$1"; else echo "$2"; fi
}

[ "$(uname -s)" = Linux ] || { echo "This script builds on Linux. On a Mac, build the Linux packages on a Linux machine." >&2; exit 1; }
host=$(uname -m)

# Docker, and a daemon this account may use.
if ! command -v docker >/dev/null 2>&1; then
  problem "Docker isn't installed: $(install_hint 'sudo pacman -S --needed docker' 'install Docker (https://docs.docker.com/engine/install/)'), then sudo systemctl enable --now docker"
elif ! docker info >/dev/null 2>&1; then
  if docker info 2>&1 | grep -qi 'permission denied'; then
    problem "This account may not use Docker: sudo usermod -aG docker \"\$USER\", then log out and in (or run this script with sudo)"
  else
    problem "Docker isn't running: sudo systemctl enable --now docker"
  fi
fi

# QEMU's arm64 emulation, registered with the kernel. Not needed when this machine is Arm itself.
if [ "$host" != aarch64 ] && [ "$host" != arm64 ]; then
  binfmt=/proc/sys/fs/binfmt_misc
  entry=
  for name in qemu-aarch64 qemu-aarch64-static aarch64; do
    if [ -f "$binfmt/$name" ]; then entry="$binfmt/$name"; break; fi
  done
  if [ -z "$entry" ]; then
    if [ "$arch_linux" = yes ]; then
      if [ ! -e /usr/bin/qemu-aarch64-static ] || ! ls /usr/lib/binfmt.d/qemu-aarch64*.conf >/dev/null 2>&1; then
        problem "QEMU's arm64 emulation isn't installed: sudo pacman -S --needed qemu-user-static qemu-user-static-binfmt, then sudo systemctl restart systemd-binfmt"
      else
        problem "QEMU's arm64 emulation is installed but not switched on: sudo systemctl restart systemd-binfmt"
      fi
    else
      problem "QEMU's arm64 emulation isn't set up: install qemu-user-static and its binfmt package (on Ubuntu: sudo apt install qemu-user-static binfmt-support), or run once: docker run --privileged --rm tonistiigi/binfmt --install arm64"
    fi
  elif ! head -1 "$entry" | grep -q enabled; then
    problem "QEMU's arm64 emulation is switched off: echo 1 | sudo tee $entry"
  elif ! grep -q '^flags:.*F' "$entry"; then
    # Without F the kernel looks for the emulator inside the container, where there is none.
    problem "QEMU's arm64 emulation is registered without the F flag, which Docker needs: sudo systemctl restart systemd-binfmt after installing qemu-user-static-binfmt, or run once: docker run --privileged --rm tonistiigi/binfmt --install arm64"
  fi
fi

if [ -n "$problems" ]; then
  echo "Not ready to build for Arm yet:$problems" >&2
  exit 1
fi

# One small arm64 program, to see the emulation work inside a container before an hour's build.
echo "Trying $image for linux/arm64…"
if ! got=$(docker run --rm --platform linux/arm64 "$image" uname -m 2>&1) || [ "$(echo "$got" | tail -1)" != aarch64 ]; then
  echo "An arm64 container doesn't run here. Docker said:" >&2
  echo "$got" | tail -5 | sed 's/^/  /' >&2
  case "$got" in
    *toomanyrequests*|*"rate limit"*) echo "Docker Hub refused for too many downloads: try SWIFT_IMAGE=mirror.gcr.io/library/swift:6.2-noble" >&2 ;;
    *"exec format error"*) echo "The kernel doesn't hand arm64 programs to QEMU: $(install_hint 'sudo systemctl restart systemd-binfmt' 'docker run --privileged --rm tonistiigi/binfmt --install arm64')" >&2 ;;
  esac
  exit 1
fi
echo "Docker and QEMU are ready: arm64 containers run here."
[ "$mode" != check ] || exit 0

cd "$project_dir"
# The arm64 build has its own folder, mounted over .build inside the container: this PC's own .build is left alone,
# and what is in it now (x86_64) never mixes with the Arm build.
if [ "$clean" = yes ]; then rm -rf .build-arm64; fi
mkdir -p .build-arm64 .build dist   # .build too, or Docker makes it (as root) for the mount point
if [ "$mode" = service ]; then
  step='swift build -c release --static-swift-stdlib $SWIFT_BUILD_FLAGS && TOKENMETER_BINARY=.build/release/tokenmeter scripts/package-service.sh'
else
  step='scripts/package-linux.sh'
fi
# Parallel: each file is compiled on its own (in batches, one per core) instead of the module in one pass.
flags=
if [ "$parallel" = yes ]; then flags="-Xswiftc -no-whole-module-optimization"; fi
if [ -n "$jobs" ]; then flags="$flags --jobs $jobs"; fi
cores=$(docker info --format '{{.NCPU}}' 2>/dev/null || nproc)
echo "Building with $([ "$parallel" = yes ] && echo "${jobs:-$cores} compiles at once" || echo "whole-module optimization (mostly one core)")…"
# As this account, so dist/ and .build-arm64/ stay yours; HOME in /tmp because that account has no home in the image.
started=$(date +%s)
docker run --rm --platform linux/arm64 \
  --user "$(id -u):$(id -g)" -e HOME=/tmp -e SWIFT_BUILD_FLAGS="$flags" \
  ${APP_VERSION:+-e APP_VERSION="$APP_VERSION"} \
  -v "$project_dir:/src" -v "$project_dir/.build-arm64:/src/.build" -w /src \
  "$image" sh -c "$step"
minutes=$(( ($(date +%s) - started + 59) / 60 ))

# What came out, checked to be an Arm program.
version=${APP_VERSION:-$(sed -n 's/^version=\${APP_VERSION:-\(.*\)}$/\1/p' scripts/package-service.sh)}
service="dist/tokenmeter-service-$version-linux-aarch64.tar.gz"
[ -f "$service" ] && [ -f "$service.sha256" ] || { echo "The build ended without $service." >&2; exit 1; }
if ! tar -xzOf "$service" "tokenmeter-service-$version-linux-aarch64/manifest.json" | grep -q '"arch": "aarch64"'; then
  echo "$service doesn't say it is for aarch64." >&2; exit 1
fi
echo
echo "Built in $minutes min:"
ls -1 "dist/Tokenmeter-$version-linux-aarch64.tar.gz" "$service" "$service.sha256" 2>/dev/null | sed 's/^/  /'
echo "Next: scripts/release.sh --dry-run dist (then without --dry-run) to put them in the $version release."
