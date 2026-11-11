{
  lib,
  runCommand,
  closureInfo,
  flatpak,
  python3,
  shellcheck,
  stdenv,
}:
{
  package,
  program ? lib.getExe package,
  desktopId,
  desktopFile,
  iconFile,
  metainfoFile,
  runtimeVersion ? "25.08",
  architecture ? stdenv.hostPlatform.parsed.cpu.name,
}:
let
  scripts = lib.fileset.toSource {
    root = ../../tools;
    fileset = lib.fileset.unions [
      ../../tools/cli.py
      ../../tools/relocate_flatpak.py
    ];
  };
  closure = closureInfo { rootPaths = [ package ]; };
  libraryDirectory = "${architecture}-linux-gnu";
  relocate = builtins.replaceStrings [ "/nix/store/" ] [ "/app/store/" ];
  metadata = builtins.toFile "flatpak-metadata" ''
    [Application]
    name=${desktopId}
    runtime=org.freedesktop.Platform/${architecture}/${runtimeVersion}
    command=preform-linux

    [Context]
    shared=network;ipc;
    sockets=wayland;fallback-x11;pulseaudio;
    devices=all;
    filesystems=home;

    [Environment]
    QT_QPA_PLATFORM=wayland;xcb
    __EGL_VENDOR_LIBRARY_DIRS=/usr/lib/${libraryDirectory}/GL/glvnd/egl_vendor.d:/usr/share/glvnd/egl_vendor.d

    [Session Bus Policy]
    org.freedesktop.Notifications=talk
  '';
in
assert lib.hasPrefix "/nix/store/" program;
runCommand "Morpfer-${package.version}-${architecture}.flatpak"
  {
    nativeBuildInputs = [
      flatpak
      python3
      shellcheck
    ];
    passthru = { inherit package runtimeVersion; };
  }
  ''
    shellcheck --shell=sh ${./launcher}
    export XDG_CACHE_HOME="$TMPDIR/cache"
    mkdir -p "$XDG_CACHE_HOME" build/files/store build/files/bin "$out"
    while IFS= read -r store_path; do
      cp -a --reflink=auto "$store_path" build/files/store/
    done < ${closure}/store-paths
    chmod -R u+w build/files/store
    python ${scripts}/relocate_flatpak.py build/files/store
    substitute ${./launcher} build/files/bin/preform-linux \
      --subst-var-by program ${lib.escapeShellArg (lib.escapeShellArg (relocate program))}
    chmod 755 build/files/bin/preform-linux
    install -Dm644 ${metadata} build/metadata
    install -Dm644 ${desktopFile} build/files/share/applications/${desktopId}.desktop
    install -Dm644 ${iconFile} build/files/share/icons/hicolor/512x512/apps/${desktopId}.png
    install -Dm644 ${metainfoFile} build/files/share/metainfo/${desktopId}.metainfo.xml
    mkdir build/export
    cp -a build/files/share build/export/
    flatpak build-export --disable-sandbox --timestamp=1 --arch=${architecture} repo build stable > export.log 2>&1 || {
      cat export.log >&2
      exit 1
    }
    flatpak build-bundle --arch=${architecture} \
      --runtime-repo=https://dl.flathub.org/repo/flathub.flatpakrepo \
      repo "$out/Morpfer-${package.version}-${architecture}.flatpak" ${desktopId} stable > bundle.log 2>&1 || {
      cat bundle.log >&2
      exit 1
    }
  ''
