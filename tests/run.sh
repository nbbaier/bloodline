#!/usr/bin/env bash
# Runs a built bloodline against a throwaway home folder with a small dotfiles repository.
# Usage: tests/run.sh path/to/bloodline
set -u
bin=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
top=$(mktemp -d) || exit 1
top=$(cd "$top" && pwd -P) || exit 1
trap 'rm -rf "$top"' EXIT
export HOME="$top/owner's home"
mkdir "$top/bin" && ln -s "$bin" "$top/bin/bloodline" || exit 1
export PATH="$top/bin:$PATH"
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
suggestion=$(printf '%s\n' "$out" | sed -n 's/^ *-> \(bloodline fix .*topgrade.toml.*\)$/\1/p')
out=$(eval "$suggestion" </dev/null 2>&1); rc=$?
ok 'the suggested fix runs as printed with spaces in HOME, shows the diff and stops without a terminal' '[ $rc = 2 ] && [[ $out == *"-a = 1"* && $out == *"+live"* && $out == *"--keep"* ]] && [ "$before" = "$(tree)" ]'
ok 'status changes nothing, including the git index' '[ "$before" = "$(tree)" ] && [ "$index" = "$(cksum "$R/.git/index")" ]'
echo x >> "$R/README.md"
run status; ok 'uncommitted changes' '[[ $out == *"1 uncommitted change in"* ]]'
run add "$T"; ok 'add refuses a path that is already managed' '[ $rc = 2 ] && [ -f "$T" ] && [ ! -L "$T" ]'
before=$(tree)
run apply -n; ok 'dry run lists both conflicts without writing' '[ $rc = 1 ] && [[ $out == *"replaced   ~/.config/topgrade.toml"* && $out == *"elsewhere  ~/.zshenv"* ]] && [ "$before" = "$(tree)" ]'
run apply; ok 'conflicts prevent all changes' '[ $rc = 1 ] && [[ $out == *"2 paths need"* ]] && [ "$before" = "$(tree)" ]'
run fix "$HOME/.jq"; ok 'fix leaves missing paths for apply' '[ $rc = 0 ] && [[ $out == *"bloodline apply"* ]] && [ "$before" = "$(tree)" ]'
run fix "$code/settings.json"; ok 'fix leaves identical files for apply' '[ $rc = 0 ] && [ "$before" = "$(tree)" ]'
run fix "$HOME/.old" --keep repo; ok 'fix refuses an unconfigured path' '[ $rc = 2 ] && [[ $out == *"bloodline.toml"* ]] && [ "$before" = "$(tree)" ]'
run fix "$HOME/.zshenv" --keep live; ok 'a foreign link cannot be kept as live' '[ $rc = 2 ] && [[ $out == *"only the repository"* ]] && [ "$before" = "$(tree)" ]'
run fix "$HOME/.zshenv" --keep repo; ok 'fix backs up the foreign link itself' '[ $rc = 0 ] && [ "$(readlink "$HOME/.zshenv")" = "$R/zshenv/.zshenv" ] && [ "$(readlink "$S"/backups/*/.zshenv)" = /elsewhere ]'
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
run fix "$code/snippets/a.json" --keep repo; ok 'fix explains a blocked parent' '[ $rc = 2 ] && [[ $out == *"not a folder"* ]] && [ "$before" = "$(tree)" ]'
rm "$code/snippets"
run apply; ok 'missing parent folders are made' '[ $rc = 0 ] && [ "$(readlink "$code/snippets/a.json")" = "$R/apps/vscode/snippets/a.json" ]'

