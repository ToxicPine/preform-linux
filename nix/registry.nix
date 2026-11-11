{
  lib,
  runCommand,
  python,
  binutils,
  native,
  desktopContracts,
}:
let
  scripts = lib.fileset.toSource {
    root = ../tools;
    fileset = lib.fileset.unions [
      ../tools/cli.py
      ../tools/native_contracts.py
      ../tools/generate_registry.py
      ../tools/vendor_spec.py
      ../tools/commands_spec.py
    ];
  };
in
runCommand "preform-native-registry-3.64.2.665"
  {
    nativeBuildInputs = [
      python
      binutils
    ];
  }
  ''
    mkdir -p "$out"
    export PYTHONPATH=${scripts}
    python ${scripts}/native_contracts.py ${native}/lib/preform-upstream/PreFormServer contracts.json
    python ${scripts}/generate_registry.py \
      ${native}/lib/preform-upstream/PreFormServer \
      ${native}/lib/preform-upstream/LibPreForm.so \
      contracts.json ${../native-types.json} "$out/server_registry.zig" \
      --desktop-contracts ${desktopContracts}
  ''
