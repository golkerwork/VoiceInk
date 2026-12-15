<div align="center">
  <img src="VoiceInk/Assets.xcassets/AppIcon.appiconset/256-mac.png" width="160" height="160" alt="My Whisper icon" />
  <h1>My Whisper</h1>
  <p><strong>Free dictation and meeting notes for Mac. Everything runs on your Mac.</strong></p>

  [![License](https://img.shields.io/badge/License-GPL%20v3-blue.svg)](LICENSE)
  ![Platform](https://img.shields.io/badge/macOS-15%2B-brightgreen)

  <a href="https://github.com/golkerwork/VoiceInk/releases/latest"><strong>Download the latest version</strong></a>
</div>

---

## What it does

- **Hold fn and talk.** Your words are cleaned up and pasted where your cursor is, in any app.
- **Never translates.** Spanish stays Spanish, English stays English.
- **Meeting notes.** Press Record when a call starts. You get a transcript of who said what (you and the others) and notes with action items. Nothing records unless you press the button.
- **Your words, spelled right.** Add names and terms to the Dictionary, and My Whisper uses them.
- **Styles per app.** Casual in chat apps, clean and complete everywhere else.
- **Free.** No account, no subscription, no limits.

## Private by design

Your voice, your text and your meetings are processed on your Mac. Speech recognition runs on Parakeet or Whisper, and cleanup and meeting notes run on [Ollama](https://ollama.com). No cloud AI, no tracking.

The app goes online only to download its speech and AI models, and when you click a link.

## Install

1. Download `MyWhisper-<version>.dmg` from [Releases](https://github.com/golkerwork/VoiceInk/releases/latest).
2. Open it and drag **My Whisper** into **Applications**.
3. Open My Whisper and allow **Microphone** and **Accessibility** (needed to paste your words). For meeting notes, also allow **Screen & System Audio Recording**.
4. On the Dashboard, follow the card to turn on AI cleanup: it helps you install Ollama (free) and download the model once (about 3.3 GB).
5. Pick your shortcut. To use fn: System Settings › Keyboard › "Press 🌐 key to" › **Do Nothing**, then choose fn in My Whisper.

Requirements: macOS 15 or later. 16 GB of memory is recommended for meeting notes.

## Updates

Click the My Whisper icon in the menu bar and choose **Update My Whisper…**. It opens the latest release, where you download the new version and replace the old app.

## Report a problem

Settings › About › **Report**, or [open an issue](https://github.com/golkerwork/VoiceInk/issues/new). Your system info is copied to the clipboard so you can paste it in.

## Build from source

You need macOS 15+ and Xcode. Clone the repository, check out the `my-whisper` branch and double-click `Install.command`. It builds the app, installs it in Applications and sets up the local AI. See [BUILDING.md](BUILDING.md) for details.

## Credits and license

My Whisper is based on [VoiceInk](https://github.com/Beingpax/VoiceInk) by Prakash Joshi, and builds on [whisper.cpp](https://github.com/ggerganov/whisper.cpp), [FluidAudio](https://github.com/FluidInference/FluidAudio) and [Ollama](https://ollama.com).

It's free software under the [GNU General Public License v3](LICENSE). You can share and change it under that license. It comes with no warranty.
