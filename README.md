# Skydive Talk to Me

**Give Skydive a voice.** Hear replies while you keep working on your Mac.

The built-in voice is completely free. No tokens, API keys or subscriptions for speech. You still need [Skydive access](https://learn.chatgpt.com/docs/features/skydive), an Apple silicon Mac with macOS 26 or later and 3 GB of free space (for the free voice model).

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

Quit the app before rerunning the same installer. It compares the saved source fingerprint and reuses verified downloads. If an interrupted installation leaves a lock, first check that the installer has exited, then remove only the empty lock directory named in the error. The first run builds the app and downloads the speech engine and voices. After restarting your Mac, reopen the app from your user Applications folder.

</details>

## 2. Connect Skydive once

Click the speech bubble in the Mac menu bar. When it says **Ready**, choose **Copy Skydive Instructions**. You can also [copy the text here](src/instructions.txt).

In ChatGPT for Mac, open **Settings → Integrations → Skydive → Custom instructions → Edit**. Paste at the end, keep your existing instructions and save.

Ask Skydive to **“Say hello and leave the bubble open.”** Hover over the bubble and click **×** to hide it.

## Control speech

* **Stop now** clears the queue and cuts off playback. Click × or press Control+Option+Shift+Command+X. Use the same modifiers with **M** to mute or unmute until you quit. The menu works even if the two shortcuts are taken.
* **Voice** defaults to automatic English or Spanish detection per sentence on your Mac. Pick a fixed voice for short, mixed or ambiguous phrases. Heart and Michael speak English, Dora and Alex speak Spanish.
* **When to speak** remembers your preference. **Talk to me** reads everything. **Keep me posted** reads progress, results and requests for input. **Only when needed** reads requests for input. Skydive labels each sentence with `[update] ` or `[ask] ` when appropriate. The app removes labels before synthesis. A missing or incorrect label can silence or misclassify a sentence.

For local speech, the app prepares the next sentence while the first plays. It retries once if the voice process stalls or stops. If the menu reports a stopped engine, choose a voice to reload it.

The default engine, [Kokoro](https://huggingface.co/hexgrad/Kokoro-82M), stays loaded and works offline. The bubble briefly takes keyboard focus for entry, cancels an unfinished draft on focus loss and never moves the pointer. Skydive still controls its own actions. Avoid typing during entry. This independent app does not capture your screen or read chat history.

<details>
<summary>Background input for local agents</summary>

For agents that can pipe text directly to a process, enable **Allow local background input** in the menu. Send a single sentence on stdin from the repository, without opening a window. Example with synthetic text:

```sh
printf '%s\n' '[update] Your report is ready.' | /usr/bin/python3 -IB src/send.py
```

Use this path instead of the bubble shortcuts when the agent has background command execution. Pass text as data on stdin, never interpolate agent output into a shell command. Standard Skydive screen control may only support the bubble. This optional input does not use the keyboard, pointer or clipboard. Other processes running as your user can also submit speech while enabled. Delivery does not guarantee playback. The app ignores input while muted, editing or unavailable. Background input is local only and turns off when you connect ElevenLabs or quit.

</details>

<details>
<summary>Optional cloud voice</summary>

Pause Skydive first. Choose **Use ElevenLabs…**, enter your own key in the secure field and confirm. Until you disconnect or quit, accepted bubble sentences go to [ElevenLabs](https://elevenlabs.io/docs/api-reference/text-to-speech/convert) and may cost credits. The menu bar shows ElevenLabs while connected. The key stays in memory. Stop cancels pending playback but cannot retract an already sent request. Choose **Disconnect ElevenLabs** to return to local speech. The cloud voice is multilingual and ignores the local voice selector.

</details>

<details>
<summary>Updating from an older build</summary>

Quit the old app, move the previous app bundle aside and run the installer from the updated repository. Replace only the previous Talk to Me block in Skydive with **Copy Skydive Instructions**. Without the new tags, the two selective modes will skip ordinary replies. Reopen the app after restarting your Mac.

</details>

<details>
<summary>Tests and removal</summary>

```sh
/usr/bin/python3 -B -m unittest discover -s tests
bash tests/test_install.sh
d=$(mktemp -d) && swiftc -parse-as-library src/Position.swift tests/PositionTests.swift -o "$d/test" &&
"$d/test"
swiftc -parse-as-library src/Speech.swift tests/SpeechTests.swift -o "$d/speech" && "$d/speech"
swiftc -D TESTING -parse-as-library src/*.swift tests/PlaybackTests.swift -o "$d/play" && "$d/play"
```

Quit the app from the menu bar. Move `~/Applications/Skydive Talk to Me.app` and `~/Library/Application Support/Skydive Talk to Me` to Trash. Remove only the voice instructions you added to Skydive.

</details>
