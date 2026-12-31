#!/usr/bin/env bash
# Copyright (c) 2026 The DeFCoN Core developers
# Distributed under the MIT software license, see the accompanying
# file COPYING or http://www.opensource.org/licenses/mit-license.php.
#
# For the temporary test branch only: makes the programs for the test network as the releases are made, packages them, compares them with the released v23.1.1, and sets up the tests with both.
# usage: trial_devnet.sh source <tree> | image | build <linux or windows> | package <tree> | tests
export LC_ALL=C.UTF-8
set -Eeuo pipefail
T=$RUNNER_TEMP; D=$T/d; BINS=(defcond defcon-cli defcon-wallet defcon-tx defcon-qt)
RELEASED=https://github.com/defcon-project/defcon/releases/download/v23.1.1
fail() { echo "FAIL: $*"; exit 1; }
released() { # <file> <hash>: the released archive
  curl -fsSL --retry 3 -o "$T/old-$1" "$RELEASED/$1"; echo "$2  $T/old-$1" | sha256sum -c -
}
case ${1:?what} in
source) # what is built is the named tree, without the files of this branch
  mkdir -p "$D/src" "$D/cache/sources" "$D/cache/built"
  git rm -q --cached .github/workflows/trial-devnet.yml ci/dash/Dockerfile.devnet ci/dash/devnet_build.sh ci/dash/trial_devnet.sh ci/dash/trial_devnet_smoke.sh ci/dash/trial_mixed_all.py ci/dash/trial_mixed_versions.py
  have=$(git write-tree); [ "$have" = "$2" ] || fail "the branch without its own files is the tree $have, not $2"
  git archive --format=tar --mtime='2026-12-30 00:00:00 +0000' "$2" > "$D/src/source.tar"; git reset -q
  (cd "$D/src" && sha256sum source.tar > SOURCE.sha256 && cat SOURCE.sha256)
  cp ci/dash/devnet_build.sh "$D/src/build.sh" ;;
image)
  docker build -q -t devnet-builder -f ci/dash/Dockerfile.devnet ci/dash
  docker run --rm devnet-builder bash -c '. /etc/os-release; echo "$PRETTY_NAME"; g++ --version | head -n 1; x86_64-w64-mingw32-g++ --version | head -n 1' ;;
build)
  P=$2; mkdir -p "$D/$P"; echo "$(nproc) processors, $(free -g | awk 'NR == 2 {print $2}') GB"
  docker run --rm --user root -e HEAVY_JOBS="$(nproc)" -v "$D/src:/src:ro" -v "$D/cache/sources:/cache/sources" -v "$D/cache/built:/cache/built" -v "$D/$P:/host" devnet-builder bash /src/build.sh "$P" > "$T/build.log" 2>&1 & p=$!
  while kill -0 $p 2>/dev/null; do sleep 60; echo "$(date -u +%T) $(wc -l < "$T/build.log") lines: $(tail -n 1 "$T/build.log" | cut -c1-150)"; done
  wait $p || { grep -n -i -E '(error|fatal|\*\*\*)' "$T/build.log" | tail -n 30; tail -n 60 "$T/build.log" | cut -c1-400; exit 1; }
  sudo chown -R "$(id -u):$(id -g)" "$D"; tail -n 8 "$T/build.log"; ls -la "$D/$P/out" "$D/$P/out/defcon-$P" ;;
