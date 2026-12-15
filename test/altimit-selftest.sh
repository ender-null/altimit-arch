#!/usr/bin/env bash
# Self-check for the altimit save/restore tool. Needs GNU tar, zstd, gpg, git and sqlite3; runs in a throwaway dir.
#   docker run --rm -v "$PWD:/src" debian:stable-slim bash -c \
#     'apt-get update -qq && apt-get install -qq -y zstd gnupg git sqlite3 >/dev/null && /src/test/altimit-selftest.sh'
set -euo pipefail
tool=$(cd "$(dirname "$0")/.." && pwd)/profile/airootfs/usr/local/bin/altimit
t=$(mktemp -d)
export ALTIMIT_TEST=1 ALTIMIT_USER=$(id -un) ALTIMIT_HOME=$t/home ALTIMIT_SKEL=$t/skel \
  ALTIMIT_VENTOY=$t/ventoy ALTIMIT_STATE=$t/run ALTIMIT_WIFI=$t/wifi ALTIMIT_NOTICE=$t/notice ALTIMIT_PASSPHRASE=secret ALTIMIT_OPEN=$t
saves=$t/ventoy/altimit/save
ok() { echo "ok - $1"; }  # checks run under set -e: a failed check stops the script

# Stand-ins that record the login password instead of changing it.
mkdir "$t/bin"; printf '#!/bin/sh\ncat > "%s"\n' "$t/login" > "$t/bin/chpasswd"; printf '#!/bin/sh\ncat > "%s"\n' "$t/key" > "$t/bin/keyctl"
chmod +x "$t/bin/"*; export PATH=$t/bin:$PATH

mkdir -p "$t/skel" "$t/ventoy"; echo skel > "$t/skel/.profile"

"$tool" restore                                  # first boot: no saves yet -> fresh home
[[ -f $t/home/.profile ]]; ok "first boot copies skel"
[[ $(< "$t/login") == "$ALTIMIT_USER:secret" && $(< "$t/key") == secret ]]; ok "the login password starts as the passphrase"

mkdir -p "$t/home/code/app/node_modules/x" "$t/home/code/app/build" "$t/home/.npm/_cacache" "$t/home/.cache/junk"
echo 'console.log(1)' > "$t/home/code/app/index.js"
echo keep > "$t/home/code/app/build/out.txt"
# A git repo: ignored build output is left out, the same names are kept when git doesn't ignore them.
r="$t/home/code/repo"; mkdir -p "$r/dist" "$r/android/app/build" "$r/src/build" "$r/app/[id]/out" "$r/app/i/out" "$r/data"
git init -q "$r"; printf '/dist\n/android\n.env\n/data\n/app/\\[id\\]/out\n' > "$r/.gitignore"
for f in dist/a android/app/build/a android/app/keep src/build/keep 'app/[id]/out/a' app/i/out/keep data/keep .env; do echo x > "$r/$f"; done
echo dep > "$t/home/code/app/node_modules/x/i.js"
mkdir -p "$t/home/.vscode/extensions/x" "$t/home/.config/Code/User/globalStorage"; db=$t/home/.config/Code/User/globalStorage/state.vscdb
sqlite3 "$db" "CREATE TABLE ItemTable (key TEXT, value); INSERT INTO ItemTable VALUES ('extensions.lastSyncUserData', 1), ('settings.lastSyncUserData', 1)"
echo cached > "$t/home/.npm/_cacache/blob"
mkdir -m 700 "$t/wifi"; echo psk=pw > "$t/wifi/My Net.nmconnection"; chmod 600 "$t/wifi/My Net.nmconnection"
"$tool" save --all --quiet
[[ -f $saves/home.0.gpg && -f $saves/caches.0.gpg && -f $saves/wifi.0.gpg ]]; ok "save writes home, caches and Wi-Fi archives"
zstd -dq < "$saves/home.0.gpg" > /dev/null 2>&1 && exit 1; ok "archive is encrypted"

[[ $("$tool" save --quiet) == $'home: unchanged\nwifi: unchanged' ]]; ok "unchanged home and Wi-Fi are not rewritten"

echo 'console.log(2)' > "$t/home/code/app/index.js"; "$tool" save --quiet
echo 'console.log(3)' > "$t/home/code/app/index.js"; "$tool" save --quiet
echo 'console.log(4)' > "$t/home/code/app/index.js"; "$tool" save --quiet
[[ -f $saves/home.2.gpg && ! -e $saves/home.3.gpg ]]; ok "keeps exactly 3 saves"

