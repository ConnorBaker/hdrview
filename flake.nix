{
  description = "HDRView — reproducible Emscripten (WebAssembly) web build (pure Nix + offline CPM)";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    flake-utils.url = "github:numtide/flake-utils";
  };

  outputs =
    { self, nixpkgs, flake-utils }:
    # Scope to the system we actually build on: the single fixed-output `cpmSourceCache` hash is
    # only VERIFIED on aarch64-linux. The captured set is plausibly OS-agnostic (it's source, and the
    # configure runs the OS-agnostic emscripten preset), but a single-hash FOD is exactly where a
    # cross-platform assumption bites — so don't claim Darwin/x86 support we haven't reproduced.
    flake-utils.lib.eachSystem [ "aarch64-linux" ] (
      system:
      let
        pkgs = import nixpkgs { inherit system; };

        emscripten = pkgs.emscripten;
        # nixpkgs lays the EMSDK toolchain under share/emscripten. HDRView's CMake preset references
        # `$env{EMSDK}/cmake/Modules/Platform/Emscripten.cmake`, which resolves under this dir.
        emsdk = "${emscripten}/share/emscripten";

        # ── Pure-emscripten environment shared by both the source-cache FOD and the build ──────────
        # emscripten needs a WRITABLE cache (the store copy is read-only). The standard nixpkgs
        # emscripten gotcha: copy the bundled cache to a writable tmp dir and point EM_CACHE at it.
        # emscripten resolves its config from $EMSDK/.emscripten (LLVM_ROOT / BINARYEN_ROOT / NODE_JS
        # are baked correctly by nixpkgs) and reads the cache location from $EM_CACHE. We copy the
        # bundled cache to a writable tmp dir — the store copy is read-only and emscripten populates
        # its sysroot/ports there on first use.
        emSetup = ''
          export EMSDK="${emsdk}"
          export EM_CACHE="$TMPDIR/em_cache"
          cp -r "${emscripten}/share/emscripten/cache" "$EM_CACHE"
          chmod -R u+w "$EM_CACHE"
          export PYTHONDONTWRITEBYTECODE=1
          export SOURCE_DATE_EPOCH=1
        '';

        # Native tools used at configure/build time.
        nativeTools = [
          emscripten
          pkgs.cmake
          pkgs.ninja
          pkgs.python3
          pkgs.nodejs
          pkgs.git
          pkgs.cacert
          pkgs.pkg-config
        ];

        # ── 1. The offline source cache (Fixed-Output Derivation) ─────────────────────────────────
        # Runs the emscripten configure WITH NETWORK so every CPMAddPackage + every plain
        # FetchContent_Declare (freetype/plutovg/openjph) downloads, then captures the populated
        # sources as ONE content-addressed output. The real build consumes this OFFLINE.
        #
        # Determinism: we strip .git and any timestamp-bearing metadata so the NAR hash is stable
        # across runs; CPM's git-clean check then just warns (non-fatal) and uses the cached source.
        cpmSourceCache = pkgs.stdenv.mkDerivation {
          pname = "hdrview-cpm-source-cache";
          version = "1.0";
          src = self;

          nativeBuildInputs = nativeTools;

          # FOD: network allowed, output fixed by content hash.
          outputHashMode = "recursive";
          outputHashAlgo = "sha256";
          outputHash = "sha256-PUlDugHZ+yOHIBQnPrLpsJD7vA5F5eK8rL4v8aEGf1k=";

          dontConfigure = true;
          dontBuild = true;
          dontFixup = true;

          installPhase = ''
            runHook preInstall

            ${emSetup}
            export HOME="$TMPDIR"
            export CPM_SOURCE_CACHE="$TMPDIR/cpm_cache"
            mkdir -p "$CPM_SOURCE_CACHE"

            # Capture plain (non-CPM) FetchContent sources here so we can redirect to them offline.
            export FETCHCONTENT_BASE_DIR="$TMPDIR/fc"
            mkdir -p "$FETCHCONTENT_BASE_DIR"

            cp -r "$src" "$TMPDIR/work"
            chmod -R u+w "$TMPDIR/work"
            cd "$TMPDIR/work"

            # ── Work around an UNREFERENCED-SHA git dep ─────────────────────────────────────────
            # Tom94/libtiff is pinned to a commit that is NOT reachable from any branch (a loose
            # object on GitHub). CMake's FetchContent git-clone does `clone <default-branch>` then
            # `checkout <sha>`, which fails ("unable to read tree"). A direct `git fetch <sha>`
            # retrieves it. We pre-clone it and hand it to CPM via FETCHCONTENT_SOURCE_DIR_TIFF,
            # which CPM honors (it copies the source into its cache and skips the broken clone).
            git clone --quiet https://github.com/Tom94/libtiff.git "$TMPDIR/tiff-src"
            git -C "$TMPDIR/tiff-src" fetch --quiet origin b6446af165a5a4177eb9a4f6834bb948d4f89d39
            git -C "$TMPDIR/tiff-src" checkout --quiet b6446af165a5a4177eb9a4f6834bb948d4f89d39

            # libjpeg-turbo is fetched at BUILD time via ExternalProject_Add (not configure, not CPM),
            # so the configure below won't pull it. Clone tag 3.1.0 now so we can serve it offline.
            git clone --quiet --branch 3.1.0 --depth 1 \
              https://github.com/libjpeg-turbo/libjpeg-turbo.git "$TMPDIR/libjpeg-turbo-src"

            # Configure with the stock emscripten preset (KEEP EXR/TIFF/RAW/WebP/PFM/QOI/JXL) — this
            # is what populates the CPM cache + the FetchContent sources we capture. JXL stays ON
            # because it bundles lcms2 (ICC); disabling it makes the build demand a system lcms2 that
            # does not exist for the wasm target. (No build here, so the host-`strip` POST_BUILD bug
            # that the build derivation patches is never reached.)
            emcmake cmake --preset emscripten \
              -DFETCHCONTENT_SOURCE_DIR_TIFF="$TMPDIR/tiff-src"

            # Fetch the one networked emscripten PORT the link needs: SDL2 (hello_imgui uses
            # -sUSE_SDL=2). The bundled cache lacks it and the offline build has no network. We grab
            # only the port SOURCE (via embuilder, which downloads + unpacks it) and capture that
            # below; everything else emcc needs (the -debug libc++ / libstandalonewasm-nocatch /
            # crt1.o variants) is COMPILED from the bundled sysroot with no download, so the offline
            # build warms those itself. (The full HDRView build that proves source-set completeness
            # is exercised by the offline build derivation, so we needn't repeat it here.)
            embuilder build sdl2

            # ── Assemble the deterministic output ───────────────────────────────────────────────
            mkdir -p "$out/cpm-cache" "$out/fc" "$out/em-ports"

            # (0) the SDL2 PORT SOURCE only (unpacked SDL + .emscripten_url marker). We deliberately do
            #     NOT capture the warmed sysroot/*.a: those archives embed the LLVM nix-store path in
            #     their debug info, so capturing them would make THIS FOD's content (and thus its hash)
            #     depend on the exact emscripten/LLVM store path — it would churn on every toolchain bump.
            #     (A recursive FOD *may* legally contain store refs — verified on this box; the issue is
            #     hash STABILITY, not legality.) The port source is plain text/code; the offline build
            #     pre-places it and compiles libSDL2.a itself.
            cp -r "$EM_CACHE/ports/." "$out/em-ports/"
            find "$out/em-ports" -maxdepth 1 -name '*.zip' -delete 2>/dev/null || true

            # (a) the CPM source cache (every CPMAddPackage source, by content-hash dir)
            cp -r "$CPM_SOURCE_CACHE/." "$out/cpm-cache/"

            # (b) the plain-FetchContent / ExternalProject sources. CPM does NOT copy a
            #     FETCHCONTENT_SOURCE_DIR dep into its cache (it uses it in-place), and the
            #     build-time ExternalProjects never touch the configure, so capture them here.
            cp -r "$TMPDIR/tiff-src" "$out/fc/tiff"
            cp -r "$TMPDIR/libjpeg-turbo-src" "$out/fc/libjpeg-turbo"
            for n in freetype plutovg openjph; do
              if [ -d "$TMPDIR/work/build/emscripten/_deps/$n-src" ]; then
                cp -r "$TMPDIR/work/build/emscripten/_deps/$n-src" "$out/fc/$n"
              fi
            done
            # plutosvg is fetched by hello_imgui via the low-level FetchContent_Populate with an
            # explicit SOURCE_DIR (build/.../plutosvg_source), not under _deps.
            if [ -d "$TMPDIR/work/build/emscripten/plutosvg_source" ]; then
              cp -r "$TMPDIR/work/build/emscripten/plutosvg_source" "$out/fc/plutosvg-svg"
            fi

            # ── Strip nondeterminism ────────────────────────────────────────────────────────────
            # Remove only the .git *directories* (the clone metadata: FETCH_HEAD / logs / index that
            # vary run-to-run and would break the fixed output hash). KEEP the submodule gitlink
            # *.git FILES (deterministic `gitdir:` text) — some deps (e.g. libjxl's third_party
            # CMakeLists) gate "use the bundled submodule" on `EXISTS <sub>/.git`, so deleting the
            # gitlink file would force a find_package on a lib that doesn't exist for wasm.
            chmod -R u+w "$out"
            find "$out" -name '.git' -type d -exec rm -rf {} + 2>/dev/null || true
            find "$out" \( -name '*.lock' -o -name 'cmake.lock' -o -name '*.hash' \) -delete 2>/dev/null || true

            runHook postInstall
          '';
        };

        # ── 2. The build derivation (OFFLINE) ─────────────────────────────────────────────────────
        hdrview-web = pkgs.stdenv.mkDerivation {
          pname = "hdrview-web";
          version = "1.0";
          src = self;

          nativeBuildInputs = nativeTools ++ [ pkgs.libpng ];

          configurePhase = ''
            runHook preConfigure

            # Writable emscripten cache (bundled copy) + the FOD-captured SDL2 PORT SOURCE pre-placed
            # so emcc builds libSDL2.a offline instead of trying to download it. The other system-lib
            # variants emcc needs are compiled from the bundled sysroot during this build — no network.
            export EMSDK="${emsdk}"
            export EM_CACHE="$TMPDIR/em_cache"
            cp -r "${emscripten}/share/emscripten/cache" "$EM_CACHE"
            chmod -R u+w "$EM_CACHE"
            mkdir -p "$EM_CACHE/ports"
            cp -r "${cpmSourceCache}/em-ports/." "$EM_CACHE/ports/"
            chmod -R u+w "$EM_CACHE/ports"
            export PYTHONDONTWRITEBYTECODE=1
            export SOURCE_DATE_EPOCH=1
            export HOME="$TMPDIR"

            # CPM writes lock/hash markers next to each cached source, so the cache must be WRITABLE.
            # The store copy is read-only — mirror it to a tmp dir (same gotcha as EM_CACHE).
            export CPM_SOURCE_CACHE="$TMPDIR/cpm_cache"
            cp -r "${cpmSourceCache}/cpm-cache" "$CPM_SOURCE_CACHE"
            chmod -R u+w "$CPM_SOURCE_CACHE"
            export CPM_USE_LOCAL_PACKAGES=OFF

            # Some FetchContent deps are MUTATED in their source dir during configure (OpenEXR creates
            # a symlink inside the openjph source; libtiff writes generated headers), so the override
            # targets must be WRITABLE. Mirror the captured sources to a tmp dir.
            FC="$TMPDIR/fc"
            cp -r "${cpmSourceCache}/fc" "$FC"
            chmod -R u+w "$FC"
            # Drop the stale openjph->common symlink the FOD's configure left behind; OpenEXR recreates it.
            rm -rf "$FC/openjph/src/core/openjph"

            # Two deps clone via low-level git that ignores the override vars and always re-fetches:
            #   • plutosvg (hello_imgui, FetchContent_Populate with a fixed SOURCE_DIR, tag v0.0.6)
            #   • libjpeg-turbo (HDRView ExternalProject_Add, BUILD-time clone, tag 3.1.0)
            # We satisfy both OFFLINE by turning the captured source into a local tagged git repo and
            # pointing git at it (url.<local>.insteadOf the github URL).
            export GIT_CONFIG_GLOBAL="$TMPDIR/.gitconfig"
            : > "$GIT_CONFIG_GLOBAL"
            seed_local_repo() {
              # $1 = source dir, $2 = git tag, $3 = upstream url to shadow
              git init -q "$1"
              git -C "$1" -c user.name=nix -c user.email=nix@nix add -A
              git -C "$1" -c user.name=nix -c user.email=nix@nix commit -q -m seed
              git -C "$1" tag "$2"
              {
                echo "[url \"$1\"]"
                echo "    insteadOf = $3"
              } >> "$GIT_CONFIG_GLOBAL"
            }
            seed_local_repo "$FC/plutosvg-svg"   v0.0.6 https://github.com/sammycage/plutosvg
            seed_local_repo "$FC/libjpeg-turbo"  3.1.0  https://github.com/libjpeg-turbo/libjpeg-turbo.git
            {
              echo "[protocol \"file\"]"
              echo "    allow = always"
              echo "[safe]"
              echo "    directory = *"
            } >> "$GIT_CONFIG_GLOBAL"

            cmakeFlags=(
              -DFETCHCONTENT_SOURCE_DIR_TIFF="$FC/tiff"
              -DFETCHCONTENT_SOURCE_DIR_FREETYPE="$FC/freetype"
              -DFETCHCONTENT_SOURCE_DIR_PLUTOVG="$FC/plutovg"
              -DFETCHCONTENT_SOURCE_DIR_OPENJPH="$FC/openjph"
            )

            cp -r "$src" "$TMPDIR/work"
            chmod -R u+w "$TMPDIR/work"
            cd "$TMPDIR/work"

            # Upstream bug for the emscripten-on-Linux target: a POST_BUILD `strip $<TARGET_FILE:HDRView>`
            # is gated only on `UNIX AND NOT DEBUG`, but under emscripten the target file is HDRView.html
            # (executable suffix .html/.js), which host `strip` rejects ("file format not recognized"),
            # failing the build AFTER the wasm is already linked. Exclude emscripten from that guard.
            substituteInPlace CMakeLists.txt \
              --replace 'if(UNIX AND NOT IS_MULTI AND NOT ''${U_CMAKE_BUILD_TYPE} MATCHES DEBUG)' \
                        'if(UNIX AND NOT EMSCRIPTEN AND NOT IS_MULTI AND NOT ''${U_CMAKE_BUILD_TYPE} MATCHES DEBUG)'

            emcmake cmake --preset emscripten "''${cmakeFlags[@]}"

            runHook postConfigure
          '';

          buildPhase = ''
            runHook preBuild
            # Re-assert env for the buildPhase. The libjpeg-turbo ExternalProject clones AND runs
            # `emcmake cmake` at BUILD time, so it needs the git URL redirect (GIT_CONFIG_GLOBAL) and
            # the emscripten env — stdenv does not reliably carry exports from configurePhase here.
            # The gitconfig + warmed cache already exist in $TMPDIR from configurePhase.
            export EMSDK="${emsdk}"
            export EM_CACHE="$TMPDIR/em_cache"
            export HOME="$TMPDIR"
            export GIT_CONFIG_GLOBAL="$TMPDIR/.gitconfig"
            export SOURCE_DATE_EPOCH=1
            cmake --build "$TMPDIR/work/build/emscripten" --parallel "''${NIX_BUILD_CORES:-1}"
            runHook postBuild
          '';

          installPhase = ''
            runHook preInstall

            cd "$TMPDIR/work/build/emscripten"
            cmake --install .

            mkdir -p "$out"
            cp -r deploy/. "$out/"
            # CI convention: the entry page is index.html (renamed from HDRView.html).
            if [ -f "$out/HDRView.html" ]; then
              mv "$out/HDRView.html" "$out/index.html"
            fi

            runHook postInstall
          '';

          dontFixup = true;
        };
      in
      {
        packages = {
          inherit hdrview-web cpmSourceCache;
          default = hdrview-web;
        };

        devShells.default = pkgs.mkShell {
          packages = with pkgs; [ emscripten cmake ninja python3 nodejs git pkg-config libpng ];
          shellHook = ''
            export EMSDK="${emsdk}"
            export EM_CACHE="$PWD/.emcache"
            mkdir -p "$EM_CACHE"
            echo "HDRView web-build shell · emscripten ${emscripten.version}"
            echo "  configure : emcmake cmake --preset emscripten"
            echo "  build     : cmake --build --preset emscripten"
            echo "  output    : build/emscripten/  (index.html + HDRView.js/.wasm/.data)"
          '';
        };
      }
    );
}
