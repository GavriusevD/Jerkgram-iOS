#!/bin/bash
# Builds the unsigned device IPA within a time limit, 5 hours by default. When the time is up, it stops Bazel and
# succeeds without an IPA, so that the job can save its cache and the next one can go on from there.
set -uo pipefail

LIMIT=${1:-18000}
LOG="$RUNNER_TEMP/build.log"
IPA=bazel-bin/Telegram/Telegram.ipa

if ! python3 build-system/forktest/prepare.py --placeholder-api --unsigned; then
  echo "failed=true" >> "$GITHUB_OUTPUT"
  exit 1
fi
mkdir -p "$HOME/Library/Caches/forktest-bazel-disk"

set -m  # the build gets a process group of its own
python3 -u build-system/Make/Make.py --bazelUserRoot="$RUNNER_TEMP/bazel" \
  --cacheDir="$HOME/Library/Caches/forktest-bazel-disk" build --continueOnError \
  --configurationPath=build-input/forktest/configuration.json \
  --codesigningInformationPath=build-input/forktest/codesigning \
  --configuration=release_arm64 --buildNumber=$((243000 + GITHUB_RUN_NUMBER)) > "$LOG" 2>&1 &
BUILD=$!
set +m

# The log of a running job cannot be read from outside: a commit status shows the progress and the first errors.
status() {
  gh api "repos/$GITHUB_REPOSITORY/statuses/$GITHUB_SHA" -f state="$1" -f context="$2" -f description="${3:0:138}" \
    > /dev/null 2>&1 || true
}

report() {
  local text
  text="$((SECONDS / 60)) min, $(grep -c 'error:' "$LOG") errors, $(df -h / | awk 'NR == 2 { print $4 }') free: $(grep -oE '\[[0-9,]+ / [0-9,]+\].*' "$LOG" | tail -1 | cut -c1-160)"
  echo "$text"
  status "$1" fork-build "$text"
  grep -m 3 'error:' "$LOG" | nl | while read -r number line; do
    status failure "fork-build/error-$number" "$(echo "$line" | sed -E 's|^.*/([^/]+:[0-9]+:)|\1|')"
  done
}

NEXT=300
while sleep 10 && kill -0 "$BUILD" 2> /dev/null; do
  if ((SECONDS >= NEXT)); then
    report pending
    NEXT=$((SECONDS + 300))
  fi
  if ((SECONDS >= LIMIT)); then
    echo "::notice::The time is up. The next job goes on from the saved cache."
    kill -INT -- "-$BUILD"
    for _ in $(seq 30); do
      kill -0 "$BUILD" 2> /dev/null || break
      sleep 5
    done
    kill -KILL -- "-$BUILD" 2> /dev/null
    report pending
    echo "done=false" >> "$GITHUB_OUTPUT"
    exit 0
  fi
done

wait "$BUILD"
STATUS=$?
grep -nE "error:|ERROR:|FAILED:|ImportCheck|Build completed|Elapsed time" "$LOG" | tail -60
tail -25 "$LOG"
if [ ! -f "$IPA" ]; then
  report failure
  echo "failed=true" >> "$GITHUB_OUTPUT"
  exit 1
fi
report success
ls -l "$IPA"
if [ "$STATUS" != 0 ]; then
  echo "::warning::The IPA was built, but a check after the build failed"
fi
echo "done=true" >> "$GITHUB_OUTPUT"