# Adding files.
mkdir -p "$HOME/.config/new app"; echo hi > "$HOME/.config/new app/c.toml"; chmod 755 "$HOME/.config/new app/c.toml"
config_sum=$(cksum "$R/bloodline.toml")
run add "$HOME/.config/new app/c.toml"
ok 'add under a linked folder keeps permissions, links back and leaves the config alone' '[ $rc = 0 ] && [ "$(readlink "$HOME/.config/new app/c.toml")" = "$R/config/new app/c.toml" ] && [ -x "$R/config/new app/c.toml" ] && [ "$config_sum" = "$(cksum "$R/bloodline.toml")" ] && grep -Fxq "$HOME/.config/new app/c.toml" "$S/links"'
run status; ok 'status is clean after add under a linked folder' '[ $rc = 0 ]'
printf '# keep this comment\n' >> "$R/bloodline.toml"
echo rc > "$HOME/.foorc"
run add "$HOME/.foorc"
ok 'add elsewhere moves the file under home/ and appends an entry, keeping comments' '[ $rc = 0 ] && [ "$(readlink "$HOME/.foorc")" = "$R/home/.foorc" ] && [ "$(cat "$R/home/.foorc")" = rc ] && grep -q "# keep this comment" "$R/bloodline.toml" && [ "$(tail -2 "$R/bloodline.toml" | head -1)" = "from = \"home/.foorc\"" ] && grep -Fxq "$HOME/.foorc" "$S/links"'
run status; ok 'status is clean after add with a new entry' '[ $rc = 0 ]'
run undo; ok 'undo stops after an add instead of reversing an older run' '[ $rc = 2 ] && [[ $out == *"made by add"* && $out == *"nothing was changed"* ]] && [ -L "$HOME/.foorc" ]'
echo 'token = "abcd1234efgh5678"' > "$HOME/.barrc"
before=$(tree)
run add "$HOME/.barrc"
ok 'add refuses a secret without printing it' '[ $rc = 2 ] && [ ! -L "$HOME/.barrc" ] && [[ $out != *abcd1234* ]] && [ "$before" = "$(tree)" ]'
run add "$HOME/.barrc" --allow-secrets --as misc/barrc
ok 'add allows a made-up secret when told, and --as picks the place' '[ $rc = 0 ] && [ "$(readlink "$HOME/.barrc")" = "$R/misc/barrc" ] && grep -q abcd1234 "$R/misc/barrc"'
run status; ok 'status is clean after add --as' '[ $rc = 0 ]'
echo outside > "$top/outside-file"
run add "$top/outside-file"; ok 'add refuses a file outside the home folder without --as' '[ $rc = 2 ] && [[ $out == *"--as"* ]] && [ ! -L "$top/outside-file" ]'
run add "$top/outside-file" --as misc/outside
ok 'add --as takes a file outside the home folder' '[ $rc = 0 ] && [ "$(readlink "$top/outside-file")" = "$R/misc/outside" ]'
run status; ok 'status is clean after add of a file outside home' '[ $rc = 0 ]'
echo 'home/.ignored' >> "$R/.gitignore"
echo x > "$HOME/.ignored"
run add "$HOME/.ignored"; ok 'add refuses a file Git would ignore at its new place' '[ $rc = 2 ] && [[ $out == *".gitignore"* ]] && [ ! -L "$HOME/.ignored" ] && [ ! -e "$R/home/.ignored" ]'
rm "$HOME/.ignored"
mkdir -p "$HOME/.config/litecli"; echo x > "$HOME/.config/litecli/history"
run add "$HOME/.config/litecli/history"; ok 'add refuses to overwrite a repository file' '[ $rc = 2 ] && [ ! -L "$HOME/.config/litecli/history" ]'
rm "$HOME/.config/litecli/history"; rmdir "$HOME/.config/litecli"
mkdir -p "$HOME/Library/Preferences"; echo x > "$HOME/Library/Preferences/a.plist"
run add "$HOME/Library/Preferences/a.plist"; ok 'add refuses a preference file' '[ $rc = 2 ] && [[ $out == *defaults* ]] && [ ! -L "$HOME/Library/Preferences/a.plist" ]'
echo ds > "$HOME/.DS_Store"; before=$(tree)
run add "$HOME/.DS_Store"; ok 'add refuses a .DS_Store file, which bloodline never lists' '[ $rc = 2 ] && [[ $out == *".DS_Store"* ]] && [ "$before" = "$(tree)" ]' 
run add "$HOME/.foorc2" --as misc/.DS_Store; ok 'add refuses --as naming a .DS_Store file' '[ $rc = 2 ]' 
rm "$HOME/.DS_Store"
rm "$HOME/Library/Preferences/a.plist"
run add "$HOME/.zshenv"; ok 'add refuses what is already managed' '[ $rc = 2 ] && [ -L "$HOME/.zshenv" ]'
run add "$R/README.md"; ok 'add refuses a file inside the repository' '[ $rc = 2 ]'
run add "$HOME/.no-such-file"; ok 'add refuses a missing file' '[ $rc = 2 ]'
ln -s /elsewhere "$HOME/.linkrc"
run add "$HOME/.linkrc"; ok 'add refuses a link' '[ $rc = 2 ] && [ -L "$HOME/.linkrc" ]'
rm "$HOME/.linkrc"
run add "$HOME/.config"; ok 'add refuses a folder' '[ $rc = 2 ]'
run add "$HOME/.foorc" --as ../outside; ok 'add refuses --as outside the repository' '[ $rc = 2 ] && [ -L "$HOME/.foorc" ]'
run add "$HOME/.foorc" --as /absolute; ok 'add refuses an absolute --as' '[ $rc = 2 ]'
echo x > "$HOME/.badrc"
before=$(tree)
run add "$HOME/.badrc" --as .git/hooks/x; ok 'add refuses --as inside .git' '[ $rc = 2 ] && [[ $out == *".git"* ]] && [ ! -e "$R/.git/hooks/x" ] && [ "$before" = "$(tree)" ]'
run add "$HOME/.badrc" --as .GIT/hooks/x; ok 'add refuses --as inside .GIT (any case)' '[ $rc = 2 ] && [[ $out == *".git"* ]] && [ ! -e "$R/.GIT/hooks/x" ] && [ "$before" = "$(tree)" ]'
run add "$HOME/.badrc" --as zshenv/.zshenv/x; ok 'add refuses --as through an existing file' '[ $rc = 2 ] && [[ $out == *"is a file, not a folder"* ]] && [ "$before" = "$(tree)" ]'
rm "$HOME/.badrc"
if [ "$(id -u)" != 0 ]; then
    echo new > "$HOME/.failrc"
    old_config=$(cksum "$R/bloodline.toml"); old_record=$(cksum "$S/links")
    chmod 555 "$R"
    run add "$HOME/.failrc"
    chmod 755 "$R"
    ok 'a failed config write puts the file back' '[ $rc = 2 ] && [ ! -L "$HOME/.failrc" ] && [ "$(cat "$HOME/.failrc")" = new ] && [ ! -e "$R/home/.failrc" ] && [ "$old_config" = "$(cksum "$R/bloodline.toml")" ] && [ "$old_record" = "$(cksum "$S/links")" ]'
    chmod 555 "$S"
    run add "$HOME/.failrc" --as newdir/failrc
    chmod 755 "$S"
    ok 'a failed record write puts the file and config back and removes empty folders' '[ $rc = 2 ] && [ ! -L "$HOME/.failrc" ] && [ "$(cat "$HOME/.failrc")" = new ] && [ ! -e "$R/newdir" ] && [ "$old_config" = "$(cksum "$R/bloodline.toml")" ] && [ "$old_record" = "$(cksum "$S/links")" ]'
    mkdir "$HOME/ro"; echo ro > "$HOME/ro/file"
    chmod 555 "$HOME/ro"
    run add "$HOME/ro/file"
    chmod 755 "$HOME/ro"
    ok 'a failed move from a read-only folder removes empty folders it created' '[ $rc = 2 ] && [ ! -L "$HOME/ro/file" ] && [ "$(cat "$HOME/ro/file")" = ro ] && [ ! -e "$R/home/ro" ]'
    rm -r "$HOME/ro"
    rm "$HOME/.failrc"
fi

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
run fix "$HOME/.config/git" --keep live; ok 'a whole folder cannot be kept as live' '[ $rc = 2 ] && [ "$before" = "$(tree)" ]'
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

run fix "$HOME/.config/empty" --keep repo; ok 'fix refuses a folder where a file belongs' '[ $rc = 2 ] && [[ $out == *"folder where a file"* ]] && [ "$before" = "$(tree)" ]'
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

