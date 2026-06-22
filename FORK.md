# Fork notes — MFSR eval dashboard

This is a fork of [wkjarosz/hdrview](https://github.com/wkjarosz/hdrview), customized to **embed
in the MFSR eval dashboard** (`../mfsr-eval-viz`). Our changes are a clean set of commits on top
of upstream; **`CMakeLists.txt` is unmodified** (the one upstream host-`strip` POST_BUILD bug —
it strips `HDRView.html` under emscripten — is patched in-flake via `substituteInPlace`, not in
the source). All of it is **upstreamable** under HDRView's BSD-3.

## What we changed

- **`flake.nix`** — a pure, offline, reproducible **Emscripten web build**: `nix build
  .#hdrview-web` → `result/` (`index.html` + `HDRView.{js,wasm,data}` + `coi-serviceworker.js`).
  A fixed-output derivation pre-populates the CPM source cache (the cargo-vendor / npm-deps
  pattern: one content hash for all ~28 CPM packages + the plain-FetchContent sources CPM doesn't
  cache + the SDL2 emscripten port), so the build is hermetic. `devShells.default` is the pinned
  toolchain (emscripten 5.0.7 + cmake/ninja/python) for incremental iteration.
- **`src/theme.cpp`** — `apply_hdrview_dark_theme()` restyled to the dashboard's "darkroom
  instrument" palette: cyan `#46c8d6` as the primary accent (selection / slider / header / tab /
  checkmark / …), amber `#e3a85c` the sparing secondary, the surface/ink/line greys from the
  dashboard's `app.css`, softened radii.
- **`src/fonts.cpp` + `assets/fonts/Roboto/Space{Grotesk,Mono}*.ttf`** — UI font → Space Grotesk,
  mono → Space Mono, matching the dashboard.
- **`src/platform_utils.cpp` + `src/app.{h,cpp}` + `src/app-file-io.cpp`** — two
  `EMSCRIPTEN_KEEPALIVE` JS hooks so the dashboard can drive an automatic **Difference**
  comparison over the existing `hdrview_loadfile` bridge:
  - `hdrview_clear()` → `close_all_images()` (a fresh slate per scene switch — no accumulation).
  - `hdrview_set_difference()` → arms a deferred request; a per-frame pump applies current = n-2,
    reference = n-1, `blend_mode() = BlendMode_Difference` once both **async** image loads land
    (a synchronous set would race the loader).

## Build / serve

```sh
nix build .#hdrview-web       # → ./result   (the web build)
# iterate faster: nix develop -c bash -c "cmake --build --preset emscripten"
```

The dashboard serves `result/` on :8090 (`npm run hdrview` over there) and proxies `/hdrview` to
it same-origin; `mfsr-eval-viz/src/lib/HdrView.svelte` pushes the selected pair's bytes via
`hdrview_loadfile` then calls the two hooks. **The JS hook names/signatures are the contract with
the dashboard** — change them here and update the `Module.ccall(...)` calls there in lockstep.
