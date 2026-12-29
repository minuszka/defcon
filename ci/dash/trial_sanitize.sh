#!/usr/bin/env bash
# Copyright (c) 2026 The DeFCoN Core developers
# Distributed under the MIT software license, see the accompanying
# file COPYING or http://www.opensource.org/licenses/mit-license.php.
#
# For the temporary test branch only: builds with a sanitizer, runs the tests, and gathers every report in a file of its own, so that one does not hide the next.
# usage: ci/dash/trial_sanitize.sh asan|tsan build|unit|qt|functional|report
export LC_ALL=C.UTF-8
set -Eeuo pipefail
KIND=${1:?asan or tsan}; STEP=${2:?step}; ROOT=$PWD; B=$ROOT/build-$KIND; OUT=${RUNNER_TEMP:-/tmp}/sanitize; mkdir -p "$OUT/reports"
case $KIND in asan) SAN=address,undefined; GUI=qt5;; tsan) SAN=thread; GUI=no;; *) exit 2;; esac
options() {   # <label>
  local common="log_path=$OUT/reports/$1"
  # memory errors end a process (what follows is not reliable), the other two go on
  export ASAN_OPTIONS="$common:detect_leaks=0:halt_on_error=1"
  export UBSAN_OPTIONS="$common:suppressions=$ROOT/test/sanitizer_suppressions/ubsan:print_stacktrace=1:halt_on_error=0:report_error_type=1"
  export TSAN_OPTIONS="$common:suppressions=$ROOT/test/sanitizer_suppressions/tsan:halt_on_error=0:exitcode=0:second_deadlock_stack=1:history_size=4"
  if [ -x /usr/bin/llvm-symbolizer-18 ]; then export ASAN_SYMBOLIZER_PATH=/usr/bin/llvm-symbolizer-18 TSAN_SYMBOLIZER_PATH=/usr/bin/llvm-symbolizer-18; fi
}
case $STEP in
build)
  ./autogen.sh > "$OUT/autogen.txt" 2>&1
  mkdir -p "$B"; cd "$B"
  ../configure CC=clang-18 CXX=clang++-18 --with-sanitizers=$SAN --with-gui=$GUI --enable-zmq --with-incompatible-bdb --disable-bench --disable-fuzz-binary --disable-stacktraces \
    --disable-dependency-tracking --enable-suppress-external-warnings CPPFLAGS=-DDEBUG_LOCKORDER CXXFLAGS="-O1 -g1 -fno-omit-frame-pointer" > "$OUT/configure.txt" 2>&1 || { tail -n 40 "$OUT/configure.txt"; exit 1; }
  tail -n 40 "$OUT/configure.txt"
  targets=(defcond defcon-cli test/test_defcon); [ $GUI = no ] || targets+=(qt/test/test_defcon-qt)
  make -j"$(nproc)" -C src "${targets[@]}" > "$OUT/make.txt" 2>&1 || { grep -n -A6 'error:' "$OUT/make.txt" | head -n 60; tail -n 20 "$OUT/make.txt"; exit 1; }
  df -h / | tail -n 1;;
unit)
  options unit
  python3 "$ROOT/ci/dash/unit_suites.py" run --binary "$B/src/test/test_defcon" --jobs 3 \
    --exclude='blockencodings_tests:descriptor_tests:dynamic_activation_thresholds_tests:key_io_tests:miner_tests/CreateNewBlock_validity' \
    --split=dsl_service_pose_tests -- --catch_system_errors=no -l test_suite > "$OUT/unit.txt" 2>&1 || { echo "unit tests: exit $?"; tail -n 60 "$OUT/unit.txt"; exit 1; }
  tail -n 12 "$OUT/unit.txt";;
qt)
  options qt
  XDG_CONFIG_HOME=$(mktemp -d); export XDG_CONFIG_HOME
  rc=0; QT_QPA_PLATFORM=minimal timeout 3000 "$B/src/qt/test/test_defcon-qt" > "$OUT/qt.txt" 2>&1 || rc=$?
  for suite in AbyssTests CoinJoinUiTests; do QT_QPA_PLATFORM=minimal:enable_fonts timeout 3000 "$B/src/qt/test/test_defcon-qt" --suite=$suite > "$OUT/qt-$suite.txt" 2>&1 || rc=$?; done
  grep -h '^Totals\|^FAIL' "$OUT"/qt*.txt || true
  [ $rc = 0 ] || { echo "window tests: exit $rc"; exit 1; };;
functional)
  options functional
  tests=(p2p_coinjoin_full_mix.py p2p_coinjoin_help.py wallet_coinjoin_backup.py "rpc_coinjoin.py --legacy-wallet" "wallet_multiwallet.py --legacy-wallet" "wallet_encryption.py --legacy-wallet"
         "feature_pos_staking.py --descriptors" feature_llmq_chainlocks.py p2p_quorum_data.py)
  jobs=2; [ $KIND = tsan ] && jobs=1
  [ $KIND = tsan ] || tests+=(feature_governance.py feature_dip3_deterministicmns.py interface_zmq_dash.py wallet_import_rescan.py feature_evodb_reconcile.py p2p_coinjoin_dfcn_mix.py)
  mkdir -p "$OUT/tmp"
  python3 "$B/test/functional/test_runner.py" --jobs=$jobs --timeout-factor=8 --combinedlogslen=200 --tmpdirprefix="$OUT/tmp" "${tests[@]}" > "$OUT/functional.txt" 2>&1 || rc=$?
  rm -rf "${OUT:?}/tmp"
  grep -a '✓\|✖\|○\|ALL ' "$OUT/functional.txt" | tail -n 30 || true
  [ "${rc:-0}" = 0 ] || { echo "network tests: exit $rc"; exit 1; };;
report)
  cd "$OUT/reports"; shopt -s nullglob; files=(*)
  { echo "### $KIND: ${#files[@]} files with reports"; echo '```'
    [ ${#files[@]} = 0 ] || cat "${files[@]}" | grep -a -h 'SUMMARY: \|runtime error: ' | sed -E 's/\(pid=[0-9]+\)//; s/0x[0-9a-f]+/0x…/g' | sort | uniq -c | sort -rn | head -n 80
    echo '```'; } | tee -a "${GITHUB_STEP_SUMMARY:-/dev/null}"
  [ ${#files[@]} = 0 ];;
*) exit 2;;
esac
