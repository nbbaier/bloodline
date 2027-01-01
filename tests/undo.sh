#!/usr/bin/env bash
# End-to-end undo checks. Every command runs against a fresh throwaway HOME.
set -u
bin=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
top=$(mktemp -d) || exit 1
top=$(cd "$top" && pwd -P) || exit 1
trap 'chmod 755 "$HOME" 2>/dev/null || :; rm -rf "$top"' EXIT
export HOME="$top/home"
unset DOTFILES XDG_STATE_HOME XDG_CONFIG_HOME
R="$HOME/.dotfiles" S="$HOME/.local/state/bloodline"
pass=0 fail=0 out='' rc=0
run() {
	out=$("$bin" "$@" 2>&1 </dev/null)
	rc=$?
}
tz_run() {
	zone=$1
	shift
	out=$(TZ="$zone" "$bin" "$@" 2>&1 </dev/null)
	rc=$?
}
ok() { if eval "$2"; then pass=$((pass + 1)); else
	fail=$((fail + 1))
	printf 'FAIL %s (exit %s)\n%s\n' "$1" "$rc" "$out"
fi; }
mode() { stat -c %a "$1" 2>/dev/null || stat -f %Lp "$1"; }
tree() { (cd "$HOME" && find . -path ./.dotfiles/.git -prune -o -print | sort | while read -r f; do [ -L "$f" ] && echo "$f -> $(readlink "$f")" || { [ -f "$f" ] && cksum "$f" || echo "$f"; }; done); }
new_case() {
	chmod 755 "$HOME" 2>/dev/null || :
	rm -rf "$HOME"
	R="$HOME/.dotfiles" S="$HOME/.local/state/bloodline"
	mkdir -p "$R"
	git -C "$R" init -q -b main
	git -C "$R" config user.name t
	git -C "$R" config user.email t@example.com
	echo one >"$R/one"
	echo two >"$R/two"
	mkdir -p "$R/dir"
	echo child >"$R/dir/k"
	cat >"$R/bloodline.toml" <<'T'
[[link]]
from = "one"
to = "~/f"
T
	git -C "$R" add -A
	git -C "$R" commit -qm start
}

# Missing, moved, identical and whole-folder links, a leftover, modes and the record.
new_case
cat >"$R/bloodline.toml" <<'T'
[[link]]
from = "one"
to = "~/nested/made"
[[link]]
from = "two"
to = "~/moved"
[[link]]
from = "two"
to = "~/same"
[[link]]
from = "dir"
to = "~/whole"
whole = true
T
ln -s "$R/one" "$HOME/moved"
echo two >"$HOME/same"
chmod 751 "$HOME/same"
mkdir "$HOME/whole"
chmod 750 "$HOME/whole"
ln -s "$R/dir/k" "$HOME/whole/k"
ln -s "$R/gone" "$HOME/leftover"
mkdir -p "$S"
printf '# record\n%s\n' "$HOME/leftover" >"$S/links"
run apply
ok 'apply prepares every kind of undo step' '[ $rc = 0 ] && [ -L "$HOME/nested/made" ] && [ -L "$HOME/whole" ]'
before=$(tree)
run undo --dry-run
ok 'undo dry-run changes nothing at all' '[ $rc = 0 ] && [[ $out == *"Dry run"* ]] && [ "$before" = "$(tree)" ]'
run undo
ok 'undo restores every apply path and its permissions' '[ $rc = 0 ] && [[ $out == *"put back ~/moved"* && $out == *"remove ~/nested/made"* ]] && [ ! -e "$HOME/nested" ] && [ "$(readlink "$HOME/moved")" = "$R/one" ] && [ ! -L "$HOME/same" ] && [ "$(cat "$HOME/same")" = two ] && [ "$(mode "$HOME/same")" = 751 ] && [ ! -L "$HOME/whole" ] && [ "$(mode "$HOME/whole")" = 750 ] && [ "$(readlink "$HOME/whole/k")" = "$R/dir/k" ] && [ "$(readlink "$HOME/leftover")" = "$R/gone" ]'
ok 'undo restores the old link record' '[ "$(tail -1 "$S/links")" = "$HOME/leftover" ] && ! grep -Fq "$HOME/moved" "$S/links"'
run undo
ok 'nothing left after a complete undo exits zero' '[ $rc = 0 ] && [[ $out == *"Nothing to undo"* ]]'

