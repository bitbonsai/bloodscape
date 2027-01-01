#!/bin/bash
# The fastest release build: ThinLTO, optimized for what an instrumented build does on public pages. Linux and macOS.
#   bench/pgo/build.sh [--shell] OUT [PROFILE]     with PROFILE, an earlier OUT.profdata, only the last step
# It makes blood-browser, or with --shell the window of macOS (bloodscape), which is trained with the browser in
# BROWSER (out/blood-browser).
# Two builds of 3 to 4 minutes and 12 GB each, one after the other: never two at once on 16 GB.
set -euo pipefail
cd "$(dirname "$0")/../.."
shell=; if [[ ${1:-} = --shell ]]; then shell=1; shift; fi
[[ -n ${1:-} ]] || { echo "usage: $0 [--shell] OUT [PROFILE]" >&2; exit 2; }
mkdir -p "$(dirname "$1")"
out=$(cd "$(dirname "$1")" && pwd)/$(basename "$1"); profile=${2:-}
mac=; if [[ $(uname -s) = Darwin ]]; then mac=1; fi
cpus=$(if [[ $mac ]]; then sysctl -n hw.ncpu; else nproc; fi)
# The wrapper puts the functions that ordinary use calls next to each other (tools/order).
export ORDER_CLANG=${BLOOD_CC:-clang} BLOOD_CC=$PWD/tools/order/clang BLOOD_DIRECT_LD=0 BLOOD_LTO=thin BLOOD_QUERY_V2_COLD=1
export BLOOD_THREADS=${BLOOD_THREADS:-$cpus} BLOOD_JOBS=${BLOOD_JOBS:-$cpus}
# The tool has to read what this Clang writes, and Apple's has its own in Xcode.
if [[ -n ${LLVM_PROFDATA:-} ]]; then merge=$LLVM_PROFDATA
elif [[ $mac && $("$BLOOD_CC" --version) = Apple* ]]; then merge=$(xcrun -f llvm-profdata)
else merge=$(command -v "llvm-profdata-$("$BLOOD_CC" -dumpversion | cut -d. -f1)" || command -v llvm-profdata); fi
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
# macOS has no timeout(1). An alarm outlives exec.
limit() { if [[ $mac ]]; then perl -e 'alarm shift; exec @ARGV or die "$ARGV[0]: $!\n"' "$@"; else timeout "$@"; fi; }
build() { BLOOD_DB=$(mktemp -d "$tmp/db.XXXXXX") limit "${BUILD_LIMIT:-1200}" blood build "$1" --release -o "$2"; }
# The window is trained by the probe, which runs its code without showing it.
if [[ $shell ]]; then program=pkg/shell trained=shell.probe.main training=(--shell "${BROWSER:-out/blood-browser}")
else program=pkg/app trained=pkg/app training=(); fi
if [[ -z $profile ]]; then
  mkdir "$tmp/raw"
  # The sandbox of macOS keeps a page process from writing its counts at the end, and it isn't told of LLVM_PROFILE_FILE.
  # With %c in the path of the build itself the counts are a file mapped at the start, before the sandbox is on.
  if [[ $mac ]]; then raw=$tmp/raw/%c; else raw=$tmp/raw; export LLVM_PROFILE_FILE=$tmp/raw/%8m.profraw; fi
  BLOOD_PGO_GENERATE=$raw build "$trained" "$tmp/instrumented"
  for _ in 1 2; do limit 600 node bench/pgo/train.mjs "$tmp/instrumented" ${training[@]+"${training[@]}"}; done
  profile=$out.profdata
  "$merge" merge -o "$profile" "$tmp/raw"
fi
BLOOD_PGO_USE=$(realpath "$profile") build "$program" "$out"
