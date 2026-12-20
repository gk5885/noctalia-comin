# comin

Shows where this NixOS machine's [comin](https://github.com/nlewo/comin)
deploys stand: a bar widget colored by state, and a panel with the running and
next commits, when each remote was last fetched, and what went wrong if
anything did. From the panel you can accept a deploy that is waiting for
confirmation, or reboot when a deploy needs it.

## Plugin

| Field | Value |
| --- | --- |
| ID | `gk5885/comin` |
| Entries | Bar widget: `status`; panel: `details` |

## Requirements

- `comin` running on the machine (NixOS's `services.comin`), with
  `comin status --json` working as your user. Accepting a deploy also needs
  your user to be allowed to run `comin confirmation accept`. Tested with comin
  0.14.
- `systemctl`, for the Reboot button.
- `xdg-open`, to open commits in the browser.

## Usage

### Bar widget

Add the `status` widget (type `gk5885/comin:status`) to your bar. It shows one
state, the most urgent first:

| State | Meaning |
| --- | --- |
| Suspended | `comin suspend` is in effect |
| Failed | The last evaluation, build, or deployment failed, and no newer generation was submitted to deploy since |
| Failed, retrying | comin is retrying a build that failed |
| Fetch failing | A remote's last fetch failed |
| Waiting for you to accept | A built generation waits for confirmation |
| Deploying | comin is switching to a new generation |
| Building a new commit | comin is evaluating or building a newer commit |
| Up to date, reboot needed | Deployed, but the kernel or initrd changed |
| Running a testing commit | Deployed from a `testing-<hostname>` branch |
| Up to date | Nothing to do |
| comin is not answering | `comin status` failed; the tooltip says why |

The widget shows a glyph for each state, in a color for its urgency. With the
**Logo font** setting, it shows the NixOS logo instead, in the same colors.
Hover for the state in words. Click to open the panel.

The widget only reads. Nothing on the bar itself can start a deploy.

### Panel

The panel shows:

- **Running**: the commit this machine runs, with its remote and branch.
- **Next**: the commit comin is building or waiting on, if it differs.
- One heading per git remote, with when it was last fetched or why the fetch
  failed.
- The error behind a failed evaluation, build, or deployment, and which attempt
  comin is on when it retries. A failed deployment that a newer generation has
  replaced shows as a note under the new state, such as Waiting for you to
  accept.

Click a commit to open it in the browser. The link points at the web page of
the remote comin fetched it from: an http(s) remote as it is, an ssh or `git://`
remote as https on the same host. Set **Repository web address** when that
guess is wrong.

While a generation waits for confirmation, **Accept and deploy** runs
`comin confirmation accept`. In either the waiting or the fetch-failing
state, the panel offers it only when the generation it shows is the one
waiting to deploy and no build waits for confirmation, as of its last status
check. comin accepts whatever is waiting when the command runs, a waiting
build first: if a newer build started waiting since that check, the click
approves it, for building and deploying. When a deploy changed the kernel or initrd, **Reboot now**
runs `systemctl reboot`. It ends your session, so it asks for a second click
within five seconds.

To open the panel without the bar widget:

```sh
noctalia msg panel-toggle gk5885/comin:details
```

## Settings

All settings are plugin-level: open the gear on the plugin's row in
**Settings → Plugins**.

| Setting | Type | Default | Description |
| --- | --- | --- | --- |
| `refresh_seconds` | `int` | `5` | Seconds between reads of `comin status`, for the bar widget and the open panel. 1 to 60. |
| `web_url` | `string` | empty | Base address for commit links, for example `https://github.com/me/nixos`. Empty works it out from the git remote. Set it when comin fetches from an address you don't browse, such as an internal hostname. |
| `logo_font` | `file` | empty | Path to a Nerd Fonts symbols font (`SymbolsNerdFont-Regular.ttf`). When set, the bar widget shows the NixOS logo colored by state instead of a glyph per state. |
| `comin_path` | `string` | `comin` | The comin executable, by name on `PATH` or as a full path. |
| `systemctl_path` | `string` | `systemctl` | The systemctl executable, by name on `PATH` or as a full path. |
| `xdg_open_path` | `string` | `xdg-open` | The program that opens commit links, by name on `PATH` or as a full path. |

On NixOS, executables named by full path keep working even when Noctalia's
`PATH` doesn't include them. The Home Manager module in this plugin's
[repository](https://github.com/gk5885/noctalia-comin#with-nix) sets them
for you.

## Notes

- Processes: `comin status --json` every `refresh_seconds`, once for each
  bar the widget is on and once more while the panel is open. Only when you click: `xdg-open` with a
  commit's URL, `comin confirmation accept`, or `systemctl reboot`.
- The plugin itself makes no network requests and writes no files. The one
  file it reads is the `logo_font` you set.
- Reboot goes through logind: the active session can reboot, and with other
  sessions open, polkit asks.
