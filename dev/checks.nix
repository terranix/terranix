{ self
, inputs
, ...
}:
{
  perSystem =
    { pkgs
    , system
    , ...
    }:
    {
      checks =
        let
          mockTerraformConfiguration = pkgs.writeText "config.tf.json" "{}";

          mkMockTfPackage = name: pkgs.writeShellApplication
            {
              inherit name;
              text = ''echo "mock ${name} $*"'';
            } // { meta.mainProgram = name; };

          mockTerraform = mkMockTfPackage "mock-terraform";

          mockValidationTerraform = pkgs.writeShellScriptBin "mock-validation-terraform" ''
            set -eu
            if ! [ -f config.tf.json ]; then
              echo "mock-validation-terraform: config.tf.json missing in $PWD" >&2
              exit 1
            fi
            case "''${1-}" in
              init)
                if [ "''${2-}" != "-backend=false" ]; then
                  echo "mock-validation-terraform: expected 'init -backend=false', got: $*" >&2
                  exit 1
                fi
                ;;
              validate)
                ;;
              *)
                echo "mock-validation-terraform: unexpected invocation: $*" >&2
                exit 1
                ;;
            esac
            printf '%s cwd=%s config=present\n' "$1" "$(basename "$PWD")" >> "$out"
          '' // { meta.mainProgram = "mock-validation-terraform"; };

          evalValidationChecks = configurations:
            (inputs.flake-parts.lib.evalFlakeModule {
              inherit inputs;
              inherit self;
            } {
              systems = [ system ];
              imports = [
                (inputs.flake-parts.lib.importApply ../flake-module.nix { terranix = self; })
                {
                  perSystem = {
                    terranix.terranixConfigurations = configurations;
                  };
                }
              ];
            }).config.processedFlake.checks.${system};

          validationChecks = evalValidationChecks {
            hooks = {
              workdir = "hooks-workdir";
              terraformWrapper = {
                package = mockValidationTerraform;
                prefixText = "echo prefixText ran >&2; exit 1";
                suffixText = "echo suffixText ran >&2; exit 1";
              };
            };
            workdir = {
              workdir = "validation-workdir";
              terraformWrapper.package = mockValidationTerraform;
            };
          };

          legacyWrapper = import ../core/terraform-invocs.nix;

          assertScriptContains = checkName: script: expected:
            pkgs.runCommand checkName { } ''
              scriptText=$(cat ${script}/bin/*)
              for pattern in ${builtins.concatStringsSep " " (map (s: "'${s}'") expected)}; do
                if ! echo "$scriptText" | grep -qF "$pattern"; then
                  echo "FAIL: expected '$pattern' in script"
                  echo "Script contents:"
                  echo "$scriptText"
                  exit 1
                fi
              done
              echo "PASS: ${checkName}" > $out
            '';
        in
        {
          legacy-wrapper-raw-package =
            let
              result = legacyWrapper {
                inherit pkgs;
                terraformConfiguration = mockTerraformConfiguration;
                terraformWrapper = mockTerraform;
              };
            in
            assertScriptContains "legacy-wrapper-raw-package" result.scripts.apply [
              "mock-terraform init"
              "mock-terraform apply"
            ];

          legacy-wrapper-attrset =
            let
              result = legacyWrapper {
                inherit pkgs;
                terraformConfiguration = mockTerraformConfiguration;
                terraformWrapper = {
                  package = mockTerraform;
                  prefixText = "echo test-prefix";
                  suffixText = "echo test-suffix";
                };
              };
            in
            assertScriptContains "legacy-wrapper-attrset" result.scripts.apply [
              "mock-terraform init"
              "mock-terraform apply"
              "echo test-prefix"
              "echo test-suffix"
            ];

          legacy-wrapper-default =
            let
              mockDefault = mkMockTfPackage "terraform";
              result = legacyWrapper {
                inherit pkgs;
                terraformConfiguration = mockTerraformConfiguration;
                terraformWrapper = mockDefault;
              };
            in
            assertScriptContains "legacy-wrapper-default" result.scripts.apply [
              "terraform init"
              "terraform apply"
            ];

          flake-module-validation-check-ignores-wrapper-hooks =
            validationChecks.hooks-validate;

          flake-module-validation-check-runs-in-workdir =
            pkgs.runCommand "flake-module-validation-check-runs-in-workdir" { } ''
              grep -qF 'init cwd=validation-workdir config=present' ${validationChecks.workdir-validate}
              grep -qF 'validate cwd=validation-workdir config=present' ${validationChecks.workdir-validate}
              echo "PASS: validation check ran init and validate in workdir with config.tf.json" > $out
            '';

          # a failed assertion must not block reading assertions/warnings/_meta,
          # only config; mirrors nixos, where unrelated config stays readable
          failed-assertion-keeps-result-readable =
            let
              result = import ../core/default.nix {
                inherit pkgs;
                modules = [{
                  assertions = [{
                    assertion = false;
                    message = "deliberately failing assertion";
                  }];
                  warnings = [ "deliberately reachable warning" ];
                  _meta.marker = "deliberately reachable meta";
                }];
              };
              ok =
                builtins.elem
                  { assertion = false; message = "deliberately failing assertion"; }
                  result.assertions
                && builtins.elem "deliberately reachable warning" result.warnings
                && result._meta.marker == "deliberately reachable meta";
            in
            assert ok;
            pkgs.runCommand "failed-assertion-keeps-result-readable" { } ''
              echo "PASS" > $out
            '';
        };
    };
}
