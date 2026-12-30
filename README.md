<p align="center">
  <img src="assets/readme/mic-remote.png" width="100%" alt="Mic Remote for DJI Mic 2 and macOS. Your mic has an Enter key.">
</p>

<p align="center">
  <strong>For people who think better on their feet.</strong><br>
  Clip on a DJI Mic 2. Turn a lap around the room into a prompt for ChatGPT, Claude, or Codex.
</p>

<p align="center">
  <a href="https://github.com/jenstools/dji-mic-remote/releases/download/v1.5/Mic-Remote-1.5-macOS-arm64.zip"><img src="assets/readme/download.svg" width="254" height="50" alt="Download Mic Remote 1.5 for Mac (ZIP)"></a><br>
  <sub>macOS 13+ &nbsp;·&nbsp; Apple silicon &nbsp;·&nbsp; Offline German dictation</sub>
</p>

<p align="center">
  <a href="#quick-start">Setup</a> &nbsp;·&nbsp;
  <a href="#build-from-source">Build</a> &nbsp;·&nbsp;
  <a href="https://github.com/jenstools/dji-mic-remote/releases/tag/v1.5">Release</a> &nbsp;·&nbsp;
  <a href="README.de.md">Deutsch</a>
</p>

## Send the second take

<p align="center">
  <picture>
    <source media="(prefers-reduced-motion: reduce)" srcset="assets/readme/controls.png">
    <img src="assets/readme/controls.gif" width="100%" alt="Illustrated demo. Record dictates a first draft in German. Power undoes it. Record captures a better question. Link presses Return after review.">
  </picture>
</p>

<p align="center">
  <sub>Illustrated demo &nbsp;·&nbsp; Translated from German</sub><br>
  <s>Write me a keynote.</s> &nbsp; → &nbsp; <strong>How do I wake up 800 people before their first coffee?</strong>
</p>

| Tap | Default action in **Use in apps** |
| :--- | :--- |
| <kbd>Record</kbd> | Tap to talk. Tap again to paste in the field under your pointer or at the active cursor. |
| <kbd>Link</kbd> | Press Return after review. That usually sends a chat or starts a new line in a document. |
| <kbd>Power</kbd> | Cancel a take in progress or undo the last edit in the focused app with ⌘Z. |

**You get the last word.** Stopping a recording never presses Return. Prefer to send from your keyboard? Choose **Send → Off**.

## Give Codex the whole tour

Switch to **Collect** and talk your way through a prototype. Record one thought at a time as you move between screens. Back in Codex, click the prompt box and tap **Link** once.

> 1. On mobile, the keyboard covers the Continue button.
> 2. Going back wipes the email address I just typed.
> 3. Fix both and test the whole signup flow on a narrow screen.

You supply the lines. Mic Remote numbers them. In Collect, **Link** pastes the whole list without pressing Return. **Power** drops the last point. Notes stay in memory until you clear them or quit.

[Steal the prompts for product reviews, research, and live talks (DE) →](Mit-dem-Mikro-arbeiten.md)

## Quick start