package)
  O=$T/package; S=$T/stage; mkdir -p "$O" "$S"; sudo apt-get update > /dev/null; sudo apt-get install -y --no-install-recommends zip > /dev/null
  released defcon-linux.tgz "$OLD_LINUX_SHA256"; released defcon-windows.zip "$OLD_WINDOWS_SHA256"
  mkdir -p "$T/old"; tar -xzf "$T/old-defcon-linux.tgz" -C "$T/old"; unzip -q "$T/old-defcon-windows.zip" -d "$T/old"
  for p in linux windows; do
    cp -a "$T/raw/raw-$p/defcon-$p" "$S/"; cp COPYING "$S/defcon-$p/COPYING"; chmod 755 "$S/defcon-$p"/defcon*; chmod 644 "$S/defcon-$p/COPYING"
    for want in 'CLIENT_VERSION_MAJOR 23' 'CLIENT_VERSION_MINOR 1' 'CLIENT_VERSION_BUILD 2' 'CLIENT_VERSION_IS_RELEASE true' 'COPYRIGHT_YEAR 2027'; do
      grep -q -x "#define $want" "$T/raw/raw-$p/bitcoin-config.h" || fail "$p: $want is not in bitcoin-config.h"
    done
  done
  cp doc/README_windows.txt "$S/defcon-windows/readme.txt"; chmod 644 "$S/defcon-windows/readme.txt"
  diff <(cd "$T/old" && find defcon-linux defcon-windows -type f | sort) <(cd "$S" && find defcon-linux defcon-windows -type f | sort) || fail "the packages do not have the files of v23.1.1"
  cd "$S"; find . -exec touch -d '2026-12-30 00:00:00 UTC' {} +
  tar --sort=name --owner=0 --group=0 --numeric-owner -cf - defcon-linux | gzip -n -9 > "$O/defcon-linux.tgz"
  TZ=UTC zip -X -9 -q -r "$O/defcon-windows.zip" defcon-windows
  cd "$O"; sha256sum defcon-linux.tgz defcon-windows.zip > SHA256SUMS
  { echo "# linux binaries (v23.1.2, test build)"; (cd "$S/defcon-linux" && sha256sum "${BINS[@]}"); echo "# win64 executables (v23.1.2, test build)"; (cd "$S/defcon-windows" && sha256sum "${BINS[@]/%/.exe}"); } > SHA256SUMS.binaries
  { echo "TEST BUILD FOR THE TEST NETWORK - NOT A RELEASE"
    echo "DeFCoN Core v23.1.2, before the release. The release will say v23.1.2, too: tell the two by the hashes."
    echo "Source commit:  ${CODE_COMMIT:-not merged yet}"
    echo "Source tree:    $2"
    echo "Linux target:   x86_64-pc-linux-gnu (Ubuntu 20.04 / glibc 2.31 baseline)"
    echo "Windows target: x86_64-w64-mingw32"
    echo "Built by:       $GITHUB_SERVER_URL/$GITHUB_REPOSITORY/actions/runs/${RAW_RUN:-$GITHUB_RUN_ID}"
    echo "Packaged UTC:   $(date -u +%FT%TZ)"; } > BUILDINFO.txt
  echo "== compared with v23.1.1"
  needs() { readelf -d "$1" | grep NEEDED | sed 's/.*\[/[/' | sort; }
  dlls() { objdump -p "$1" | grep 'DLL Name' | sort; }
  for b in "${BINS[@]}"; do
    n=$S/defcon-linux/$b; o=$T/old/defcon-linux/$b
    diff <(needs "$n") <(needs "$o") || fail "$b needs other libraries than in v23.1.1"
    glibc=$(objdump -T "$n" | grep -o 'GLIBC_[0-9.]*' | sed 's/GLIBC_//' | sort -V | tail -n 1); [ -n "$glibc" ] || fail "no glibc version in $b"
    [ "$(printf '%s\n' "$glibc" 2.31 | sort -V | tail -n 1)" = 2.31 ] || fail "$b needs glibc $glibc"
    n=$S/defcon-windows/$b.exe; o=$T/old/defcon-windows/$b.exe
    [ -n "$(dlls "$n")" ] || fail "no DLL names in $b.exe"
    diff <(dlls "$n") <(dlls "$o") || fail "$b.exe needs other DLLs than in v23.1.1"
    echo "$b: the same libraries, glibc up to $glibc; bytes $(stat -c %s "$T/old/defcon-linux/$b") -> $(stat -c %s "$S/defcon-linux/$b"), .exe $(stat -c %s "$o") -> $(stat -c %s "$n")"
  done
  for b in "${BINS[@]}"; do echo "$b.exe: $(strings -el "$S/defcon-windows/$b.exe" | grep -E '^v?23\.1\.2|2027' | sort -u | tr '\n' '|')"; done
  echo "== the window About, as text"
  sudo apt-get install -y --no-install-recommends xvfb xauth libfontconfig1 libfreetype6 libxkbcommon0 libxkbcommon-x11-0 libxcb1 libxcb-icccm4 libxcb-image0 libxcb-shm0 libxcb-keysyms1 libxcb-randr0 libxcb-render-util0 libxcb-render0 libxcb-shape0 libxcb-sync1 libxcb-xfixes0 libxcb-xinerama0 libxcb-xkb1 > "$T/apt.txt" 2>&1 || { tail -n 5 "$T/apt.txt"; exit 1; }
  for lang in en hu; do xvfb-run -a "$S/defcon-linux/defcon-qt" -lang=$lang -version -datadir="$S" > "$T/about.txt" 2>&1 || echo "(defcon-qt did not start here)"; head -n 6 "$T/about.txt"; done
  cat BUILDINFO.txt SHA256SUMS SHA256SUMS.binaries; ls -la ;;
tests) # both programs, the settings of the tests, and the chain that the tests start from
  sudo apt-get update > /dev/null
  sudo apt-get install -y --no-install-recommends python3-zmq python3-pip python3-dev build-essential > "$T/apt.txt" 2>&1 || { tail -n 20 "$T/apt.txt"; exit 1; }
  git clone -q -c advice.detachedHead=false --depth 1 --no-tags --branch=1.4.0 https://github.com/dashpay/dash_hash "$T/dash_hash"
  sudo python3 -m pip install -q --break-system-packages "$T/dash_hash" jinja2 multiprocess
  released defcon-linux.tgz "$OLD_LINUX_SHA256"; (cd "$T/package" && grep linux.tgz SHA256SUMS | sha256sum -c -)
  mkdir -p "$T/old" "$T/new" old/src bld/src; tar -xzf "$T/old-defcon-linux.tgz" -C "$T/old"; tar -xzf "$T/package/defcon-linux.tgz" -C "$T/new"
  for b in defcond defcon-cli defcon-wallet defcon-tx; do cp "$T/new/defcon-linux/$b" bld/src/; cp "$T/old/defcon-linux/$b" old/src/; done
  printf '%s\n' '[environment]' 'PACKAGE_NAME=DeFCoN' 'PACKAGE_BUGREPORT=https://github.com/defcon-project/defcon/issues' "SRCDIR=$PWD" "BUILDDIR=$PWD/bld" 'EXEEXT=' "RPCAUTH=$PWD/share/rpcauth/rpcauth.py" \
    '[components]' 'ENABLE_WALLET=true' 'USE_SQLITE=true' 'USE_BDB=true' 'ENABLE_CLI=true' 'ENABLE_WALLET_TOOL=true' 'ENABLE_BITCOIND=true' 'ENABLE_ZMQ=true' > test/config.ini
  sha256sum bld/src/defcond old/src/defcond; for d in bld old; do $d/src/defcond -version > "$T/v.txt"; head -n 1 "$T/v.txt"; done
  python3 test/functional/create_cache.py --cachedir="$T/cache" --tmpdir="$T/t-cache" > "$T/cache.txt" 2>&1 || { tail -n 30 "$T/cache.txt"; exit 1; } ;;
*) fail "unknown: $1" ;;
esac
