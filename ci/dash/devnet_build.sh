#!/usr/bin/env bash
# v23.1.0 release preparation, TRIAL build of one platform with the v23.0.0 release recipe
# (/home/stejn/defcon-release/v23.0.0/build-<platform>-intree.sh). Differences from the recipe:
# the build runs in the container's own /work/<platform> (the recipe's path) so that only the
# binaries, logs and the depends cache come back; -j; and, for the trial only, the version in
# configure.ac is set to 23.1.0 as the release PR will set it. Activation heights stay unset.
set -euo pipefail
PLATFORM="$1"
case "$PLATFORM" in
  linux)   HOST=x86_64-pc-linux-gnu;  EXT="";     LDF="LDFLAGS=-static-libstdc++" ;;
  windows) HOST=x86_64-w64-mingw32;   EXT=".exe"; LDF="LDFLAGS=-static-libstdc++" ;;
  apple)   HOST=x86_64-apple-darwin;  EXT="";     LDF="" ;;
  *) echo "unknown platform $PLATFORM"; exit 2 ;;
esac
echo "start $PLATFORM $(date -u +%FT%TZ)"
(. /etc/os-release && echo "builder: $PRETTY_NAME"); g++ --version | head -1
J="${HEAVY_JOBS:-6}"
SRC="/work/$PLATFORM"
mkdir -p /host/logs /host/out "$SRC" /work/cache
(cd /src && sha256sum -c SOURCE.sha256)
tar -xf /src/source.tar -C "$SRC"
sed -i 's/^define(_CLIENT_VERSION_MINOR, 0)$/define(_CLIENT_VERSION_MINOR, 1)/' "$SRC/configure.ac"
grep -q '^define(_CLIENT_VERSION_MINOR, 1)$' "$SRC/configure.ac"
ln -s /cache/sources /work/cache/sources
ln -s /cache/built "/work/cache/built-$PLATFORM"
SDK=()
if [[ "$PLATFORM" == apple ]]; then test -d /sdk/Xcode-15.0-15A240d-extracted-SDK-with-libcxx-headers; SDK=(SDK_PATH=/sdk); fi

export CONFIG_SITE="$SRC/depends/$HOST/share/config.site"
cd "$SRC"
make -j"$J" -C depends HOST="$HOST" SOURCES_PATH=/work/cache/sources BASE_CACHE="/work/cache/built-$PLATFORM" NO_UPNP=1 "${SDK[@]}"
./autogen.sh
rm -f config.status config.log Makefile
# shellcheck disable=SC2086
./configure --prefix=/ --enable-zmq --with-libs=no --enable-reduce-exports --disable-tests --disable-bench --disable-fuzz-binary $LDF
cp config.log /host/logs/config.log
make -j"$J"
rm -rf /work/stage
make install-strip DESTDIR=/work/stage
rm -rf "/host/out/defcon-$PLATFORM"; mkdir -p "/host/out/defcon-$PLATFORM"
for b in defcond defcon-cli defcon-wallet defcon-tx defcon-qt; do install -m 0755 "/work/stage/bin/$b$EXT" "/host/out/defcon-$PLATFORM/$b$EXT"; done
cp src/config/bitcoin-config.h /host/out/bitcoin-config.h
file "/host/out/defcon-$PLATFORM"/*
echo "BUILD_SUCCESS $PLATFORM $(date -u +%FT%TZ)"