# Both fix choices, permissions, a commit, and drift through the repository file.
new_case
printf 'repo\n' >"$R/one"
chmod 751 "$R/one"
git -C "$R" add one
git -C "$R" commit -qm repo
printf 'live\n' >"$HOME/f"
chmod 600 "$HOME/f"
run fix "$HOME/f" --keep live
ok 'fix keep live succeeds' '[ $rc = 0 ]'
git -C "$R" add one
git -C "$R" commit -qm live
head=$(git -C "$R" rev-parse HEAD)
run undo
ok 'undo keep live restores live and repository versions and modes' '[ $rc = 0 ] && [ ! -L "$HOME/f" ] && [ "$(cat "$HOME/f")" = live ] && [ "$(mode "$HOME/f")" = 600 ] && [ "$(cat "$R/one")" = repo ] && [ "$(mode "$R/one")" = 751 ]'
ok 'undo never changes Git history and leaves the old content uncommitted' '[ "$(git -C "$R" rev-parse HEAD)" = "$head" ] && [ -n "$(git -C "$R" status --porcelain)" ]'
run fix "$HOME/f" --keep repo
ok 'fix keep repo succeeds after undo' '[ $rc = 0 ]'
run undo
ok 'undo keep repo restores both versions' '[ $rc = 0 ] && [ ! -L "$HOME/f" ] && [ "$(cat "$HOME/f")" = live ] && [ "$(cat "$R/one")" = repo ]'
run fix "$HOME/f" --keep live
ok 'fix keep live can be repeated' '[ $rc = 0 ]'
echo edited >"$R/one"
before=$(tree)
run undo
ok 'an edited repository copy blocks the entire undo' '[ $rc = 1 ] && [[ $out == *".dotfiles/one changed"* && $out == *"nothing was changed"* ]] && [ "$before" = "$(tree)" ]'

# Two runs are a stack, not a choice of an arbitrary run.
new_case
run apply
ok 'first run creates a link' '[ $rc = 0 ]'
cat >"$R/bloodline.toml" <<'T'
[[link]]
from = "two"
to = "~/f"
T
run apply
ok 'second run redirects it' '[ $rc = 0 ] && [ "$(readlink "$HOME/f")" = "$R/two" ]'
run undo
ok 'first undo restores the first link' '[ $rc = 0 ] && [ "$(readlink "$HOME/f")" = "$R/one" ]'
run undo
ok 'second undo restores the original absence' '[ $rc = 0 ] && [ ! -e "$HOME/f" ] && [ ! -L "$HOME/f" ]'
run undo
ok 'third undo has nothing to do' '[ $rc = 0 ] && [[ $out == *"Nothing to undo"* ]]'

# A failed apply is undoable, and a failed undo resumes instead of going to an older run.
if [ "$(id -u)" != 0 ]; then
	new_case
	cat >"$R/bloodline.toml" <<'T'
[[link]]
from = "one"
to = "~/a"
[[link]]
from = "two"
to = "~/blocked/b"
T
	mkdir "$HOME/blocked"
	chmod 555 "$HOME/blocked"
	run apply
	chmod 755 "$HOME/blocked"
	ok 'a part-failed apply leaves a useful log' '[ $rc = 2 ] && [ -L "$HOME/a" ] && [ ! -e "$HOME/blocked/b" ]'
	chmod 555 "$HOME"
	run undo
	chmod 755 "$HOME"
	ok 'an undo can fail after its record step' '[ $rc = 2 ] && [ -L "$HOME/a" ]'
	run undo
	ok 'a second undo finishes the same failed undo' '[ $rc = 0 ] && [ ! -e "$HOME/a" ] && [ ! -e "$HOME/blocked/b" ]'
fi

# Adopting an already-correct link is not a new undoable run.
new_case
run apply
ok 'make the first logged run for adoption' '[ $rc = 0 ]'
ln -s "$R/two" "$HOME/b"
cat >>"$R/bloodline.toml" <<'T'
[[link]]
from = "two"
to = "~/b"
T
logs_before=$(find "$S/runs" -type f -name '*.json' | wc -l)
run apply
ok 'a no-change apply adds no log entry' '[ $rc = 0 ] && [ "$(find "$S/runs" -type f -name "*.json" | wc -l)" = "$logs_before" ]'
run undo
ok 'undo crosses the unlogged adoption and preserves it' '[ $rc = 0 ] && [ ! -e "$HOME/f" ] && [ "$(readlink "$HOME/b")" = "$R/two" ] && [ "$(tail -1 "$S/links")" = "$HOME/b" ]'

# Any unlogged content inside a created folder is newer content, not an empty-folder cleanup.
new_case
cat >"$R/bloodline.toml" <<'T'
[[link]]
from = "one"
to = "~/new/f"
T
run apply
ok 'make a folder and link before drift' '[ $rc = 0 ]'
echo newer >"$HOME/new/extra"
before=$(tree)
run undo --dry-run
ok 'an extra file in a created folder blocks even a dry-run' '[ $rc = 1 ] && [[ $out == *"~/new changed"* ]] && [ "$before" = "$(tree)" ]'