# Start with no state. The source is itself a relative link to an edited repository file.
export XDG_STATE_HOME="$HOME/fix state"
S="$XDG_STATE_HOME/bloodline"
F="$HOME/.config/.curlrc"
src="$R/config/curlrc"
echo uncommitted > "$src"; chmod 751 "$src"
rm "$F"; echo mine > "$F"; chmod 600 "$F"
before=$(tree)
run fix "$F" --keep bad; ok 'invalid choice changes nothing' '[ $rc = 2 ] && [ "$before" = "$(tree)" ]'
run fix '~/.config/.curlrc' --keep live
ok 'keep live preserves the repository link, its permissions and uncommitted backup' '[ $rc = 0 ] && [ "$(readlink "$F")" = "$R/config/.curlrc" ] && [ "$(readlink "$R/config/.curlrc")" = curlrc ] && [ "$(cat "$src")" = mine ] && [ "$(cat "$S"/backups/*/.dotfiles/config/curlrc)" = uncommitted ] && [ "$(stat -c %a "$src" 2>/dev/null || stat -f %Lp "$src")" = 751 ] && [ "$(tail -1 "$S/links")" = "$F" ]'
before=$(tree)
run fix "$F"; ok 'fix leaves a correct link alone' '[ $rc = 0 ] && [[ $out == *"already linked"* ]] && [ "$before" = "$(tree)" ]'

C="$code/settings.json"
rm "$C"; echo editor > "$C"
out=$(cd "$HOME" && "$bin" fix "Library/Application Support/Code/User/settings.json" --keep repo 2>&1 </dev/null); rc=$?
ok 'keep repo from a relative path with spaces backs up the live file and extends the record' '[ $rc = 0 ] && [ "$(readlink "$C")" = "$R/apps/vscode/settings.json" ] && [ "$(cat "$C")" = "{}" ] && [ "$(cat "$S"/backups/*/Library/"Application Support"/Code/User/settings.json)" = editor ] && grep -Fxq "$F" "$S/links" && grep -Fxq "$C" "$S/links"'

# A repository symlink must never redirect a write outside the repository.
echo outside > "$HOME/outside"; ln -s "$HOME/outside" "$R/config/external"
echo local > "$HOME/.config/external"
before=$(tree)
run fix "$HOME/.config/external" --keep live
ok 'keep live refuses a repository source pointing outside' '[ $rc = 2 ] && [[ $out == *"inside the repository"* ]] && [ "$before" = "$(tree)" ]'

echo x > "$HOME/.throughrc"
run add "$HOME/.throughrc" --as config/external/under
ok 'add refuses a place that leaves the repository through a link' '[ $rc = 2 ] && [ ! -L "$HOME/.throughrc" ]'
ln -s config "$R/alias"
run add "$HOME/.throughrc" --as alias/through
ok 'add refuses a place through a link inside the repository' '[ $rc = 2 ] && [ ! -e "$R/config/through" ]'
rm "$R/alias" "$HOME/.throughrc"

rm "$F"; printf 'first\nghp_madeupEXAMPLE00000000000\n' > "$F"
before=$(tree)
out=$("$bin" fix "$F" --keep live 2>&1 >"$top/diff" </dev/null); rc=$?
ok 'a token is refused and neither the warning nor the diff contains the value' '[ $rc = 2 ] && [[ $out == *"line 2:"*"access token"* && $out != *"ghp_"* && $out == *"--allow-secrets"* ]] && ! grep -q ghp_ "$top/diff" && grep -Fxq "+[redacted]" "$top/diff" && grep -q "first" "$top/diff" && [ "$before" = "$(tree)" ]'
run fix "$F" --keep live --allow-secrets; ok 'explicitly allow a made-up token' '[ $rc = 0 ] && [ -L "$F" ] && grep -q ghp_ "$src"'
rm "$F"; printf 'binary\0content' > "$F"
before=$(tree)
run fix "$F"; ok 'binary files have an explanation instead of a diff' '[ $rc = 2 ] && [[ $out == *"binary files"* && $out != *"content"* ]] && [ "$before" = "$(tree)" ]'
run fix "$F" --keep repo; ok 'keep repo works on binary files' '[ $rc = 0 ] && [ -L "$F" ]'

mkdir "$HOME/whole"; echo local > "$HOME/whole/file"
put whole/file repo
printf '\n[[link]]\nfrom = "whole"\nto = "~/whole"\nwhole = true\n' >> "$R/bloodline.toml"
run fix "$HOME/whole" --keep repo
ok 'keep repo backs up a real folder intact' '[ $rc = 0 ] && [ "$(readlink "$HOME/whole")" = "$R/whole" ] && [ "$(cat "$S"/backups/*/whole/file)" = local ]'

# The backups directory is writable but the record cannot be replaced.
if [ "$(id -u)" != 0 ]; then
    rm "$C"; echo local > "$C"
    old_record=$(cksum "$S/links")
    chmod 555 "$S"
    for keep in live repo; do
        run fix "$C" --keep "$keep"
        ok "a failed record write restores both versions for --keep $keep" '[ $rc = 2 ] && [ ! -L "$C" ] && [ "$(cat "$C")" = local ] && [ "$(cat "$R/apps/vscode/settings.json")" = "{}" ] && [ "$old_record" = "$(cksum "$S/links")" ]'
    done
    chmod 755 "$S"
fi

