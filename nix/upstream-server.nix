{
  lib,
  stdenvNoCC,
  skopeo,
  cacert,
  runCommand,
  python,
  gnutar,
}:
let
  scripts = lib.fileset.toSource {
    root = ../tools;
    fileset = lib.fileset.unions [
      ../tools/cli.py
      ../tools/unpack_server.py
      ../tools/make_loadable.py
    ];
  };
  # Nix has no OCI flake fetcher. Treat the immutable image as a fixed-output
  # source input, verifying both the publisher's digest and the complete NAR.
  image = stdenvNoCC.mkDerivation {
    name = "preform-server-oci-3.64.2.665";
    dontUnpack = true;
    nativeBuildInputs = [
      skopeo
      cacert
    ];
    SSL_CERT_FILE = "${cacert}/etc/ssl/certs/ca-bundle.crt";
    outputHashMode = "recursive";
    outputHashAlgo = "sha256";
    outputHash = "THkg/UtOrbKycObYtVB5pB9C6iNtQUkb8ATegVUB4fk=";
    installPhase = ''
      skopeo --insecure-policy --override-arch amd64 copy \
        docker://docker.io/formlabs/preform-server@sha256:e4e9756b6bb1e260a8493bb3047f4eacd7f8c28895c92bfd0a5b90a30adaa071 \
        "dir:$out"
    '';
  };
in
runCommand "preform-native-3.64.2.665"
  {
    nativeBuildInputs = [
      python
      gnutar
    ];
    passthru = {
      inherit image;
      version = "3.64.2.665";
      qtVersion = "6.11.1";
    };
  }
  ''
    mkdir -p "$out/lib/preform-upstream"
    python ${scripts}/unpack_server.py ${image} "$out/lib/preform-upstream"
    python ${scripts}/make_loadable.py "$out/lib/preform-upstream/PreFormServer" "$out/lib/preform-upstream/LibPreForm.so"
  ''
