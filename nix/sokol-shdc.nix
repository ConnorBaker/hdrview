{
  pkgs,
  zigTool ? pkgs.zig,
  source ? pkgs.fetchFromGitHub {
    owner = "floooh";
    repo = "sokol-tools";
    rev = "55c313a2bb91756e9d2b5856db5d6dce72b0b8c3";
    hash = "sha256-X54oJAVUX8mM/U69NzH8YXNpkGhn6kp23uOOYhpYTjw=";
    fetchSubmodules = true;
  },
}:
let
  inherit (pkgs.stdenv) hostPlatform;
  target = if hostPlatform.isx86_64 then "x86_64-linux-musl" else "aarch64-linux-musl";
in
assert hostPlatform.isLinux && (hostPlatform.isx86_64 || hostPlatform.isAarch64);
pkgs.stdenv.mkDerivation {
  pname = "sokol-shdc-from-source";
  version = "2026-07-11";
  src = source;
  nativeBuildInputs = [ zigTool ];
  dontConfigure = true;

  postPatch = ''
    substituteInPlace build.zig \
      --replace-fail '    _ = buildDll(b, target, optimize, "", lib);' "" \
      --replace-fail '    b.installArtifact(lib);' ""
  '';

  buildPhase = ''
    runHook preBuild
    export HOME="$TMPDIR"
    export ZIG_GLOBAL_CACHE_DIR="$TMPDIR/zig-global"
    export ZIG_LOCAL_CACHE_DIR="$TMPDIR/zig-local"
    zig build -j"$NIX_BUILD_CORES" -Dtarget=${target} -Dcpu=baseline -Doptimize=ReleaseFast --prefix "$TMPDIR/install"
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    install -Dm755 "$TMPDIR/install/bin/sokol-shdc" "$out/bin/sokol-shdc"
    "$out/bin/sokol-shdc" --help > /dev/null
    runHook postInstall
  '';
}
