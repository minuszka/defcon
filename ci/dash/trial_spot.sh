#!/usr/bin/env bash
# Copyright (c) 2026 The DeFCoN Core developers
# Distributed under the MIT software license, see the accompanying
# file COPYING or http://www.opensource.org/licenses/mit-license.php.
#
# For the temporary test branch only: builds this tree and runs the tests that spot_tests.txt names, one line each: unit <suite or case> | window <suite>[:<function>] | network <test.py> [arguments]
# usage: ci/dash/trial_spot.sh build | run
export LC_ALL=C.UTF-8
set -Eeuo pipefail
ROOT=$PWD; B=$ROOT/build; OUT=${RUNNER_TEMP:-/tmp}/spot; LIST=$ROOT/ci/dash/spot_tests.txt; mkdir -p "$OUT"
case $1 in
build)
  targets=(); grep -q '^unit' "$LIST" && targets+=(test/test_defcon); grep -q '^window' "$LIST" && targets+=(qt/test/test_defcon-qt); grep -q '^network' "$LIST" && targets+=(defcond defcon-cli defcon-wallet defcon-tx)
  ./autogen.sh > "$OUT/autogen.txt" 2>&1
  mkdir -p "$B"; cd "$B"
  ../configure --with-gui=qt5 --enable-zmq --with-incompatible-bdb --disable-bench --disable-fuzz-binary --disable-stacktraces --disable-dependency-tracking --enable-suppress-external-warnings \
    CXXFLAGS="-O1 -g0" > "$OUT/configure.txt" 2>&1 || { tail -n 40 "$OUT/configure.txt"; exit 1; }
  make -j"$(nproc)" -C src "${targets[@]}" > "$OUT/make.txt" 2>&1 || { grep -n -A6 'error:' "$OUT/make.txt" | head -n 60; tail -n 20 "$OUT/make.txt"; exit 1; };;
run)
  one() {
    local seed=${1%%:*} kind=${1#*:} rc=0 s=$SECONDS f; shift; f="$OUT/$(echo "$kind $*" | tr -c 'A-Za-z0-9\n' _).txt"
    case $kind in
      unit) timeout 900 "$B/src/test/test_defcon" --run_test="$1" --catch_system_errors=no -l error > "$f" 2>&1 || rc=$?;;
      window) XDG_CONFIG_HOME=$(mktemp -d) QT_QPA_PLATFORM=minimal:enable_fonts timeout 1500 "$B/src/qt/test/test_defcon-qt" --suite="${1%%:*}" $([[ $1 == *:* ]] && echo "${1#*:}") > "$f" 2>&1 || rc=$?;;
      network) timeout 1500 python3 "$ROOT/test/functional/$1" --configfile="$B/test/config.ini" --tmpdir="$(mktemp -d)/t" --portseed="$seed" "${@:2}" > "$f" 2>&1 || rc=$?;;
    esac
    echo "$kind $*: $([ $rc = 0 ] && echo passed || echo "FAILED ($rc)"), $((SECONDS - s)) s $(grep -a '^Totals' "$f" | tail -n 1)" | tee -a "$OUT/summary.txt"
    [ $rc = 0 ] || sed 's/\x1b\[[0-9;]*m//g' "$f" | grep -a -A3 -E 'error: in|FAIL!|QFATAL|Assertion|Error' | cut -c1-400 | head -n 40
  }
  export -f one; export B OUT ROOT; : > "$OUT/summary.txt"
  # the chain that network tests start from is made once: two of them that made it at the same time spoiled it (2026-12-29)
  if grep -q '^network' "$LIST"; then
    timeout 600 python3 "$ROOT/test/functional/create_cache.py" --configfile="$B/test/config.ini" --tmpdir="$(mktemp -d)/t" > "$OUT/cache.txt" 2>&1 || { tail -n 30 "$OUT/cache.txt"; exit 1; }
  fi
  # the line number gives each network test its own ports (2026-12-29: two random numbers gave the same ones)
  grep -nE '^(unit|window|network) ' "$LIST" | xargs -P 3 -I{} bash -c 'one {}'
  ! grep -q FAILED "$OUT/summary.txt";;
*) exit 2;;
esac
