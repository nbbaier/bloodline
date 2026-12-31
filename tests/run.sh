#!/usr/bin/env bash
# Runs a built bloodline against a throwaway home folder with a small dotfiles repository.
# Usage: tests/run.sh path/to/bloodline
set -u
bin=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
top=$(mktemp -d) || exit 1
top=$(cd "$top" && pwd -P) || exit 1
trap 'rm -rf "$top"' EXIT
export HOME="$top/my home"
unset DOTFILES XDG_STATE_HOME XDG_CONFIG_HOME
R="$HOME/.dotfiles" S="$HOME/.local/state/bloodline"
code="$HOME/Library/Application Support/Code/User"
put() { mkdir -p "$(dirname "$R/$1")"; echo "$2" > "$R/$1"; }
put README.md readme; put zshenv/.zshenv 'export A=1'; put jq/.jq 'def a: 1;'
put config/topgrade.toml 'a = 1'; put config/git/config '[user]'; put config/curlrc -s
ln -s curlrc "$R/config/.curlrc"
put config/litecli/history secret; put .gitignore config/litecli/history
put apps/vscode/settings.json '{}'; put apps/vscode/snippets/a.json '{}'
cat > "$R/bloodline.toml" <<'T'
[[link]]
from = "config"
to = "~/.config"
[[link]]
from = "zshenv/.zshenv"
to = "~/.zshenv"
[[link]]
from = "jq/.jq"
to = "~/.jq"
[[link]]
from = "apps/vscode"
to = "~/Library/Application Support/Code/User"
T
git -C "$R" init -q -b main
git -C "$R" config user.name t && git -C "$R" config user.email t@example.com
git -C "$R" add -A && git -C "$R" commit -qm start

pass=0 fail=0 out='' rc=0
run() { out=$("$bin" "$@" 2>&1 </dev/null); rc=$?; }
ok() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL %s (exit %s)\n%s\n' "$1" "$rc" "$out"; fi; }
tree() { (cd "$HOME" && find . -path ./.dotfiles/.git -prune -o -print | sort | while read -r f; do [ -L "$f" ] && echo "$f -> $(readlink "$f")" || { [ -f "$f" ] && cksum "$f" || echo "$f"; }; done); }

