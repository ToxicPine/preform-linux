{
  lib,
  runCommand,
  _7zz,
  python,
  patch,
  qt6,
  preformMac,
  desktopContracts,
}:
let
  scripts = lib.fileset.toSource {
    root = ../tools;
    fileset = lib.fileset.unions [
      ../tools/cli.py
      ../tools/recover_qt.py
      ../tools/native_contracts.py
      ../tools/macho_contracts.py
      ../tools/extract_ui_assets.py
      ../tools/extract_onboarding.py
      ../tools/audit_ui.py
      ../tools/bundle_ui.py
      ../tools/extract_icon.py
    ];
  };
in
runCommand "preform-upstream-ui-3.64.2.665"
  {
    nativeBuildInputs = [
      _7zz
      python
      patch
      qt6.qtbase
    ];
  }
  ''
    7zz x ${preformMac} -oimage 'PreForm/PreForm.app/Contents/MacOS/PreForm' 'PreForm/PreForm.app/Contents/Resources/PreFormBlue.icns' > /dev/null
    export PYTHONPATH=${scripts}
    python ${scripts}/recover_qt.py image/PreForm/PreForm.app/Contents/MacOS/PreForm resources
    python ${scripts}/extract_ui_assets.py image/PreForm/PreForm.app/Contents/MacOS/PreForm resources/metadata/resin-droplet.svg
    python ${scripts}/extract_onboarding.py image/PreForm/PreForm.app/Contents/MacOS/PreForm resources/metadata/onboarding.json
    patch --directory=resources --strip=1 --fuzz=0 --batch --silent < ${../ui/patches/defer-debug-menu.patch}
    patch --directory=resources --strip=1 --fuzz=0 --batch --silent < ${../ui/patches/appimage-updater.patch}
    patch --directory=resources --strip=1 --fuzz=0 --batch --silent < ${../ui/patches/legacy-form-scene.patch}
    patch --directory=resources --strip=1 --fuzz=0 --batch --silent < ${../ui/patches/stl-import-commit.patch}
    patch --directory=resources --strip=1 --fuzz=0 --batch --silent < ${../ui/patches/printer-type-activation.patch}
    patch --directory=resources --strip=1 --fuzz=0 --batch --silent < ${../ui/patches/application-title.patch}
    patch --directory=resources --strip=1 --fuzz=0 --batch --silent < ${../ui/patches/support-label-transition.patch}
    patch --directory=resources --strip=1 --fuzz=0 --batch --silent < ${../ui/patches/optional-printer-info.patch}
    patch --directory=resources --strip=1 --fuzz=0 --batch --silent < ${../ui/patches/optional-one-click-action.patch}
    patch --directory=resources --strip=1 --fuzz=0 --batch --silent < ${../ui/patches/unused-support-settings-import.patch}
    patch --directory=resources --strip=1 --fuzz=0 --batch --silent < ${../ui/patches/manufacturing-url-future.patch}
    patch --directory=resources --strip=1 --fuzz=0 --batch --silent < ${../ui/patches/preferences-language-reset.patch}
    python ${scripts}/audit_ui.py resources audit.json
    mkdir -p "$out/share/preform-linux"
    python ${scripts}/bundle_ui.py resources resource.qrc --adapters ${../ui/adapters}
    ${qt6.qtbase}/libexec/rcc --binary resource.qrc -o "$out/share/preform-linux/upstream.rcc"
    cp ${desktopContracts} "$out/share/preform-linux/desktop-contracts.json"
    python ${scripts}/extract_icon.py image/PreForm/PreForm.app/Contents/Resources/PreFormBlue.icns "$out/share/preform-linux/icon.png"
    cp audit.json "$out/share/preform-linux/"
    cp resources/manifest.json "$out/share/preform-linux/upstream-manifest.json"
  ''