# Package lists, in a repository of their own. A fake tool stands in for a package manager.
P="$HOME/packages repo"
git init -q "$P"
printf 'a\n' > "$P/a"; mkdir "$P/packages"
printf 'a\nb\nruff\n' > "$P/packages/tools"; printf '# tools\n\nb \na\n' > "$P/packages/same"; printf 'zeta\n' > "$P/packages/broken"
printf '[[link]]\nfrom = "a"\nto = "~/pkg-a"\n' > "$P/bloodline.toml"
git -C "$P" add -A && git -C "$P" -c user.name=t -c user.email=t@example.com commit -qm start
ln -s "$P/a" "$HOME/pkg-a"
printf '#!/bin/sh\nprintf -- "- fakepm 1.0\\na 2\\nb 1\\ndatasette 3\\ncursor-usage 1\\n"\n' > "$top/bin/fakepm"; chmod +x "$top/bin/fakepm"
export DOTFILES="$P"
run status --packages; ok '--packages without a [[packages]] entry is an error' '[ $rc = 2 ] && [[ $out == *"no [[packages]] entries"* ]]'
printf '[[packages]]\ncommand = "fakepm list"\n' >> "$P/bloodline.toml"
run status; ok 'a package list without a file is a config error, even for plain status' '[ $rc = 2 ] && [[ $out == *"a [[packages]] entry has no"* ]]'
printf '[[link]]\nfrom = "a"\nto = "~/pkg-a"\n[[packages]]\nfile = "/etc/passwd"\ncommand = "fakepm list"\n' > "$P/bloodline.toml"
run apply; ok 'a package list outside the repository is a config error' '[ $rc = 2 ] && [[ $out == *"inside the repository"* ]]'
printf '[[link]]\nfrom = "a"\nto = "~/pkg-a"\n[[packages]]\nfile = "packages/dup"\ncommand = "printf a"\n[[packages]]\nfile = "./packages/dup"\ncommand = "printf b"\n' > "$P/bloodline.toml"
run status; ok 'two [[packages]] entries with the same file are a config error' '[ $rc = 2 ] && [[ $out == *"both use"* ]]'
printf '[[link]]\nfrom = "a"\nto = "~/pkg-a"\n[[packages]]\nfile = "packages/never"\ncommand = "touch plain-status-ran"\n' > "$P/bloodline.toml"
before=$(tree)
run status; ok 'plain status runs no package command' '[ $rc = 0 ] && [ ! -e "$P/plain-status-ran" ] && [ "$before" = "$(tree)" ]'
run status --short --packages; ok '--short and --packages together is an error and runs no command' '[ $rc = 2 ] && [ ! -e "$P/plain-status-ran" ] && [[ $out == *"--short and --packages"* ]]'
run status --packages; ok 'the same command runs with --packages' '[ -e "$P/plain-status-ran" ]'
rm "$P/plain-status-ran"
cat > "$P/bloodline.toml" <<'T'
[[link]]
from = "a"
to = "~/pkg-a"
[[packages]]
file = "packages/tools"
command = "fakepm list | grep -v '^-' | cut -d' ' -f1"
[[packages]]
file = "packages/same"
command = "printf 'b\na\n'"
[[packages]]
file = "packages/broken"
command = "false | printf 'alpha\n'"
[[packages]]
file = "packages/missing"
command = "printf 'x\ny\n'"
[[packages]]
file = "packages/absent"
command = "no-such-package-tool list"
T
index=$(cksum "$P/.git/index"); before=$(tree)
run status --packages
ok 'drift is listed under its list in both directions, with counts' '[[ $out == *"packages/tools: 2 not saved, 1 not installed"* && $out == *"  not saved      cursor-usage"* && $out == *"  not saved      datasette"* && $out == *"  not installed  ruff"* ]]'
ok 'a list differing only in order, blank lines, comments or trailing whitespace matches' '[[ $out != *"packages/same"* ]]'
ok 'a failing first pipeline stage is couldn'"'"'t check, with no drift' '[[ $out == *"packages/broken: couldn'"'"'t check (exit 1)"* && $out != *alpha* && $out != *zeta* ]]'
ok 'a missing tool is couldn'"'"'t check, never uninstalled packages' '[[ $out == *"packages/absent: couldn'"'"'t check (exit 127"*"command not found)"* ]]'
ok 'a list without a file reports everything installed as not saved and says so' '[[ $out == *"packages/missing: 2 not saved (the file doesn'"'"'t exist yet)"* && $out == *"  not saved      x"* && $out == *"  not saved      y"* ]]'
ok 'the other lists are still checked and counted, and the exit code is 2' '[[ $out == *"1 of 5 package lists match"* ]] && [ $rc = 2 ]'
ok 'status --packages writes nothing, including the git index' '[ "$before" = "$(tree)" ] && [ "$index" = "$(cksum "$P/.git/index")" ]'
cat > "$P/bloodline.toml" <<'T'
[[link]]
from = "a"
to = "~/pkg-a"
[[packages]]
file = "packages/tools"
command = "fakepm list | grep -v '^-' | cut -d' ' -f1"
[[packages]]
file = "packages/same"
command = "printf 'b\na\n'"
T
printf 'a\nb\n' > "$P/packages/tools"
run status --packages; ok 'drift with nothing that couldn'"'"'t be checked exits 1' '[ $rc = 1 ] && [[ $out == *"packages/tools: 2 not saved"* && $out != *"not installed"* && $out == *"1 of 2 package lists match"* ]]'
printf 'a\nb\ndatasette\ncursor-usage\n' > "$P/packages/tools"
run status --packages; ok 'with links and lists all matching, status --packages exits 0' '[ $rc = 0 ] && [[ $out == *"All 1 link is in place"* && $out == *"All 2 package lists match"* ]]'
unset DOTFILES

printf 'nonsense' >> "$R/bloodline.toml"; before=$(tree)
run status; ok 'a broken config stops everything' '[ $rc = 2 ] && [[ $out == *"bloodline.toml line"* ]] && [ "$before" = "$(tree)" ]'
run apply; ok 'apply rejects an invalid config before changing anything' '[ $rc = 2 ] && [[ $out == *"bloodline.toml line"* ]] && [ "$before" = "$(tree)" ]'

# `status --short`: one line for a shell prompt, silent when all is well.
homes=''
cant="can't check"
new_home() { sh=$(mktemp -d); homes="$homes $sh"; export HOME="$sh/home" XDG_STATE_HOME="$sh/state"; unset DOTFILES XDG_CONFIG_HOME; mkdir -p "$HOME"; SR="$HOME/.dotfiles"; }
srun() { out=$("$bin" "$@" </dev/null 2>"$sh/err"); rc=$?; err=$(cat "$sh/err"); }
sok() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL %s (exit %s)\nstdout: %s\nstderr: %s\n' "$1" "$rc" "$out" "$err"; fi; }

new_home
mkdir -p "$SR/config"; printf '[[link]]\nfrom = "config"\nto = "~/.config"\n' > "$SR/bloodline.toml"; echo one > "$SR/config/f"
git -C "$SR" init -q -b main; git -C "$SR" config user.name t; git -C "$SR" config user.email t@example.com
git -C "$SR" add -A; git -C "$SR" commit -qm start
mkdir -p "$HOME/.config"; ln -sf "$SR/config/f" "$HOME/.config/f"
before=$(tree)
idx=$(cksum "$SR/.git/index")
srun status --short
sok 'status --short prints nothing and exits 0 when all is well' '[ $rc = 0 ] && [ -z "$out" ] && [ -z "$err" ]'
sok 'status --short changes nothing, including the git index' '[ "$before" = "$(tree)" ] && [ "$idx" = "$(cksum "$SR/.git/index")" ]'
srun status -s
sok 'status -s is the same short form' '[ $rc = 0 ] && [ -z "$out" ] && [ -z "$err" ]'

