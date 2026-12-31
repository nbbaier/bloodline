# bloodline

Keeps the files in your dotfiles repository linked into your home folder. Written in
[Blood](https://github.com/anomalyco/blood).

## Build

Needs Blood 0.0.26, pinned in `package.blood`, and the Xcode Command Line Tools.

```sh
blood build -o ~/.local/bin/bloodline
```

## Use

`bloodline` looks for the repository at `$DOTFILES`, or `~/.dotfiles`.

```sh
bloodline status
bloodline apply --dry-run    # or -n
bloodline apply
```

`status` lists links that need attention, then uncommitted changes and unpushed commits. It changes
nothing. It exits 0 when every link is right, 1 when one needs attention, and 2 when it couldn't check.

| Word | Meaning |
| --- | --- |
| missing | Nothing is there |
| replaced | A real file or folder is there instead, often because an app saved over the link |
| unlinked | A real file with the same content, or a folder of links that should be one link |
| moved | A link to another place in the repository |
| elsewhere | A link to somewhere outside the repository |
| leftover | A recorded link into the repository that the config no longer asks for |
| broken | An unrecorded link to a file that is gone from the repository |
| blocked | Something above the path is in the way |

Each replaced file comes with a `diff` command. Look at the difference before relinking, since
relinking with `ln -sf` overwrites the live file.

### Apply

`apply` checks every path first. If any path is replaced, linked elsewhere or blocked, it lists the
problems, changes nothing and exits 1. `--dry-run` prints the same plan and leaves both the links
and the record alone.

Otherwise, `apply` makes missing links, redirects moved links and replaces identical files with
links. When a whole folder should be linked and the existing folder holds only links into the
repository, it saves the folder under `backups/` in the state folder before linking it.
It checks each path again before changing it. An identical file is moved to `backups/` and
compared once more before it is linked; if it changed in the meantime, it is put back and `apply`
stops.

The state folder is `~/.local/state/bloodline`, or `$XDG_STATE_HOME/bloodline` if set. Backups are
moved there, not copied, so it must be on the same volume as the files `apply` links.
Its `links` file records links made by `apply` and links it found already correct, including ones
you made by hand. After a rename or config change, `apply` removes a leftover only if it still
points into the repository. Leftovers don't count as conflicts: a link or folder that is only in
the way because of them is put right once they are removed. A folder left empty by removing
leftovers is removed only when a link takes its place; otherwise it stays, since it may be yours. Recorded links that point outside the repository, such as into another one used through
`DOTFILES`, stay in the record and are left alone. Both commands report unrecorded broken links in
the folders they check and leave them alone.

`apply` exits 0 on success. An invalid config or an error during the run exits 2. If a step fails
partway through, `apply` saves its progress. Resolve the problem and run it again to finish.

## bloodline.toml

`bloodline.toml`, at the top of your dotfiles repository, says what should go where:

```toml
[[link]]
from = "config"
to = "~/.config"

[[link]]
from = "zshenv/.zshenv"
to = "~/.zshenv"

[[link]]
from = "config/karabiner"
to = "~/.config/karabiner"
whole = true
```

A folder covers each file inside it, or the folder itself with `whole = true`. The most specific
`from` wins. Files that Git ignores are not checked.

## Test

```sh
blood check && blood lint && blood test
blood build -o ./bloodline && tests/run.sh ./bloodline    # uses a throwaway home folder
```
