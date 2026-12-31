#!/usr/bin/env python3
# Copyright (c) 2026 The DeFCoN Core developers
# Distributed under the MIT software license, see the accompanying
# file COPYING or http://www.opensource.org/licenses/mit-license.php.
"""For the temporary test branch only: runs a functional test with some of its nodes on another defcond, as the network is after a release that is not mandatory.

usage: trial_mixed_versions.py <folder of the functional tests> <test.py> <node numbers with the other program, "1,3-5"> <the other defcond> [arguments of the test]
The nodes that are not named run the test's own program (BITCOIND). Regtest has the height-keyed InstantSend mempool rules of the new program on from the start, the main network has no height for them: the new
nodes get one that is never reached, so that they behave as there. A test with one node is skipped, there is nothing to mix, unless all nodes run the test's own program.
"""
import importlib.util
import os
import sys

TESTS, NAME, OTHER_NODES, OTHER = sys.argv[1:5]
sys.path.insert(0, TESTS)
sys.argv = [os.path.join(TESTS, NAME)] + sys.argv[5:]
with open(sys.argv[0], encoding="utf-8") as text:
    if 'setdefault("TEST_RUNNER_MAX_NODES", "160")' in text.read():
        os.environ["TEST_RUNNER_MAX_NODES"] = "160"  # read when the framework is loaded, which is here before the test's own line

others = set()
for part in OTHER_NODES.split(","):
    if part:
        first, _, last = part.partition("-")
        others |= set(range(int(first), int(last or first) + 1))

from test_framework import test_framework as framework  # noqa: E402

own_add_nodes = framework.BitcoinTestFramework.add_nodes


def add_nodes(self, num_nodes, extra_args=None, *, rpchost=None, binary=None, binary_cli=None, versions=None):
    start = len(self.nodes)
    if start == 0 and self.num_nodes < 2 and others:
        raise framework.SkipTest("one node")
    if binary is None:
        binary = [OTHER if start + i in others else self.options.bitcoind for i in range(num_nodes)]
    own_add_nodes(self, num_nodes, extra_args, rpchost=rpchost, binary=binary, binary_cli=binary_cli, versions=versions)
    for node in self.nodes[start:]:
        if node.binary != OTHER and (others or self.num_nodes > 1):
            node.args.append("-testactivationheight=islockkeep@1000000000")


framework.BitcoinTestFramework.add_nodes = add_nodes

spec = importlib.util.spec_from_file_location("the_test", sys.argv[0])
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)
test = next(value for value in vars(module).values()
            if isinstance(value, type) and issubclass(value, framework.BitcoinTestFramework) and value.__module__ == "the_test" and "run_test" in vars(value))
own_run = test.run_test


def run_test(self):
    self.log.info("PROGRAMS %s", " ".join("node%d=%s" % (node.index, "old" if node.binary == OTHER else "new") for node in self.nodes))
    own_run(self)


test.run_test = run_test
test().main()