rm "$HOME/.config/f"
srun status --short
sok 'status --short leaves out zeros and uses the singular' '[ $rc = 0 ] && [ "$out" = "1 link" ] && [ -z "$err" ]'
ln -sf "$SR/config/f" "$HOME/.config/f"; echo two > "$SR/config/g"; git -C "$SR" add -A; git -C "$SR" commit -qm g
ln -sf "$SR/config/g" "$HOME/.config/g"; rm "$HOME/.config/f" "$HOME/.config/g"
srun status --short
sok 'status --short uses the plural for two links' '[ $rc = 0 ] && [ "$out" = "2 links" ] && [ -z "$err" ]'

git init -q --bare "$sh/remote.git"; git -C "$SR" remote add origin "$sh/remote.git"; git -C "$SR" push -q -u origin main
for n in 1 2 3; do echo "$n" >> "$SR/config/f"; git -C "$SR" commit -qam "c$n"; done
echo dirty >> "$SR/config/g"; ln -sf "$SR/config/f" "$HOME/.config/f"
srun status --short
sok 'status --short reports links, uncommitted and unpushed on one line' '[ $rc = 0 ] && [ "$out" = "1 link, 1 uncommitted, 3 unpushed" ] && [ -z "$err" ]'

printf 'nonsense' >> "$SR/bloodline.toml"
srun status --short
sok 'status --short says cannot check on a broken config, nothing on stderr' '[ $rc = 0 ] && [ "$out" = "$cant" ] && [ -z "$err" ]'
srun status
sok 'plain status still explains a broken config and exits 2' '[ $rc = 2 ] && [ -z "$out" ] && [[ $err == *"bloodline.toml line"* ]]'
export DOTFILES="$sh/none"
srun status --short
sok 'status --short says cannot check on a missing repository' '[ $rc = 0 ] && [ "$out" = "$cant" ] && [ -z "$err" ]'

# A submodule: edits inside aren't counted, but a submodule moved to a new commit is.
unset DOTFILES; new_home
mkdir -p "$SR/config"; printf '[[link]]\nfrom = "config"\nto = "~/.config"\n' > "$SR/bloodline.toml"; echo one > "$SR/config/f"
git -C "$SR" init -q -b main; git -C "$SR" config user.name t; git -C "$SR" config user.email t@example.com
git -C "$SR" add -A; git -C "$SR" commit -qm start
mkdir -p "$HOME/.config"; ln -sf "$SR/config/f" "$HOME/.config/f"
SSR="$sh/subsrc"; mkdir -p "$SSR"; git -C "$SSR" init -q -b main
git -C "$SSR" config user.name t; git -C "$SSR" config user.email t@example.com
echo sub > "$SSR/subfile"; git -C "$SSR" add -A; git -C "$SSR" commit -qm sub
git -C "$SR" -c protocol.file.allow=always submodule add -q "$SSR" sub
git -C "$SR" commit -qm "add submodule"
echo dirty >> "$SR/sub/subfile"
srun status
sok 'plain status ignores an edit inside a submodule' '[ $rc = 0 ] && [[ $out == *"1 link is in place"* ]] && [[ $out != *uncommitted* ]] && [ -z "$err" ]'
srun status --short
sok 'status --short ignores an edit inside a submodule' '[ $rc = 0 ] && [ -z "$out" ] && [ -z "$err" ]'
git -C "$SR/sub" config user.name t; git -C "$SR/sub" config user.email t@example.com
git -C "$SR/sub" add -A; git -C "$SR/sub" commit -qm moved
srun status
sok 'plain status counts a submodule moved to a new commit' '[ $rc = 0 ] && [[ $out == *"1 uncommitted change"* ]]'
srun status --short
sok 'status --short counts a submodule moved to a new commit' '[ $rc = 0 ] && [ "$out" = "1 uncommitted" ] && [ -z "$err" ]'

# One repository file or folder linked at two targets must not stop add.
new_home
mkdir -p "$SR/config" "$SR/zsh"; echo one > "$SR/config/f"; echo z > "$SR/zsh/rc"
printf '[[link]]\nfrom = "config"\nto = "~/.config"\n\n[[link]]\nfrom = "config"\nto = "~/mirror"\n\n[[link]]\nfrom = "zsh/rc"\nto = "~/.zshrc"\n\n[[link]]\nfrom = "zsh/rc"\nto = "~/.zshrc2"\n' > "$SR/bloodline.toml"
git -C "$SR" init -q -b main
srun apply; sok 'apply links one source at two targets' '[ $rc = 0 ] && [ -L "$HOME/mirror/f" ] && [ -L "$HOME/.zshrc2" ]'
echo rc > "$HOME/.foorc"
srun add "$HOME/.foorc"; sok 'add works when sources are linked at two targets' '[ $rc = 0 ] && [ "$(readlink "$HOME/.foorc")" = "$SR/home/.foorc" ]'
srun status; sok 'status is clean after that add' '[ $rc = 0 ]'

# Forgetting managed files and whole folders, in a clean throwaway home.
unset DOTFILES; new_home
FR="$SR" FS="$XDG_STATE_HOME/bloodline"
fmode() { stat -c %a "$1" 2>/dev/null || stat -f %Lp "$1"; }
mkdir -p "$FR/config/sub" "$FR/config/git" "$FR/whole/kar/nested" "$FR/zshenv" "$FR/apps/my app"
printf 'a = 1\n' > "$FR/config/top.toml"
printf 'nested = 1\n' > "$FR/config/sub/item.toml"; chmod 751 "$FR/config/sub/item.toml"
printf '[user]\n' > "$FR/config/git/config"
printf 'curl = 1\n' > "$FR/config/curlrc"
ln -s curlrc "$FR/config/.curlrc"
printf 'export Z=1\n' > "$FR/zshenv/.zshenv"
printf 'whole-k\n' > "$FR/whole/kar/nested/k.json"; chmod 755 "$FR/whole/kar/nested/k.json"
chmod 750 "$FR/whole/kar"
printf 'sp = 1\n' > "$FR/apps/my app/cfg.txt"
cat > "$FR/bloodline.toml" <<'T'
# top comment
[[link]]
from = "config"
to = "~/.config"

# comment above zshenv
[[link]] # header inline
from = "zshenv/.zshenv" # from inline
to = "~/.zshenv" # to inline

[[link]]
from = "whole/kar"
to = "~/.config/kar"
whole = true

