# Dashboard integration

The dashboard pins [mfsr/integration](https://github.com/ConnorBaker/hdrview/tree/mfsr/integration).
The fork follows upstream HDRView at [0cb0560](https://github.com/wkjarosz/hdrview/commit/0cb05603e7b526d00e531fe4bc9a290170e7c02a).

| Topic | Changes |
|---|---|
| `mfsr/nix-wasm` | Package the Emscripten build, its source cache and the shader compiler. |
| `mfsr/web-embed` | Expose the browser hooks for comparing two images. |
| `mfsr/embed-ordered-comparison` | Match asynchronous image completions to the submitted pair. |
| `mfsr/wasm-large-images` | Allow WebAssembly memory growth for two native 8K EXRs. |
| `mfsr/theme` | Apply the dashboard palette and bundle the Space Grotesk and Space Mono fonts with their licenses. |

## Building and serving

Run `nix build .#hdrview-web` in the fork to build the viewer in `result/`.
The fixed-output derivation gathers CPM, FetchContent and SDL2 sources.
The locked GLFW port is a separate source download. Both configure steps
use the same source-built Sokol shader compiler. The web build runs offline.
The current browser checks use x86-64 Linux.

In the dashboard repository, run `nix build .#hdrview-web -o result-hdrview`
to build the locked integration revision, then `nix develop --command npm run hdrview`
to serve it. Vite proxies `/hdrview` to that server on port 8090.

## Comparing two images

The dashboard calls `hdrview_clear()`, submits a pair through `hdrview_loadfile`
and calls `hdrview_set_difference()`. Clearing the viewer discards pending
comparison state. Deferred selection follows submission order even if the
second file finishes first. A single explicit select request takes precedence.
Otherwise, the first submission is current and the second is the reference.
Keep the exported signatures in sync with `mfsr-eval-viz/src/lib/HdrView.svelte`.

Run the standalone ordering checks with a C++17 compiler.

```sh
c++ -std=c++17 -Isrc tests/browser_image_comparison.cpp -o /tmp/hdrview-pair-test
/tmp/hdrview-pair-test
```
