# bloodline

Checks that the files in your dotfiles repository are linked into your home folder. It only reads
and reports: nothing in it can make, change or remove a link. Written in
[Blood](https://github.com/anomalyco/blood).

## Build

Needs Blood 0.0.26, pinned in `package.blood`, and the Xcode Command Line Tools.

```sh
blood build -o ~/.local/bin/bloodline
```

## Use

Run `bloodline status`. It lists links that need attention, then uncommitted changes and unpushed
commits. It exits 0 when every link is right, 1 when one isn't, and 2 when it couldn't check.

| Word | Meaning |
| --- | --- |
| missing | Nothing is there |
| replaced | A real file or folder is there instead, often because an app saved over the link |
| unlinked | A real file with the same content, or a folder of links that should be one link |
| moved | A link to another place in the repository |
| elsewhere | A link to somewhere outside the repository |
| broken | A link to a file that is gone from the repository |
| blocked | Something above the path is in the way |

Each replaced file comes with a `diff` command. Look at the difference before relinking, since
relinking with `ln -sf` overwrites the live file.

`bloodline` looks for the repository at `$DOTFILES`, or `~/.dotfiles`.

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
