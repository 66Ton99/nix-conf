{
  lib,
  buildPythonPackage,
  fetchPypi,
  setuptools,
  asn1,
  cbor2,
  cryptography,
  pyjwt,
  jeepney,
  pyqt6,
  setproctitle,
}:
buildPythonPackage rec {
  pname = "soft-fido2";
  version = "0.4.56";

  pyproject = true;

  src = fetchPypi {
    pname = "soft_fido2";
    inherit version;
    hash = "sha256-6MOdK6PM1qk73RiCVnGd+qlplzvYE38Ze4+yaQ/lQWU=";
  };

  patches = [ ./soft-fido2-touchid-only.patch ];

  # Upstream derives the version from a CI run number, which is absent from
  # its sdist and otherwise makes every package build identify itself as 0.4.0.
  postPatch = ''
    substituteInPlace setup.py \
      --replace-fail "version='0.4.%s' % os.environ.get('GITHUB_RUN_NUMBER', 0)" "version='${version}'"
  '';

  build-system = [ setuptools ];

  # jeepney provides the D-Bus client used by soft-fido2's fprintd integration.
  dependencies = [
    asn1
    cbor2
    cryptography
    pyjwt
    jeepney
    pyqt6
    setproctitle
  ];

  doCheck = false;

  meta = {
    description = "Software FIDO2/WebAuthn authenticator for Linux";
    homepage = "https://github.com/lachlan-ibm/soft-fido2";
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
  };
}
