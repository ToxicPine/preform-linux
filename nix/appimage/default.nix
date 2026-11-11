# Adapted from pkgforge/nix-appimage (MIT; see LICENSE).
# The runtime's source revision is pinned by the nix-appimage flake input.
{
  lib,
  runCommand,
  closureInfo,
  squashfsTools,
  coreutils,
  shellcheck,
  zsync,
  python,
  runtime,
  bubblewrap,
}:
{
  package,
  program ? lib.getExe package,
  filename,
  updateInformation,
  downloadUrl,
  desktopFile,
  iconFile,
  desktopId,
}:
let
  scripts = lib.fileset.toSource {
    root = ../../tools;
    fileset = lib.fileset.unions [
      ../../tools/cli.py
      ../../tools/appimage_metadata.py
    ];
  };
  closure = closureInfo { rootPaths = [ package ]; };
in
runCommand filename
  {
    nativeBuildInputs = [
      squashfsTools
      coreutils
      shellcheck
      zsync
      python
    ];
    passthru = {
      inherit updateInformation downloadUrl package;
    };
  }
  ''
    shellcheck --shell=sh ${./AppRun}
    test -x ${lib.escapeShellArg program}
    python ${scripts}/appimage_metadata.py inject ${runtime} runtime ${lib.escapeShellArg updateInformation}
    mkdir -p "$out" appdir
    install -m755 ${./AppRun} appdir/AppRun
    install -m755 ${bubblewrap}/bin/bwrap appdir/bwrap
    install -m644 ${desktopFile} appdir/${lib.escapeShellArg desktopId}.desktop
    install -m644 ${iconFile} appdir/${lib.escapeShellArg desktopId}.png
    ln -s ${lib.escapeShellArg program} appdir/entrypoint
    ln -s ${lib.escapeShellArg desktopId}.png appdir/.DirIcon

    mapfile -t store_paths < ${closure}/store-paths
    image="$out"/${lib.escapeShellArg filename}
    unset SOURCE_DATE_EPOCH
    squashfs_args=(
      -offset "$(stat -c%s runtime)" -all-root -no-xattrs
      -mkfs-time 1 -all-time 1 -b 1M -comp zstd -Xcompression-level 15
      -processors "$NIX_BUILD_CORES" -no-progress -quiet
    )
    mksquashfs "''${store_paths[@]}" "$image" -no-strip -noappend "''${squashfs_args[@]}"
    mksquashfs appdir "$image" -no-recovery "''${squashfs_args[@]}"
    dd if=runtime of="$image" conv=notrunc status=none
    chmod 755 "$image"
    touch -d @1 "$image"
    zsyncmake -u ${lib.escapeShellArg downloadUrl} -o "$image.zsync" "$image"
    (cd "$out" && sha256sum ${lib.escapeShellArg filename} ${
      lib.escapeShellArg (filename + ".zsync")
    } > SHA256SUMS)
  ''
