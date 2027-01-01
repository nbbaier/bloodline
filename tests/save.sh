#!/usr/bin/env bash
# Exercise save with a local bare upstream, fake package lists and a disposable home.
set -eu
bin=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
top=$(mktemp -d)
top=$(cd "$top" && pwd -P)
trap 'rm -rf "$top"' EXIT
export HOME="$top/owner's home" GIT_ALLOW_PROTOCOL=file GIT_CONFIG_NOSYSTEM=1
unset DOTFILES XDG_STATE_HOME XDG_CONFIG_HOME GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
R="$HOME/.dotfiles"
remote="$HOME/remote.git"
mkdir -p "$R/config"
cd "$HOME"
g() { git -C "$R" "$@"; }
head_id() { g rev-parse HEAD; }
pushed() { git --git-dir="$remote" rev-parse main; }
pass=0 fail=0
run() { rc=0; out=$("$bin" save "$@" 2>&1 </dev/null) || rc=$?; }
ok() {
    if eval "$2"; then pass=$((pass + 1)); else
        fail=$((fail + 1))
        printf 'FAIL %s (exit %s)\n%s\n' "$1" "$rc" "$out"
    fi
}
decline() {
    rc=0
    out=$(python3 - "$bin" "$@" 2>&1 <<'PY'
import os, pty, subprocess, sys
master, slave = pty.openpty()
os.write(master, b"no\n")
sys.exit(subprocess.call([sys.argv[1], "save", *sys.argv[2:]], stdin=slave, timeout=15))
PY
    ) || rc=$?
}

interrupt_prompt() {
    rc=0
    out=$(python3 - "$bin" "$1" 2>&1 <<'PY'
import os, pty, select, signal, subprocess, sys
master, slave = pty.openpty()
with subprocess.Popen([sys.argv[1], "save", "packages", "missing"], stdin=slave,
                      stdout=subprocess.PIPE, stderr=subprocess.STDOUT) as proc:
    try:
        output = b""
        while b"[y/N]" not in output:
            if not select.select([proc.stdout], [], [], 10)[0]:
                raise TimeoutError("no prompt")
            chunk = os.read(proc.stdout.fileno(), 4096)
            if not chunk:
                raise RuntimeError(output)
            output += chunk
        proc.send_signal(getattr(signal, sys.argv[2]))
        output += proc.communicate(timeout=5)[0]
        sys.stdout.buffer.write(output)
        sys.exit(proc.returncode)
    finally:
        if proc.poll() is None:
            proc.kill()
PY
    ) || rc=$?
}

g init -q -b main
g config user.name test
g config user.email test@example.com
printf '[[link]]\nfrom = "config"\nto = "~/.config"\n' >"$R/bloodline.toml"
echo old >"$R/config/f"
echo private >"$R/.gitignore"
ln -s "$R/config/f" "$HOME/linked"
g add -A
g commit -qm start
echo new >"$R/config/f"
echo ignored >"$R/private"
echo fresh >"$R/new file"
run --yes
ok 'local commit includes new and edited files without a remote' '[ "$rc" = 0 ] && [[ $out == *"+fresh"* ]] && [ "$(g show HEAD:config/f)" = new ] && [ "$(g show "HEAD:new file")" = fresh ] && ! g ls-files --error-unmatch private &>/dev/null && [ "$(g log -1 --format=%s)" = "chore: sync dotfiles" ]'
echo local >"$R/other"
before=$(head_id)
run --yes --push
ok 'explicit push needs an upstream' '[ "$rc" = 2 ] && [[ $out == *"no remote branch"* ]] && [ "$(head_id)" = "$before" ]'
git init -q --bare -b main "$remote"
g remote add origin "$remote"
g push -qu origin main
run --yes -m "custom message"
ok 'plain save commits locally' '[ "$rc" = 0 ] && [ "$(pushed)" = "$before" ] && [ "$(g log -1 --format=%s)" = "custom message" ]'
run --yes config
ok 'a clean path does not push' '[ "$rc" = 0 ] && [[ $out == *"Nothing to commit"* ]] && [ "$(pushed)" = "$before" ]'
decline
ok 'push-only question' '[ "$rc" = 1 ] && [[ $out == *"Push unpushed commits?"* ]] && [ "$(pushed)" = "$before" ]'
run --yes
ok 'a second plain save pushes' '[ "$rc" = 0 ] && [ "$(pushed)" = "$(head_id)" ]'
run --yes
ok 'clean and up to date' '[ "$rc" = 0 ] && [[ $out == *"Nothing to push"* ]]'

