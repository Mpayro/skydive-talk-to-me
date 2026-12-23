#!/bin/bash
# Exercise installer control flow without real downloads, compilation or installation.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
fixture=$(mktemp -d "${TMPDIR:-/tmp}/talk-install.XXXXXXXX")
trap 'rm -rf "$fixture"' EXIT
export HOME="$fixture/home"
mkdir -p "$HOME" "$fixture/bin" "$fixture/repo"
cp -R "$repo/src" "$fixture/repo/"
digest=$(printf fixture | shasum -a 256 | cut -d ' ' -f 1)
sed -E "s/[[:xdigit:]]{64}/$digest/g; s@/usr/bin/(swiftc|codesign)@$fixture/bin/\\1@g" \
  "$repo/install.sh" > "$fixture/repo/install.sh"
export PATH="$fixture/bin:/usr/bin:/bin"
cat > "$fixture/bin/uname" <<'EOF'
#!/bin/bash
case "$1" in -s) echo Darwin;; -m) echo arm64;; esac
EOF
cat > "$fixture/bin/xcode-select" <<'EOF'
#!/bin/bash
exit 0
EOF
cat > "$fixture/bin/swiftc" <<'EOF'
#!/bin/bash
echo build >> "$HOME/log"
while [[ "$1" != -o ]]; do shift; done
printf executable > "$2"
chmod +x "$2"
EOF
cat > "$fixture/bin/codesign" <<'EOF'
#!/bin/bash
set -eu
app="${@: -1}"
[[ -f "$app/Contents/Info.plist" && -f "$app/Contents/Resources/install-fingerprint" ]]
case "$1" in
  --force) touch "$app/signed" ;;
  --verify) [[ -e "$app/signed" && ! -e "$HOME/verify-fail" ]] ;;
  *) exit 1 ;;
esac
EOF
cat > "$fixture/bin/curl" <<'EOF'
#!/bin/bash
echo download >> "$HOME/log"
while [[ "$1" != -o ]]; do shift; done
if [[ -f "$HOME/network-fail" ]]; then printf partial > "$2"; exit 22; fi
if [[ -f "$HOME/bad-download" ]]; then printf corrupt > "$2"; exit 0; fi
printf fixture > "$2"
EOF
cat > "$fixture/bin/unzip" <<'EOF'
#!/bin/bash
cat <<'UV'
#!/bin/bash
set -e
echo uv >> "$HOME/log"
if [[ "$2" == venv ]]; then
  dir="${@: -1}"
  mkdir -p "$dir/bin"
  cat > "$dir/bin/python" <<'PY'
#!/bin/bash
[[ ! -f "$HOME/worker-fail" ]] || exit 1
echo READY
PY
  chmod +x "$dir/bin/python"
fi
UV
EOF
chmod +x "$fixture/bin/"*
run() { /bin/bash "$fixture/repo/install.sh"; }
app="$HOME/Applications/Skydive Talk to Me.app"
data="$HOME/Library/Application Support/Skydive Talk to Me"

touch "$HOME/verify-fail"
if run; then echo 'Expected bundle verification to fail' >&2; exit 1; fi
[[ ! -e "$app" && ! -e "$data/.install-lock" && ! -e "$data/.venv" ]]
rm "$HOME/verify-fail"
touch "$HOME/network-fail"
if run; then echo 'Expected a failed download' >&2; exit 1; fi
[[ ! -e "$app" && ! -e "$data/.venv" && ! -e "$data/.install-lock" ]]
rm "$HOME/network-fail"
touch "$HOME/worker-fail"
if run; then echo 'Expected a failed worker' >&2; exit 1; fi
[[ ! -e "$app" && ! -e "$data/.venv" ]]
[[ -z $(find "$data" -name '.venv-build.*' -print) ]]
rm "$HOME/worker-fail"
run
[[ -x "$app/Contents/MacOS/TalkToMe" && -x "$data/.venv/bin/python" ]]
printf settings > "$data/settings"
cp "$HOME/log" "$HOME/log.before"
mv "$app/signed" "$HOME/signed"
if run; then echo 'Expected invalid existing app to be rejected' >&2; exit 1; fi
[[ ! -e "$app/signed" && -x "$app/Contents/MacOS/TalkToMe" ]]
mv "$HOME/signed" "$app/signed"
touch "$HOME/network-fail"
cat > "$fixture/bin/ps" <<'EOF'
#!/bin/bash
if [[ -f "$HOME/running" ]]; then echo "$HOME/Applications/Skydive Talk to Me.app/Contents/MacOS/TalkToMe"; fi
EOF
chmod +x "$fixture/bin/ps"
touch "$HOME/running"
if run; then echo 'Expected live app conflict' >&2; exit 1; fi
rm "$HOME/running"
run
cmp "$HOME/log" "$HOME/log.before"
[[ $(cat "$data/settings") == settings ]]

# A concurrent installer or an unknown app must leave the working files alone.
mkdir "$data/.install-lock"
if run; then echo 'Expected installation lock failure' >&2; exit 1; fi
rmdir "$data/.install-lock"
marker="$app/Contents/Resources/install-fingerprint"
mv "$marker" "$HOME/fingerprint"
if run; then echo 'Expected existing app conflict' >&2; exit 1; fi
mv "$HOME/fingerprint" "$marker"
touch "$HOME/worker-fail"
if run; then echo 'Expected existing worker failure' >&2; exit 1; fi
rm "$HOME/worker-fail"
cmp "$HOME/log" "$HOME/log.before"
[[ -x "$data/.venv/bin/python" && $(cat "$data/settings") == settings ]]

# A bad replacement cannot overwrite an existing file or change the app.
printf old > "$data/af_heart.pt"
rm "$HOME/network-fail"
touch "$HOME/bad-download"
if run; then echo 'Expected a checksum failure' >&2; exit 1; fi
[[ $(cat "$data/af_heart.pt") == old && -x "$app/Contents/MacOS/TalkToMe" ]]
rm "$HOME/bad-download"
run
[[ $(cat "$data/af_heart.pt") == fixture ]]

# A moved bundle leaves the stable engine usable when reinstalling.
mv "$app" "$HOME/relocated.app"
touch "$HOME/network-fail"
run
[[ -x "$HOME/relocated.app/Contents/MacOS/TalkToMe" && -x "$app/Contents/MacOS/TalkToMe" ]]
[[ $(cat "$data/settings") == settings ]]
echo 'Installer fixture passed.'