# Link everything by hand, except the ignored file.
(cd "$R/config" && find . \( -type f -o -type l \) ! -name history | while read -r f; do mkdir -p "$HOME/.config/$(dirname "$f")"; ln -sf "$R/config/${f#./}" "$HOME/.config/${f#./}"; done)
ln -sf "$R/zshenv/.zshenv" "$HOME/.zshenv"; ln -sf "$R/jq/.jq" "$HOME/.jq"
mkdir -p "$code/snippets"
ln -sf "$R/apps/vscode/settings.json" "$code/settings.json"
for f in "$R"/apps/vscode/snippets/*; do ln -sf "$f" "$code/snippets/$(basename "$f")"; done

rm -f "$R/.git/index.lock"; touch "$R/README.md"   # a stale index, which git status likes to rewrite
index=$(cksum "$R/.git/index")
before=$(tree)
run status; ok 'good links are all recognised' '[ $rc = 0 ] && [[ $out == *"links are in place"* ]]'

ok 'status leaves the good setup and git index alone' '[ "$before" = "$(tree)" ] && [ "$index" = "$(cksum "$R/.git/index")" ]'
run apply --dry-run; ok 'dry run does not create a record' '[ $rc = 0 ] && [ "$before" = "$(tree)" ]'
run apply; ok 'adopt links made by hand' '[ $rc = 0 ] && grep -Fxq "$HOME/.config/topgrade.toml" "$S/links"'

# Rename a hand-linked file, then rename the link made by apply.
T="$HOME/.config/topgrade.toml"
M="$HOME/.config/moved.toml"
git -C "$R" mv config/topgrade.toml config/moved.toml
before=$(tree)
run status; ok 'status names the leftover and suggests apply without writing' '[ $rc = 1 ] && [[ $out == *"leftover   ~/.config/topgrade.toml"* && $out == *"bloodline apply"* && $out != *"broken"* ]] && [ "$before" = "$(tree)" ]'
run apply --dry-run; ok 'dry run shows the rename and preserves links and record' '[ $rc = 0 ] && [[ $out == *"missing    ~/.config/moved.toml"* && $out == *"leftover   ~/.config/topgrade.toml"* ]] && [ "$before" = "$(tree)" ]'
run apply; ok 'replace a hand-made link after a rename' '[ $rc = 0 ] && [ ! -L "$T" ] && [ "$(readlink "$M")" = "$R/config/moved.toml" ] && ! grep -Fxq "$T" "$S/links"'
git -C "$R" mv config/moved.toml config/topgrade.toml
run apply; ok 'replace a link made by apply after a rename' '[ $rc = 0 ] && [ ! -L "$M" ] && [ "$(readlink "$T")" = "$R/config/topgrade.toml" ]'

rm "$T"; echo live > "$T"; rm "$HOME/.jq"
rm "$code/settings.json"; cp "$R/apps/vscode/settings.json" "$code/settings.json"
ln -sf /elsewhere "$HOME/.zshenv"; ln -s "$R/gone" "$HOME/.old"
index=$(cksum "$R/.git/index")
before=$(tree)
run status; ok 'a bad setup exits 1' '[ $rc = 1 ]'
ok 'a replaced link' '[[ $out == *"replaced   ~/.config/topgrade.toml"* ]]'
ok 'a missing link' '[[ $out == *"missing    ~/.jq"* ]]'
ok 'an identical real file, in a path with spaces' '[[ $out == *"unlinked   ~/Library/Application Support/Code/User/settings.json"* ]]'
ok 'a link to somewhere else' '[[ $out == *"elsewhere  ~/.zshenv (links to /elsewhere)"* ]]'
ok 'a broken link into the repository' '[[ $out == *"broken     ~/.old"* ]]'
ok 'the diff command it prints works' 'eval "$(echo "$out" | sed -n "s/^ *-> //p")" | grep -q "^> live"'
ok 'status changes nothing, including the git index' '[ "$before" = "$(tree)" ] && [ "$index" = "$(cksum "$R/.git/index")" ]'
echo x >> "$R/README.md"
run status; ok 'uncommitted changes' '[[ $out == *"1 uncommitted change in"* ]]'
for verb in add fix; do run $verb; ok "there is no $verb" '[ $rc != 0 ] && [ -f "$T" ] && [ ! -L "$T" ]'; done
before=$(tree)
run apply -n; ok 'dry run lists both conflicts without writing' '[ $rc = 1 ] && [[ $out == *"replaced   ~/.config/topgrade.toml"* && $out == *"elsewhere  ~/.zshenv"* ]] && [ "$before" = "$(tree)" ]'
run apply; ok 'conflicts prevent all changes' '[ $rc = 1 ] && [[ $out == *"2 paths need"* ]] && [ "$before" = "$(tree)" ]'
rm "$HOME/.zshenv"; ln -s "$R/gone" "$HOME/.zshenv"
before=$(tree)
run apply; ok 'one different file stops the entire plan' '[ $rc = 1 ] && [[ $out == *"1 path needs"* ]] && [ "$before" = "$(tree)" ]'
rm "$T"
run apply; ok 'missing, moved and identical paths become correct links' '[ $rc = 0 ] && [ "$(readlink "$T")" = "$R/config/topgrade.toml" ] && [ "$(readlink "$HOME/.jq")" = "$R/jq/.jq" ] && [ "$(readlink "$HOME/.zshenv")" = "$R/zshenv/.zshenv" ] && [ "$(readlink "$code/settings.json")" = "$R/apps/vscode/settings.json" ]'
ok 'apply reports an unrecorded broken link and leaves it alone' '[[ $out == *"broken     ~/.old"* ]] && [ "$(readlink "$HOME/.old")" = "$R/gone" ] && ! grep -Fxq "$HOME/.old" "$S/links"'
rm "$HOME/.old"

rm "$code/snippets/a.json"; rmdir "$code/snippets"; echo mine > "$code/snippets"
rm "$HOME/.jq"
before=$(tree)
run apply; ok 'a blocked parent stops the whole plan' '[ $rc = 1 ] && [[ $out == *"blocked    ~/Library/Application Support/Code/User/snippets/a.json"* ]] && [ "$before" = "$(tree)" ]'
rm "$code/snippets"
run apply; ok 'missing parent folders are made' '[ $rc = 0 ] && [ "$(readlink "$code/snippets/a.json")" = "$R/apps/vscode/snippets/a.json" ]'

# Fail after making the first missing link, using a fresh record.
export XDG_STATE_HOME="$HOME/new state"
record="$XDG_STATE_HOME/bloodline/links"
rm "$HOME/.config/curlrc" "$HOME/.config/git/config"
if [ "$(id -u)" != 0 ]; then
    chmod 555 "$HOME/.config/git"
    run apply
    chmod 755 "$HOME/.config/git"
    ok 'a failed step saves earlier progress and correct links' '[ $rc = 2 ] && [ -L "$HOME/.config/curlrc" ] && [ ! -L "$HOME/.config/git/config" ] && grep -Fxq "$HOME/.config/curlrc" "$record" && grep -Fxq "$HOME/.zshenv" "$record" && ! grep -Fxq "$HOME/.config/git/config" "$record"'
fi
run apply; ok 'retry finishes and records the remaining link under XDG_STATE_HOME' '[ $rc = 0 ] && [ "$(readlink "$HOME/.config/git/config")" = "$R/config/git/config" ] && grep -Fxq "$HOME/.config/git/config" "$record"'
run status; ok 'all links are correct after retry' '[ $rc = 0 ]'

# Switch from linking individual files to linking a whole folder.
cat >> "$R/bloodline.toml" <<'T'
[[link]]
from = "config/git"
to = "~/.config/git"
whole = true
T
echo mine > "$HOME/.config/git/local"
before=$(tree)
run apply; ok 'a folder with a real file stops apply' '[ $rc = 1 ] && [[ $out == *"replaced   ~/.config/git"* ]] && [ "$before" = "$(tree)" ]'
rm "$HOME/.config/git/local"
run apply; ok 'back up the intact folder before linking it' '[ $rc = 0 ] && [ "$(readlink "$HOME/.config/git")" = "$R/config/git" ] && [ "$(readlink "$XDG_STATE_HOME"/bloodline/backups/*/.config/git/config)" = "$R/config/git/config" ] && ! grep -Fxq "$HOME/.config/git/config" "$record"'

