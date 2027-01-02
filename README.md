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

<!-- CLI command list from Verb in main.blood -->
```sh
bloodline status
bloodline status --short    # or -s
bloodline status --packages
bloodline fix ~/.zshenv
bloodline apply --dry-run    # or -n
bloodline apply
bloodline undo --dry-run     # or -n
bloodline undo
bloodline add ~/.foorc
bloodline save
bloodline save --push        # or -p
bloodline save ~/.zshenv config -m "Update shell and app settings"
bloodline forget ~/.foorc
```

`status` lists links that need attention, then uncommitted changes and unpushed commits. It changes
nothing. It exits 0 when every link is right, 1 when one needs attention, and 2 when it couldn't check.

`status --short` (`-s`) prints one line of counts for a shell prompt — links that need attention,
uncommitted changes and unpushed commits — leaving out any that are zero, and prints nothing when
all are zero. It always exits 0, so a prompt never drops its output, and prints `can't check` when
it couldn't read anything to report. Its counts come from the same place as `status`, so the two
can't disagree: `2 links, 1 uncommitted, 3 unpushed`.

Neither form counts edits inside a submodule, since those can't be committed from the dotfiles
repository; a submodule moved to a different commit still counts.

For a Starship prompt, a custom module that disappears when there is nothing to report:

```toml
[custom.bloodline]
command = "bloodline status --short"
when = true
format = '([\[dotfiles: $output\]](red) )'
```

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

Where a link needs a decision, `status` prints a `bloodline fix` command you can paste into a shell.

### Package lists

`status --packages` also compares each package list in `bloodline.toml` with what is installed. A package
list is a file in the repository naming the packages that should be installed with one tool, one per
line, and `command` prints what is installed now:

```toml
[[packages]]
file = "packages/uvfile"
command = "uv tool list | sed '/^-/d' | cut -d' ' -f1"
```

The command runs with `bash` and `pipefail`, from the repository root. The lists are compared as sets of
lines: blank lines, `#` comments, trailing whitespace and the order of lines don't count, and no tool's
format is understood, so a line that changed is one package not saved and one not installed. A package
that is installed but not in the list is **not saved**; one that is in the list but not installed is
**not installed**. A list whose file doesn't exist yet counts as empty, so every installed package is
not saved.

If any part of a command fails, that list couldn't be checked: `status` says so with the exit code and
the last line of error output, shows no drift for it and still checks the other lists. A missing tool
never looks like uninstalled packages. Commands are not timed out, so a command that hangs will keep
`status --packages` waiting. Plain `status` never runs these commands, which can be slow. `--packages`
can't be used with `--short`, and `--packages` without any `[[packages]]` entries is an error.

`status --packages` exits 2 if any list couldn't be checked, even when there is also drift, and 1 for
drift. It changes nothing.

### Save

`bloodline save` refreshes package lists, shows the diff and asks whether to commit. A plain
save with changes commits locally. Run it again with nothing to commit to push unpushed
commits, or use `--push` (`-p`) to commit and push in one go. The default commit message is
`chore: sync dotfiles`. Use `-m "message"` to choose another. Git hooks run as usual.

By default, the commit includes every change in the repository, including deletions and new
files Git doesn't ignore. To limit the commit and the package lists refreshed, give one or more
repository files, folders or linked paths in your home folder. Relative paths are tried from the
current folder first, then the repository root. A path that matches no file, folder, Git entry
or configured package list stops the save. Other changes stay as they were, including
anything staged outside those paths. With paths, even a save with nothing to commit only
pushes if you pass `--push`. A push always includes earlier unpushed commits.

A package list with drift is replaced with the command's output. Missing lists are created.
Order and comments alone don't cause a rewrite. A failed command prints a warning and skips
that list. If a real file has replaced a link, `save` suggests `bloodline fix`. The live edits
aren't in the repository and won't be saved.

Before pushing, `save` fetches the branch's upstream and stops if it can't reach it or you're
behind. Pull first if needed. A local commit needs no remote. Finish a merge or rebase before
saving.

