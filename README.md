# Skydive Talk to Me

**Give Skydive a voice.** Hear replies while you keep working on your Mac.

The built-in voice is completely free. No tokens, API keys or subscriptions for speech. You still need [Skydive access](https://learn.chatgpt.com/docs/features/skydive), an Apple silicon Mac with macOS 26 or later and 3 GB of free space.

## 1. Ask your agent to install it

```text
Install https://github.com/Mpayro/skydive-talk-to-me on my Mac.
Review and run install.sh, then open Skydive Talk to Me.
Show me where to copy the Skydive instructions. Keep my current settings.
```

<details>
<summary>Install it yourself if your agent can't use Terminal</summary>

If macOS asks for Apple’s Command Line Tools, finish installing them and retry.

```sh
git clone https://github.com/Mpayro/skydive-talk-to-me.git &&
cd skydive-talk-to-me &&
./install.sh &&
open "$HOME/Applications/Skydive Talk to Me.app"
```

The installer builds the app and downloads the speech engine and voices. After restarting your Mac, reopen the app from your user Applications folder.

</details>

## 2. Connect Skydive once

Click the speech bubble in the Mac menu bar. When it says **Ready**, choose **Copy Skydive Instructions**. You can also [copy the text here](src/instructions.txt).

In ChatGPT for Mac, open **Settings → Integrations → Skydive → Custom instructions → Edit**. Paste at the end, keep your existing instructions and save.

Ask Skydive to **“Say hello and leave the bubble open.”** Hover over the bubble and click **×** to hide it.

## Choose your voice

Open **Voice** in the menu bar bubble. Pick Heart or Michael for English, Dora or Alex for Spanish. Heart is the default. Your Mac remembers your choice. Ask Skydive to reply in the matching language.

We recommend [Kokoro](https://huggingface.co/hexgrad/Kokoro-82M), included in the setup. After installation, speech works offline. Skydive types each sentence into the bubble using shortcuts. This independent app doesn’t capture your screen or read chat history.

<details>
<summary>Use ElevenLabs or another voice engine</summary>

**ElevenLabs** is an optional, separate one-sentence reader. Stop Skydive and run this yourself in a private terminal from the repository folder.

```sh
/usr/bin/python3 -IB src/elevenlabs.py
```

Enter a sentence, confirm and type your API key at the hidden prompt. The script sends that sentence to [ElevenLabs](https://elevenlabs.io/docs/api-reference/text-to-speech/convert), plays the audio and exits. It doesn’t save your key. External providers may charge for speech.

**Other voice engines** need an adapter. To use one with the bubble, replace `src/voice.py` in your own copy before building. The app passes the data folder and voice ID as arguments. Read one UTF-8 sentence per line from stdin. Flush `READY` after setup, `START` before playback and `DONE` after playback, or `ERROR` on failure, each on its own line. Exit on EOF. Get consent before sending text off the Mac.

</details>

<details>
<summary>Tests and removal</summary>

```sh
/usr/bin/python3 -B -m unittest discover -s tests
d=$(mktemp -d) && swiftc -parse-as-library src/Position.swift tests/PositionTests.swift -o "$d/test" &&
"$d/test"
```

Quit the app from the menu bar. Move `~/Applications/Skydive Talk to Me.app` and `~/Library/Application Support/Skydive Talk to Me` to Trash. Remove only the voice instructions you added to Skydive.

</details>
