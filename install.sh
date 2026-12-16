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
[[ ! -e "$app" && ! -L "$app" ]] || fail "$app already exists. Quit it and move it aside before reinstalling."
mkdir -p "$HOME/Applications" "$data"
tmp=$(mktemp -d "$HOME/Applications/.talk-to-me.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT

echo 'Building the menu bar app…'
bundle="$tmp/$name.app/Contents"
mkdir -p "$bundle/MacOS" "$bundle/Resources"
/usr/bin/swiftc -O -parse-as-library src/Panel.swift src/Position.swift src/Speech.swift src/Eleven.swift src/Background.swift -o "$bundle/MacOS/TalkToMe"
cp src/voice.py src/send.py src/instructions.txt "$bundle/Resources/"
cat > "$bundle/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleName</key><string>$name</string>
<key>CFBundleIdentifier</key><string>io.github.mpayro.skydive-talk-to-me</string>
<key>CFBundleExecutable</key><string>TalkToMe</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>3</string>
<key>LSUIElement</key><true/>
<key>LSMultipleInstancesProhibited</key><true/>
</dict></plist>
PLIST

# Verify the bootstrap executable, language pack, model and voices.
fetch() {
  local url=$1 file=$2 digest=$3
  if [[ -f "$file" && $(shasum -a 256 < "$file") == "$digest  -" ]]; then return; fi
  curl -q -fsSL --proto '=https' --proto-redir '=https' --retry 2 "$url" -o "$tmp/download"
  [[ $(shasum -a 256 < "$tmp/download") == "$digest  -" ]] || fail "Checksum mismatch for $url"
  mv "$tmp/download" "$file"
}

echo 'Preparing the local speech engine…'
fetch 'https://files.pythonhosted.org/packages/8a/fa/f379be661316698f877e78f4c51e5044be0b6f390803387237ad92c4057f/uv-0.11.7-py3-none-macosx_11_0_arm64.whl' \
  "$tmp/uv.whl" 162fa961a9a081dcea6e889c79f738a5ae56507047e4672964972e33c301bea9
uv="$tmp/uv"
unzip -p "$tmp/uv.whl" '*/scripts/uv' > "$uv"
chmod 700 "$uv"
export UV_PYTHON_INSTALL_DIR="$data/python"
"$uv" --no-config venv --managed-python --no-project --allow-existing --python 3.12 "$data/.venv"
python="$data/.venv/bin/python"
english=en_core_web_sm-3.8.0-py3-none-any.whl
fetch "https://github.com/explosion/spacy-models/releases/download/en_core_web_sm-3.8.0/$english" \
  "$tmp/$english" 1932429db727d4bff3deed6b34cfc05df17794f4a52eeb26cf8928f7c1a0fb85
"$uv" --no-config pip install --compile-bytecode --python "$python" "$tmp/$english" spacy==3.8.16 kokoro==0.9.4 'misaki[en]==0.9.4' \
  transformers==4.49.0 torch==2.14.1 soundfile==0.14.0

echo 'Downloading the model and voices…'
base=https://huggingface.co/hexgrad/Kokoro-82M/resolve/f3ff3571791e39611d31c381e3a41a3af07b4987
fetch "$base/config.json" "$data/config.json" 5abb01e2403b072bf03d04fde160443e209d7a0dad49a423be15196b9b43c17f
fetch "$base/kokoro-v1_0.pth" "$data/kokoro-v1_0.pth" 496dba118d1a58f5f3db2efc88dbdc216e0483fc89fe6e47ee1f2c53f18ad1e4
fetch "$base/voices/af_heart.pt" "$data/af_heart.pt" 0ab5709b8ffab19bfd849cd11d98f75b60af7733253ad0d67b12382a102cb4ff
fetch "$base/voices/am_michael.pt" "$data/am_michael.pt" 9a443b79a4b22489a5b0ab7c651a0bcd1a30bef675c28333f06971abbd47bd37
fetch "$base/voices/em_alex.pt" "$data/em_alex.pt" 5eac53f767c3f31a081918ba531969aea850bed18fe56419b804d642c6973431
fetch "$base/voices/ef_dora.pt" "$data/ef_dora.pt" d9d69b0f8a2b87a345f269d89639f89dfbd1a6c9da0c498ae36dd34afcf35530

echo 'Testing speech without playing audio…'
env -i HOME="$HOME" PATH=/usr/bin:/bin LANG=en_US.UTF-8 HF_HUB_OFFLINE=1 TRANSFORMERS_OFFLINE=1 \
  "$python" -IB -W ignore "$bundle/Resources/voice.py" "$data" --worker </dev/null | grep -qx READY
mv "$tmp/$name.app" "$app"
echo "Ready. Open $app, then click the speech bubble in the menu bar."
