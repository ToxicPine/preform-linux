# Identical Replica of PreForm for Linux

Morpfer is a 1-to-1 Linux port of the macOS PreForm application, with identical
appearance and behavior. It combines GUI components and assets extracted from
the official macOS release with the native Linux engine libraries shipped in
Formlabs' official
[PreForm Server](https://developer.formlabs.com/guides/preform-server-docker/).

With Nix flakes on x86_64 Linux:

```sh
nix build .#appimage
./result/Morpfer-*.AppImage
```

If you don't have Nix installed, build with the bundled Nixie launcher:

```sh
./bin/nix build .#appimage
./result/Morpfer-*.AppImage
```

We chose the name Morpfer instead of "PreForm for Linux" to avoid implying that
this is an official Formlabs product or attributing issues with this port to
Formlabs.

## Updates

This repository contains code that extracts Formlab's proprietary code and
assets from their official PreForm macOS application, but does not itself
contain Formlabs' code and assets. The MIT license covers our code, not their
material. Anyone choosing to publish an AppImage that bundles Formlabs' material
must assess the PreForm EULA and obtain any necessary rights themselves.

We cannot publish builds that bundle Formlabs' material, so the only path to
convenient built-in auto-updates is to maintain your own release fork and
publish AppImages from it, subject to the rights described above.

In your fork, set `repository` in `nix/release.nix` to your GitHub `owner/repo`,
enable GitHub Actions, and set the Actions variable `PUBLISH_APPIMAGES=true`.
Build your first AppImage locally with that repository setting so its updater
points to your fork. For subsequent updates, sync upstream changes and push a
`v<package-version>` tag; the workflow builds and publishes the new AppImage and
its `.zsync` sidecar. Your installed AppImage then gets updates from your fork's
public GitHub releases. Private releases require authentication that the updater
doesn't supply. Flatpak builds disable this updater.