# A whole-folder link will be gone when its children are linked individually.
whole_config=$(cat "$R/bloodline.toml")
printf '%s\n' "$whole_config" | sed 's/whole = true/whole = false/' > "$R/bloodline.toml"
run apply; ok 'split a whole link into individual links' '[ $rc = 0 ] && [ ! -L "$HOME/.config/git" ] && [ "$(readlink "$HOME/.config/git/config")" = "$R/config/git/config" ]'
printf '%s\n' "$whole_config" > "$R/bloodline.toml"
run apply; ok 'link the folder again' '[ $rc = 0 ] && [ -L "$HOME/.config/git" ]'
mv "$R/config/git" "$R/config/new"
printf '%s\n' "$whole_config" | sed 's|from = "config/git"|from = "config/new"|; s/whole = true/whole = false/' > "$R/bloodline.toml"
before=$(tree)
run status; ok 'status plans past the broken parent' '[ $rc = 1 ] && [[ $out == *"missing    ~/.config/git/config"* && $out == *"leftover   ~/.config/git"* && $out == *"bloodline apply"* ]] && [ "$before" = "$(tree)" ]'
run apply -n; ok 'dry run plans past the broken parent' '[ $rc = 0 ] && [[ $out != *blocked* ]] && [ "$before" = "$(tree)" ]'
run apply; ok 'split a whole link after a repository rename' '[ $rc = 0 ] && [ ! -L "$HOME/.config/git" ] && [ "$(readlink "$HOME/.config/git/config")" = "$R/config/new/config" ]'

# A second repository shares the record but must leave the first one's links alone.
B="$HOME/other repo"
git init -q "$B"
printf '[[link]]\nfrom = "b"\nto = "~/b"\n' > "$B/bloodline.toml"
echo other > "$B/b"
export DOTFILES="$B"
run apply; ok 'another DOTFILES preserves recorded links' '[ $rc = 0 ] && [ -L "$T" ] && grep -Fxq "$T" "$record" && grep -Fxq "$HOME/b" "$record"'
unset DOTFILES
rm "$R/config/topgrade.toml"
run apply; ok 'returning to the first repository cleans up its own link' '[ $rc = 0 ] && [ ! -L "$T" ] && [ -L "$HOME/b" ] && grep -Fxq "$HOME/b" "$record"'

if [ "$(id -u)" != 0 ]; then
    rm "$R/apps/vscode/snippets/a.json"
    chmod 555 "$code/snippets"
    run apply
    chmod 755 "$code/snippets"
    ok 'failed leftover removal keeps its record' '[ $rc = 2 ] && [ -L "$code/snippets/a.json" ] && grep -Fxq "$code/snippets/a.json" "$record"'
    run apply; ok 'retry removes the leftover' '[ $rc = 0 ] && [ ! -L "$code/snippets/a.json" ] && ! grep -Fxq "$code/snippets/a.json" "$record"'
    put config/added content
    old_record=$(cksum "$record")
    chmod 555 "$XDG_STATE_HOME/bloodline"
    run apply
    chmod 755 "$XDG_STATE_HOME/bloodline"
    ok 'a failed record write preserves the previous record' '[ $rc = 2 ] && [ "$old_record" = "$(cksum "$record")" ]'
    run apply; ok 'retry records the new link' '[ $rc = 0 ] && [ -L "$HOME/.config/added" ] && grep -Fxq "$HOME/.config/added" "$record"'
