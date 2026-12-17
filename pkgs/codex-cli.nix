{
  lib,
  stdenvNoCC,
  fetchurl,
  gnutar,
  gzip,
}:
stdenvNoCC.mkDerivation rec {
  pname = "codex";
  version = "0.178.0";

  src = fetchurl {
    url = "https://github.com/openai/codex/releases/download/rust-v${version}/codex-package-x86_64-unknown-linux-musl.tar.gz";
    hash = "sha256-STYm1hi6SGyTItJz9HXSirVdRTAcSCfxSLcCo5N3qE0=";
  };

  nativeBuildInputs = [ gnutar gzip ];
  dontUnpack = true;
  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall
    mkdir -p "$out"
    tar -xzf "$src" -C "$out"
    runHook postInstall
  '';

  meta = {
    description = "OpenAI Codex command-line agent";
    homepage = "https://github.com/openai/codex";
    license = lib.licenses.asl20;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = [ "x86_64-linux" ];
    mainProgram = "codex";
  };
}