mkdir -p "$R/packages" "$HOME/.config"
echo replaced >"$HOME/.config/f"
echo old >"$R/packages/tools"
printf '# keep this\nb\na\n' >"$R/packages/same"
echo original >"$R/packages/broken"
cat >>"$R/bloodline.toml" <<'T'
[[packages]]
file = "packages/tools"
command = "echo installed"
[[packages]]
file = "packages/same"
command = "printf 'a\nb\n'"
[[packages]]
file = "packages/broken"
command = "false | echo partial"
[[packages]]
file = "missing/empty"
command = "printf ''"
[[packages]]
file = "missing/new"
command = "echo fresh"
T
g add -A
g commit -qm lists
echo staged >"$R/packages/tools"
g add packages/tools
echo unstaged >"$R/packages/tools"
echo staged >"$R/other"
g add other
echo unstaged >"$R/other"
before=$(head_id)
index=$(cksum "$R/.git/index")
intact() {
    [ "$(head_id)" = "$before" ] && [ "$(cksum "$R/.git/index")" = "$index" ] &&
    [ "$(cat "$R/packages/tools")" = unstaged ] && [ ! -e "$R/missing" ] && [ ! -e "$R/.git/index.lock" ]
}
run --yes packages nope
ok 'an unknown path aborts the entire save' '[ "$rc" = 2 ] && [[ $out == *"nope"* ]] && intact'
run --yes "$R/nope"
ok 'reject a missing absolute path' '[ "$rc" = 2 ] && [[ $out == *"nope"* ]] && intact'
echo busy >"$R/.git/index.lock"
run --yes
ok 'explain an existing Git lock without removing it' '[ "$rc" = 2 ] && [[ $out == *"index.lock"*"Git command"*"interrupted"*"remove"* ]] && [ "$(cat "$R/.git/index.lock")" = busy ]'
rm "$R/.git/index.lock"
run
ok 'non-terminal stops and restores' '[ "$rc" = 2 ] && [[ $out == *"--yes"* && $out == *"put back"* ]] && intact'
echo ghp_madeUpToken1234567890 >"$R/secret"
run --yes
ok 'secret refusal puts lists back with staged edits intact' '[ "$rc" = 2 ] && [[ $out == *"put back"* && $out != *"ghp_"* ]] && intact'
rm "$R/secret"
decline -p
ok 'decline restores the working copy and index byte for byte' '[ "$rc" = 1 ] && [[ $out == *"Commit these changes and push"* && $out == *"put back"* ]] && intact'
for sig in SIGHUP SIGTERM SIGINT; do
    interrupt_prompt "$sig"
    ok "$sig at the question restores lists and both indexes" '[ "$rc" = 2 ] && [[ $out == *"put back"* ]] && intact && [ ! -e "$R/.git/index.lock.bloodline" ]'
