# Point and Ask

Point at anything on your Mac's screen and ask Claude about it. Type, dictate, or start a **voice call** and just talk.

Press a hotkey, hover over anything (a paragraph, a button, a picture, a whole window) and click to select it. A small bar opens under it. Claude answers in a small floating window, so you don't lose your place.

It runs on [Hammerspoon](https://www.hammerspoon.org) and the [Claude Code](https://claude.com/claude-code) command line, which uses your existing Claude login. No API key is needed.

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
                 the Mac's voice, then listens again
```

- **Nothing leaves your Mac except the question you ask Claude.** That includes the selected text, and a screenshot when there's no text.
- Speech is turned into text on your Mac when the system supports it. The answer is spoken with your Mac's system voice.
- Everything runs inside Hammerspoon: no server, no background service of its own.

## Install

You need macOS 13 or later, plus:

1. **Hammerspoon:** `brew install --cask hammerspoon`
2. **Claude Code**, logged in: see [claude.com/claude-code](https://claude.com/claude-code). It should be at `~/.local/bin/claude`.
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
| Hammerspoon | Accessibility | To see what's under the mouse |
| Hammerspoon | Screen Recording | To screenshot selections that have no text |
| Point and Ask Voice | Microphone and Speech Recognition | Only for voice calls |

To start it at login: Hammerspoon menu → Preferences → **Launch Hammerspoon at login**.

## Use

| | |
| --- | --- |
| <kbd>Ctrl</kbd> + <kbd>Option</kbd> + <kbd>Space</kbd> | Start pointing (press it again to cancel) |
| Mouse move | Highlight what's under the mouse |
| <kbd>↑</kbd> / <kbd>↓</kbd> or scroll | Grow or shrink the selection to the parent or child element |
| Click | Select it and open the chat bar |
| <kbd>Esc</kbd> or right-click | Cancel |

The **✳︎** menu bar item has the same command and these settings:
- Answer in the small window, or in the full Claude app.
- Model: Haiku, Sonnet or Opus.
- Include the selected text.
- Also attach a screenshot.
- Start dictation when the bar opens.

Other settings are at the top of `point-and-ask.lua` (hotkey, limits), `point-and-ask-chat.lua` (model) and `point-and-ask-voice.lua`:
- `V.silence`: how long a pause ends your turn.
- `V.rate`: how fast Claude speaks.

### A nicer voice

Calls use your Mac's system voice. For a much more natural one, go to **System Settings → Accessibility → Spoken Content → System Voice → Manage Voices**. Download a *Premium* or *Enhanced* voice there and select it.

## Files

| File | What it is |
| --- | --- |
| `point-and-ask.lua` | Hotkey, hover and select, overlay, chat bar, menu bar item |
| `point-and-ask-chat.lua` | Floating chat window and the `claude -p` runner |
| `point-and-ask-voice.lua` | Voice call: listen, ask, speak |
| `voice/PointAskVoice.swift` | Tiny helper app for speech recognition |
| `voice/build.sh` | Builds and signs the helper (ad-hoc, for your own Mac) |
| `install.sh` | Copies everything into `~/.hammerspoon` and builds the helper |
| `init.example.lua` | A minimal Hammerspoon config that loads it |

## Troubleshooting

- **Nothing happens on the hotkey:** give Hammerspoon Accessibility permission, then use **Reload** in the ✳︎ menu.
- **"Couldn't start Claude Code":** check that `~/.local/bin/claude` exists and that `claude` works in Terminal.
- **The call says it can't listen:** turn on Microphone and Speech Recognition for *Point and Ask Voice* in System Settings → Privacy & Security.
- **The helper won't build with `redefinition of module 'SwiftBridging'`:** this comes from a leftover file in an older Command Line Tools install. `build.sh` already works around it.

## Credits

Inspired by "point and chat" style screen assistants. This is an independent project, not affiliated with Anthropic.

MIT licensed.
