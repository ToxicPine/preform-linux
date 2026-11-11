# Updating upstream

1. Obtain the new ARM64 macOS DMG URL from Formlabs. Change
   `inputs.preform-macos.url` in `flake.nix`; run
   `nix flake update preform-macos`. Keep the old inputs available for
   comparison.
2. Inspect the bundle before adapting it: confirm Qt/QML resources and native
   desktop classes still exist, check Qt version and CPU architecture, and
   compare the extracted resource manifests and Qt contracts. A switch to
   another UI stack or incompatible native layouts needs investigation, not a
   version-only bump.
3. Pin the matching Linux server OCI digest and fixed-output hash in
   `nix/upstream-server.nix`. Compare SDK symbols, constructors, layouts and Qt
   contracts with the DMG; keep server and desktop versions aligned. Align Qt
   and bindings if required.
4. Build `.#upstream-ui` and `.#registry`. Compare old/new QML, assets and
   recovered contracts. Determine whether changes affect only engine data or
   also UI, state, signals, properties and ABI. Adapt `tools/vendor_spec.py`,
   `native-types.json`, narrow bridges and Zig controllers from evidence where
   useful; make resource patches apply without fuzz.
5. Keep extraction/disassembly notes outside this repository. Add focused
   behavior regressions for changed workflows, render the original affected
   panels, and exercise the full desktop. Passing contract extraction alone
   proves no behavioral parity.
6. Run `nix fmt`, `nix flake check`, native SDK/UI tests and AppImage smoke
   checks on x86_64 Linux. Verify Wayland/Ozone, update metadata and Flatpak's
   disabled updater. Update version metadata; release only after the changed
   workflows work.