[[link]]
from = "apps/my app/cfg.txt"
to = "~/Library/My App/cfg.txt"
T
git -C "$FR" init -q -b main; git -C "$FR" config user.name t; git -C "$FR" config user.email t@example.com
git -C "$FR" add -A; git -C "$FR" commit -qm start
run apply
ok 'forget fixture applies cleanly' '[ $rc = 0 ]'
run status
ok 'forget fixture starts clean' '[ $rc = 0 ]'

# Round trip: add FILE then forget FILE restores file, permissions, config, record and leaves no empty folders.
printf 'hello roundtrip\n' > "$HOME/.roundrc"
chmod 751 "$HOME/.roundrc"
rt_file_sum=$(cksum "$HOME/.roundrc")
rt_toml_sum=$(cksum "$FR/bloodline.toml")
rt_rec_sum=$(cksum "$FS/links")
run add "$HOME/.roundrc"
ok 'round trip add moves file into home/ and updates config and record' '[ $rc = 0 ] && [ "$(readlink "$HOME/.roundrc")" = "$FR/home/.roundrc" ] && [ -d "$FR/home" ]'
run forget "$HOME/.roundrc"
ok 'round trip forget restores file, permissions, config, record and removes empty folders' '[ $rc = 0 ] && [ ! -L "$HOME/.roundrc" ] && [ -f "$HOME/.roundrc" ] && [ "$(cksum "$HOME/.roundrc")" = "$rt_file_sum" ] && [ "$(fmode "$HOME/.roundrc")" = 751 ] && [ "$(cksum "$FR/bloodline.toml")" = "$rt_toml_sum" ] && [ "$(cksum "$FS/links")" = "$rt_rec_sum" ] && [ ! -e "$FR/home" ] && [[ $out == *"bloodline.toml"* ]]'
run status
ok 'status exits 0 after add+forget round trip' '[ $rc = 0 ]'
rm "$HOME/.roundrc"

# undo after forget stops at bloodline add and does not reverse the earlier apply.
before=$(tree)
run undo
ok 'undo after forget exits 2, points to bloodline add and changes nothing' '[ $rc = 2 ] && [[ $out == *"bloodline add"* && $out == *"nothing was changed"* ]] && [ -L "$HOME/.zshenv" ] && [ "$before" = "$(tree)" ]'
run undo --dry-run
ok 'undo --dry-run after forget also exits 2 and points to bloodline add' '[ $rc = 2 ] && [[ $out == *"bloodline add"* ]] && [ "$before" = "$(tree)" ]'

# Refusals: every refusal exits 2 and changes nothing.
before=$(tree)
run forget "$HOME/.not-managed"
ok 'forget refuses an unmanaged path' '[ $rc = 2 ] && [ "$before" = "$(tree)" ]'
run forget "$HOME/.config"
ok 'forget refuses a folder linked file by file' '[ $rc = 2 ] && [[ $out == *"one at a time"* ]] && [ "$before" = "$(tree)" ]'
run forget "$HOME/.config/git"
ok 'forget refuses a subfolder under a folder linked file by file' '[ $rc = 2 ] && [[ $out == *"one at a time"* ]] && [ "$before" = "$(tree)" ]'
run forget "$HOME/.config/kar/nested/k.json"
ok 'forget refuses a file inside a whole = true folder with guidance' '[ $rc = 2 ] && [[ $out == *"~/.config/kar"* && $out == *"whole = true"* && $out == *"apply"* ]] && [ "$before" = "$(tree)" ]'
run forget "$HOME/.config/.curlrc"
ok 'forget refuses when the repository file is itself a link' '[ $rc = 2 ] && [[ $out == *"link"* ]] && [ "$before" = "$(tree)" ]'

# Link not currently correct: missing, replaced, moved, foreign.
rm "$HOME/.zshenv"
before=$(tree)
run forget "$HOME/.zshenv"
ok 'forget refuses a missing link and points to apply' '[ $rc = 2 ] && [[ $out == *"apply"* ]] && [ "$before" = "$(tree)" ]'
printf 'changed\n' > "$HOME/.zshenv"
before=$(tree)
run forget "$HOME/.zshenv"
ok 'forget refuses a replaced link and points to fix' '[ $rc = 2 ] && [[ $out == *"fix"* ]] && [ "$before" = "$(tree)" ]'
rm "$HOME/.zshenv"; ln -s "$FR/config/top.toml" "$HOME/.zshenv"
before=$(tree)
run forget "$HOME/.zshenv"
ok 'forget refuses a moved link and points to apply' '[ $rc = 2 ] && [[ $out == *"apply"* ]] && [ "$before" = "$(tree)" ]'
rm "$HOME/.zshenv"; ln -s /elsewhere "$HOME/.zshenv"
before=$(tree)
run forget "$HOME/.zshenv"
ok 'forget refuses a foreign link and points to fix' '[ $rc = 2 ] && [[ $out == *"fix"* ]] && [ "$before" = "$(tree)" ]'
rm "$HOME/.zshenv"; ln -s "$FR/zshenv/.zshenv" "$HOME/.zshenv"

# Forgetting a file with its own entry deletes only that entry's lines; comments above stay byte-for-byte unchanged.
cat > "$sh/expected.toml" <<'T'
# top comment
[[link]]
from = "config"
to = "~/.config"

# comment above zshenv

[[link]]
from = "whole/kar"
to = "~/.config/kar"
whole = true

[[link]]
from = "apps/my app/cfg.txt"
to = "~/Library/My App/cfg.txt"
T
head_before=$(git -C "$FR" rev-parse HEAD)
run forget '~/.zshenv'
ok 'forget with own entry restores file, keeps comments above byte-for-byte, removes empty folder and record' '[ $rc = 0 ] && [ ! -L "$HOME/.zshenv" ] && [ "$(cat "$HOME/.zshenv")" = "export Z=1" ] && [ ! -e "$FR/zshenv" ] && cmp -s "$FR/bloodline.toml" "$sh/expected.toml" && ! grep -Fxq "$HOME/.zshenv" "$FS/links" && [[ $out == *"removed its entry from bloodline.toml"* ]]'
ok 'forget leaves the repository deletion uncommitted' '[ "$(git -C "$FR" rev-parse HEAD)" = "$head_before" ] && git -C "$FR" status --porcelain | grep -q "zshenv/.zshenv"'
run status
ok 'status exits 0 after forgetting an individual entry' '[ $rc = 0 ]'

