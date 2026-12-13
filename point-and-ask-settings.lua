-- Settings window for Point and Ask (local add-on, not in the GitHub repo).
-- A web view styled like macOS System Settings. Changes apply and save at once.

local S = {}
local M, Chat, Voice                       -- set by S.init

-- Load the extensions the window uses now, not on first click.
local _ = hs.host, hs.screen, hs.webview, hs.webview.usercontent, hs.json, hs.dialog, hs.urlevent, hs.task

---------------------------------------------------------------------------
-- State shown in the window
---------------------------------------------------------------------------

local macVoices                            -- cached list of voices `say` can use
local function listMacVoices()
  if macVoices then return macVoices end
  macVoices = {}
  local out = hs.execute("/usr/bin/say -v '?'") or ""
  for line in out:gmatch("[^\n]+") do
    local name, lang = line:match("^(.-)%s%s+(%a%a_%a%a)")
    if name and lang:sub(1, 2) == "en" then
      local q = name:find("%(Premium%)") and 0 or name:find("%(Enhanced%)") and 1 or 2
      table.insert(macVoices, { id = name, q = q, lang = lang:gsub("_", "-") })
    end
  end
  table.sort(macVoices, function(a, b) if a.q ~= b.q then return a.q < b.q end return a.id < b.id end)
  return macVoices
end

local function state()
  local K, G = Voice.kokoro, Voice.gemini
  local st = {
    hotkey = M.hotkeyLabel,
    claudeIcon = M.claudeIconURL,
    general = { answerHere = M.answerHere, listenOnOpen = M.listenOnOpen, autoLaunch = hs.autoLaunch() },
    claude = { model = Chat.model, includeText = M.includeText, attachShot = M.attachShot },
    app = { newChat = M.newChat, autoSend = M.autoSend },
    voice = { detailed = Voice.detailed },
  }
  if K then
    local vs = {}
    for _, v in ipairs(K.voices) do
      local name, desc = v[2]:match("^(.-) — (.*)$")
      table.insert(vs, { id = v[1], name = name or v[2], desc = desc or "" })
    end
    st.kokoro = { installed = K.installed(), enabled = K.enabled, voice = K.voice, speed = K.speed, voices = vs,
                  installing = S.installing, error = S.installError }
  end
  if G then
    local vs = {}
    for _, v in ipairs(G.voices) do table.insert(vs, { id = v[1], desc = v[2] }) end
    st.gemini = { enabled = G.enabled, voice = G.voice, lite = G.model:find("lite") ~= nil, voices = vs, hasKey = S.geminiKey }
  end
  return st
end

local function push()
  if S.win then S.win:evaluateJavaScript("load(" .. hs.json.encode(state()) .. ")") end
end

local function say(voice, text)
  if S.sayTask and S.sayTask:isRunning() then S.sayTask:terminate() end
  S.sayTask = hs.task.new("/usr/bin/say", nil, { "-v", voice, "--", text })
  S.sayTask:start()
end

---------------------------------------------------------------------------
-- Changes from the window
---------------------------------------------------------------------------

local function set(key, v)
  local K, G = Voice.kokoro, Voice.gemini
  if key == "answerHere" or key == "listenOnOpen" or key == "includeText" or key == "attachShot"
     or key == "newChat" or key == "autoSend" then
    M[key] = v; M.savePrefs()
  elseif key == "autoLaunch" then hs.autoLaunch(v)
  elseif key == "model" then Chat.model = v; M.savePrefs()
  elseif key == "detailed" then Voice.setDetailed(v)
  elseif key == "kokoro.enabled" and K then K.enabled = v; K.save()
  elseif key == "kokoro.voice" and K then K.voice = v; K.save(); K.preview()
  elseif key == "kokoro.speed" and K then K.speed = tonumber(v) or 1.0; K.save()
  elseif key == "gemini.enabled" and G then G.enabled = v; G.save()
  elseif key == "gemini.voice" and G then G.voice = v; G.save()
  elseif key == "gemini.lite" and G then
    G.model = v and "gemini-3.8-flash-lite-tts" or "gemini-3.8-flash-tts"; G.save()
  elseif key == "mac.voice" then
    hs.settings.set("pointAsk.macVoice", v); Voice.macVoiceName = v
    say(v, "Hi! I'm the backup voice.")
  end
