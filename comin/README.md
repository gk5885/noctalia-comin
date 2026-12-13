# comin

A bar widget and panel for [comin](https://github.com/nlewo/comin), the
GitOps deployer for NixOS: see where this machine's deploys stand without
opening a terminal.

The bar shows one state, most urgent first:

| State | Meaning |
|---|---|
| Suspended | `comin suspend` is in effect |
| Failed | The last evaluation, build, or deployment failed |
| Failed, retrying | comin is retrying a build that failed |
| Waiting for you to accept | A built generation awaits `comin confirmation accept` |
| Deploying | A switch is running |
| Building a new commit | comin is evaluating or building a newer commit |
| Up to date, reboot needed | Deployed, but the kernel or initrd changed |
| Running a testing commit | Deployed from a `testing-<host>` branch |
| Up to date | Nothing to do |
| comin is not answering | `comin status` failed |

Click it for the panel: the running commit and the next one, when each
remote was last fetched, and the error behind a failure. Commits link to
the repository's web page. The panel also has two buttons:

- **Accept and deploy**, while a generation waits for confirmation. It runs
  `comin confirmation accept`. The bar widget itself never accepts
  anything, so a stray click can't deploy.
- **Reboot now**, when a deploy needs a reboot. It runs `systemctl reboot`
  and takes a second click to confirm.

## Requirements

- comin, with `comin status --json` working as your user (tested with
  comin 0.14). The Accept button also needs your user to be allowed to
  confirm deployments.
- `systemctl` and `xdg-open`, for the Reboot button and commit links.

## Settings

| Setting | Default | |
|---|---|---|
| `refresh_seconds` | `5` | How often to read comin's status |
| `web_url` | (derived) | Base address for commit links, like `https://github.com/me/nixos`. When empty, it's worked out from the remote comin fetched from: http(s) remotes as they are, ssh and `git://` remotes as https on the same host, without `.git`. Set it when you fetch from an address you don't browse (an internal hostname, say) |
| `logo_font` | (none) | Path to a Nerd Fonts symbols font (`SymbolsNerdFont-Regular.ttf`). When set, the bar shows the NixOS logo colored by state, instead of a glyph per state |
| `comin_path`, `systemctl_path`, `xdg_open_path` | the bare command names | Executables, by name on `PATH` or by full path |

## What it runs

Every 5 seconds (`refresh_seconds`), `comin status --json`. On click, and
only then: `comin confirmation accept`, `systemctl reboot`, or `xdg-open`
with a commit's URL. It makes no network requests of its own and writes no
files.