done
printf '#!/bin/sh\necho private-hook-output >&2\nexit 1\n' >"$R/.git/hooks/pre-commit"
chmod +x "$R/.git/hooks/pre-commit"
run --yes
ok 'rejected hook restores lists and index' '[ "$rc" = 2 ] && [[ $out == *"put back"* && $out == *"commit hook"*"git commit"* && $out != *"private-hook-output"* ]] && intact'
rm "$R/.git/hooks/pre-commit"
for marker in MERGE_HEAD rebase-merge rebase-apply; do
    if [ "$marker" = MERGE_HEAD ]; then head_id >"$R/.git/$marker"; else mkdir "$R/.git/$marker"; fi
    run --yes
    ok "refuse $marker" '[ "$rc" = 2 ] && [[ $out == *"merge or rebase"* ]] && intact'
    if [ "$marker" = MERGE_HEAD ]; then rm "$R/.git/$marker"; else rmdir "$R/.git/$marker"; fi
done
g remote set-url origin "$HOME/absent.git"
run -p --yes
ok 'failed fetch before commit' '[ "$rc" = 2 ] && [[ $out == *"fetch"* ]] && intact'
run --yes packages
ok 'refresh only selected lists without a network' '[ "$rc" = 0 ] && [ "$(g show HEAD:packages/tools)" = installed ] && [ ! -e "$R/missing" ] && [ "$(g diff-tree --no-commit-id -r --name-only HEAD)" = packages/tools ]'
ok 'matching list unchanged and failed pipeline skipped' '[[ $out == *"warning: packages/broken"* ]] && [ "$(head -1 "$R/packages/same")" = "# keep this" ] && [ "$(cat "$R/packages/broken")" = original ]'
ok 'replaced link warning' '[[ $out == *"replaced"* && $out == *"~/.config/f"* && $out == *"bloodline fix"* ]]'
ok 'other staged and unstaged edits survive' '[ "$(g show :other)" = staged ] && [ "$(cat "$R/other")" = unstaged ] && [ "$(g show HEAD:other)" = local ]'
g remote set-url origin "$remote"
echo linked >"$HOME/linked"
run --yes "$HOME/linked"
ok 'linked home path' '[ "$rc" = 0 ] && [ "$(g show HEAD:config/f)" = linked ] && [ "$(g show :other)" = staged ] && [ ! -e "$R/missing" ]'
cat >"$R/.git/hooks/pre-commit" <<'HOOK'
#!/bin/sh
echo formatted >config/f
git add config/f
HOOK
chmod +x "$R/.git/hooks/pre-commit"
echo unformatted >"$R/config/f"
run --yes config
ok 'partial save keeps hook formatting and unrelated staging' '[ "$rc" = 0 ] && [ "$(g show HEAD:config/f)" = formatted ] && [ "$(g show :config/f)" = formatted ] && [ "$(g show :other)" = staged ] && [ "$(cat "$R/other")" = unstaged ]'
rm "$R/.git/hooks/pre-commit"
echo sub >"$R/config/f"
echo root >"$R/f"
cd "$R/config"
run --yes f
ok 'prefer current folder' '[ "$rc" = 0 ] && [ "$(g show HEAD:config/f)" = sub ] && [ -z "$(g ls-files -- f)" ]'
echo fallback >"$R/config/f"
run --yes config/f
ok 'fall back to root when inside a subfolder' '[ "$rc" = 0 ] && [ "$(g show HEAD:config/f)" = fallback ]'
cd "$HOME"
echo wild >"$R/[abc]"
echo unrelated >"$R/a"
run --yes '[abc]' f
ok 'multiple literal paths exclude unrelated files' '[ "$rc" = 0 ] && [ "$(g show "HEAD:[abc]")" = wild ] && [ "$(g show HEAD:f)" = root ] && [ -z "$(g ls-files -- a)" ]'
run --push --yes
ok 'explicit push includes earlier commits and missing lists' '[ "$rc" = 0 ] && [ "$(head_id)" = "$(pushed)" ] && [ "$(g show HEAD:missing/new)" = fresh ] && [ "$(g cat-file -s HEAD:missing/empty)" = 0 ] && [ -f "$R/missing/empty" ]'