end

local function onMessage(msg)
  local b = msg.body or {}
  if b.type == "ready" then
    push()
    if S.pendingPage then
      S.win:evaluateJavaScript("document.querySelector('.nav[data-p=" .. S.pendingPage .. "]').click()")
      S.pendingPage = nil
    end
    if Voice.gemini then
      Voice.gemini.hasKey(function(ok) S.geminiKey = ok; push() end)
    end
  elseif b.type == "set" then set(b.key, b.value)
  elseif b.type == "preview" then
    if b.engine == "kokoro" and Voice.kokoro then Voice.kokoro.preview()
    elseif b.engine == "gemini" and Voice.gemini then Voice.gemini.preview()
    elseif b.engine == "mac" then
      local v = hs.settings.get("pointAsk.macVoice") or Voice.macVoiceName
      if v and v ~= "" then say(v, "Hi! I'm the backup voice.") end
    end
  elseif b.type == "installBella" and Voice.kokoro then
    S.installing, S.installError = "Starting…", nil; push()
    Voice.kokoro.install(function(step) S.installing = step; push() end,
      function(ok, err) S.installing = nil; S.installError = (not ok) and err or nil; push()
        if ok then hs.alert.show("Bella is ready") end end)
  elseif b.type == "link" then hs.urlevent.openURL(b.url)
  elseif b.type == "try" then S.win:hide(); hs.timer.doAfter(0.3, M.start)
  elseif b.type == "close" then S.close()
  elseif b.type == "hide" and S.win then S.win:hide()
  elseif b.type == "drag" and S.win then
    local f = S.win:frame()
    S.win:frame({ x = f.x + (b.dx or 0), y = f.y + (b.dy or 0), w = f.w, h = f.h })
  end
end

---------------------------------------------------------------------------
-- The page
---------------------------------------------------------------------------

