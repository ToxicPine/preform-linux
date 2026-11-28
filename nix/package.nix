{
  lib,
  stdenv,
  buildPackages,
  zig,
  pkg-config,
  patchelf,
  python3,
  qt6,
  qtBuildTools ? qt6.qtbase,
  libglvnd,
  sentry-native,
  openssl,
  gmp,
  libusb1,
  libspnav,
  pipewire,
  appimageupdate,
  librsvg,
  src,
  libqt6zig,
  registry,
  native,
  upstreamUi,
  version ? "0.1.0-alpha.1",
  releaseRepository ? (import ./release.nix).repository,
  packageFormat ? "unbundled",
  updateBackend ? if packageFormat == "appimage" then "appimage" else "disabled",
}:
assert builtins.elem packageFormat [
  "unbundled"
  "appimage"
  "flatpak"
];
assert builtins.elem updateBackend [
  "disabled"
  "appimage"
];
assert packageFormat != "flatpak" || updateBackend == "disabled";
let
  canExecute = stdenv.buildPlatform.canExecute stdenv.hostPlatform;
  zigFlags = lib.escapeShellArgs [
    "-Doptimize=ReleaseSafe"
    "-Dtarget=x86_64-linux-gnu.${lib.versions.majorMinor stdenv.cc.libc.version}"
    "-Dqt-source=${libqt6zig}"
    "-Dregistry=${registry}/server_registry.zig"
    "-Dsentry-prefix=${sentry-native}"
  ];
  runtimeLibraries = [
    qt6.qtbase
    qt6.qtdeclarative
    qt6.qtwebengine
    qt6.qtmultimedia
    qt6.qt5compat
    qt6.qtsvg
    openssl
    gmp
    libusb1
    libspnav
    pipewire
    libglvnd
    sentry-native
  ];
in
stdenv.mkDerivation (
  {
    pname = "preform-linux";
    inherit version src;
    PREFORM_PACKAGE_FORMAT = packageFormat;
    PREFORM_UPDATE_BACKEND = updateBackend;
    PREFORM_VERSION = version;
    PREFORM_RELEASE_REPOSITORY = releaseRepository;
    PREFORM_MOC = "${qtBuildTools}/libexec/moc";
    nativeBuildInputs = [
      zig
      pkg-config
      patchelf
      python3
      librsvg
      qt6.wrapQtAppsHook
    ]
    ++ lib.optionals (!canExecute) [ buildPackages.qemu-user ];
    buildInputs = [
      libglvnd
      libspnav
      qt6.qtbase
      qt6.qtdeclarative
      qt6.qt5compat
      qt6.qtsvg
      qt6.qtscxml
      qt6.qtwebengine
      qt6.qtmultimedia
    ];
    buildPhase = ''
      runHook preBuild
      export ZIG_GLOBAL_CACHE_DIR=$TMPDIR/zig-global
      zig build ${zigFlags} --prefix "$out" -j$NIX_BUILD_CORES
      runHook postBuild
    '';
    doCheck = true;
    checkPhase = ''
      runHook preCheck
      # Tests run before install-time Qt wrapping supplies the QML import path.
      export QML_IMPORT_PATH=${qt6.qtdeclarative}/lib/qt-6/qml
      ${lib.optionalString (!canExecute) ''
        mkdir -p "$TMPDIR/libc-runtimes"
        ln -s ${stdenv.cc.libc} "$TMPDIR/libc-runtimes/x86_64-linux-gnu"
        export QEMU_LD_PREFIX=${stdenv.cc.libc}
      ''}
      zig build test-preset-store test-preset-edit test-preset-model-data ${zigFlags} ${lib.optionalString canExecute "-Dtest-interpreter=${stdenv.cc.bintools.dynamicLinker}"} -j$NIX_BUILD_CORES ${
        if canExecute then
          "-- --runner ${stdenv.cc.bintools.dynamicLinker}"
        else
          ''-fqemu --libc-runtimes "$TMPDIR/libc-runtimes" -- --runner ${buildPackages.qemu-user}/bin/qemu-x86_64''
      }
      runHook postCheck
    '';
    installPhase = ''
      runHook preInstall
      patchelf --set-interpreter ${stdenv.cc.bintools.dynamicLinker} "$out/bin/preform-linux"
      install -Dm644 ${upstreamUi}/share/preform-linux/upstream.rcc "$out/share/preform-linux/upstream.rcc"
      # The SDK resolves HOOPS beside the executable, independently of dlopen's
      # search path. Retain the pinned bundle's complete CAD runtime there.
      ln -s ${native}/lib/preform-upstream/hoops "$out/bin/hoops"
      install -Dm644 packaging/morpfer.svg "$out/share/icons/hicolor/scalable/apps/org.preformlinux.PreForm.svg"
      mkdir -p "$out/share/icons/hicolor/512x512/apps"
      rsvg-convert -w 512 -h 512 packaging/morpfer.svg -o "$out/share/icons/hicolor/512x512/apps/org.preformlinux.PreForm.png"
      install -Dm644 packaging/org.preformlinux.PreForm.desktop "$out/share/applications/org.preformlinux.PreForm.desktop"
      install -Dm644 packaging/org.preformlinux.PreForm.metainfo.xml "$out/share/metainfo/org.preformlinux.PreForm.metainfo.xml"
      runHook postInstall
    '';
    preFixup = ''
      qtWrapperArgs+=(--prefix LD_LIBRARY_PATH : "${lib.makeLibraryPath runtimeLibraries}")
      qtWrapperArgs+=(--add-flags "--resources $out/share/preform-linux/upstream.rcc --vendor-library ${native}/lib/preform-upstream/LibPreForm.so")
    '';
    passthru = { inherit packageFormat updateBackend; };
    meta = {
      description = "Linux adaptation of the PreForm desktop interface";
      platforms = [ "x86_64-linux" ];
      mainProgram = "preform-linux";
    };
  }
  // lib.optionalAttrs (updateBackend == "appimage") {
    PREFORM_APPIMAGE_UPDATE_TOOL = lib.getExe appimageupdate;
  }
)
