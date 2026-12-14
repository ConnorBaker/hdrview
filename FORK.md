# Fork notes — MFSR eval dashboard

This [fork of HDRView](https://github.com/ConnorBaker/hdrview) supports the MFSR eval dashboard.
The dashboard flake pins `mfsr/integration`, which merges the following feature branches.

- `mfsr/nix-wasm` packages the Emscripten build for `aarch64-linux`.
- `mfsr/nix-wasm-x86` adds the `x86_64-linux` build with its own fixed-output source cache.
- `mfsr/web-embed` provides the browser comparison hooks.
- `mfsr/theme` contains the MFSR styling and font notices.

The integration branch uses upstream base `456d334`. The flake works around the native
post-build `strip` command in that base. Current upstream skips that command for Emscripten.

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
  - `hdrview_clear()` clears the display and deferred comparison and discards pending deliveries.
    The background loader retains in-flight jobs until they finish.
  - `hdrview_set_difference()` compares the last two `hdrview_loadfile()` submissions after their
    first images decode. The `should_select` input selects the current image when only one input
    requests it. Otherwise, the first submission is current and the second is the reference.

## Build / serve

```sh
nix build .#hdrview-web       # → ./result   (the web build)
# iterate faster: nix develop -c bash -c "cmake --build --preset emscripten"
```

From the dashboard checkout, run `nix build .#hdrview-web -o result-hdrview` to build the
locked integration revision, then `nix develop --command npm run hdrview` to serve it.
Vite proxies `/hdrview` to that server on port 8090. The dashboard pushes the selected pair
via `hdrview_loadfile` and calls the two hooks. Keep their signatures in sync with
`mfsr-eval-viz/src/lib/HdrView.svelte`.

The asynchronous pair selector can be checked with a host C++17 compiler.

```sh
c++ -std=c++17 -Isrc tests/browser_image_comparison.cpp -o /tmp/hdrview-pair-test
/tmp/hdrview-pair-test
```