# Forgetting a file under a folder linked file by file leaves bloodline.toml unchanged and cleans up empty subfolders.
toml_before=$(cksum "$FR/bloodline.toml")
run forget "$HOME/.config/sub/item.toml"
ok 'forget under a file-by-file folder keeps permissions, leaves bloodline.toml unchanged and removes empty repo subfolder' '[ $rc = 0 ] && [ ! -L "$HOME/.config/sub/item.toml" ] && [ "$(cat "$HOME/.config/sub/item.toml")" = "nested = 1" ] && [ "$(fmode "$HOME/.config/sub/item.toml")" = 751 ] && [ ! -e "$FR/config/sub" ] && [ -d "$FR/config" ] && [ "$(cksum "$FR/bloodline.toml")" = "$toml_before" ] && ! grep -Fxq "$HOME/.config/sub/item.toml" "$FS/links" && [[ $out == *"bloodline.toml was not changed"* ]]'
run status
ok 'status exits 0 after forgetting a file under a linked folder' '[ $rc = 0 ]'

# Forgetting a whole = true folder restores the real folder with contents and permissions and deletes its entry.
run forget "$HOME/.config/kar"
ok 'forget of whole = true folder restores folder, contents, permissions, removes entry and empty repo parent' '[ $rc = 0 ] && [ ! -L "$HOME/.config/kar" ] && [ -d "$HOME/.config/kar" ] && [ "$(fmode "$HOME/.config/kar")" = 750 ] && [ "$(cat "$HOME/.config/kar/nested/k.json")" = "whole-k" ] && [ "$(fmode "$HOME/.config/kar/nested/k.json")" = 755 ] && [ ! -e "$FR/whole" ] && ! grep -q "whole/kar" "$FR/bloodline.toml" && ! grep -Fxq "$HOME/.config/kar" "$FS/links"'
run status
ok 'status exits 0 after forgetting a whole = true folder' '[ $rc = 0 ]'

# Relative path with spaces works.
out=$(cd "$HOME" && "$bin" forget "Library/My App/cfg.txt" 2>&1 </dev/null); rc=$?
ok 'forget accepts a relative path with spaces' '[ $rc = 0 ] && [ ! -L "$HOME/Library/My App/cfg.txt" ] && [ "$(cat "$HOME/Library/My App/cfg.txt")" = "sp = 1" ] && [ ! -e "$FR/apps" ]'
run status
ok 'status exits 0 after forgetting a path with spaces' '[ $rc = 0 ]'

# Forgetting the last file under a folder linked file by file removes that now-empty folder entry and keeps surrounding comments.
mkdir -p "$FR/cfg/app"
printf 'b = 1\n' > "$FR/cfg/app/b.conf"
cat >> "$FR/bloodline.toml" <<'T'

# comment above cfg
[[link]] # cfg entry
from = "cfg"
to = "~/.cfg"
# trailing comment
T
run apply
ok 'apply links the single file under the cfg folder entry' '[ $rc = 0 ] && [ "$(readlink "$HOME/.cfg/app/b.conf")" = "$FR/cfg/app/b.conf" ]'

# Refuses forgetting a file whose repository source is also linked at another target.
printf 'a = 1\n' > "$FR/cfg/app/a.conf"
printf 'z = 1\n' > "$FR/dup.rc"
saved_toml=$(cat "$FR/bloodline.toml")
cat >> "$FR/bloodline.toml" <<'T'

[[link]]
from = "cfg"
to = "~/mirror"

[[link]]
from = "dup.rc"
to = "~/.dup1"

[[link]]
from = "dup.rc"
to = "~/.dup2"
T
run apply
ok 'apply links shared sources to multiple targets' '[ $rc = 0 ] && [ "$(readlink "$HOME/mirror/app/a.conf")" = "$FR/cfg/app/a.conf" ] && [ "$(readlink "$HOME/.dup2")" = "$FR/dup.rc" ]'
before=$(tree)
run forget "$HOME/.cfg/app/a.conf"
ok 'forget refuses a folder file whose repository copy is also linked elsewhere' '[ $rc = 2 ] && [[ $out == *"~/mirror/app/a.conf"* ]] && [ "$before" = "$(tree)" ]'
run forget "$HOME/.dup1"
ok 'forget refuses an individual file whose repository copy is also linked elsewhere' '[ $rc = 2 ] && [[ $out == *"~/.dup2"* ]] && [ "$before" = "$(tree)" ]'
printf '%s\n' "$saved_toml" > "$FR/bloodline.toml"
# A repository link to the file being forgotten would be left pointing at nothing.
printf 'r = 1\n' > "$FR/cfg/app/real.conf"; ln -s real.conf "$FR/cfg/app/alias.conf"
run apply
before=$(tree)
run forget "$HOME/.cfg/app/real.conf"
ok 'forget refuses a file that another repository link points to' '[ $rc = 2 ] && [[ $out == *"cfg/app/alias.conf"*"links to cfg/app/real.conf"* ]] && [ "$before" = "$(tree)" ]'
rm "$HOME/.cfg/app/real.conf" "$HOME/.cfg/app/alias.conf" "$FR/cfg/app/real.conf" "$FR/cfg/app/alias.conf"
# The same holds for links inside a whole-folder link, in both directions.
mkdir -p "$FR/shared" "$FR/wapp"; printf 's = 1\n' > "$FR/shared/real"; ln -s ../shared/real "$FR/wapp/alias"; printf 'k = 1\n' > "$FR/wapp/keep"
printf '\n[[link]]\nfrom = "shared/real"\nto = "~/.real"\n\n[[link]]\nfrom = "wapp"\nto = "~/.wapp"\nwhole = true\n' >> "$FR/bloodline.toml"
run apply
before=$(tree)
run forget "$HOME/.real"
ok 'forget refuses a file that a link inside a whole folder points to' '[ $rc = 2 ] && [[ $out == *"wapp/alias"*"links to shared/real"* ]] && [ "$before" = "$(tree)" ]'
run forget "$HOME/.wapp"
ok 'forget refuses a whole folder holding a relative link out of it' '[ $rc = 2 ] && [[ $out == *"wapp/alias"*"would stop working if wapp moved"* ]] && [ "$before" = "$(tree)" ]'
rm "$FR/wapp/alias"; ln -s "$FR/wapp/keep" "$FR/wapp/alias"; before=$(tree)
run forget "$HOME/.wapp"
ok 'forget refuses a whole folder holding an absolute link into itself' '[ $rc = 2 ] && [[ $out == *"wapp/alias"*"would stop working"* ]] && [ "$before" = "$(tree)" ]'
rm "$FR/wapp/alias"; ln -s keep "$FR/wapp/alias"; printf 'ign/\n' > "$FR/wapp/.gitignore"; mkdir "$FR/wapp/ign"; ln -s ../../shared/real "$FR/wapp/ign/out"; before=$(tree)
run forget "$HOME/.wapp"
ok 'forget checks links Git ignores inside a whole folder' '[ $rc = 2 ] && [[ $out == *"wapp/ign/out"*"would stop working"* ]] && [ "$before" = "$(tree)" ]'
rm -r "$FR/wapp/ign" "$FR/wapp/.gitignore"; ln -s /etc/hosts "$FR/wapp/abs"
rm "$FR/wapp/alias"; ln -s keep "$FR/wapp/alias"
run forget "$HOME/.wapp"
ok 'forget moves a whole folder whose relative links stay inside it' '[ $rc = 0 ] && [ -d "$HOME/.wapp" ] && [ ! -L "$HOME/.wapp" ] && [ "$(readlink "$HOME/.wapp/alias")" = keep ] && [ "$(cat "$HOME/.wapp/alias")" = "k = 1" ]'
run forget "$HOME/.real"
ok 'forget moves the file once nothing links to it' '[ $rc = 0 ] && [ ! -L "$HOME/.real" ] && [ "$(cat "$HOME/.real")" = "s = 1" ]'
rm -rf "$HOME/.wapp" "$HOME/.real"
rm "$FR/cfg/app/a.conf" "$FR/dup.rc"
run apply
ok 'clean up shared-source links before last-file test' '[ $rc = 0 ] && [ ! -L "$HOME/mirror/app/a.conf" ] && [ ! -L "$HOME/.dup1" ]'

