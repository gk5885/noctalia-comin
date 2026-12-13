# The plugin as installed: just the comin/ directory. Its version is the
# manifest's.
{ lib, runCommandLocal }:
let
  manifest = lib.importTOML ../comin/plugin.toml;
in
runCommandLocal "noctalia-comin-${manifest.version}"
  {
    meta = {
      description = manifest.description;
      homepage = "https://github.com/gk5885/noctalia-comin";
      license = lib.licenses.mit;
    };
  }
  ''
    cp -r ${../comin} $out
  ''
