# bazel-rewind-symlink-repro

Minimal standalone reproducer for [bazelbuild/bazel#34164](https://github.com/bazelbuild/bazel/issues/34164): under `--remote_download_minimal` + `--rewind_lost_inputs` (default in Bazel 9.4.0+), `AbstractActionInputPrefetcher.plantSymlink()` repeatedly deletes and recreates an already-valid symlink after action rewinding, causing concurrent local C/C++ compile actions to transiently observe `ENOENT` or fall back to a wrong header in a later include directory.

see the CI error https://github.com/PikachuHyA/bazel-rewind-symlink-repro/actions/runs/52710136271/job/163130048247

## Requirements

- Bazel `9.4.0` (or `bazelisk`, pinned via `.bazelversion`)
- Python 3 (stdlib only, for `mock_remote_cache.py`)
- Host C compiler (`cc`, `clang`, or `gcc`) and `curl`

## Usage

```bash
# Reproduce the bug (expected: fails with #error "BUG REPRODUCED: ...")
./repro.sh

# Control run without CAS eviction / action rewinding (expected: passes 48/48)
EVICT_CAS=0 ./repro.sh
```

## How it works

1. **Step 1 (`//:gen_header`)**: Generates a single header `real_inc/foo.h` (`#define FOO_EXPECTED 1`) and uploads both the Action Cache entry and CAS blob to the local HTTP remote cache (`mock_remote_cache.py`).
2. **Step 2 (`POST /_evict_cas`)**: Clears only the CAS blobs while keeping the Action Cache entry intact, simulating remote cache eviction (e.g. LRU).
3. **Step 3 (`//:consumers` with `--remote_download_minimal --rewind_lost_inputs`)**:
   - `//:gen_header` hits the remote Action Cache without downloading `real_inc/foo.h`.
   - `//:symlink_header` creates `virtual_inc/foo.h -> real_inc/foo.h` (modeling `cc_library(strip_include_prefix = ...)`).
   - `//:trigger_rewind` reads `virtual_inc/foo.h`, hits HTTP 404 from CAS, and triggers Skyframe action rewinding to regenerate the header locally while marking `virtual_inc/foo.h` in `rewoundActionOutputs`.
   - 48 parallel `compile_consumer` actions run `cc -fsyntax-only -I virtual_inc -isystem fallback_inc` (`--jobs=12`). Because `forceRefetch` is `true` for `virtual_inc/foo.h`, each starting action re-runs `plantSymlink()`, briefly unlinking `virtual_inc/foo.h` while sibling compiler processes are opening it and causing them to fall back to `fallback_inc/foo.h` (`#error "BUG REPRODUCED: ..."`).
