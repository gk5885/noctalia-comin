# Home Manager module for the comin plugin: installs it, enables it, and
# points it at its dependencies by store path, so it works whatever is on
# Noctalia's PATH. Needs programs.noctalia, from Noctalia's own
# home-manager module (or Home Manager's).
{
  config,
  lib,
  pkgs,
  # Set when Home Manager runs as a NixOS module; null when standalone.
  osConfig ? null,
  ...
}:
let
  cfg = config.programs.noctalia-comin;
  id = "gk5885/comin";
  tomlFormat = pkgs.formats.toml { };
  # comin's NixOS module, when the system has one.
  osComin = if osConfig == null then null else osConfig.services.comin or null;
in
{
  options.programs.noctalia-comin = {
    enable = lib.mkEnableOption "the comin plugin for Noctalia: a bar widget and panel showing this machine's comin deploys";

    package = lib.mkOption {
      type = lib.types.package;
      description = "The plugin: a directory holding its plugin.toml.";
    };

    cominPackage = lib.mkOption {
      type = lib.types.nullOr lib.types.package;
      default = if osComin == null then null else osComin.package;
      defaultText = lib.literalExpression "osConfig.services.comin.package, when Home Manager runs as a NixOS module; otherwise null";
      description = ''
        The comin the plugin runs. null leaves it to find `comin` on
        Noctalia's PATH.
      '';
    };

    logo = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Show the NixOS logo on the bar, colored by state, instead of a
        glyph per state. Brings in the Nerd Fonts symbols font for it.
      '';
    };

    widget = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = "comin";
      description = ''
        Name of a bar widget instance to define for the plugin, for your bar
        layout to list, for example
        `programs.noctalia.settings.bar.default.end = [ "comin" ... ]`.
        null defines none.
      '';
    };

    settings = lib.mkOption {
      type = lib.types.attrsOf tomlFormat.type;
      default = { };
      example = lib.literalExpression ''
        {
          refresh_seconds = 10;
          web_url = "https://github.com/me/nixos";
        }
      '';
      description = ''
        The plugin's settings (see its README), on top of the ones this
        module sets. They land in Noctalia's
        `plugin_settings."gk5885/comin"`, so changes in Noctalia's settings
        window still win.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    programs.noctalia-comin.package = lib.mkDefault (pkgs.callPackage ./package.nix { });

    # Noctalia's local plugin directory: it outranks every plugin source,
    # and it leaves programs.noctalia.settings.plugins.source alone, which,
    # once set at all, replaces Noctalia's built-in official and community
    # sources.
    xdg.dataFile."noctalia/plugins/comin".source = cfg.package;

    programs.noctalia.settings = lib.mkMerge [
      {
        plugins.enabled = [ id ];
        plugin_settings.${id} = lib.mapAttrs (_: lib.mkDefault) (
          {
            xdg_open_path = lib.getExe' pkgs.xdg-utils "xdg-open";
          }
          // lib.optionalAttrs (cfg.cominPackage != null) {
            comin_path = lib.getExe cfg.cominPackage;
          }
          // lib.optionalAttrs (osConfig != null) {
            systemctl_path = lib.getExe' osConfig.systemd.package "systemctl";
          }
          // lib.optionalAttrs cfg.logo {
            logo_font = "${pkgs.nerd-fonts.symbols-only}/share/fonts/truetype/NerdFonts/Symbols/SymbolsNerdFont-Regular.ttf";
          }
        );
      }
      { plugin_settings.${id} = cfg.settings; }
      (lib.mkIf (cfg.widget != null) {
        widget.${cfg.widget}.type = lib.mkDefault "${id}:status";
      })
    ];
  };
}
