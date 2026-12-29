#!/usr/bin/env bash
# Runs a built dots against a throwaway home folder holding a copy of this repository.
# Usage: tests/run.sh path/to/dots
set -u
bin=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
here=$(cd "$(dirname "$0")/../.." && pwd)
top=$(mktemp -d)
top=$(cd "$top" && pwd -P)
trap 'rm -rf "$top"' EXIT
export HOME="$top/my home"
unset DOTFILES XDG_STATE_HOME XDG_CONFIG_HOME
R="$HOME/.dotfiles" S="$HOME/.local/state/dots"
code="$HOME/Library/Application Support/Code/User"
mkdir -p "$R"
(cd "$here" && git ls-files -z --cached --others --exclude-standard -- . ':!system/plugins' | tar --null -T - -cf - 2>/dev/null) | tar -xf - -C "$R"
git -C "$R" init -q -b main
git -C "$R" config user.name t && git -C "$R" config user.email t@example.com
git -C "$R" add -A && git -C "$R" commit -qm start

pass=0 fail=0 out='' rc=0
run() { out=$("$bin" "$@" 2>&1 </dev/null); rc=$?; }
ok() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL %s (exit %s)\n%s\n' "$1" "$rc" "$out"; fi; }
tree() { (cd "$HOME" && find . -path ./.dotfiles/.git -prune -o -print | sort | while read -r f; do [ -L "$f" ] && echo "$f -> $(readlink "$f")" || { [ -f "$f" ] && cksum "$f" || echo "$f"; }; done); }

# What the old link scripts do.
(cd "$R/config" && find . \( -type f -o -type l \) | while read -r f; do mkdir -p "$HOME/.config/$(dirname "$f")"; ln -sf "$R/config/${f#./}" "$HOME/.config/${f#./}"; done)
ln -sf "$R/zshenv/.zshenv" "$HOME/.zshenv"; ln -sf "$R/jq/.jq" "$HOME/.jq"
mkdir -p "$code/snippets" "$HOME/Library/Application Support/Cursor/User"
ln -sf "$R/apps/vscode/settings.json" "$code/settings.json"
for f in "$R"/apps/vscode/snippets/*; do ln -sf "$f" "$code/snippets/$(basename "$f")"; done
ln -sf "$R/apps/cursor/settings.json" "$HOME/Library/Application Support/Cursor/User/settings.json"

before=$(tree)
run status; ok 'links made by the old scripts are all recognised' '[ $rc = 0 ] && [[ $out == *"links are in place"* ]]'
ok 'status changes nothing' '[ "$before" = "$(tree)" ]'
run apply; ok 'apply on a good setup only writes the record' '[ $rc = 0 ] && [ -f "$S/links" ] && [ "$before" = "$(tree | grep -v "local")" ]'

# A fresh home folder.
rm -rf "$HOME/.config" "$HOME/.zshenv" "$HOME/.jq" "$HOME/Library" "$HOME/.local"
before=$(tree)
run apply --dry-run; ok 'a dry run changes nothing' '[ $rc = 0 ] && [ "$before" = "$(tree)" ]'
run apply; ok 'apply builds everything from nothing' '[ $rc = 0 ]'
run status; ok 'and status agrees' '[ $rc = 0 ]'
ok 'a path with spaces works' '[ "$(readlink "$code/settings.json")" = "$R/apps/vscode/settings.json" ]'

# An app replaces a link with a file.
T="$HOME/.config/topgrade.toml"
rm "$T"; echo live > "$T"; rm "$HOME/.jq"
run status; ok 'status names a replaced link' '[ $rc = 1 ] && [[ $out == *"replaced   ~/.config/topgrade.toml"* ]]'
before=$(tree)
run apply; ok 'apply changes nothing while something needs a decision' '[ $rc = 1 ] && [ "$before" = "$(tree)" ]'
run fix "$T"; ok 'fix without a terminal shows the diff and stops' '[ $rc = 2 ] && [[ $out == *"+live"* ]] && [ "$before" = "$(tree)" ]'
run fix '~/.config/topgrade.toml' --keep live
ok 'fix --keep live' '[ $rc = 0 ] && [ -L "$T" ] && [ "$(cat "$R/config/topgrade.toml")" = live ]'
ok 'the old repository version is kept' 'git -C "$R" show HEAD:config/topgrade.toml | cmp -s - "$S"/backups/*/.dotfiles/config/topgrade.toml'
rm "$T"; echo other > "$T"
(cd "$HOME/.config" && "$bin" fix topgrade.toml --keep repo >/dev/null); rc=$?
ok 'fix --keep repo, from a relative path' '[ $rc = 0 ] && [ -L "$T" ] && [ "$(cat "$T")" = live ] && grep -rqx other "$S/backups"'
rm "$T"; echo 'k = ghp_abcdefghijklmnopqrstuvwxyz0123' > "$T"
run fix "$T" --keep live; ok 'fix refuses a live file with a token, without printing it' '[ $rc = 2 ] && [ ! -L "$T" ] && [[ $(echo "$out" | grep "^dots:") != *ghp_* ]]'
cp "$R/config/topgrade.toml" "$T"
run apply; ok 'apply relinks an identical file and the missing link' '[ $rc = 0 ] && [ -L "$T" ] && [ -L "$HOME/.jq" ]'