The same rough check as `add` and `fix` looks for passwords and keys in added lines and files.
Before a push it also checks each unpushed commit, even if a later commit removed the secret.
Warnings name the place and kind, and matching lines are redacted from the diff. Use
`--allow-secrets` only after checking the changes yourself. `--yes` skips the question and is
required without a terminal. It still checks for secrets.

A successful save or nothing to do exits 0. Saying no exits 1. An error exits 2. If a save
stops before committing, it puts package lists back, including local edits, and leaves staged
changes alone. This also applies if you interrupt the confirmation prompt or close the terminal.
If the push fails, the commit stays local. Run `bloodline save` again to retry.

### Fix

If an app saves over a link, run `bloodline fix PATH` with the path in your home folder. It accepts
absolute paths, relative paths and paths starting with `~/`. It shows a diff from the repository's
file to the live file (or a notice for binary files), then asks which to keep. Enter `l` for live,
`r` for repository or `q` to quit. To skip the question, pass `--keep`.

```sh
bloodline fix ~/.zshenv --keep live
bloodline fix "$HOME/Library/Application Support/Code/User/settings.json" --keep repo
```

- `--keep live` puts the live content in the repository, keeping the repository file's permissions.
  It backs up the previous repository file, including uncommitted edits. If the source is a link
  to another file in the repository, that file is updated and the link stays in place.
- `--keep repo` backs up the live file. This is the only choice for a link pointing elsewhere
  or a real folder where the whole folder should be linked. The backup holds the link itself
  or the entire folder.

Both choices restore the link, record it and print the timestamped backup path. If either version
changes while you decide, run `fix` again to review it. If a step fails, `fix` tries to restore
the originals and tells you where to find any backup it couldn't restore.

Before keeping a live file, `fix` checks for common signs of passwords and keys. The check can
miss secrets or flag harmless text. Review the file before overriding it with `--allow-secrets`.
The warning omits the value, and matching lines are redacted from the diff, as in `save`. Other
lines of the file are shown as they are.

`fix` exits 0 on success, including when the link is already right or `apply` can handle it.
Quitting exits 1. Without a terminal, a decision requires `--keep` or `fix` shows the difference
and exits 2 without making changes. An unconfigured path, a blocked path, a folder where a file
belongs or another error also exits 2.

### Apply

`apply` checks every path first. If any path is replaced, linked elsewhere or blocked, it lists the
problems, changes nothing and exits 1. `--dry-run` prints the same plan and leaves both the links
and the record alone.

Otherwise, `apply` makes missing links, redirects moved links and replaces identical files with
links. When a whole folder should be linked and the existing folder holds only links into the
repository, it saves the folder under `backups/` in the state folder before linking it.
It checks each path again before changing it. An identical file is moved to `backups/` and
compared once more before it is linked; if it changed in the meantime, it is put back and `apply`
stops. That backup is kept for up to 30 days for undo, so private file contents can remain there.

The state folder is `~/.local/state/bloodline`, or `$XDG_STATE_HOME/bloodline` if set. Backups are
moved there, so it must be on the same volume as the paths being backed up, including the
repository file for `fix --keep live`. The state folder itself must be a real directory, not a
symlink.
Its `links` file records links made by `apply` or `fix` and links `apply` found already correct, including ones
you made by hand. After a rename or config change, `apply` removes a leftover only if it still
points into the repository. Leftovers don't count as conflicts: a link or folder that is only in
the way because of them is put right once they are removed. A folder left empty by removing
leftovers is removed only when a link takes its place; otherwise it stays, since it may be yours. Recorded links that point outside the repository, such as into another one used through
`DOTFILES`, stay in the record and are left alone. `status` and `apply` report unrecorded broken links in
the folders they check and leave them alone.

`apply` exits 0 on success. An invalid config or an error during the run exits 2. If a step fails
partway through, `apply` saves its progress. Resolve the problem and run it again to finish.

### Undo

<!-- undo and retention behavior from undo.blood, with journaling in link.blood and fix.blood -->
`undo` reverses the latest logged `apply` or `fix`, including a run that failed partway. Running it
again reverses the run before that. It prints what it puts back and does not ask for confirmation.
`undo --dry-run` (`-n`) prints the same plan without changing anything. There is no redo and no way
to choose an older run or a single path.

