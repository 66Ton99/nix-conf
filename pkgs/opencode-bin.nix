{
  lib,
  stdenv,
  fetchzip,
}:

let
  # Keep in step with /Applications/OpenCode.app: both share
  # ~/.local/share/opencode/opencode.db, and an older CLI breaks on the
  # newer app's schema (FOREIGN KEY errors on session_message).
  version = "2.4.4";
  sources = {
    aarch64-darwin = {
      url = "https://github.com/anomalyco/opencode/releases/download/v${version}/opencode-darwin-arm64.zip";
      hash = "sha256-I4tqdx6iakdd3jGy2INguPDg5BLWHf2b2JTpO+DS5Ig=";
    };
  };
  source = sources.${stdenv.hostPlatform.system} or (throw "opencode-bin is not packaged for ${stdenv.hostPlatform.system}");
in
stdenv.mkDerivation {
  pname = "opencode-bin";
  inherit version;

  src = fetchzip {
    inherit (source) url hash;
    stripRoot = false;
  };

  dontBuild = true;

  installPhase = ''
    runHook preInstall

    install -Dm755 opencode "$out/bin/opencode"

    runHook postInstall
  '';

  meta = {
    description = "AI coding agent, packaged from upstream prebuilt binary";
    homepage = "https://github.com/anomalyco/opencode";
    license = lib.licenses.mit;
    mainProgram = "opencode";
    platforms = builtins.attrNames sources;
  };
}
