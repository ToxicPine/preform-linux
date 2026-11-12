{
  description = "Morpfer: recovered upstream QML, Zig/Qt native adapters, and official server";
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/3ec636362e1816bc2f0888fa0fa2c69f1bc9e504";
  inputs.treefmt-nix = {
    url = "github:numtide/treefmt-nix";
    inputs.nixpkgs.follows = "nixpkgs";
  };
  inputs.preform-macos = {
    type = "file";
    url = "https://downloads.formlabs.com/PreForm/Release/3.64.2/PreForm_mac-arm64_3.64.2_release_releaser_665_161434.dmg";
    flake = false;
  };
  inputs.qt-nixpkgs.url = "github:NixOS/nixpkgs/b2a8dd2e5543c2dab0a8f20742eb93ebf94a2759";
  inputs.libqt6zig = {
    url = "github:rcalixte/libqt6zig/76fbd35d3b4d67721e5ca5cd323c06cd83afeaad";
    flake = false;
  };
  inputs.nix-appimage = {
    url = "github:pkgforge/nix-appimage/b6e7dfce75e9c37a3cc64af79ea4fa203f0192d9";
    flake = false;
  };
  outputs =
    {
      self,
      nixpkgs,
      qt-nixpkgs,
      libqt6zig,
      preform-macos,
      treefmt-nix,
      nix-appimage,
    }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      each = nixpkgs.lib.genAttrs systems;
      pkgsFor = system: import nixpkgs { inherit system; };
      qtPkgsFor = system: import qt-nixpkgs { inherit system; };
      qtFor = system: (qtPkgsFor system).qt6;
      desktopFor =
        system: arguments:
        let
          build = qtPkgsFor system;
          target = qtPkgsFor "x86_64-linux";
          cross = system != "x86_64-linux";
          toolchain =
            if cross then
              import qt-nixpkgs {
                localSystem = system;
                crossSystem = "x86_64-linux";
              }
            else
              target;
          qt =
            target.qt6
            // target.lib.optionalAttrs cross {
              wrapQtAppsHook = toolchain.qt6.wrapQtAppsHook.override {
                inherit (target.qt6) qtbase qtwayland;
                makeBinaryWrapper = toolchain.makeBinaryWrapper.override { cc = toolchain.stdenv.cc; };
              };
            };
        in
        target.callPackage ./nix/package.nix (
          {
            inherit (toolchain) stdenv;
            buildPackages = build;
            inherit (build) python3 librsvg patchelf;
            pkg-config = toolchain.buildPackages.pkg-config;
            qt6 = qt;
            qtBuildTools = build.qt6.qtbase;
            zig = (pkgsFor system).zig_0_16;
          }
          // arguments
        );
      libqt6zigFor =
        system:
        (pkgsFor system).applyPatches {
          name = "libqt6zig-qml-lifecycle";
          src = libqt6zig;
          patches = [ ./nix/libqt6zig-qml-lifecycle.patch ];
        };
      formattingFor =
        system:
        let
          pkgs = pkgsFor system;
        in
        treefmt-nix.lib.evalModule pkgs {
          projectRootFile = "flake.nix";
          programs.nixfmt.enable = true;
          programs.ruff-format.enable = true;
          programs.clang-format.enable = true;
          programs.zig = {
            enable = true;
            package = pkgs.zig_0_16;
          };
        };
      pythonFor =
        pkgs:
        pkgs.python3.withPackages (ps: [
          ps.capstone
          ps.pyelftools
          ps.zstandard
          ps.pyyaml
          ps.dbus-next
        ]);
      testSessionFor =
        pkgs:
        pkgs.writeShellApplication {
          name = "morpfer-test-session";
          text = ''
            exec ${pkgs.dbus}/bin/dbus-run-session \
              --dbus-daemon=${pkgs.dbus}/bin/dbus-daemon \
              --config-file=${pkgs.dbus}/share/dbus-1/session.conf -- "$@"
          '';
        };
      appimageFor =
        system: targetSystem:
        let
          pkgs = pkgsFor system;
          runtimePkgs =
            if system == targetSystem then
              pkgs
            else
              import qt-nixpkgs {
                localSystem = system;
                crossSystem = targetSystem;
              };
        in
        pkgs.callPackage ./nix/appimage {
          python = pythonFor pkgs;
          runtime = runtimePkgs.pkgsStatic.callPackage "${nix-appimage}/runtimes/appimage-type2-runtime" { };
          bubblewrap = runtimePkgs.pkgsStatic.bubblewrap;
        };
    in
    {
      formatter = each (system: (formattingFor system).config.build.wrapper);
      lib = each (system: {
        mkAppImage = appimageFor system system;
        mkFlatpak = (pkgsFor system).callPackage ./nix/flatpak { };
      });
      packages = each (
        system:
        let
          pkgs = pkgsFor system;
          python = pythonFor pkgs;
          qt = qtFor system;
          source = pkgs.nix-gitignore.gitignoreSource [ ] ./.;
        in
        rec {
          appimage-checks = pkgs.linkFarm "morpfer-appimage-checks" (
            pkgs.lib.mapAttrsToList (name: path: { inherit name path; }) (
              pkgs.lib.filterAttrs (name: _: !pkgs.lib.hasPrefix "flatpak-" name) self.checks.${system}
            )
          );
          native = pkgs.callPackage ./nix/upstream-server.nix { inherit python; };
          registry = pkgs.callPackage ./nix/registry.nix {
            inherit python native;
            desktopContracts = desktop-contracts;
          };
          desktop-contracts = pkgs.callPackage ./nix/desktop-contracts.nix {
            inherit python;
            preformMac = preform-macos;
          };
          upstream-ui = pkgs.callPackage ./nix/upstream-ui.nix {
            inherit python;
            qt6 = qt;
            preformMac = preform-macos;
            desktopContracts = desktop-contracts;
          };
          default = desktopFor system {
            inherit registry native;
            libqt6zig = libqt6zigFor system;
            src = source;
            upstreamUi = upstream-ui;
          };
          flatpak-app = default.override { packageFormat = "flatpak"; };
          flatpak = self.lib.${system}.mkFlatpak {
            package = flatpak-app;
            architecture = "x86_64";
            desktopId = "org.preformlinux.PreForm";
            desktopFile = "${flatpak-app}/share/applications/org.preformlinux.PreForm.desktop";
            iconFile = "${flatpak-app}/share/icons/hicolor/512x512/apps/org.preformlinux.PreForm.png";
            metainfoFile = "${flatpak-app}/share/metainfo/org.preformlinux.PreForm.metainfo.xml";
          };
        }
        // (
          let
            releaseRepository = (import ./nix/release.nix).repository;
            releaseParts = pkgs.lib.splitString "/" releaseRepository;
            desktop = self.packages.${system}.default.override { packageFormat = "appimage"; };
            filename = "Morpfer-${desktop.version}-x86_64.AppImage";
          in
          {
            appimage = appimageFor system "x86_64-linux" {
              package = desktop;
              inherit filename;
              updateInformation = "gh-releases-zsync|${builtins.elemAt releaseParts 0}|${builtins.elemAt releaseParts 1}|latest|Morpfer-*-x86_64.AppImage.zsync";
              downloadUrl = "https://github.com/${releaseRepository}/releases/download/v${desktop.version}/${filename}";
              desktopFile = "${desktop}/share/applications/org.preformlinux.PreForm.desktop";
              iconFile = "${desktop}/share/icons/hicolor/512x512/apps/org.preformlinux.PreForm.png";
              desktopId = "org.preformlinux.PreForm";
            };
          }
        )
      );
      checks = each (
        system:
        let
          pkgs = pkgsFor system;
          qt = qtFor system;
          python = pythonFor pkgs;
        in
        {
          formatting = (formattingFor system).config.build.check self;
          ui-assets = pkgs.runCommand "preform-ui-assets-check" { nativeBuildInputs = [ python ]; } ''
            export PYTHONDONTWRITEBYTECODE=1
            cd ${self}
            python -m tests.ui_assets
            touch "$out"
          '';
          flatpak-relocation =
            pkgs.runCommand "morpfer-flatpak-relocation-check" { nativeBuildInputs = [ python ]; }
              ''
                export PYTHONDONTWRITEBYTECODE=1
                cd ${self}
                python -m tests.flatpak --elf ${pkgs.coreutils}/bin/true
                touch "$out"
              '';
          material-cost =
            pkgs.runCommand "preform-material-cost-check"
              {
                nativeBuildInputs = [
                  pkgs.zig_0_16
                  python
                ];
                source = pkgs.lib.fileset.toSource {
                  root = ./.;
                  fileset = pkgs.lib.fileset.unions [
                    ./src/materials/cost.zig
                    ./tests/material_cost
                    ./tests/support/__init__.py
                  ];
                };
              }
              ''
                export ZIG_GLOBAL_CACHE_DIR=$TMPDIR/zig-global
                export PYTHONDONTWRITEBYTECODE=1
                cd "$source"
                python -m tests.material_cost
                touch "$out"
              '';
          release-workflow =
            pkgs.runCommand "preform-release-workflow-check"
              {
                nativeBuildInputs = [
                  pkgs.actionlint
                  pkgs.shellcheck
                ];
              }
              ''
                actionlint -oneline ${./.github/workflows/release.yml}
                touch "$out"
              '';
          appimage-launcher =
            pkgs.runCommand "preform-appimage-launcher-check"
              {
                nativeBuildInputs = [
                  pkgs.shellcheck
                  python
                ];
              }
              ''
                shellcheck --shell=sh ${./nix/appimage/AppRun}
                python ${./tests/appimage/launcher.py} ${./nix/appimage/AppRun} --shell ${pkgs.runtimeShell}
                touch "$out"
              '';
          flatpak-launcher =
            pkgs.runCommand "morpfer-flatpak-launcher-check"
              {
                nativeBuildInputs = [
                  pkgs.shellcheck
                  python
                ];
              }
              ''
                shellcheck --shell=sh ${./nix/flatpak/launcher}
                python ${./tests/flatpak/launcher.py} ${./nix/flatpak/launcher} --shell ${pkgs.runtimeShell}
                touch "$out"
              '';
          relaunch =
            pkgs.runCommand "morpfer-relaunch-check"
              {
                nativeBuildInputs = [
                  pkgs.zig_0_16
                  python
                ];
                source = pkgs.lib.fileset.toSource {
                  root = ./.;
                  fileset = pkgs.lib.fileset.unions [
                    ./src/app/relaunch.zig
                    ./tests/relaunch
                    ./tests/support/__init__.py
                  ];
                };
              }
              ''
                export ZIG_GLOBAL_CACHE_DIR=$TMPDIR/zig-global
                export PYTHONDONTWRITEBYTECODE=1
                cd "$source"
                python -m tests.relaunch
                touch "$out"
              '';
          qt-abi = (qtPkgsFor system).stdenv.mkDerivation {
            name = "preform-qt-abi-check";
            dontWrapQtApps = true;
            dontUnpack = true;
            nativeBuildInputs = [ pkgs.pkg-config ];
            buildInputs = [
              qt.qtbase
              qt.qtdeclarative
            ];
            buildPhase = ''
              g++ ${./tests/qt_abi/main.cpp} $(pkg-config --cflags --libs Qt6Qml) -o check
              ./check
            '';
            installPhase = "touch $out";
          };
          print-time = (qtPkgsFor system).stdenv.mkDerivation {
            name = "preform-print-time-check";
            dontWrapQtApps = true;
            dontUnpack = true;
            nativeBuildInputs = [ pkgs.pkg-config ];
            buildInputs = [
              qt.qtbase
              qt.qtdeclarative
            ];
            buildPhase = ''
              g++ -std=c++17 -Wall -Wextra -Werror -fPIC -I${./src} \
                ${./tests/print_time/main.cpp} ${./src/print_time/estimate.cpp} \
                $(pkg-config --cflags --libs Qt6Qml Qt6Concurrent) -o check
              ./check
            '';
            installPhase = "touch $out";
          };
          json-abi = (qtPkgsFor system).stdenv.mkDerivation {
            name = "preform-json-abi-check";
            dontWrapQtApps = true;
            dontUnpack = true;
            nativeBuildInputs = [ pkgs.pkg-config ];
            buildInputs = [ qt.qtbase ];
            buildPhase = ''
              g++ -std=c++17 -Wall -Wextra -Werror -fPIC -I${./src} -I${./tests/json_abi} \
                ${./tests/json_abi/main.cpp} ${./src/native/json_validator.cpp} \
                $(pkg-config --cflags --libs Qt6Core) -o check
              ./check
            '';
            installPhase = "touch $out";
          };
          import-sources =
            pkgs.runCommand "morpfer-import-sources-check"
              {
                nativeBuildInputs = [
                  python
                  pkgs.gcc
                ];
              }
              ''
                cd ${self}
                python -m tests.import_sources
                touch "$out"
              '';
          import-behavior =
            pkgs.runCommand "morpfer-import-behavior-check"
              {
                nativeBuildInputs = [
                  python
                  pkgs.zig_0_16
                ];
              }
              ''
                export ZIG_GLOBAL_CACHE_DIR=$TMPDIR/zig-global
                cd ${self}
                python -m tests.import_behavior
                touch "$out"
              '';
          print-time-state =
            pkgs.runCommand "preform-print-time-state-check"
              {
                nativeBuildInputs = [ pkgs.zig_0_16 ];
              }
              ''
                export ZIG_GLOBAL_CACHE_DIR=$TMPDIR/zig-global
                zig test ${./src/print_time/state.zig}
                touch "$out"
              '';
          consent-state =
            pkgs.runCommand "preform-consent-state-check"
              {
                nativeBuildInputs = [ pkgs.zig_0_16 ];
              }
              ''
                export ZIG_GLOBAL_CACHE_DIR=$TMPDIR/zig-global
                zig test ${./src/consent/state.zig}
                touch "$out"
              '';
          tool-diagnostics = pkgs.runCommand "morpfer-tool-diagnostics" { nativeBuildInputs = [ python ]; } ''
            cp -r ${./tools} tools
            cp -r ${./tests} tests
            mkdir -p nix/flatpak
            cp ${./nix/flatpak/relocate.py} nix/flatpak/relocate.py
            python -m tests.tool_diagnostics
            touch "$out"
          '';
          python-lint = pkgs.runCommand "preform-python-lint" { nativeBuildInputs = [ pkgs.ruff ]; } ''
            cp ${./pyproject.toml} pyproject.toml
            ruff check --no-cache --config pyproject.toml ${./tools} ${./tests} ${./nix}
            touch "$out"
          '';
          python-types =
            pkgs.runCommand "preform-python-types"
              {
                nativeBuildInputs = [
                  python
                  pkgs.ty
                ];
              }
              ''
                cp ${./pyproject.toml} pyproject.toml
                cp -r ${./tools} tools
                cp -r ${./tests} tests
                cp -r ${./nix} nix
                ty check --quiet --python ${python}/bin/python --output-format concise
                touch "$out"
              '';
        }
      );
      devShells = each (
        system:
        let
          pkgs = pkgsFor system;
          qt = qtFor system;
        in
        {
          appimage-ci = pkgs.mkShellNoCC {
            packages = [
              (pythonFor pkgs)
              (testSessionFor pkgs)
              pkgs.gh
              pkgs.util-linux
              pkgs.weston
            ];
            PREFORM_TEST_MESA = "${(qtPkgsFor system).mesa}";
            FONTCONFIG_FILE = pkgs.makeFontsConf {
              fontDirectories = [ pkgs.dejavu_fonts ];
            };
          };
          default = pkgs.mkShell {
            packages = [
              pkgs.zig_0_16
              pkgs.pkg-config
              pkgs.gcc
              pkgs.ruff
              pkgs.ty
              pkgs.watchexec
              pkgs.zsync
              (qtPkgsFor system).appimageupdate
              (formattingFor system).config.build.wrapper
              (pythonFor pkgs)
              pkgs.shellcheck
              pkgs.flatpak-builder
              pkgs.flatpak
              pkgs.dbus
              (testSessionFor pkgs)
              pkgs.weston
              pkgs.desktop-file-utils
              pkgs.appstream
              pkgs._7zz
              pkgs.skopeo
              pkgs.qemu-user
              pkgs.proot
              pkgs.xorg-server
            ];
            buildInputs = [
              (qtPkgsFor system).libglvnd
              (qtPkgsFor system).libspnav
              qt.qtbase
              qt.qtdeclarative
              qt.qt5compat
              qt.qtsvg
              qt.qtscxml
              qt.qtwebengine
              qt.qtmultimedia
            ];
            LIBQT6ZIG_SOURCE = libqt6zigFor system;
            LOCALE_ARCHIVE = "${pkgs.glibcLocales}/lib/locale/locale-archive";
            PREFORM_RELEASE_REPOSITORY = (import ./nix/release.nix).repository;
            SENTRY_PREFIX = (qtPkgsFor system).sentry-native;
            PREFORM_REGISTRY = "${self.packages.${system}.registry}/server_registry.zig";
            PREFORM_MOC = "${qt.qtbase}/libexec/moc";
            PREFORM_TEST_MESA = "${(qtPkgsFor system).mesa}";
            PREFORM_RCC = "${qt.qtbase}/libexec/rcc";
            QML_IMPORT_PATH = "${qt.qtdeclarative}/lib/qt-6/qml:${qt.qt5compat}/lib/qt-6/qml:${qt.qtscxml}/lib/qt-6/qml:${qt.qtwebengine}/lib/qt-6/qml";
            QT_QPA_PLATFORM_PLUGIN_PATH = "${qt.qtbase}/lib/qt-6/plugins/platforms";
          };
        }
      );
    };
}