fi

# Replace a directory tree with a file. Only folders emptied by this plan may go.
A="$HOME/.config/a"
put config/a/b one; put config/a/deeper/leaf two
run apply; ok 'set up a tree of recorded links' '[ $rc = 0 ] && [ -L "$A/b" ] && [ -L "$A/deeper/leaf" ]'
rm "$R/config/a/b" "$R/config/a/deeper/leaf"
rmdir "$R/config/a/deeper" "$R/config/a"
put config/a replacement
refuse_folder() {
    before=$(tree)
    run apply
    ok "a folder with $1 blocks all changes" '[ $rc = 1 ] && [[ $out == *"replaced   ~/.config/a"* ]] && [ "$before" = "$(tree)" ]'
}
echo mine > "$A/local"; refuse_folder 'a file'; rm "$A/local"
ln -s "$R/config/a" "$A/manual"; refuse_folder 'an unrecorded link'; rm "$A/manual"
ln -s "$HOME/b" "$A/foreign"; refuse_folder 'a foreign link'; rm "$A/foreign"
mkdir "$A/deeper/empty"; refuse_folder 'an empty subfolder'; rmdir "$A/deeper/empty"
rm "$A/b"; ln -s "$B/b" "$A/b"; refuse_folder 'a redirected recorded link'
rm "$A/b"; ln -s "$R/config/a/b" "$A/b"
before=$(tree)
run status; ok 'status suggests removing just the emptied folders' '[ $rc = 1 ] && [[ $out == *"bloodline apply"* && $out == *"leftover   ~/.config/a/b"* ]] && [ "$before" = "$(tree)" ]'
run apply --dry-run; ok 'dry run plans the folder to file transition' '[ $rc = 0 ] && [[ $out == *"~/.config/a/deeper"* ]] && [ "$before" = "$(tree)" ]'
run apply; ok 'replace only folders emptied of recorded links' '[ $rc = 0 ] && [ "$(readlink "$A")" = "$R/config/a" ] && ! grep -Fq "$A/" "$record"'
mkdir "$HOME/.config/empty"; put config/empty file
before=$(tree)
run apply; ok 'an already empty folder still blocks apply' '[ $rc = 1 ] && [[ $out == *"replaced   ~/.config/empty"* ]] && [ "$before" = "$(tree)" ]'

rmdir "$HOME/.config/empty"; rm "$R/config/empty"

# A folder emptied of leftovers stays unless a link takes its place: it may be the user's own.
X="$HOME/.config/cx"
put config/cx/x/b one; put config/cx/y two
run apply; ok 'set up links in two folders' '[ $rc = 0 ] && [ -L "$X/x/b" ] && [ -L "$X/y" ]'
rm -r "$R/config/cx/x"
run apply; ok 'an emptied folder no link needs is left in place' '[ $rc = 0 ] && [ ! -L "$X/x/b" ] && [ -d "$X/x" ] && [ -z "$(ls -A "$X/x")" ] && [ -L "$X/y" ]'

# A folder emptied of leftovers that can't be removed gets its last link back, so a retry finishes.
if [ "$(id -u)" != 0 ]; then
    C="$HOME/.config/c2"
    put config/c2/a one; put config/c2/p/b two
    run apply; ok 'set up a nested tree of recorded links' '[ $rc = 0 ] && [ -L "$C/a" ] && [ -L "$C/p/b" ]'
    rm -r "$R/config/c2"; put config/c2 replacement
    chmod 555 "$HOME/.config"
    run apply
    chmod 755 "$HOME/.config"
    ok 'a folder that cannot be removed gets its last leftover back' '[ $rc = 2 ] && [ ! -e "$C/a" ] && [ ! -L "$C/a" ] && [ "$(readlink "$C/p/b")" = "$R/config/c2/p/b" ] && grep -Fxq "$C/p/b" "$record" && ! grep -Fxq "$C/a" "$record"'
    run apply; ok 'retry replaces the emptied folder' '[ $rc = 0 ] && [ "$(readlink "$C")" = "$R/config/c2" ] && ! grep -Fq "$C/" "$record"'
fi

printf 'nonsense' >> "$R/bloodline.toml"; before=$(tree)
run status; ok 'a broken config stops everything' '[ $rc = 2 ] && [[ $out == *"bloodline.toml line"* ]] && [ "$before" = "$(tree)" ]'
run apply; ok 'apply rejects an invalid config before changing anything' '[ $rc = 2 ] && [[ $out == *"bloodline.toml line"* ]] && [ "$before" = "$(tree)" ]'

echo "$pass passed, $fail failed"
[ "$fail" = 0 ]
