#!/bin/bash
set -euo pipefail
umask 077
cd "$(dirname "$0")"

name='Skydive Talk to Me'
app="$HOME/Applications/$name.app"
data="$HOME/Library/Application Support/$name"
fail() { echo "$*" >&2; exit 1; }
[[ $(uname -s) == Darwin && $(uname -m) == arm64 ]] || fail 'Usa una Mac con Apple Silicon.'
xcode-select -p >/dev/null 2>&1 || fail 'Instala las herramientas de Apple con xcode-select --install y vuelve a intentarlo.'
[[ ! -e "$app" && ! -L "$app" ]] || fail "Ya existe $app. Ábrela o muévela antes de reinstalar."
mkdir -p "$HOME/Applications" "$data"
tmp=$(mktemp -d "$HOME/Applications/.talk-to-me.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT

echo 'Compilando la burbuja…'
bundle="$tmp/$name.app/Contents"
mkdir -p "$bundle/MacOS" "$bundle/Resources"
/usr/bin/swiftc -O -parse-as-library src/Panel.swift src/Position.swift -o "$bundle/MacOS/TalkToMe"
cp src/voice.py "$bundle/Resources/"
cat > "$bundle/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleName</key><string>$name</string>
<key>CFBundleIdentifier</key><string>io.github.mpayro.skydive-talk-to-me</string>
<key>CFBundleExecutable</key><string>TalkToMe</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSUIElement</key><true/>
<key>LSMultipleInstancesProhibited</key><true/>
</dict></plist>
PLIST

# Verify before using any downloaded executable or model.
fetch() {
  local url=$1 file=$2 digest=$3
  if [[ -f "$file" && $(shasum -a 256 < "$file") == "$digest  -" ]]; then return; fi
  curl -q -fsSL --proto '=https' --proto-redir '=https' --retry 2 "$url" -o "$tmp/download"
  [[ $(shasum -a 256 < "$tmp/download") == "$digest  -" ]] || fail "Descarga inválida: $url"
  mv "$tmp/download" "$file"
}

echo 'Preparando Kokoro y Python 3.12…'
uv=$(command -v uv || true)
if [[ -z "$uv" ]]; then
  fetch 'https://files.pythonhosted.org/packages/8a/fa/f379be661316698f877e78f4c51e5044be0b6f390803387237ad92c4057f/uv-0.11.7-py3-none-macosx_11_0_arm64.whl' \
    "$tmp/uv.whl" 162fa961a9a081dcea6e889c79f738a5ae56507047e4672964972e33c301bea9
  uv="$tmp/uv"
  unzip -p "$tmp/uv.whl" '*/scripts/uv' > "$uv"
  chmod 700 "$uv"
fi
export UV_PYTHON_INSTALL_DIR="$data/python"
"$uv" --no-config venv --managed-python --no-project --allow-existing --python 3.12 "$data/.venv"
python="$data/.venv/bin/python"
"$uv" --no-config pip install --python "$python" kokoro==0.9.4 'misaki[en]==0.9.4' \
  transformers==4.49.0 torch==2.14.1 soundfile==0.14.0

echo 'Descargando la voz en español…'
base=https://huggingface.co/hexgrad/Kokoro-82M/resolve/f3ff3571791e39611d31c381e3a41a3af07b4987
fetch "$base/config.json" "$data/config.json" 5abb01e2403b072bf03d04fde160443e209d7a0dad49a423be15196b9b43c17f
fetch "$base/kokoro-v1_0.pth" "$data/kokoro-v1_0.pth" 496dba118d1a58f5f3db2efc88dbdc216e0483fc89fe6e47ee1f2c53f18ad1e4
fetch "$base/voices/ef_dora.pt" "$data/ef_dora.pt" d9d69b0f8a2b87a345f269d89639f89dfbd1a6c9da0c498ae36dd34afcf35530

echo 'Probando la voz sin reproducir audio…'
env -i HOME="$HOME" PATH=/usr/bin:/bin LANG=en_US.UTF-8 HF_HUB_OFFLINE=1 TRANSFORMERS_OFFLINE=1 \
  "$python" -IB -W ignore "$bundle/Resources/voice.py" "$data" </dev/null | grep -qx READY
mv "$tmp/$name.app" "$app"
echo "Lista. Abre $app"