cat > "$sh/expected-last.toml" <<'T'
# top comment
[[link]]
from = "config"
to = "~/.config"

# comment above zshenv

# comment above cfg
# trailing comment
T
run forget "$HOME/.cfg/app/b.conf"
ok 'forget of last file under a folder entry restores file, removes now-empty entry and keeps comments byte-for-byte' '[ $rc = 0 ] && [ ! -L "$HOME/.cfg/app/b.conf" ] && [ "$(cat "$HOME/.cfg/app/b.conf")" = "b = 1" ] && [ ! -e "$FR/cfg" ] && cmp -s "$FR/bloodline.toml" "$sh/expected-last.toml" && ! grep -Fxq "$HOME/.cfg/app/b.conf" "$FS/links" && [[ $out == *"now-empty entry for cfg"* ]]'
run status
ok 'status exits 0 after forgetting the last file under a folder entry' '[ $rc = 0 ]'

# Refuses if forgetting would leave bloodline.toml with no [[link]] entries.
rm "$HOME/.config/git/config" "$FR/config/git/config" "$HOME/.config/curlrc" "$FR/config/curlrc" "$HOME/.config/.curlrc" "$FR/config/.curlrc"
rmdir "$FR/config/git"
run apply
ok 'prepare single remaining [[link]] entry for refusal check' '[ $rc = 0 ]'
before=$(tree)
run forget "$HOME/.config/top.toml"
ok 'forget refuses when removing the now-empty entry would leave no [[link]] entries' '[ $rc = 2 ] && [[ $out == *"no [[link]]"* ]] && [ -L "$HOME/.config/top.toml" ] && [ "$before" = "$(tree)" ]'

# Partway failures put everything back.
if [ "$(id -u)" != 0 ]; then
    printf 'roll\n' > "$HOME/.rollrc"
    run add "$HOME/.rollrc"
    ok 'prepare file for forget rollback checks' '[ $rc = 0 ] && [ -L "$HOME/.rollrc" ]'
    old_toml=$(cksum "$FR/bloodline.toml"); old_rec=$(cksum "$FS/links")
    chmod 555 "$FR/home"
    run forget "$HOME/.rollrc"
    chmod 755 "$FR/home"
    ok 'a failed move restores the link and leaves repo, config and record intact' '[ $rc = 2 ] && [ "$(readlink "$HOME/.rollrc")" = "$FR/home/.rollrc" ] && [ "$(cat "$FR/home/.rollrc")" = roll ] && [ "$old_toml" = "$(cksum "$FR/bloodline.toml")" ] && [ "$old_rec" = "$(cksum "$FS/links")" ]'
    chmod 555 "$FR"
    run forget "$HOME/.rollrc"
    chmod 755 "$FR"
    ok 'a failed config write restores repo file, link, config and record' '[ $rc = 2 ] && [ "$(readlink "$HOME/.rollrc")" = "$FR/home/.rollrc" ] && [ "$(cat "$FR/home/.rollrc")" = roll ] && [ "$old_toml" = "$(cksum "$FR/bloodline.toml")" ] && [ "$old_rec" = "$(cksum "$FS/links")" ]'
    chmod 555 "$FS"
    run forget "$HOME/.rollrc"
    chmod 755 "$FS"
    ok 'a failed record write restores config, repo file, link and record' '[ $rc = 2 ] && [ "$(readlink "$HOME/.rollrc")" = "$FR/home/.rollrc" ] && [ "$(cat "$FR/home/.rollrc")" = roll ] && [ "$old_toml" = "$(cksum "$FR/bloodline.toml")" ] && [ "$old_rec" = "$(cksum "$FS/links")" ]'
    run forget "$HOME/.rollrc"
    ok 'forget succeeds once permissions are restored' '[ $rc = 0 ] && [ ! -L "$HOME/.rollrc" ] && [ "$(cat "$HOME/.rollrc")" = roll ]'
    run status
    ok 'status exits 0 after rollback recovery and forget' '[ $rc = 0 ]'
fi
rm -rf $homes

if bash "$(dirname "$0")/undo.sh" "$bin"; then pass=$((pass + 1)); else fail=$((fail + 1)); fi
if bash "$(dirname "$0")/save.sh" "$bin"; then pass=$((pass + 1)); else fail=$((fail + 1)); fi
echo "$pass passed, $fail failed"
[ "$fail" = 0 ]
