# dots

Links the files in this repository into your home folder and tells you when a link goes wrong.
Written in [Blood](https://github.com/anomalyco/blood). It replaces the linking half of `bin/dot`.
The old scripts are untouched and still work.

## Build

Needs Blood 0.0.26, pinned in `package.blood`, and the Xcode Command Line Tools.

```sh
cd ~/.dotfiles/dots
blood build -o ~/.local/bin/dots
```

## Use

| Command | What it does |
| --- | --- |
| `dots status` | Lists links that need attention, uncommitted changes and unpushed commits. Changes nothing. Exits 1 if a link is wrong |
| `dots apply` | Makes missing links and removes leftover ones. `--dry-run` only prints the plan |
| `dots add FILE` | Moves a real file into the repository and links it back. `--as PATH` picks where it goes |
| `dots fix PATH` | When an app replaced a link with a real file: shows the diff and asks which version to keep |

The first time, run `dots status`, then `dots apply --dry-run`, then `dots apply`.

`dots` looks for the repository at `$DOTFILES`, or `~/.dotfiles`.

## dots.toml

`dots.toml`, at the top of the repository, says what goes where. A folder links each file inside
it, or the folder itself with `whole = true`. The most specific `from` wins. Files that Git ignores
are not linked.

## What it won't do

- Replace a file that differs from the repository's. `apply` stops before changing anything and
  points you to `fix`.
- Delete a file. Whatever `fix` replaces moves to `~/.local/state/dots/backups`. Nothing clears that
  folder.
- Remove a link it has no record of making. The record is `~/.local/state/dots/links`.
- Link into `~/Library/Preferences`, where macOS breaks links.

`add` and `fix` stop when a file looks like it holds a password or key. The check is rough, so don't
rely on it.

## Test

```sh
blood check && blood lint && blood test
blood build -o ./dots && tests/run.sh ./dots    # uses a throwaway home folder
```