# A link replacing a folder emptied of leftovers also covers nested empty folders.
new_case
mkdir -p "$R/e/d/nested"
echo z >"$R/e/d/z"
echo nested >"$R/e/d/nested/z"
cat >"$R/bloodline.toml" <<'T'
[[link]]
from = "e"
to = "~/e"
T
run apply
ok 'set up nested links before emptying their folders' '[ $rc = 0 ] && [ -L "$HOME/e/d/z" ] && [ -L "$HOME/e/d/nested/z" ]'
rm "$R/e/d/z" "$R/e/d/nested/z"
rmdir "$R/e/d/nested" "$R/e/d"
echo replacement >"$R/e/d"
run apply
ok 'replace emptied nested folders with one link' '[ $rc = 0 ] && [ -L "$HOME/e/d" ]'
before=$(tree)
run undo --dry-run
ok 'dry-run accepts a later link at an earlier removed folder' '[ $rc = 0 ] && [ "$before" = "$(tree)" ]'
run undo
ok 'undo restores the removed folder and its nested folder' '[ $rc = 0 ] && [ ! -L "$HOME/e/d" ] && [ "$(readlink "$HOME/e/d/z")" = "$R/e/d/z" ] && [ "$(readlink "$HOME/e/d/nested/z")" = "$R/e/d/nested/z" ]'

# Run order must not depend on local time, time zone, or process id.
new_case
cat >"$R/bloodline.toml" <<'T'
[[link]]
from = "one"
to = "~/a"
T
tz_run Asia/Tokyo apply
ok 'make the first run in a forward timezone' '[ $rc = 0 ]'
first=$(find "$S/runs" -type f -name '*.json' | sort | tail -1)
cat >"$R/bloodline.toml" <<'T'
[[link]]
from = "one"
to = "~/a"
[[link]]
from = "two"
to = "~/b"
T
sleep 1
tz_run America/Chicago apply
ok 'make the later run in a backward timezone' '[ $rc = 0 ]'
second=$(find "$S/runs" -type f -name '*.json' | sort | tail -1)
ok 'sequence ids order runs independently of the clock' '[[ "$first" < "$second" ]]'
run undo
ok 'undo selects the later run across timezone changes' '[ $rc = 0 ] && [ ! -e "$HOME/b" ] && [ "$(readlink "$HOME/a")" = "$R/one" ]'

# Deleting the counter must not reuse a number while an older log exists.
new_case
cat >"$R/bloodline.toml" <<'T'
[[link]]
from = "one"
to = "~/a"
T
run apply
ok 'make a run before deleting its sequence counter' '[ $rc = 0 ]'
first=$(find "$S/runs" -type f -name '*.json' | sort | tail -1)
rm "$S/run-sequence"
cat >"$R/bloodline.toml" <<'T'
[[link]]
from = "one"
to = "~/a"
[[link]]
from = "two"
to = "~/b"
T
run apply
ok 'recover sequence numbering from existing logs' '[ $rc = 0 ]'
second=$(find "$S/runs" -type f -name '*.json' | sort | tail -1)
first_number=$(basename "$first" | cut -d- -f1)
second_number=$(basename "$second" | cut -d- -f1)
ok 'recovered sequence is greater than the highest existing log' '[ "$second_number" -gt "$first_number" ]'
run undo
ok 'recovered sequence still selects the latest run' '[ $rc = 0 ] && [ ! -e "$HOME/b" ] && [ -L "$HOME/a" ]'

# A latest run reversed by hand is discarded, not skipped in favour of an older run.
new_case
cat >"$R/bloodline.toml" <<'T'
[[link]]
from = "one"
to = "~/a"
T
run apply
ok 'make an older run before manual reversal' '[ $rc = 0 ]'
cat >>"$R/bloodline.toml" <<'T'
[[link]]
from = "two"
to = "~/b"
T
run apply
ok 'make the latest run before manual reversal' '[ $rc = 0 ]'
rm "$HOME/b"
run undo
ok 'a manually reversed latest run does not undo the previous run' '[ $rc = 0 ] && [[ $out == *"nothing left to undo"* && $out == *"discarded"* ]] && [ -L "$HOME/a" ] && [ ! -e "$HOME/b" ]'
run undo
ok 'a second explicit undo can still reverse the previous run' '[ $rc = 0 ] && [ ! -e "$HOME/a" ]'

