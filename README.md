# noctalia-comin

A [Noctalia](https://github.com/noctalia-dev/noctalia) plugin showing this
machine's [comin](https://github.com/nlewo/comin) deploy state on the bar,
with a panel for the details. See [comin/README.md](comin/README.md) for
what it shows, its settings, and what it runs.

## Install

Add this repository as a plugin source, then enable the plugin:

```sh
noctalia msg plugins source add gk5885 git https://github.com/gk5885/noctalia-comin
noctalia msg plugins enable gk5885/comin
```

and put its widget on a bar, in Noctalia's config:

```toml
[widget.comin]
type = "gk5885/comin:status"

[bar.default]
end = ["comin", "network", "volume", "notifications", "control-center"]
```

### With Nix

The flake has a Home Manager module that installs the plugin, enables it,
and points it at its dependencies by store path: comin and systemctl from
your NixOS configuration, xdg-open from xdg-utils, and with `logo` the Nerd
Fonts symbols font. It works with Noctalia's own Home Manager module.

```nix
# flake.nix
inputs.noctalia-comin = {
  url = "github:gk5885/noctalia-comin";
  inputs.nixpkgs.follows = "nixpkgs";
  inputs.noctalia.follows = "noctalia";
};
```

```nix
# home-manager
imports = [ inputs.noctalia-comin.homeModules.default ];

programs.noctalia-comin = {
  enable = true;
  logo = true; # the NixOS logo on the bar, instead of a glyph per state
  settings.web_url = "https://github.com/me/nixos"; # any plugin setting
};

# The module defines a bar widget named "comin"; put it on your bar.
programs.noctalia.settings.bar.default.end = [ "comin" "network" "volume" ];
```

The plugin goes in Noctalia's local plugin directory
(`~/.local/share/noctalia/plugins/comin`), so your `plugins.source` list,
or the built-in one if you have none, is left as it is. Settings changed in
Noctalia's settings window still win over the module's.

| Option | Default | |
| --- | --- | --- |
| `enable` | `false` | Install and enable the plugin. |
| `logo` | `false` | Show the NixOS logo, colored by state. |
| `settings` | `{ }` | Plugin settings (see [comin/README.md](comin/README.md#settings)). |
| `widget` | `"comin"` | Name of the bar widget instance to define; `null` for none. |
| `cominPackage` | `osConfig.services.comin.package` | The comin to run; `null` finds it on `PATH`. |
| `package` | this flake's | The plugin. |

The module needs Home Manager running as a NixOS module for `comin_path`
and `systemctl_path` to be filled in; standalone, they fall back to `PATH`.

## Development

`just check` runs every check, as CI does:

- `just lint`: `noctalia plugins lint comin`, Noctalia's own manifest check,
  which also matches the settings the code reads against the ones it declares.
- `just typecheck`: `luau-lsp analyze` against `noctalia.d.luau`, the plugin
  API's type definitions from
  [official-plugins](https://github.com/noctalia-dev/official-plugins).
- `just test`: `lune run tests/common.test.luau`, unit tests for
  `comin/common.luau` (state classification, commit links, timestamps, reading
  comin's status) with a stand-in for Noctalia's API.
- `just format-check`: `stylua --check comin tests`. `just fmt` fixes it.

They need `noctalia`, `luau-lsp`, `lune`, `stylua` and `just` on `PATH`, and
`noctalia.d.luau` in the repository root. `nix develop` provides all of it, at
the versions pinned in `flake.lock`, and links `noctalia.d.luau` in, where
`.vscode/settings.json` also points luau-lsp.

To try a change in a running Noctalia, add the checkout as a `path` source:

```sh
noctalia msg plugins source add comin-dev path ~/path/to/noctalia-comin
noctalia msg plugins enable gk5885/comin
```

To see a state without a deployment in it, and for screenshots without a real
repository in them, set the plugin's `comin_path` to `dev/mock-comin`, a
stand-in that serves `tests/fixtures/<state>.json` (invented data) as
`comin status --json`. Pick the state with `echo pending > dev/mock-state`.

When a change ships, bump the version in both `comin/plugin.toml` and
`catalog.toml`, and set the catalog's `updated_at` to the time of that commit.

## License

[MIT](LICENSE)