Before changing anything, `undo` checks every path from the run. If a file, link, folder or the
repository copy replaced by `fix --keep live` has changed since, it lists those paths, changes
nothing and exits 1. It checks each path again before restoring it. If `undo` itself fails partway,
resolve the problem and run `undo` again to finish the same run. Undoing a committed `fix --keep
live` leaves the old content as an uncommitted change; it never changes Git history. Journal appends
survive process termination but are not synced after every step. A power loss can lose recent
entries, leaving an interrupted run impossible to undo completely.

A successful undo exits 0, as does finding nothing to undo. An error exits 2. Only `apply` and `fix`
can be undone: when the latest change was made by `add`, `undo` points to `bloodline forget`, and
when it was made by `forget`, `undo` points to `bloodline add`, exiting 2 without touching an older
run. Git covers `save`. Runs from before change logs existed can't be undone.

`apply` and `fix` clear change logs and backups older than 30 days, including backups from before
logging existed. The latest run is always kept whatever its age. Cleanup stays inside bloodline's
state folder and does not follow links out of it.

### Add

`bloodline add FILE` moves a real file into the repository and links it back. It accepts absolute
paths, relative paths and paths starting with `~/`.

- Under a folder that is already linked file by file, the file goes in the matching place in the
  repository, keeping its permissions, and `bloodline.toml` is left alone. The most specific folder
  wins.
- Otherwise the file goes under `home/` with its path in the home folder, and a new `[[link]]` is
  appended to `bloodline.toml`, leaving existing text and comments alone. A file outside the home
  folder needs `--as`.
- `--as PATH` picks the place inside the repository instead, with a new `[[link]]`.

Before changing anything, `add` checks that the resulting config links the file back to its old
path. It refuses a missing file, a link or folder, a file already managed or inside the repository,
a place that would overwrite a repository file, go through a link in the repository or be ignored
by Git, and anything in `~/Library/Preferences`. Like `fix`, it checks for common signs of passwords
and keys before moving the file; pass `--allow-secrets` to add it anyway. The warning omits the
value.

The file is moved, linked back and added to the record. If a step fails, `add` puts the file back
without overwriting anything new and undoes what it wrote. It exits 0 on success and 2 on a refusal
or error. It does not commit the added file. `undo` does not reverse an `add`, and after one it stops
rather than reversing an older run.

### Forget

`bloodline forget PATH` is the reverse of `add`: it moves a managed file back out of the repository
as a real file, replacing the link and keeping its permissions. It accepts absolute paths, relative
paths and paths starting with `~/`.

- If the file has its own `[[link]]`, only that entry's own lines (including comments on the same
  line) are deleted from `bloodline.toml`; comment lines above it and all other text stay untouched.
- If the file is covered by a folder linked file by file, `bloodline.toml` is not changed unless it
  was the last file under that folder entry, in which case only that entry's own lines are deleted.
  Only one file at a time can be forgotten; a folder path there is refused.
- For a folder linked with `whole = true`, passing the folder path restores the real folder with
  all its contents and deletes its entry. A file inside that folder is refused; forget the folder,
  or remove `whole = true` and run `bloodline apply` first.

Before changing anything, `forget` checks that the path is managed, its link is currently in place,
the repository copy is not itself a link, and the resulting `bloodline.toml` is still valid and no
longer links anything to that path. It removes the path from the link record and deletes repository
folders left empty by the move, leaving the deletion uncommitted. There is no confirmation prompt.

Everything is checked again just before changing it, and a step that fails partway puts everything
back without overwriting anything new. `forget` exits 0 on success and 2 on a refusal or error.
`undo` does not reverse a `forget`; after one, `undo` points to `bloodline add` and stops rather
than reversing an older run.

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

A `[[packages]]` entry names a package list and the command that prints what is installed, as described
in "Package lists" above. `file` follows the same rules as `from`.

## Test

```sh
blood check && blood lint && blood test
blood build -o ./bloodline && tests/run.sh ./bloodline    # uses a throwaway home folder
```
