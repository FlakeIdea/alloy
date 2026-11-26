#!/bin/sh
# Builds the Metal guard and GuardCheck, then shows that Apple's driver crashes on an empty resource entry without the
# guard and doesn't with it, for x86_64 (Rosetta, as games run) and arm64. Needs an Apple silicon Mac.
#   helpers/metal-guard/check.sh [runs]     runs: repeats of the crashing case with the guard (default 100)
set -e
cd "$(dirname "$0")"
RUNS="${1:-100}"
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT
clang -arch arm64 -arch x86_64 -mmacosx-version-min=14.0 -fno-objc-arc -Wall -Wextra -Werror -O2 -dynamiclib \
  -Wl,-U,_dlopen_from -o "$OUT/libAlloyMetalGuard.dylib" AlloyMetalGuard.m
for ARCH in x86_64 arm64; do
  clang -arch "$ARCH" -mmacosx-version-min=14.0 -fobjc-arc -Wno-nonnull -framework Foundation -framework Metal \
    -o "$OUT/GuardCheck-$ARCH" GuardCheck.m
done
FAILED=0
for ARCH in x86_64 arm64; do
  # Through another sh, so its "Segmentation fault" line goes where its output goes.
  if sh -c '"$1" compute; exit $?' sh "$OUT/GuardCheck-$ARCH" >/dev/null 2>&1; then
    echo "$ARCH: the driver didn't crash without the guard (fixed by Apple, or another driver)"
  else
    echo "$ARCH: without the guard the driver crashes, as expected"
  fi
  for CASE in serial compute render heaps single; do
    if ! LOG=$(DYLD_INSERT_LIBRARIES="$OUT/libAlloyMetalGuard.dylib" "$OUT/GuardCheck-$ARCH" "$CASE" 2>&1) \
       || ! echo "$LOG" | grep -q "Metal guard: left out"; then
      echo "$ARCH $CASE: FAILED with the guard"; FAILED=1
    fi
  done
  OK=0; i=0
  while [ "$i" -lt "$RUNS" ]; do
    DYLD_INSERT_LIBRARIES="$OUT/libAlloyMetalGuard.dylib" "$OUT/GuardCheck-$ARCH" compute >/dev/null 2>&1 && OK=$((OK + 1))
    i=$((i + 1))
  done
  echo "$ARCH: with the guard, every case passes; the crashing case $OK of $RUNS times"
  [ "$OK" -eq "$RUNS" ] || FAILED=1
done
exit "$FAILED"