local HTML = [==[
<!doctype html><html><head><meta charset="utf-8"><style>
:root{
  --bg:#ececee; --side:#e3e3e6; --card:#ffffff; --line:rgba(0,0,0,.08); --text:#1d1d1f; --sub:#6e6e73;
  --hover:rgba(0,0,0,.05); --sel:rgba(0,0,0,.08); --accent:#d97757; --accent2:#c4623f; --chip:#f2f2f4;
  --track:#d6d6da; --shadow:0 1px 2px rgba(0,0,0,.06),0 1px 1px rgba(0,0,0,.04);
}
@media (prefers-color-scheme: dark){:root{
  --bg:#1c1c1e; --side:#232325; --card:#2b2b2e; --line:rgba(255,255,255,.08); --text:#f2f2f4; --sub:#9a9aa0;
  --hover:rgba(255,255,255,.05); --sel:rgba(255,255,255,.09); --chip:#38383b; --track:#48484c;
  --shadow:0 1px 2px rgba(0,0,0,.3);
}}
*{box-sizing:border-box}
html,body{margin:0;height:100%;background:transparent;color:var(--text);
  font:13px -apple-system,BlinkMacSystemFont,"SF Pro Text",system-ui,sans-serif;-webkit-font-smoothing:antialiased;
  user-select:none;overflow:hidden}
.app{display:flex;position:absolute;inset:0;border-radius:12px;overflow:hidden;background:var(--bg);
  border:1px solid rgba(128,128,128,.28)}
.drag{position:absolute;top:0;left:0;right:0;height:38px;z-index:5;cursor:default}
.tl{position:absolute;top:14px;left:15px;display:flex;gap:8px;z-index:6}
.tl i{width:12px;height:12px;border-radius:6px;display:block;cursor:default;box-shadow:inset 0 0 0 .5px rgba(0,0,0,.2)}
.tl .c{background:#ff5f57}.tl .m{background:#febc2e}.tl .z{background:#28c840;opacity:.35}
.tl:hover i::after{display:block;text-align:center;font:700 9px/12px -apple-system;color:rgba(0,0,0,.55)}
.tl:hover .c::after{content:"×"}.tl:hover .m::after{content:"–"}
/* sidebar */
.side{width:220px;flex:none;background:var(--side);border-right:1px solid var(--line);padding:44px 10px 18px;display:flex;flex-direction:column}
.brand{display:flex;align-items:center;gap:10px;padding:4px 8px 18px}
.brand .logo{width:38px;height:38px;border-radius:10px;background:linear-gradient(145deg,#e08a68,#c4623f);
  display:flex;align-items:center;justify-content:center;box-shadow:0 2px 6px rgba(196,98,63,.35)}
.brand b{display:block;font-size:14px}.brand span{color:var(--sub);font-size:11.5px}
.nav{display:flex;align-items:center;gap:9px;padding:6px 8px;border-radius:7px;cursor:default;margin-bottom:2px;font-size:13px}
.nav:hover{background:var(--hover)}.nav.on{background:var(--sel);font-weight:500}
.ic{width:22px;height:22px;border-radius:6px;display:flex;align-items:center;justify-content:center;flex:none}
.ic svg{width:14px;height:14px;color:#fff}
.side .grow{flex:1}
.try{margin:8px;padding:9px;border-radius:9px;background:var(--accent);color:#fff;text-align:center;font-weight:600;cursor:default}
.try:hover{background:var(--accent2)}
/* content */
.main{flex:1;overflow-y:auto;padding:40px 30px 40px}
.page{display:none;max-width:620px}.page.on{display:block}
h1{font-size:22px;font-weight:700;margin:0 0 4px;letter-spacing:-.2px}
.lead{color:var(--sub);margin:0 0 20px;line-height:1.45}
h2{font-size:11.5px;font-weight:600;color:var(--sub);text-transform:uppercase;letter-spacing:.4px;margin:22px 4px 7px}
.card{background:var(--card);border-radius:11px;box-shadow:var(--shadow);border:1px solid var(--line);overflow:hidden}
.row{display:flex;align-items:center;gap:12px;padding:11px 14px;min-height:46px}
.row+.row{border-top:1px solid var(--line)}
.row .t{flex:1;min-width:0}.row .t b{font-weight:500;display:block}.row .t span{color:var(--sub);font-size:11.5px;line-height:1.35;display:block;margin-top:2px}
/* switch */
.sw{width:38px;height:22px;border-radius:11px;background:var(--track);position:relative;flex:none;cursor:default;transition:background .18s}
.sw::after{content:"";position:absolute;left:2px;top:2px;width:18px;height:18px;border-radius:9px;background:#fff;
  box-shadow:0 1px 3px rgba(0,0,0,.25);transition:transform .18s}
.sw.on{background:var(--accent)}.sw.on::after{transform:translateX(16px)}
.sw.dis{opacity:.4;pointer-events:none}
/* segmented */
.seg{display:inline-flex;background:var(--chip);border-radius:8px;padding:2px;gap:2px}
.seg div{padding:5px 12px;border-radius:6px;cursor:default;color:var(--sub);font-weight:500}
.seg div.on{background:var(--card);color:var(--text);box-shadow:0 1px 3px rgba(0,0,0,.15)}
/* keys */
.keys{display:flex;gap:4px}.key{min-width:26px;height:26px;padding:0 8px;border-radius:6px;background:var(--chip);
  border:1px solid var(--line);border-bottom-width:2px;display:flex;align-items:center;justify-content:center;font-weight:600;font-size:12px}
/* models */
.models{display:grid;grid-template-columns:repeat(3,1fr);gap:10px}
.model{background:var(--card);border:1.5px solid var(--line);border-radius:11px;padding:13px;cursor:default;box-shadow:var(--shadow)}
.model:hover{border-color:rgba(217,119,87,.5)}.model.on{border-color:var(--accent);box-shadow:0 0 0 3px rgba(217,119,87,.18)}
.model b{display:block;font-size:14px;margin:8px 0 3px}.model span{color:var(--sub);font-size:11.5px;line-height:1.35}
.dots{display:flex;gap:3px}.dots i{width:14px;height:5px;border-radius:3px;background:var(--track)}.dots i.f{background:var(--accent)}
/* engines */
.chain{display:flex;align-items:center;gap:8px;padding:14px}
.step{flex:1;display:flex;align-items:center;gap:9px;padding:10px;border-radius:10px;background:var(--chip);min-width:0}
.step.off{opacity:.45}.step b{display:block;font-size:12.5px}.step span{font-size:11px;color:var(--sub)}
.arrow{color:var(--sub);flex:none}
.elogo{width:30px;height:30px;border-radius:8px;flex:none;display:flex;align-items:center;justify-content:center;overflow:hidden}
.ehead{display:flex;align-items:center;gap:12px;padding:14px}
.ehead .elogo{width:40px;height:40px;border-radius:10px}
.ehead .t{flex:1}.ehead b{font-size:14.5px;display:block}.ehead span{color:var(--sub);font-size:11.5px}
.badge{font-size:10.5px;font-weight:600;padding:2px 7px;border-radius:10px;margin-left:6px;vertical-align:1px}
.badge.g{background:rgba(52,199,89,.16);color:#2a9d4a}.badge.o{background:rgba(255,159,10,.18);color:#c77700}.badge.r{background:rgba(255,69,58,.15);color:#d83a30}
.voices{display:grid;grid-template-columns:repeat(4,1fr);gap:8px;padding:4px 14px 14px}
.voice{border:1.5px solid var(--line);border-radius:10px;padding:9px 10px;cursor:default;display:flex;align-items:center;gap:8px;min-width:0}
.voice:hover{background:var(--hover)}.voice.on{border-color:var(--accent);background:rgba(217,119,87,.08)}
.av{width:26px;height:26px;border-radius:13px;flex:none;display:flex;align-items:center;justify-content:center;color:#fff;font-weight:700;font-size:12px}
.voice b{display:block;font-size:12.5px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.voice span{display:block;font-size:10.5px;color:var(--sub);white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.play{width:30px;height:30px;border-radius:15px;background:var(--chip);display:flex;align-items:center;justify-content:center;cursor:default;flex:none;color:var(--text)}
.play:hover{background:var(--accent);color:#fff}.play svg{width:12px;height:12px;margin-left:2px}
select{font:inherit;color:var(--text);background:var(--chip);border:1px solid var(--line);border-radius:7px;padding:5px 26px 5px 9px;
  -webkit-appearance:none;appearance:none;max-width:240px;
  background-image:url("data:image/svg+xml;utf8,<svg xmlns='http://www.w3.org/2000/svg' width='10' height='10' viewBox='0 0 10 10'><path d='M2 4l3 3 3-3' stroke='%23888' stroke-width='1.6' fill='none' stroke-linecap='round'/></svg>");
  background-repeat:no-repeat;background-position:right 9px center}
.btn{padding:6px 12px;border-radius:7px;background:var(--chip);border:1px solid var(--line);font-weight:500;cursor:default}
.btn:hover{background:var(--sel)}
.bhead{display:flex;align-items:center;gap:16px;padding:18px}
.bav{width:64px;height:64px;border-radius:32px;flex:none;display:flex;align-items:center;justify-content:center;color:#fff;
  font:700 26px -apple-system;background:linear-gradient(145deg,#ff9a76,#f0567a 55%,#b04ad8);box-shadow:0 6px 18px rgba(240,86,122,.35)}
.bhead .t{flex:1}.bhead b{font-size:17px;display:block}.bhead span{color:var(--sub);font-size:12px;display:block;margin-top:2px}
.tags{display:flex;gap:6px;margin-top:9px;flex-wrap:wrap}.tags i{font-style:normal;font-size:10.5px;font-weight:600;padding:3px 8px;border-radius:10px;background:var(--chip);color:var(--sub)}
.play.big{width:44px;height:44px;border-radius:22px;background:var(--accent);color:#fff}.play.big:hover{background:var(--accent2)}.play.big svg{width:14px;height:14px}
.dot{width:8px;height:8px;border-radius:4px;display:inline-block;margin-right:6px}
.about{text-align:center;padding:30px 20px}
.about .big{width:84px;height:84px;border-radius:20px;margin:0 auto 14px;background:linear-gradient(145deg,#e08a68,#c4623f);
  display:flex;align-items:center;justify-content:center;box-shadow:0 8px 24px rgba(196,98,63,.35)}
.about h1{font-size:24px}.link{color:var(--accent);cursor:pointer}
.lic{display:grid;grid-template-columns:auto 1fr auto;gap:8px 14px;padding:14px;align-items:center;text-align:left}
.lic span{color:var(--sub);font-size:11.5px}
</style></head><body>
<div class="app">
  <div class="drag" id="drag"></div>
  <div class="tl"><i class="c" title="Close" onclick="post({type:'close'})"></i><i class="m" title="Minimise" onclick="post({type:'hide'})"></i><i class="z"></i></div>
  <div class="side">
    <div class="brand"><div class="logo" id="brandLogo"></div><div><b>Point and Ask</b><span>for Claude</span></div></div>
    <div class="nav on" data-p="general"><div class="ic" style="background:#8e8e93"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round"><circle cx="12" cy="12" r="3.2"/><path d="M12 2.5v3M12 18.5v3M2.5 12h3M18.5 12h3M5.3 5.3l2.1 2.1M16.6 16.6l2.1 2.1M5.3 18.7l2.1-2.1M16.6 7.4l2.1-2.1"/></svg></div>General</div>
    <div class="nav" data-p="claude"><div class="ic" id="navClaude" style="background:#d97757"></div>Claude</div>
    <div class="nav" data-p="voice"><div class="ic" style="background:linear-gradient(145deg,#ff6b8b,#e0457b)"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linecap="round"><path d="M4 10v4M8 7v10M12 4v16M16 8v8M20 11v2"/></svg></div>Voice calls</div>
    <div class="nav" data-p="app"><div class="ic" style="background:linear-gradient(145deg,#5e9eff,#3478f6)"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"><path d="M14 4h6v6M20 4l-9 9M18 14v5a1 1 0 0 1-1 1H5a1 1 0 0 1-1-1V7a1 1 0 0 1 1-1h5"/></svg></div>Claude app</div>
    <div class="nav" data-p="about"><div class="ic" style="background:linear-gradient(145deg,#a78bfa,#7c5cf0)"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linecap="round"><path d="M12 11v6M12 7.5v.01"/></svg></div>About</div>
    <div class="grow"></div>
    <div class="try" onclick="post({type:'try'})">Point and Ask now</div>
  </div>

  <div class="main">
    <!-- GENERAL -->
    <div class="page on" id="general">
      <h1>General</h1><p class="lead">Point at anything on your screen and ask Claude about it.</p>
      <h2>Shortcut</h2>
      <div class="card"><div class="row"><div class="t"><b>Point and Ask</b><span>Hover to highlight, click to select. ↑/↓ grows or shrinks the selection, Esc cancels.</span></div><div class="keys" id="keys"></div></div></div>
      <h2>Behaviour</h2>
      <div class="card">
        <div class="row"><div class="t"><b>Answer in a small floating window</b><span>Off sends your question straight to the Claude app instead.</span></div><div class="sw" data-k="answerHere"></div></div>
        <div class="row"><div class="t"><b>Start dictation when the chat bar opens</b><span>Talk your question instead of typing it.</span></div><div class="sw" data-k="listenOnOpen"></div></div>
        <div class="row"><div class="t"><b>Open at login</b><span>Starts Hammerspoon, and Point and Ask with it, when you log in.</span></div><div class="sw" data-k="autoLaunch"></div></div>
      </div>
    </div>

    <!-- CLAUDE -->
    <div class="page" id="claude">
      <h1>Claude</h1><p class="lead">Which model answers, and what it gets to see.</p>
      <h2>Model</h2>
      <div class="models" id="models"></div>
      <h2>What Claude sees</h2>
      <div class="card">
        <div class="row"><div class="t"><b>Include text from the selection</b><span>Sends the words inside what you picked, so Claude can read it exactly.</span></div><div class="sw" data-k="includeText"></div></div>
        <div class="row"><div class="t"><b>Always attach a screenshot</b><span>Also sends a picture when the selection already has text.</span></div><div class="sw" data-k="attachShot"></div></div>
      </div>
    </div>

    <!-- VOICE -->
    <div class="page" id="voice">
      <h1>Voice calls</h1><p class="lead">Talk to Claude about what you picked. Bella answers out loud.</p>
      <div class="card bella">
        <div class="bhead">
          <div class="bav">B</div>
          <div class="t"><b>Bella</b><span>Warm American voice from Kokoro-82M, running on this Mac.</span>
            <div class="tags"><i>Open source · Apache 2.0</i><i>Private</i><i>No limits</i></div></div>
          <div class="play big" onclick="post({type:'preview',engine:'kokoro'})" title="Hear Bella"><svg viewBox="0 0 10 12" fill="currentColor"><path d="M0 0l10 6-10 6z"/></svg></div>
        </div>
        <div class="row" id="kInstall" style="border-top:1px solid var(--line);display:none"><div class="t"><b>Install Bella's voice</b><span id="kInstMsg">Free and open source. Downloads about 900 MB once, then works offline.</span></div><div class="btn" id="kInstBtn" onclick="post({type:'installBella'})">Install</div></div>
        <div class="row" style="border-top:1px solid var(--line)"><div class="t"><b>Speaking speed</b></div><div class="seg" id="kSpeed"></div></div>
      </div>
      <h2>Answers</h2>
      <div class="card"><div class="row"><div class="t"><b>Detailed answers</b><span>Explains with context, usually 4–8 sentences. Off keeps replies to 1–3 sentences.</span></div><div class="sw" data-k="detailed"></div></div></div>
    </div>

    <!-- CLAUDE APP -->
    <div class="page" id="app">
      <h1>Claude app</h1><p class="lead">Hand a conversation over to the Claude desktop app, including its own voice mode.</p>
      <div class="card">
        <div class="row"><div class="t"><b>Open a new chat each time</b><span>Starts fresh instead of adding to the chat that's open.</span></div><div class="sw" data-k="newChat"></div></div>
        <div class="row"><div class="t"><b>Send automatically</b><span>Presses Enter for you after pasting. Voice mode always sends, so Claude has the context.</span></div><div class="sw" data-k="autoSend"></div></div>
      </div>
      <h2>Where to find it</h2>
      <div class="card">
        <div class="row"><div class="t"><b>From a call</b><span>Tap the ↗ button on the call pill to keep talking in Claude's own voice.</span></div></div>
        <div class="row"><div class="t"><b>From a chat</b><span>Open the ⋯ menu and choose “Talk in the Claude app” or “Continue in the Claude app”.</span></div></div>
      </div>
    </div>

    <!-- ABOUT -->
    <div class="page" id="about">
      <div class="about"><div class="big" id="aboutLogo"></div><h1>Point and Ask</h1>
        <p class="lead" style="margin:0">Point at anything on your Mac and ask Claude.<br>Built on Hammerspoon and Claude Code.</p>
        <p style="margin-top:14px"><span class="link" onclick="post({type:'link',url:'https://github.com/algen1/point-and-ask'})">github.com/algen1/point-and-ask</span></p></div>
      <h2>Open-source parts</h2>
      <div class="card"><div class="lic">
        <div class="elogo" id="aK"></div><div><b>Kokoro-82M</b><br><span>Voice model by hexgrad, via kokoro-onnx</span></div><span>Apache 2.0</span>
        <div class="elogo" id="aH" style="background:#ffcc33"></div><div><b>Hammerspoon</b><br><span>macOS automation</span></div><span>MIT</span>
      </div></div>
    </div>
  </div>
</div>
<script>
const post = m => window.webkit.messageHandlers.paSettings.postMessage(m);
const $ = id => document.getElementById(id);
let S = {};

const POINTER = c => `<svg viewBox="0 0 18 18" width="70%" height="70%" fill="none" stroke="${c}" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"><path d="M7 1.2v2.4M2.4 2.4l1.7 1.7M1.2 7h2.4M11.6 2.4l-1.4 1.4M2.4 11.6l1.4-1.4"/><path d="M7 7l2.8 9.4 1.7-3.8 4.1-1.4z"/></svg>`;
const KOKORO = `<div style="width:100%;height:100%;background:linear-gradient(145deg,#ff9a76,#f0567a 55%,#b04ad8);display:flex;align-items:center;justify-content:center"><svg viewBox="0 0 24 24" width="62%" height="62%" fill="none" stroke="#fff" stroke-width="2.4" stroke-linecap="round"><path d="M4 10.5v3M8 8v8M12 5v14M16 8v8M20 10.5v3"/></svg></div>`;
const GEMINI = `<div style="width:100%;height:100%;background:var(--chip);display:flex;align-items:center;justify-content:center"><svg viewBox="0 0 24 24" width="66%" height="66%"><defs><linearGradient id="gg" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#4f8ff7"/><stop offset=".55" stop-color="#9b72cb"/><stop offset="1" stop-color="#d96570"/></linearGradient></defs><path fill="url(#gg)" d="M12 2c.5 5.3 4.7 9.5 10 10-5.3.5-9.5 4.7-10 10-.5-5.3-4.7-9.5-10-10 5.3-.5 9.5-4.7 10-10z"/></svg></div>`;
const MAC = `<div style="width:100%;height:100%;background:linear-gradient(145deg,#9a9aa2,#6c6c74);display:flex;align-items:center;justify-content:center"><svg viewBox="0 0 24 24" width="58%" height="58%" fill="none" stroke="#fff" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><path d="M4 9.5h3.5L12 5.5v13l-4.5-4H4z" fill="#fff"/><path d="M15.5 9a4 4 0 0 1 0 6M18 6.5a7.5 7.5 0 0 1 0 11"/></svg></div>`;
const HAMMER = `<svg viewBox="0 0 24 24" width="60%" height="60%" fill="#5a4300"><path d="M3 20l9-9 2 2-9 9zM11 6l5-3 5 5-3 5-2-2-3-3z"/></svg>`;
const AV = ['#f0567a','#ff8a5c','#b04ad8','#3b82f6','#14b8a6','#f59e0b','#ec4899','#8b5cf6'];

$('brandLogo').innerHTML = POINTER('#fff');
$('aboutLogo').innerHTML = POINTER('#fff');
$('aK').innerHTML = KOKORO;
$('aH').innerHTML = HAMMER;

// navigation
document.querySelectorAll('.nav').forEach(n => n.onclick = () => {
  document.querySelectorAll('.nav').forEach(x => x.classList.toggle('on', x === n));
  document.querySelectorAll('.page').forEach(p => p.classList.toggle('on', p.id === n.dataset.p));
});

function get(path){ return path.split('.').reduce((o,k)=>o&&o[k], S) }
const KEYMAP = {answerHere:'general.answerHere', listenOnOpen:'general.listenOnOpen', autoLaunch:'general.autoLaunch',
  includeText:'claude.includeText', attachShot:'claude.attachShot', newChat:'app.newChat', autoSend:'app.autoSend',
  detailed:'voice.detailed', 'kokoro.enabled':'kokoro.enabled', 'gemini.enabled':'gemini.enabled', 'gemini.lite':'gemini.lite'};
function setLocal(k, v){ const p = (KEYMAP[k]||k).split('.'); let o = S; while(p.length>1){ o = o[p.shift()] = o[p[0]]||{} } o[p[0]] = v }

document.querySelectorAll('.sw').forEach(sw => sw.onclick = () => {
  const k = sw.dataset.k, v = !sw.classList.contains('on');
  sw.classList.toggle('on', v); setLocal(k, v); post({type:'set', key:k, value:v}); render();
});

function render(){
  document.querySelectorAll('.sw').forEach(sw => sw.classList.toggle('on', !!get(KEYMAP[sw.dataset.k]||sw.dataset.k)));
  // keys
  const ks = (S.hotkey||'').replace('Space',' Space').split(/(?=[⌃⌥⌘⇧ ])/).map(s=>s.trim()).filter(Boolean);
  $('keys').innerHTML = ks.map(k=>`<div class="key">${k}</div>`).join('');
  // claude icon
  if (S.claudeIcon) $('navClaude').innerHTML = `<img src="${S.claudeIcon}" style="width:22px;height:22px;border-radius:6px">`;
  // models
  const M = [['haiku','Haiku','Fastest replies, great for quick questions',3,1],['sonnet','Sonnet','Balanced speed and smarts. The default.',2,2],['opus','Opus','Smartest, for hard problems. Slower.',1,3]];
  $('models').innerHTML = M.map(([id,n,d,sp,sm]) => `<div class="model ${S.claude&&S.claude.model===id?'on':''}" data-m="${id}">
     ${S.claudeIcon?`<img src="${S.claudeIcon}" style="width:26px;height:26px;border-radius:7px">`:''}<b>${n}</b><span>${d}</span>
     <div style="margin:12px 0 5px;font-size:10.5px;color:var(--sub)">Speed</div><div class="dots">${[1,2,3].map(i=>`<i class="${i<=sp?'f':''}"></i>`).join('')}</div>
     <div style="margin:9px 0 5px;font-size:10.5px;color:var(--sub)">Smarts</div><div class="dots">${[1,2,3].map(i=>`<i class="${i<=sm?'f':''}"></i>`).join('')}</div></div>`).join('');
  document.querySelectorAll('.model').forEach(m => m.onclick = () => { S.claude.model = m.dataset.m; post({type:'set',key:'model',value:m.dataset.m}); render(); });
  const k = S.kokoro||{};
  $('kInstall').style.display = k.installed ? 'none' : 'flex';
  if (k.installing) { $('kInstMsg').textContent = k.installing; $('kInstBtn').textContent = 'Installing…'; $('kInstBtn').style.opacity = .5; }
  else { $('kInstBtn').textContent = k.error ? 'Try again' : 'Install'; $('kInstBtn').style.opacity = 1;
         if (k.error) $('kInstMsg').textContent = "Couldn't install: " + k.error; }
  const sp = [[0.9,'Relaxed'],[1.0,'Normal'],[1.1,'Brisk'],[1.2,'Fast']];
  $('kSpeed').innerHTML = sp.map(([v,n])=>`<div class="${Math.abs((k.speed||1)-v)<.01?'on':''}" data-s="${v}">${n}</div>`).join('');
  document.querySelectorAll('#kSpeed div').forEach(el => el.onclick = () => { S.kokoro.speed = +el.dataset.s; post({type:'set',key:'kokoro.speed',value:+el.dataset.s}); render(); });
}
document.addEventListener('keydown', e => { if (e.key === 'Escape' || (e.metaKey && e.key === 'w')) post({type:'close'}); });

function load(st){ S = st; render(); }
// move the window by dragging the top strip
let dr = null;
$('drag').addEventListener('mousedown', e => { dr = {x:e.screenX, y:e.screenY}; });
window.addEventListener('mousemove', e => { if (!dr) return;
  post({type:'drag', dx:e.screenX-dr.x, dy:e.screenY-dr.y}); dr = {x:e.screenX, y:e.screenY}; });
window.addEventListener('mouseup', () => { dr = null; });
post({type:'ready'});
</script>
</body></html>
]==]

---------------------------------------------------------------------------
-- Window
---------------------------------------------------------------------------

function S.init(m, chat, voice) M, Chat, Voice = m, chat, voice end

function S.open(page)
  if S.win then
    S.win:show():bringToFront(true)
    hs.focus()
    push()
    if page then S.win:evaluateJavaScript("document.querySelector('.nav[data-p=" .. page .. "]').click()") end
    return
  end
  local w, h = 860, 600
  local sf = hs.screen.mainScreen():frame()
  local uc = hs.webview.usercontent.new("paSettings")
  uc:setCallback(onMessage)
  S.win = hs.webview.new({ x = sf.x + (sf.w - w) / 2, y = sf.y + (sf.h - h) / 2.4, w = w, h = h },
                         { developerExtrasEnabled = false }, uc)
    :windowStyle({ "borderless" })        -- its own title bar, so it matches light and dark mode
    :windowTitle("Point and Ask Settings")
    :transparent(true)
    :shadow(true)
    :allowTextEntry(true)
    :html(HTML)
    :show()
  S.win:bringToFront(true)
  hs.focus()
  S.pendingPage = page                 -- switched to once the page says it's ready
end

function S.close()
  if S.win then local w = S.win; S.win = nil; w:delete() end
end

return S
