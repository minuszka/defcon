#!/usr/bin/env python3
# Copyright (c) 2026 The DeFCoN Core developers
# Distributed under the MIT software license, see the accompanying
# file COPYING or http://www.opensource.org/licenses/mit-license.php.
"""For the temporary test branch only: every registered functional test with more than one node, with every other node on the released program, both ways round. What fails so is run with
the new program alone and with the released one alone, too: a failure counts as one of the mix only where it is not there with one of these.

usage: trial_mixed_all.py <folder of the results> <the other defcond> all <shard> <shards> | one "<test.py> [arguments]" <line-up: new, old, odd_old or even_old>
"""
import ast
from concurrent.futures import ThreadPoolExecutor
import os
import re
import shutil
import subprocess
import sys
import time

OUT, OTHER, WHAT = sys.argv[1:4]
TESTS = os.path.abspath("test/functional")
TMP = os.environ.get("RUNNER_TEMP", "/tmp")
NODES = {"new": "", "old": "0-199", "odd_old": ",".join(str(n) for n in range(1, 200, 2)), "even_old": ",".join(str(n) for n in range(0, 200, 2))}
LIMIT = 1500 if WHAT == "all" else 5400


def registered():
    lists = {}
    with open(os.path.join(TESTS, "test_runner.py"), encoding="utf-8") as text:
        for line in ast.parse(text.read()).body:
            if isinstance(line, ast.Assign) and isinstance(line.targets[0], ast.Name) and line.targets[0].id in ("EXTENDED_SCRIPTS", "BASE_SCRIPTS"):
                lists[line.targets[0].id] = ast.literal_eval(line.value)
    return lists["BASE_SCRIPTS"] + lists["EXTENDED_SCRIPTS"]


def run(test, line_up, seed):
    words = test.split()
    name = re.sub(r"[^a-z0-9]+", "_", test.replace(".py", "")) + "-" + line_up
    folder, output = os.path.join(TMP, "t-" + name), os.path.join(OUT, name + ".txt")
    began = time.time()
    with open(output, "w", encoding="utf-8") as file:
        try:
            code = subprocess.run([sys.executable, "ci/dash/trial_mixed_versions.py", TESTS, words[0], NODES[line_up], OTHER, *words[1:], "--tmpdir=" + folder, "--cachedir=" + os.path.join(TMP, "cache"),
                                   "--portseed=%d" % seed], stdout=file, stderr=subprocess.STDOUT, timeout=LIMIT, check=False).returncode
        except subprocess.TimeoutExpired:
            code = -1
    with open(output, encoding="utf-8", errors="replace") as file:
        text = re.sub(r"\x1b\[[0-9;]*m", "", file.read())
    # where it failed: the test's own lines of the last trace, and the last error
    first = text.split("Stopping nodes")[0]
    lines = re.findall(r'functional/%s", line (\d+)' % re.escape(words[0]), first)
    error = [line for line in first.splitlines() if re.match(r"^\S*(Error|Exception|Failed)\b", line)]
    if WHAT == "one":
        with open(os.path.join(OUT, name + ".timings.txt"), "w", encoding="utf-8") as file:
            file.write(timings(folder, line_up))
    if code in (0, 77):
        shutil.rmtree(folder, ignore_errors=True)
        if code == 77:
            os.remove(output)
    else:
        shutil.rmtree(folder, ignore_errors=True)
    return {"code": code, "where": "line " + "/".join(lines[-3:]) if lines else "?", "error": error[-1][:200] if error else "", "seconds": int(time.time() - began)}


