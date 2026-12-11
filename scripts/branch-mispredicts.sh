#!/bin/bash
# Find the branches that mispredict most during `bench`.
# Linux + perf only (Nobara/Fedora: sudo dnf install perf).
#
# Usage: scripts/branch-mispredicts.sh [ARCH] [COMP]      default: x86-64-avxvnni gcc
#        CPU=2 scripts/branch-mispredicts.sh               pin to another core (use a P-core: lscpu -e)
#
# Reading the output:
#  - Step 1's "Bad Speculation" is the ceiling: all branch work together can't win more than that.
#  - Rank by total misses, not miss rate: a 50% branch that rarely runs doesn't matter.
#  - Hot code is inlined into search<>/qsearch<>, so look at srcline, not just the symbol.
#  - Fixes: write it branchless (like `& -isize(keep)` in #7382), or hint with
#    __builtin_unpredictable(c) (clang) / __builtin_expect_with_probability(c, 1, 0.5) (gcc),
#    then check `perf annotate` that a cmov came out instead of a jump.
#  - gcov -b taken counts show bias, not predictability (an alternating 50% branch predicts fine).
set -euo pipefail

arch=${1:-x86-64-avxvnni}
comp=${2:-gcc}
cpu=${CPU:-0}
cd "$(dirname "$0")/../src"

# -g adds line info without changing codegen; env CXXFLAGS survives profile-build (ENV_CXXFLAGS in Makefile)
CXXFLAGS=-g make -j"$(nproc)" profile-build ARCH="$arch" COMP="$comp"

# Hybrid Intel (Alder Lake and later) splits events into cpu_core/cpu_atom
if [ -d /sys/bus/event_source/devices/cpu_core ]; then ev=cpu_core/branch-misses/upp; else ev=branch-misses:upp; fi

echo "== 1. Ceiling (TopdownL1)"
taskset -c "$cpu" perf stat -M TopdownL1 -- ./stockfish bench >/dev/null || echo "TopdownL1 not available on this CPU, skipping"

echo "== 2. Where the misses are"
taskset -c "$cpu" perf record -e "$ev" -o perf.mispredicts.data -- ./stockfish bench >/dev/null
# srcline resolution is slow on a -g binary; give it a minute
perf report -i perf.mispredicts.data --no-children --sort sym,srcline --stdio | grep -v '^#' | head -n 50

echo "== Next: perf annotate -i src/perf.mispredicts.data --stdio -s '<symbol from above>'"
