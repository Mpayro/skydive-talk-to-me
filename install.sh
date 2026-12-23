#!/bin/bash
set -euo pipefail
umask 077
cd "$(dirname "$0")"

name='Skydive Talk to Me'
app="$HOME/Applications/$name.app"
data="$HOME/Library/Application Support/$name"
fail() { echo "$*" >&2; exit 1; }
[[ $(uname -s) == Darwin && $(uname -m) == arm64 ]] || fail 'An Apple silicon Mac is required.'
xcode-select -p >/dev/null 2>&1 || fail 'Run xcode-select --install, finish setup, then try again.'
# The README's update procedure keeps the old bundle available for rollback.
# A matching installed bundle can be reused in place.
swift_sources=(src/Panel.swift src/Position.swift src/Speech.swift src/Eleven.swift src/Background.swift)
resources=(src/voice.py src/send.py src/instructions.txt)
fingerprint=$( { echo 'bundle-version=4'; shasum -a 256 "${swift_sources[@]}" "${resources[@]}"; } | shasum -a 256)
mkdir -p "$HOME/Applications" "$data"
lock="$data/.install-lock"
mkdir "$lock" 2>/dev/null || fail "An installation is in progress. If none is running, remove $lock and retry."
tmp=
build=
new_venv=
cleanup() {
  [[ -z "$tmp" ]] || rm -rf "$tmp"
  [[ -z "$build" ]] || rm -rf "$build"
  if [[ -n "$new_venv" && ! "$new_venv" -ef "$data/.venv" ]]; then
    rm -rf "$new_venv"
  fi
  rmdir "$lock"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

bundle="$app/Contents"
if [[ -e "$app" || -L "$app" ]]; then
  [[ -x "$bundle/MacOS/TalkToMe" && -f "$bundle/Resources/install-fingerprint" &&
     $(cat "$bundle/Resources/install-fingerprint") == "$fingerprint" ]] ||
    fail "$app already exists. Quit it and move it aside before updating, as described in the README."
  if ps -axo comm= | grep -Fx "$app/Contents/MacOS/TalkToMe" >/dev/null; then
    fail "Quit $name before verifying this installation."
  fi
  echo 'Reusing the installed menu bar app…'
else
  echo 'Building the menu bar app…'
  build=$(mktemp -d "$HOME/Applications/.talk-to-me.XXXXXXXX")
  bundle="$build/$name.app/Contents"
  mkdir -p "$bundle/MacOS" "$bundle/Resources"
  /usr/bin/swiftc -O -parse-as-library "${swift_sources[@]}" -o "$bundle/MacOS/TalkToMe"
  cp "${resources[@]}" "$bundle/Resources/"
  printf '%s\n' "$fingerprint" > "$bundle/Resources/install-fingerprint"
  cat > "$bundle/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleName</key><string>$name</string>
<key>CFBundleIdentifier</key><string>io.github.mpayro.skydive-talk-to-me</string>
<key>CFBundleExecutable</key><string>TalkToMe</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>4</string>
<key>LSUIElement</key><true/>
<key>LSMultipleInstancesProhibited</key><true/>
</dict></plist>
PLIST
  # Seal the complete local app, including its scripts, after all resources exist.
  /usr/bin/codesign --force --sign - --timestamp=none "${bundle%/Contents}"
fi
/usr/bin/codesign --verify --strict "${bundle%/Contents}" ||
  fail "App verification failed. Move the app aside and run the installer again."

# Verify the bootstrap executable, language pack, model and voices.
tmp=$(mktemp -d "$data/.install.XXXXXXXX")
cache="$data/downloads"
mkdir -p "$cache"

matches() {
  [[ -f "$1" && $(shasum -a 256 < "$1") == "$2  -" ]]
}

fetch() {
  local url=$1 file=$2 digest=$3
  [[ ! -L "$file" && ( ! -e "$file" || -f "$file" ) ]] || fail "Unexpected download destination: $file"
  if matches "$file" "$digest"; then return; fi
  curl -q -fsSL --proto '=https' --proto-redir '=https' --connect-timeout 15 \
    --speed-limit 2048 --speed-time 90 --retry 2 --retry-max-time 900 "$url" -o "$tmp/download"
  matches "$tmp/download" "$digest" || fail "Checksum mismatch for $url"
  # The temporary file and destination share the data filesystem.
  mv -f "$tmp/download" "$file"
}

echo 'Downloading the model and voices…'
base=https://huggingface.co/hexgrad/Kokoro-82M/resolve/f3ff3571791e39611d31c381e3a41a3af07b4987
fetch "$base/config.json" "$data/config.json" 5abb01e2403b072bf03d04fde160443e209d7a0dad49a423be15196b9b43c17f
fetch "$base/kokoro-v1_0.pth" "$data/kokoro-v1_0.pth" 496dba118d1a58f5f3db2efc88dbdc216e0483fc89fe6e47ee1f2c53f18ad1e4
fetch "$base/voices/af_heart.pt" "$data/af_heart.pt" 0ab5709b8ffab19bfd849cd11d98f75b60af7733253ad0d67b12382a102cb4ff
fetch "$base/voices/am_michael.pt" "$data/am_michael.pt" 9a443b79a4b22489a5b0ab7c651a0bcd1a30bef675c28333f06971abbd47bd37
fetch "$base/voices/em_alex.pt" "$data/em_alex.pt" 5eac53f767c3f31a081918ba531969aea850bed18fe56419b804d642c6973431
fetch "$base/voices/ef_dora.pt" "$data/ef_dora.pt" d9d69b0f8a2b87a345f269d89639f89dfbd1a6c9da0c498ae36dd34afcf35530

echo 'Preparing the local speech engine…'
python="$data/.venv/bin/python"
if [[ -e "$data/.venv" || -L "$data/.venv" ]]; then
  [[ -x "$python" ]] || fail "Existing speech environment is incomplete. Move $data/.venv aside and retry."
  echo 'Reusing the existing speech environment…'
else
  fetch 'https://files.pythonhosted.org/packages/8a/fa/f379be661316698f877e78f4c51e5044be0b6f390803387237ad92c4057f/uv-0.11.7-py3-none-macosx_11_0_arm64.whl' \
    "$cache/uv.whl" 162fa961a9a081dcea6e889c79f738a5ae56507047e4672964972e33c301bea9
  uv="$tmp/uv"
  unzip -p "$cache/uv.whl" '*/scripts/uv' > "$uv"
  chmod 700 "$uv"
  english=en_core_web_sm-3.8.0-py3-none-any.whl
  fetch "https://github.com/explosion/spacy-models/releases/download/en_core_web_sm-3.8.0/$english" \
    "$cache/$english" 1932429db727d4bff3deed6b34cfc05df17794f4a52eeb26cf8928f7c1a0fb85
  # A venv contains absolute paths. Build it at its permanent location and
  # publish only a symlink once the worker has passed its offline smoke test.
  new_venv=$(mktemp -d "$data/.venv-build.XXXXXXXX")
  run_uv() {
    local var
    local -a options=()
    for var in HTTPS_PROXY HTTP_PROXY ALL_PROXY NO_PROXY https_proxy http_proxy all_proxy no_proxy SSL_CERT_FILE SSL_CERT_DIR; do
      if [[ -n "${!var:-}" ]]; then options+=("$var=${!var}"); fi
    done
    env -i ${options[@]+"${options[@]}"} HOME="$HOME" PATH=/usr/bin:/bin UV_PYTHON_INSTALL_DIR="$data/python" \
      UV_CACHE_DIR="$data/uv-cache" UV_HTTP_TIMEOUT=60 UV_HTTP_RETRIES=3 \
      "$uv" --no-config "$@"
  }
  run_uv venv --managed-python --no-project --allow-existing --python 3.12 "$new_venv"
  python="$new_venv/bin/python"
  run_uv pip install --compile-bytecode --python "$python" "$cache/$english" spacy==3.8.16 kokoro==0.9.4 'misaki[en]==0.9.4' \
    transformers==4.49.0 torch==2.14.1 soundfile==0.14.0
  run_uv pip check --python "$python"
fi

echo 'Testing speech without playing audio…'
env -i HOME="$HOME" PATH=/usr/bin:/bin LANG=en_US.UTF-8 HF_HUB_OFFLINE=1 TRANSFORMERS_OFFLINE=1 \
  HF_HUB_DISABLE_IMPLICIT_TOKEN=1 HF_HUB_DISABLE_TELEMETRY=1 \
  "$python" -IB -W ignore "$bundle/Resources/voice.py" "$data" --worker </dev/null | grep -qx READY ||
  fail "Offline speech test failed. If the existing environment is broken, move $data/.venv aside and retry."
if [[ -n "$new_venv" ]]; then
  ln -s "$(basename "$new_venv")" "$data/.venv"
  new_venv=
fi
if [[ -n "$build" ]]; then
  [[ ! -e "$app" && ! -L "$app" ]] || fail "$app appeared during installation. Move it aside and retry."
  mv "$build/$name.app" "$app"
fi
echo "Ready. Open $app, then click the speech bubble in the menu bar."
