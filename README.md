<img src="assets/icon.png" width="96" align="right" alt="">

# Point and Ask

Point at anything on your Mac's screen and ask Claude about it. Type, dictate, or start a **voice call** and just talk.

Press a hotkey, hover over anything (a paragraph, a button, a picture, a whole window) and click to select it. A small bar opens under it. Claude answers in a small floating window, so you don't lose your place.

It uses the [Claude Code](https://claude.com/claude-code) command line, which uses your existing Claude login. No API key is needed. Voice calls are read aloud by **Bella**, an open-source voice (Kokoro-82M, Apache 2.0) that runs on your Mac.

## Download

**[Download Point and Ask for Mac](https://github.com/algen1/point-and-ask/releases/latest/download/Point-and-Ask.zip)** (macOS 13 or later, about 10 MB)

1. Unzip it and drag **Point and Ask** into your Applications folder.
2. Open it. The app isn't signed with an Apple developer certificate, so the first time macOS will say it can't check it. Go to **System Settings → Privacy & Security**, scroll down and click **Open Anyway**.
3. Allow **Accessibility** when asked (System Settings → Privacy & Security → Accessibility → turn on Point and Ask). If the shortcut still does nothing, quit it from the menu bar and open it again.
4. Install **Claude Code** and log in once: [claude.com/claude-code](https://claude.com/claude-code).
5. For voice calls, open **Voice settings…** from the menu bar icon and click **Install** next to Bella. It downloads about 900 MB once (Python, the voice engine and the model, each checked against a known checksum) into `~/Library/Application Support/PointAsk/`. After that it works offline.

Then press <kbd>Ctrl</kbd> + <kbd>Option</kbd> + <kbd>Space</kbd>. Point and Ask lives in the menu bar and starts at login (you can turn that off in Settings).

## Screenshots

**1. Hover.** Press <kbd>Ctrl</kbd> + <kbd>Option</kbd> + <kbd>Space</kbd>, then move the mouse. Whatever is under it gets a white outline and a tag with the app's name.

![Hovering over a note](docs/screenshots/1-hover.png)

**2. Select.** Click to select. The outline stays, the tag previews the text it found, and a chat bar opens below. Type a question, or press the mic to dictate. While the box is empty, the white button starts a voice call.

![A selected note with the chat bar](docs/screenshots/2-selected.png)

**3. Chat.** Claude answers in a small floating window. You can keep asking follow-ups, drag the window anywhere, or use **⋯** to continue the conversation in the Claude app.

![The floating chat window](docs/screenshots/3-chat.png)

**4. Voice call.** Claude first tells you out loud what you selected. Then you talk back and forth: when you stop speaking, Claude answers aloud and listens again.

![The voice call bar](docs/screenshots/4-call.png)

| Button | What it does |
| --- | --- |
| Waveform | Moves with your voice while you talk, and with Claude's while it speaks. Tap it to interrupt Claude. |
| Chat bubble | Switches to the text chat window, keeping the conversation. |
| Mic | Mutes or unmutes you. |
| Red button | Hangs up. <kbd>Esc</kbd> does the same. |
| ↗ | Continues the conversation in the Claude desktop app, in its own voice mode. |

**5. Settings.** Pick the model, Bella's speaking speed, short or detailed answers, and how hand-offs to the Claude app work.

![The Settings window](docs/screenshots/5-settings.png)

## How it works

```
 hotkey ──▶ pick mode (hover + click)      point-and-ask.lua
              │   reads what's under the mouse through macOS Accessibility:
              │   its text, its role and its app. Takes a screenshot only
              │   when there's no text (pictures, icons).
              ▼
          chat bar ──▶ small chat window   point-and-ask-chat.lua
              │          runs `claude -p` and streams the answer;
              │          follow-ups continue the same session (--resume)
              ▼
          voice call                       point-and-ask-voice.lua
              ├─ listens with PointAskVoice.app    voice/PointAskVoice.swift
              │    (the Mac's own speech recognition, on-device when it can be),
              │    which sends your words back as macOS notifications
              ├─ asks Claude with a voice-style prompt (short, no Markdown)
              └─ reads the answer aloud one sentence at a time with
                 Bella (voice/kokoro-server.py, a local Kokoro-82M
                 server), then listens again
```

- **Nothing leaves your Mac except the question you ask Claude.** That includes the selected text, and a screenshot when there's no text.
- Speech is turned into text on your Mac when the system supports it. Bella's voice is made on your Mac too.
- The app is built on [Hammerspoon](https://www.hammerspoon.org) (MIT): a renamed copy with Point and Ask's code inside it. Bella's server only listens on 127.0.0.1.

## Build it yourself

`./build-app.sh` builds **Point and Ask.app** from this folder and installs it into /Applications. It needs Hammerspoon (`brew install --cask hammerspoon`) and Apple's Command Line Tools (`xcode-select --install`).

### Or run it inside Hammerspoon

You need macOS 13 or later, plus:

1. **Hammerspoon:** `brew install --cask hammerspoon`
2. **Claude Code**, logged in: see [claude.com/claude-code](https://claude.com/claude-code).
3. **Apple's Command Line Tools**, to build the small voice helper: `xcode-select --install`

Then:

```bash
git clone https://github.com/algen1/point-and-ask.git
cd point-and-ask
./install.sh
```

The installer copies the scripts into `~/.hammerspoon`. If you already have an `init.lua`, it adds Point and Ask to it rather than replacing it. Then it builds the voice helper into `~/Library/Application Support/PointAsk/`.

**Permissions macOS will ask for:**

| App | Permission | Why |
| --- | --- | --- |
| Point and Ask (or Hammerspoon) | Accessibility | To see what's under the mouse |
| Point and Ask (or Hammerspoon) | Screen Recording | To screenshot selections that have no text |
| Point and Ask Voice | Microphone and Speech Recognition | Only for voice calls |

To start it at login: Hammerspoon menu → Preferences → **Launch Hammerspoon at login**. For Bella: menu bar icon → **Voice settings…** → Install.

## Use

| | |
| --- | --- |
| <kbd>Ctrl</kbd> + <kbd>Option</kbd> + <kbd>Space</kbd> | Start pointing (press it again to cancel) |
| Mouse move | Highlight what's under the mouse |
| <kbd>↑</kbd> / <kbd>↓</kbd> or scroll | Grow or shrink the selection to the parent or child element |
| Click | Select it and open the chat bar |
| <kbd>Esc</kbd> or right-click | Cancel |

The menu bar icon has the same command, **Settings…** (<kbd>⌘</kbd><kbd>,</kbd>) and **Quit**. Settings covers: answering in the small window or the Claude app, the model (Haiku, Sonnet or Opus), including the selected text, attaching a screenshot, dictation on open, Bella's speed and answer length, and start at login.

The hotkey and limits are at the top of `point-and-ask.lua`; `V.silence` in `point-and-ask-voice.lua` sets how long a pause ends your turn.

## Files

| File | What it is |
| --- | --- |
| `point-and-ask.lua` | Hotkey, hover and select, overlay, chat bar, menu bar item |
| `point-and-ask-chat.lua` | Floating chat window and the `claude -p` runner |
| `point-and-ask-voice.lua` | Voice call: listen, ask, speak |
| `point-and-ask-kokoro.lua` | Runs Bella's local voice server and installs it |
| `point-and-ask-settings.lua` | The Settings window |
| `voice/PointAskVoice.swift` | Tiny helper app for speech recognition |
| `voice/build.sh` | Builds and signs the helper (ad-hoc) |
| `voice/kokoro-server.py` | Local voice server for Bella (127.0.0.1 only) |
| `voice/install-bella.sh` | Downloads and checks Bella's voice engine and model |
| `build-app.sh` | Builds Point and Ask.app |
| `install.sh` | Hammerspoon setup: copies everything into `~/.hammerspoon` and builds the helper |
| `assets/` | App icon |
| `init.example.lua` | A minimal Hammerspoon config that loads it |

## Troubleshooting

- **"Point and Ask can't be opened":** System Settings → Privacy & Security → **Open Anyway** (the app isn't notarized by Apple).
- **Nothing happens on the hotkey:** allow Point and Ask in Accessibility, then quit and reopen it. After updating the app you may need to switch it off and on again there.
- **"Couldn't start Claude Code":** install it from [claude.com/claude-code](https://claude.com/claude-code) and check that `claude` works in Terminal.
- **Calls show text but don't speak:** install Bella from **Voice settings…**.
- **The call says it can't listen:** turn on Microphone and Speech Recognition for *Point and Ask Voice* in System Settings → Privacy & Security.
- **The helper won't build with `redefinition of module 'SwiftBridging'`:** this comes from a leftover file in an older Command Line Tools install. `build.sh` already works around it.

## Credits

Inspired by "point and chat" style screen assistants. This is an independent project, not affiliated with Anthropic.

- [Hammerspoon](https://github.com/Hammerspoon/hammerspoon) (MIT): the app engine.
- [Kokoro-82M](https://huggingface.co/hexgrad/Kokoro-82M) by hexgrad (Apache 2.0) through [kokoro-onnx](https://github.com/thewh1teagle/kokoro-onnx) (MIT): Bella's voice, downloaded only if you install it.
- [uv](https://github.com/astral-sh/uv) (MIT/Apache 2.0): used by the Bella installer to fetch Python.

MIT licensed.