# Files that move or go away.
git -C "$R" mv config/bat/config config/bat/moved
run apply; ok 'a renamed file loses its old link and gains a new one' '[ $rc = 0 ] && [ ! -L "$HOME/.config/bat/config" ] && [ -L "$HOME/.config/bat/moved" ]'
ln -s "$R/gone" "$HOME/.old"
run status; ok 'a broken link dots did not make is only reported' '[ $rc = 1 ] && [[ $out == *"stray      ~/.old"* ]]'
run apply; ok 'and apply leaves it' '[ -L "$HOME/.old" ]'; rm "$HOME/.old"

# Adding files.
mkdir -p "$HOME/.config/new app"; echo hi > "$HOME/.config/new app/c.toml"; chmod 755 "$HOME/.config/new app/c.toml"
run add "$HOME/.config/new app/c.toml"; ok 'add under a linked folder' '[ $rc = 0 ] && [ -L "$HOME/.config/new app/c.toml" ] && [ -x "$R/config/new app/c.toml" ] && git -C "$R" diff --quiet HEAD -- dots.toml'
echo rc > "$HOME/.foorc"
run add "$HOME/.foorc"; ok 'add elsewhere writes an entry' '[ $rc = 0 ] && [ -L "$HOME/.foorc" ] && [ -f "$R/home/.foorc" ] && tail -2 "$R/dots.toml" | grep -q foorc'
run status; ok 'both are recognised afterwards' '[ $rc = 0 ]'
echo 'token = "abcd1234efgh5678"' > "$HOME/.barrc"
run add "$HOME/.barrc"; ok 'add refuses a secret' '[ $rc = 2 ] && [ ! -L "$HOME/.barrc" ] && [[ $out != *abcd1234* ]]'
run add "$HOME/.barrc" --allow-secrets --as misc/barrc; ok 'unless told otherwise, and --as picks the place' '[ $rc = 0 ] && [ -f "$R/misc/barrc" ]'
mkdir -p "$HOME/.config/litecli"; echo x > "$HOME/.config/litecli/history"
run add "$HOME/.config/litecli/history"; ok 'add refuses an ignored file' '[ $rc = 2 ] && [ ! -L "$HOME/.config/litecli/history" ]'
mkdir -p "$HOME/Library/Preferences"; echo x > "$HOME/Library/Preferences/a.plist"
run add "$HOME/Library/Preferences/a.plist"; ok 'add refuses a preference file' '[ $rc = 2 ] && [[ $out == *defaults* ]]'
run add "$HOME/.zshenv"; ok 'add refuses what is already managed' '[ $rc = 2 ]'
run add "$R/README.md"; ok 'add refuses a file inside the repository' '[ $rc = 2 ]'

# Failure part of the way.
if [ "$(id -u)" != 0 ]; then
    rm "$HOME/.jq" "$HOME/.config/aerospace/aerospace.toml"; chmod 555 "$HOME/.config/aerospace"
    run apply; ok 'a failure is reported' '[ $rc = 2 ]'
    chmod 755 "$HOME/.config/aerospace"
    run apply; ok 'and a second run finishes the job' '[ $rc = 0 ] && [ -L "$HOME/.jq" ]'
fi
printf 'nonsense' >> "$R/dots.toml"; before=$(tree)
run apply; ok 'a broken config stops everything' '[ $rc = 2 ] && [[ $out == *"dots.toml line"* ]] && [ "$before" = "$(tree)" ]'

echo "$pass passed, $fail failed"
[ "$fail" = 0 ]
