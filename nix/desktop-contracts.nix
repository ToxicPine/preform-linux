{
  lib,
  runCommand,
  _7zz,
  python,
  preformMac,
}:
let
  scripts = lib.fileset.toSource {
    root = ../tools;
    fileset = lib.fileset.unions [
      ../tools/cli.py
      ../tools/macho_contracts.py
      ../tools/native_contracts.py
      ../tools/recover_qt.py
    ];
  };
in
runCommand "preform-desktop-contracts-3.64.2.665"
  {
    nativeBuildInputs = [
      _7zz
      python
    ];
  }
  ''
    7zz x ${preformMac} -oimage 'PreForm/PreForm.app/Contents/MacOS/PreForm' > /dev/null
    export PYTHONPATH=${scripts}
    python ${scripts}/macho_contracts.py image/PreForm/PreForm.app/Contents/MacOS/PreForm "$out"
  ''