1. **Install.** [Download the Mac app](https://github.com/jenstools/dji-mic-remote/releases/download/v1.5/Mic-Remote-1.5-macOS-arm64.zip), unzip it, and drag **Mic Remote.app** into **Applications**. This build is locally signed. If macOS blocks it, [build it locally](#build-from-source).
2. **Pair the transmitter.** Leave the receiver off and the USB cable unplugged. If the light is green, hold **Record** for three seconds. Hold **Link** for two seconds until blue flashes quickly. Pair **DJI-MIC2** in your Mac’s Bluetooth settings. Solid blue means connected.
3. **Connect the buttons.** Open Mic Remote, click **Connect Mic 2**, allow Bluetooth, and wait for **Controls ready**. Choose **Dictation → TinyASR · DE** for German. Try **Practice** first. **Link** clears the sample inside the app.
4. **Try the real thing.** Allow Mic Remote in **System Settings → Privacy & Security → Accessibility** so it can paste and issue shortcuts. Select **Use in apps**, click into a blank TextEdit document, and dictate a sentence. Try **Power** to undo.

> [!IMPORTANT]
> In a terminal, **Link** can run a command. Keep the intended pane focused and check the single-line paste first. **Undo** cannot recall a message or reverse a command.

## Make it yours

<img src="assets/readme/features.svg" width="100%" alt="Custom shortcuts, weekly usage charts, and transmitter battery alerts.">

<details>
<summary><strong>Remap the hardware</strong> · Shortcuts, redo, and new lines</summary>

Open **Customize buttons** and pick an action for each button. Try **New line** on Link to dictate a longer message in paragraphs. Or assign **Shortcut → ⌘F** to Power to open Find in your editor. **Reset defaults** restores the original layout.

Use the **Send** menu for Return, ⌘ Return, or ⌃ Return. Collect pauses custom shortcuts and New line. Holding Power still turns off the transmitter.

</details>

<details>
<summary><strong>Dictate in another language</strong> · Whisper and FluidVoice</summary>

**TinyASR · DE** runs on your Mac with the German model bundled in the app. It transcribes after you stop recording. Keep each take under three minutes.

For automatic language detection, choose **Local Whisper** with a multilingual model. **Whisper · DE** fixes the language to German. Both need `/opt/homebrew/bin/whisper-cli` and a model at a [supported path](MicBridge/Sources/MicRemote/LocalSpeech.swift). German Whisper can also retry an empty TinyASR result when installed.

**FluidVoice** is optional. Set its input to **BlackHole 2ch**, its dictation shortcut to left Shift + left Option, and its press style to **Automatic (Both)**. Select **FluidVoice** in Mic Remote and focus your editor before starting. FluidVoice handles transcription, insertion, and history under its own settings. Other apps using the same loopback can hear that audio.

</details>

<details>
<summary><strong>Stay out of the way</strong> · Login, battery, and the menu bar</summary>

Add **Mic Remote** in **System Settings → General → Login Items → Open at Login**. Click **Connect Mic 2** when your transmitter is ready.

Hide the icon with **Show in menu bar**. The buttons keep working. Click the Dock icon to bring the window back. The battery badge refreshes every two minutes while connected. Click it for a fresh reading. Orange means 20% or less, red means 10% or less.

</details>

<details>
<summary><strong>See your week in words</strong> · Local processing and statistics</summary>

**Statistics** shows words, dictations, recording time, speaking pace, and button presses. Choose today, seven days, 30 days, or all time. Explore totals by target or model. Pause counting or reset the totals whenever you like.

Local dictation runs on your Mac. Mic Remote saves daily totals without audio, transcripts, or window titles. The destination app handles text once inserted. If insertion fails, the draft may replace your clipboard so you can paste with ⌘V. Check the target before pasting.

</details>

<details>
<summary><strong>Get the mic talking again</strong> · Pairing, firmware, and missing text</summary>

- **No button events?** Keep the Mac’s usual speakers and input selected. Close Sound settings. Check for **Controls ready** in Mic Remote, even if Bluetooth already shows a connection.
- **MTU 666?** Turn off the transmitter, wait five seconds, turn it on, then reconnect.
- **Different firmware?** Separate Record and Link presses were tested on **04.05.02.31**. Other versions may offer experimental Link-only control. Tap to start, tap to stop, then tap again within the eight-second review window to send.
- **No text?** Look for **Accessibility allowed**. Keep the editor focused until the draft appears. Secure fields are excluded. Check the clipboard if the app reports a fallback.

See the in-app **Quick guide** or the [full German recovery guide](README.de.md).

</details>

## Build from source

On an Apple silicon Mac, install the Apple Command Line Tools with Swift and Rust 1.87+ with Cargo. From the repository root, run these two commands.

```bash
./test.command
./build.command
```

The first runs the [tests](MicBridge/Tests/MicRemoteTests) and checks the compressed models. The second prints a fresh path under `dist/restore.XXXXXXXX/Mic Remote.app`. Your installed app stays untouched. The [Swift app](MicBridge/Sources/MicRemote), [TinyASR](TinyASR), and German model are included.

<details>
<summary><strong>Restore a Mac or inspect the dependencies</strong> · Backup scope and credits</summary>

The [v1.5 release](https://github.com/jenstools/dji-mic-remote/releases/tag/v1.5) includes the app and `SHA256SUMS.txt`. Pairing, permissions, login items, button settings, and usage totals stay on the original Mac. Whisper and FluidVoice require separate installation. The [German guide](README.de.md) covers recovery and what the backup includes.

Mic Remote is an independent Mac app built with [DJI-Mic-Bridge](https://github.com/conradwhitmore/DJI-Mic-Bridge/tree/71d5ab88043ef87fb64f71b503ad8e1de511adeb) ([MIT](MicBridge/LICENSE), [notices](MicBridge/THIRD_PARTY_NOTICES.md)), [Google liblc3](MicBridge/Vendor/liblc3/UPSTREAM.md) ([Apache 2.0](MicBridge/Vendor/liblc3/LICENSE)), [TinyASR](https://github.com/dkaraush/tinyasr/tree/c2e03f26442ab2e4b9e14c3919a85eede2f86d84) ([Apache 2.0](TinyASR/LICENSE)), and [Silero VAD](MicBridge/Resources/MicRemote/Silero-LICENSE.txt) (MIT).

</details>
