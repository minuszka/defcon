#!/usr/bin/env bash
# Copyright (c) 2026 The DeFCoN Core developers
# Distributed under the MIT software license, see the accompanying
# file COPYING or http://www.opensource.org/licenses/mit-license.php.
#
# For the temporary test branch only: unpacks the Linux package on a plain system without network, and starts it on the regression test, on a test and on the main network.
export LC_ALL=C.UTF-8
set -Eeuo pipefail
trap 'echo "SMOKE FAILED at line $LINENO"' ERR
. /etc/os-release; echo "== $PRETTY_NAME, $(ldd --version | sed -n 1p)"
P=${PACKAGE:-/package}; mkdir -p /tmp/s; cd /tmp/s; (cd "$P" && grep linux.tgz SHA256SUMS | sha256sum -c -); tar -xzf "$P/defcon-linux.tgz"
sed -n '/^# linux/,/^# win/p' "$P/SHA256SUMS.binaries" | grep -v '^#' > sums; (cd defcon-linux && sha256sum -c ../sums)
B=/tmp/s/defcon-linux
for b in defcond defcon-cli defcon-tx defcon-wallet; do ldd "$B/$b" > ldd.txt; if grep 'not found' ldd.txt; then echo "missing library for $b"; exit 1; fi
  code=0; "$B/$b" -version > version.txt || code=$?; echo "$(sed -n 1p version.txt), exit $code"; [ "$code" = 0 ] || [ "$b" = defcon-wallet ]; done  # defcon-wallet ends with 1 after -version, as in v23.1.1
"$B/defcond" -version > version.txt; sed -n 1p version.txt | grep -q -x 'DeFCoN version v23.1.2'
"$B/defcond" -help > help.txt; for years in '2025-2027 The DeFCoN developers' '2014-2027 The Dash Core developers' '2009-2027 The Bitcoin Core developers'; do grep -F "$years" help.txt; done
cli() { "$B/defcon-cli" "${A[@]}" -rpcwait "$@"; }
node() { # <name> <options of the network>...
  name=$1; shift; mkdir -p "/tmp/s/$name"; A=("$@" "-datadir=/tmp/s/$name")
  "$B/defcond" "${A[@]}" -daemonwait "-pid=/tmp/s/$name.pid" -listen=0 -connect=0 -dnsseed=0 -fixedseeds=0 -printtoconsole=0
}
halt() { cli stop > /dev/null; for _ in $(seq 1 90); do [ -e "/tmp/s/$name.pid" ] || { echo "$name: stopped"; return 0; }; sleep 1; done; echo "$name does not stop"; return 1; }
node regtest -regtest -rpcport=28331; cli createwallet w > /dev/null; address=$(cli getnewaddress); cli generatetoaddress 120 "$address" > /dev/null
echo "regtest: blocks $(cli getblockcount), balance $(cli getbalance)"; cli getnetworkinfo > info.txt; grep -E '"(version|subversion|protocolversion)"' info.txt; grep -q '"version": 230102,' info.txt; halt
node devnet -devnet=smoke -rpcport=28332; cli getblockchaininfo > chain.txt; echo "devnet: $(grep -E '"(chain|blocks)"' chain.txt | tr -d ' \n')"; halt
node main -rpcport=28333; cli getblockchaininfo > chain.txt; cli dslstatus > dsl.txt; echo "main: $(grep -E '"(chain|blocks)"' chain.txt | tr -d ' \n') $(grep -E '"(activationheight|enforcementheight)"' dsl.txt | tr -d ' \n')"; halt
echo "errors in the logs: $({ grep -r -h --include=debug.log 'ERROR' /tmp/s || true; } | sed 's/^[^ ]* //' | sort | uniq -c | tr '\n' '|')"
if grep -r -h --include=debug.log 'Assertion' /tmp/s; then exit 1; fi
echo "SMOKE OK on $PRETTY_NAME"