token=ghp_madeUpToken1234567890
before=$(pushed)
echo "$token" >>"$R/config/f"
run -p --yes
ok 'changed line blocks a push without printing its value' '[ "$rc" = 2 ] && [[ $out == *"config/f: line 2:"*"access token"* && $out != *"$token"* ]] && [ "$(head_id)" = "$before" ]'
g restore config/f
echo "$token" >"$R/new credential"
run --push --yes
ok 'new file blocks a push' '[ "$rc" = 2 ] && [[ $out == *"new credential"* && $out != *"$token"* ]] && [ "$(pushed)" = "$before" ]'
run --allow-secrets --yes
ok 'override allows commit and redacts diff' '[ "$rc" = 0 ] && [[ $out == *"redacted"* && $out != *"$token"* ]]'
bad=$(head_id)
rm "$R/new credential"
run --yes
ok 'deleting the token is safe' '[ "$rc" = 0 ] && [[ $out != *"$token"* ]]'
run --yes
ok 'an intermediate commit still blocks a push' '[ "$rc" = 2 ] && [[ $out == *"$bad"*"new credential"* && $out != *"$token"* ]] && [ "$(pushed)" = "$before" ]'
run --yes -p config --allow-secrets
ok 'explicit push on clean paths includes earlier commits with override' '[ "$rc" = 0 ] && [[ $out != *"$token"* ]] && [ "$(pushed)" = "$(head_id)" ]'

printf '#!/bin/sh\nexit 1\n' >"$remote/hooks/pre-receive"
chmod +x "$remote/hooks/pre-receive"
before=$(head_id)
echo later >"$R/other"
run -p --yes
ok 'rejected push keeps the new commit' '[ "$rc" = 2 ] && [[ $out == *"kept locally"*"pushed"*"git push"* ]] && [ "$(head_id)" != "$before" ] && [ "$(pushed)" = "$before" ] && [ "$(g show HEAD:other)" = later ]'
rm "$remote/hooks/pre-receive"
after=$(head_id)
run --yes
ok 'retry pushes without another commit' '[ "$rc" = 0 ] && [ "$(head_id)" = "$after" ] && [ "$(pushed)" = "$after" ]'

before=$(pushed)
cat >"$R/.git/hooks/pre-commit" <<'HOOK'
#!/bin/sh
echo ghp_madeUpToken1234567890 >from-hook
git add from-hook
HOOK
chmod +x "$R/.git/hooks/pre-commit"
echo hook >"$R/other"
run -p --yes
ok 'hook additions are checked before pushing' '[ "$rc" = 2 ] && [[ $out == *"from-hook"*"access token"* && $out != *"$token"* ]] && [ "$(pushed)" = "$before" ]'
rm "$R/.git/hooks/pre-commit"
run -p --yes --allow-secrets
ok 'override on a later push' '[ "$rc" = 0 ] && [ "$(pushed)" = "$(head_id)" ]'
g rm -q config/f
mkdir -p "$R/config"
cd "$R/config"
run --yes --push f
cd "$HOME"
after=$(head_id)
ok 'a staged deletion of the last managed file' '[ "$rc" = 0 ] && [ -z "$(g ls-tree HEAD -- config/f)" ] && [ "$(pushed)" = "$after" ]'

git clone -q "$remote" "$HOME/elsewhere"
echo remote >"$HOME/elsewhere/other"
git -C "$HOME/elsewhere" -c user.name=t -c user.email=t@example.com commit -qam remote
git -C "$HOME/elsewhere" push -q origin main
echo drift >"$R/packages/tools"
index=$(cksum "$R/.git/index")
run --push --yes
ok 'behind after fetch changes nothing' '[ "$rc" = 2 ] && [[ $out == *"behind"*"Pull"* ]] && [ "$(head_id)" = "$after" ] && [ "$(cat "$R/packages/tools")" = drift ] && [ "$(cksum "$R/.git/index")" = "$index" ]'

echo "save: $pass passed, $fail failed"
[ "$fail" = 0 ]