# An earlier day's save survives any number of saves today.
touch -d yesterday "$saves/home.0.gpg"; yesterday=$(sha256sum < "$saves/home.0.gpg")
for i in 5 6 7 8; do echo "console.log($i)" > "$t/home/code/app/index.js"; "$tool" save --quiet; done
[[ $(sha256sum < "$saves/home.2.gpg") == "$yesterday" ]]; ok "keeps the last save from an earlier day"
"$tool" open 2 > /dev/null; [[ $(< "$t/altimit-save-2/code/app/index.js") == 'console.log(4)' ]]; ok "open unpacks an older save"
touch -d '2 days ago' "$saves/home.2.gpg"; touch -d yesterday "$saves/home.1.gpg" "$saves/home.0.gpg"; newest=$(sha256sum < "$saves/home.0.gpg")
printf 'my pass:word' | PAM_USER=$ALTIMIT_USER "$tool" remember-login   # what passwd runs
printf other | PAM_USER=someone-else "$tool" remember-login
[[ $(stat -c %a "$t/home/.config/altimit/login-password") == 600 ]]; ok "a new login password is kept, readable only by its owner"
for i in 3 4; do echo "console.log($i)" > "$t/home/code/app/index.js"; "$tool" save --quiet; done
[[ $(sha256sum < "$saves/home.2.gpg") == "$newest" ]]; ok "the next day, it moves on to the latest one from the day before"

rm -rf "$t/home" "$t/run" "$t/wifi"               # reboot: RAM is gone
"$tool" restore
[[ $(< "$t/login") == "$ALTIMIT_USER:my pass:word" && $(< "$t/key") == 'my pass:word' ]]; ok "a separate login password comes back; the passphrase still opens the save"
[[ $(< "$t/home/code/app/index.js") == 'console.log(4)' ]]; ok "restore brings back the latest save"
[[ -f $t/home/code/app/build/out.txt ]]; ok "a folder named build is kept"
[[ ! -e $t/home/code/app/node_modules && ! -e $t/home/.cache/junk ]]; ok "node_modules and .cache are left out"
[[ ! -e $t/home/.vscode/extensions && $(sqlite3 "$db" "SELECT key FROM ItemTable") == settings.lastSyncUserData ]]; ok "VS Code extensions are left out, and Settings Sync will download them again"
r=$t/home/code/repo
[[ ! -e $r/dist && ! -e $r/android/app/build && ! -e "$r/app/[id]/out" ]]; ok "build output that git ignores is left out"
[[ -f $r/android/app/keep && -f $r/src/build/keep && -f $r/app/i/out/keep && -f $r/data/keep && -f $r/.env && -d $r/.git ]]; ok "source, .env, data folders and git history are kept"
[[ -f $t/home/.npm/_cacache/blob ]]; ok "package caches are restored"
[[ $(stat -c %a "$t/wifi/My Net.nmconnection") == 600 && $(< "$t/wifi/My Net.nmconnection") == psk=pw ]]; ok "Wi-Fi passwords are restored, readable only by their owner"
[[ $("$tool" save --quiet) == $'home: unchanged\nwifi: unchanged' ]]; ok "no rewrite right after restore"

echo garbage > "$saves/home.0.gpg"; rm -rf "$t/home" "$t/run"
"$tool" restore 2>/dev/null
[[ $(< "$t/home/code/app/index.js") == 'console.log(3)' ]]; ok "corrupt newest save falls back to the previous one"

rm -rf "$t/home" "$t/run"
ALTIMIT_PASSPHRASE=wrong "$tool" restore 2>/dev/null
[[ -e $t/run/no-save && -f $t/home/.profile ]]; ok "wrong passphrase: empty home, saving off"
before=$(sha256sum "$saves"/home.*.gpg)
"$tool" save --quiet 2>/dev/null && exit 1; [[ $(sha256sum "$saves"/home.*.gpg) == "$before" ]]; ok "saves untouched while saving is off"

rm -rf "$saves"
"$tool" save --quiet 2>/dev/null && exit 1; ok "the timer never turns saving back on"
"$tool" save 2>/dev/null
[[ -f $saves/home.0.gpg && ! -e $t/run/no-save ]]; ok "save turns saving back on when the stick has no saves"

rm -rf "$t"
echo "all passed"