# An unreadable latest log needs a way out that does not require editing the code.
if [ "$(id -u)" != 0 ]; then
	new_case
	run apply
	ok 'make a log before making it unreadable' '[ $rc = 0 ]'
	latest=$(find "$S/runs" -type f -name '*.json' | sort | tail -1)
	chmod 000 "$latest"
	run undo
	ok 'an unreadable log explains which file can be removed' '[ $rc = 2 ] && [[ $out == *"$latest"* && $out == *"Remove that file"* ]] && [ -L "$HOME/f" ]'
	chmod 600 "$latest"
fi

# The add branch is not built here: write its forward-compatible entry directly.
new_case
run apply
ok 'make an older run before the add entry' '[ $rc = 0 ]'
cat >"$S/runs/99999999-999999-add.json" <<'J'
{"version":2,"command":"add","id":"99999999-999999-add"}
J
run undo
ok 'add points to forget and never undoes something older' '[ $rc = 2 ] && [[ $out == *"bloodline forget"* && $out == *"nothing was changed"* ]] && [ -L "$HOME/f" ]'

# Retention includes pre-log backups and never follows a link out of the state folder.
new_case
run apply
ok 'make the latest run for retention' '[ $rc = 0 ]'
latest=$(find "$S/runs" -type f -name '*.json' | sort | tail -1)
id=$(basename "$latest" .json)
mkdir -p "$S/backups/000-old" "$S/backups/000-new" "$S/backups/$id" "$S/backups/000-tree"
echo old >"$S/backups/000-old/file"
echo new >"$S/backups/000-new/file"
echo latest >"$S/backups/$id/file"
printf '{"version":2,"command":"apply","id":"000-old"}\n' >"$S/runs/000-old.json"
printf '{"version":2,"command":"apply","id":"000-new"}\n' >"$S/runs/000-new.json"
mkdir "$top/outside"
echo safe >"$top/outside/file"
ln -s "$top/outside" "$S/backups/000-tree/escape"
ln -s "$top/outside" "$S/backups/000-link"
touch -t 200001010000.00 "$latest" "$S/runs/000-old.json" "$S/backups/000-old" "$S/backups/000-new" "$S/backups/$id" "$S/backups/000-tree"
touch -h -t 200001010000.00 "$S/backups/000-link"
run apply
ok 'retention keeps the newest log even when old' '[ $rc = 0 ] && [ -f "$latest" ] && [ ! -e "$S/runs/000-old.json" ] && [ -f "$S/runs/000-new.json" ]'
ok 'retention clears old backups and keeps retained-run backups' '[ ! -e "$S/backups/000-old" ] && [ -f "$S/backups/000-new/file" ] && [ -f "$S/backups/$id/file" ]'
ok 'retention unlinks but never follows state symlinks' '[ ! -L "$S/backups/000-link" ] && [ ! -e "$S/backups/000-tree" ] && [ "$(cat "$top/outside/file")" = safe ]'

# A whole-folder link split into one link per file leaves a filled folder where the link was.
new_case
printf '[[link]]\nfrom = "dir"\nto = "~/d"\nwhole = true\n' >"$R/bloodline.toml"
run apply
printf '[[link]]\nfrom = "dir"\nto = "~/d"\n' >"$R/bloodline.toml"
run apply
ok 'split a whole-folder link into file links' '[ $rc = 0 ] && [ -d "$HOME/d" ] && [ ! -L "$HOME/d" ] && [ -L "$HOME/d/k" ]'
run undo --dry-run
ok 'dry run accepts the folder that replaced the whole-folder link' '[ $rc = 0 ] && [ -L "$HOME/d/k" ]'
run undo
printf '[[link]]\nfrom = "dir"\nto = "~/d"\nwhole = true\n' >"$R/bloodline.toml"
ok 'undo puts the whole-folder link back' '[ $rc = 0 ] && [ "$(readlink "$HOME/d")" = "$R/dir" ] && [ "$(tree | grep -c "^\./d")" = 1 ]'
new_case
printf '[[link]]\nfrom = "dir"\nto = "~/d"\nwhole = true\n' >"$R/bloodline.toml"
run apply
printf '[[link]]\nfrom = "dir"\nto = "~/d"\n' >"$R/bloodline.toml"
run apply
echo mine >"$HOME/d/extra"
run undo
ok 'undo still refuses when the new folder holds something else' '[ $rc = 1 ] && [[ $out == *"changed since"* ]] && [ -L "$HOME/d/k" ] && [ -f "$HOME/d/extra" ]'

echo "$pass passed, $fail failed"
[ "$fail" = 0 ]
