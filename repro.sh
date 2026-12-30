#!/usr/bin/env bash
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
BAZEL="${BAZEL_BIN:-bazel}"
JOBS="${JOBS:-12}"
EVICT_CAS="${EVICT_CAS:-1}"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/bazel-rewind-repro.XXXXXX")"
export no_proxy="127.0.0.1,localhost${no_proxy:+,$no_proxy}"

cleanup() {
  (cd "$DIR" && "$BAZEL" --output_base="$TMP/ob1" --nohome_rc --nosystem_rc shutdown >/dev/null 2>&1 || true)
  (cd "$DIR" && "$BAZEL" --output_base="$TMP/ob2" --nohome_rc --nosystem_rc shutdown >/dev/null 2>&1 || true)
  kill "${CACHE_PID:-}" 2>/dev/null || true
  rm -rf "$TMP"
}
trap cleanup EXIT

python3 "$DIR/mock_remote_cache.py" "$TMP/port" &
CACHE_PID=$!
while [[ ! -s "$TMP/port" ]]; do sleep 0.05; done
CACHE="http://127.0.0.1:$(cat "$TMP/port")"

echo "=== Step 1: Warm remote cache with //:gen_header (1 header: foo.h) ==="
(cd "$DIR" && "$BAZEL" --output_base="$TMP/ob1" --nohome_rc --nosystem_rc \
  build //:gen_header --experimental_convenience_symlinks=ignore --lockfile_mode=off \
  --remote_cache="$CACHE" --remote_upload_local_results=true)

if [[ "$EVICT_CAS" == "1" ]]; then
  echo "=== Step 2: Evict CAS blobs while keeping Action Cache ==="
  curl -fsS -X POST "$CACHE/_evict_cas"
else
  echo "=== Step 2: Skip CAS eviction (control run, EVICT_CAS=0) ==="
fi

echo "=== Step 3: Fresh output_base + --remote_download_minimal + --rewind_lost_inputs ==="
(cd "$DIR" && "$BAZEL" --output_base="$TMP/ob2" --nohome_rc --nosystem_rc \
  build //:consumers --experimental_convenience_symlinks=ignore --lockfile_mode=off \
  --remote_cache="$CACHE" --remote_download_minimal --rewind_lost_inputs \
  --jobs="$JOBS" --local_resources=cpu="$JOBS" --keep_going)