def timings(folder, line_up):
    """How long the steps of the quorum building took in the nodes of each program, in milliseconds, by their logs."""
    others = {int(n) for part in NODES[line_up].split(",") if part for n in (range(int(part.split("-")[0]), int(part.split("-")[-1]) + 1))}
    found = {}
    for number in range(200):
        log = os.path.join(folder, "node%d" % number, "regtest", "debug.log")
        if not os.path.exists(log):
            break
        program = "old" if number in others else "new"
        with open(log, encoding="utf-8", errors="replace") as file:
            kind = None
            for line in file: # the first line of a message names the quorum's type, the others have no time of their own
                head = re.search(r"QuorumDKG\(type=(\w+)", line)
                if head:
                    kind = head.group(1)
                elif re.match(r"^\d{4}-\d\d-\d\dT", line):
                    kind = None
                match = re.search(r"(generated contributions|encrypted contributions|received and relayed contribution|decrypted our contribution share|verified \d+ pending contributions|verified contributions|"
                                  r"verified justification|verified premature commitment)\b.*time=(\d+)", line)
                if match and kind == "llmq_defcon":
                    found.setdefault((re.sub(r"\d+ ", "", match.group(1)), program), {}).setdefault(number, []).append(int(match.group(2)))
    text = "step of the quorum building | program | nodes | times | sum of a node: median, largest (ms) | one time: median, largest (ms)\n"
    for (step, program), nodes in sorted(found.items()):
        sums, every = sorted(sum(times) for times in nodes.values()), sorted(time for times in nodes.values() for time in times)
        text += f"{step} | {program} | {len(nodes)} | {len(every)} | {sums[len(sums) // 2]}, {sums[-1]} | {every[len(every) // 2]}, {every[-1]}\n"
    return text


def told(result):
    return {0: "passed", 77: "skipped", -1: "TIMEOUT"}.get(result["code"], "FAILED") + (f" at {result['where']}: {result['error']}" if result["code"] not in (0, 77) else "") + f", {result['seconds']} s"


def both_ways(job):
    number, test = job
    results = {line_up: run(test, line_up, 2 * number + i) for i, line_up in enumerate(("odd_old", "even_old"))}
    if all(result["code"] == 77 for result in results.values()): # one node: the new program alone
        results = {"new": run(test, "new", 100 + 2 * number)}
        if results["new"]["code"] in (0, 77):
            return test, "passed alone" if results["new"]["code"] == 0 else "skipped", results
        results["old"] = run(test, "old", 101 + 2 * number)
        return test, "ALONE, with the released program too" if results["old"]["code"] not in (0, 77) else "NEW ONLY", results
    if all(result["code"] in (0, 77) for result in results.values()):
        return test, "passed", results
    for i, line_up in enumerate(("new", "old")):
        results[line_up] = run(test, line_up, 100 + 2 * number + i)
    alone = {(results[line_up]["where"], results[line_up]["error"]) for line_up in ("new", "old") if results[line_up]["code"] != 0}
    bad = [line_up for line_up in ("odd_old", "even_old") if results[line_up]["code"] not in (0, 77)]
    if all((results[line_up]["where"], results[line_up]["error"]) in alone for line_up in bad):
        return test, "as with one program alone", results
    return test, "LOOK" if alone else "MIX ONLY", results


os.makedirs(OUT, exist_ok=True)
if WHAT == "one":
    result = run(sys.argv[4], sys.argv[5], 1)
    print(sys.argv[4], sys.argv[5] + ":", told(result))
    with open(os.path.join(OUT, "summary.txt"), "w", encoding="utf-8") as file:
        file.write(f"{sys.argv[4]} {sys.argv[5]}: {told(result)}\n")
    sys.exit(0)

shard, shards = int(sys.argv[4]), int(sys.argv[5])
jobs = [(number, test) for number, test in enumerate(test for i, test in enumerate(registered()) if i % shards == shard)]
with ThreadPoolExecutor(3) as pool, open(os.path.join(OUT, "summary.txt"), "w", encoding="utf-8") as file:
    for test, verdict, results in pool.map(both_ways, jobs):
        text = f"{verdict}: {test}\n" + "".join(f"    {line_up}: {told(result)}\n" for line_up, result in results.items() if verdict not in ("passed", "passed alone", "skipped"))
        print(text, end="", flush=True)
        file.write(text)
        file.flush()
