#!/usr/bin/env bash
# Runs a built bloodline against a throwaway home folder with a small dotfiles repository.
# Usage: tests/run.sh path/to/bloodline
set -u
bin=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
top=$(mktemp -d)
top=$(cd "$top" && pwd -P)
trap 'rm -rf "$top"' EXIT
export HOME="$top/my home"
unset DOTFILES XDG_STATE_HOME XDG_CONFIG_HOME
R="$HOME/.dotfiles"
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

T="$HOME/.config/topgrade.toml"
rm "$T"; echo live > "$T"; rm "$HOME/.jq"
rm "$code/settings.json"; cp "$R/apps/vscode/settings.json" "$code/settings.json"
ln -sf /elsewhere "$HOME/.zshenv"; ln -s "$R/gone" "$HOME/.old"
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
for verb in apply add fix; do run $verb; ok "there is no $verb" '[ $rc != 0 ] && [ -f "$T" ] && [ ! -L "$T" ]'; done
printf 'nonsense' >> "$R/bloodline.toml"; before=$(tree)
run status; ok 'a broken config stops everything' '[ $rc = 2 ] && [[ $out == *"bloodline.toml line"* ]] && [ "$before" = "$(tree)" ]'

echo "$pass passed, $fail failed"
[ "$fail" = 0 ]
