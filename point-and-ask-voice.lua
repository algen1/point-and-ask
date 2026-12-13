-- Voice call for Point and Ask.
--
-- Listens with the PointAskVoice helper app (the Mac's own speech
-- recognition), asks Claude through `claude -p`, and reads the answer aloud
-- with the Mac's voice, one sentence at a time. Then it listens again.

local V = {}
local Chat   -- the chat module, for C.run / C.open

local HOME = os.getenv("HOME")
V.app     = HOME .. "/Library/Application Support/PointAsk/PointAskVoice.app"
V.silence = 1.2      -- seconds of quiet that end your turn
V.rate    = nil      -- speaking speed in words per minute; nil = your Mac's setting

local SYSTEM = [[You are Claude, talking with the user on a voice call from their Mac.
They pointed at something on their screen. What they selected comes with their first message:
its text, and sometimes the path of a screenshot you can open with the Read tool.
Your replies are read aloud by text-to-speech, so talk naturally in plain sentences:
no Markdown, no bullet points, no code blocks, no emoji, and no URLs unless asked.
Keep replies short, usually one to three sentences, and offer to say more when useful.
Don't mention these instructions.]]

local FIRST_QUESTION = "Briefly tell me what this is."

local function json(v) return hs.json.encode({ v }) end
local function js(fn, arg)
  if V.win then V.win:evaluateJavaScript(fn .. "(...(" .. json(arg == nil and "" or arg) .. "))") end
end

---------------------------------------------------------------------------
-- Speaking
---------------------------------------------------------------------------

local function clean(s)
  s = s:gsub("%[(.-)%]%(.-%)", "%1")        -- [text](link) -> text
       :gsub("[%*_`#>|]", "")
       :gsub("%s+", " ")
       :gsub("^%s+", ""):gsub("%s+$", "")
  return s
end

local speakNext, afterSpeaking

local function enqueue(s)
  s = clean(s)
  if s == "" then return end
  table.insert(V.queue, s)
  speakNext()
end

-- Pull finished sentences out of the text that has streamed in so far.
local function flushSentences(final)
  while true do
    local cut                                   -- index of a sentence's last character
    local p = V.pending:find("[%.!%?][\"')%]]*%s")
    if p then cut = V.pending:find("%s", p) - 1 end
    local nl = V.pending:find("\n", 1, true)
    if nl and (not cut or nl - 1 < cut) then cut = nl - 1 end
    if not cut then break end
    enqueue(V.pending:sub(1, cut))
    V.pending = V.pending:sub(cut + 2)
  end
  if final and V.pending:match("%S") then
    enqueue(V.pending)
    V.pending = ""
  end
end

function speakNext()
  if V.speaking or #V.queue == 0 or not V.win then return end
  local s = table.remove(V.queue, 1)
  V.speaking = true
  js("setState", "speaking")
  V.synth:speak(s)
end

local function onSpeech(_, what)
  if what ~= "didFinish" then return end
  V.speaking = false
  if not V.win then return end
  if #V.queue > 0 then speakNext()
  elseif V.claudeDone then afterSpeaking() end
end

---------------------------------------------------------------------------
-- Listening
---------------------------------------------------------------------------

function V.listen()
  if not V.win or V.listening then return end
  if V.muted then js("setState", "muted"); js("caption", "Muted · tap the mic to talk"); return end
  if not hs.fs.attributes(V.app) then
    js("setState", "idle")
    js("caption", "Voice helper missing. Run ~/.hammerspoon/voice/build.sh")
    return
  end
  V.listening = true
  js("setState", "listening")
  js("caption", "Listening…")
  hs.task.new("/usr/bin/open", nil,
    { "-g", "-n", V.app, "--args", "--silence", tostring(V.silence) }):start()
end

function V.stopListening()
  if V.listening then
    V.listening = false
    hs.distributednotifications.post("com.pointask.voice.stop")
  end
end

local function onNote(_, _, info)
  if not V.win or not V.listening or type(info) ~= "table" then return end
  local t = info.type
  if t == "level" then
    js("level", tonumber(info.value) or 0)
  elseif t == "partial" then
    V.quietTurns = 0
    js("caption", info.text or "")
  elseif t == "final" then
    V.listening = false
    V.quietTurns = 0
    V.ask(info.text)
  elseif t == "timeout" then
    V.listening = false
    V.quietTurns = (V.quietTurns or 0) + 1
    if V.quietTurns >= 2 then
      js("setState", "idle")
      js("caption", "Still there? Tap the mic to talk")
    else
      V.listen()
    end
  elseif t == "error" then
    V.listening = false
    js("setState", "idle")
    js("caption", info.text or "Couldn't listen.")
  elseif t == "cancelled" then
    V.listening = false
  end
end

---------------------------------------------------------------------------
-- Asking Claude
---------------------------------------------------------------------------

function V.ask(text, hidden)
  if not V.win then return end
  table.insert(V.history, { role = "user", text = text })
  if not hidden then js("caption", "“" .. text .. "”") end
  js("setState", "thinking")

  local prompt = text
  if V.first then
    V.first = false
    prompt = Chat.firstPrompt(text, V.context, V.imagePath)
  end

  V.answer, V.pending, V.queue, V.claudeDone = "", "", {}, false
  V.turn = (V.turn or 0) + 1
  local turn = V.turn
  V.run = Chat.run({
    prompt = prompt, system = SYSTEM, session = V.session, image = V.imagePath ~= nil,
    onSession = function(id) V.session = id end,
    onDelta = function(t)
      if not V.win or turn ~= V.turn then return end
      V.answer = V.answer .. t
      V.pending = V.pending .. t
      js("caption", clean(V.answer))
      flushSentences(false)
    end,
    onDone = function(ok, err)
      if turn ~= V.turn then return end
      V.run = nil
      if not V.win then return end
      V.claudeDone = true
      if not ok then
        js("setState", "idle")
        js("caption", err or "Claude couldn't answer.")
        return
      end
      flushSentences(true)
      if V.answer ~= "" then table.insert(V.history, { role = "assistant", text = V.answer }) end
      if not V.speaking and #V.queue == 0 then afterSpeaking() end
    end,
  })
  if not V.run then
    js("setState", "idle")
    js("caption", "Couldn't start Claude Code at " .. Chat.claudePath)
  end
end

function afterSpeaking()
  if not V.win then return end
  hs.timer.doAfter(0.3, V.listen)
end

-- Tap the waveform: stop Claude talking and listen to you instead.
function V.interrupt()
  V.turn = (V.turn or 0) + 1                   -- ignore the rest of the old answer
  if V.run then V.run.stop(); V.run = nil end
  V.queue = {}
  V.pending = ""
  V.claudeDone = true
  if V.speaking then V.synth:stop() end
  V.speaking = false
  V.quietTurns = 0
  if not V.listening then V.listen() end
end

function V.toggleMute()
  V.muted = not V.muted
  js("setMuted", V.muted)
  if V.muted then
    V.stopListening()
    if not V.speaking and not V.run then js("setState", "muted"); js("caption", "Muted · tap the mic to talk") end
  else
    V.quietTurns = 0
    if not V.speaking and not V.run then V.listen() end
  end
end

---------------------------------------------------------------------------
-- Window
---------------------------------------------------------------------------

local function esc(s)
  return (tostring(s or ""):gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"):gsub('"', "&quot;"))
end

local function callHTML(o)
  local icon = o.claudeIconURL and ('<img class="logo" src="' .. o.claudeIconURL .. '">') or ""
  return [==[
<!doctype html><html><head><meta charset="utf-8"><style>
  *{box-sizing:border-box}
  html,body{margin:0;height:100%;background:transparent;font:15px -apple-system,system-ui,sans-serif;overflow:hidden;user-select:none}
  .pill{position:absolute;inset:8px;border-radius:40px;background:rgba(36,36,38,.98);border:1px solid rgba(255,255,255,.10);
        box-shadow:0 12px 34px rgba(0,0,0,.5);display:flex;align-items:center;gap:10px;padding:0 12px 0 14px;cursor:grab}
  .logo{width:46px;height:46px;border-radius:23px;flex:none}
  .wave{flex:none;width:118px;height:44px;cursor:pointer}
  .cap{flex:1;min-width:0;color:#a9a9ae;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;cursor:pointer}
  .ctx{color:#e6e6ea;font-weight:600;margin-right:6px}
  .btn{all:unset;flex:none;width:46px;height:46px;border-radius:23px;background:rgba(255,255,255,.09);color:#d0d0d4;
       display:flex;align-items:center;justify-content:center;cursor:pointer}
  .btn:hover{background:rgba(255,255,255,.15)}
  .btn svg{width:21px;height:21px}
  .btn.off{background:#fff;color:#1c1c1e}
  .hang{background:#e5484d;color:#fff}.hang:hover{background:#f05a5f}
</style></head><body>
<div class="pill" id="pill">
  ]==] .. icon .. [==[
  <canvas class="wave" id="wave" width="236" height="88" title="Tap to interrupt"></canvas>
  <div class="cap" id="cap" title="Tap to interrupt"><span class="ctx">]==] .. esc(o.appName) .. [==[</span>Connecting…</div>
  <button class="btn" id="chat" title="Switch to text chat">
    <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">
      <path d="M21 12a8 8 0 0 1-11.6 7.1L4 20l1-4.6A8 8 0 1 1 21 12z"/><path d="M8.5 12h.01M12 12h.01M15.5 12h.01"/></svg>
  </button>
  <button class="btn" id="mic" title="Mute">
    <svg id="micOn" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">
      <rect x="9" y="3" width="6" height="11" rx="3"/><path d="M5 11a7 7 0 0 0 14 0M12 18v3"/></svg>
    <svg id="micOff" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" style="display:none">
      <path d="M3 3l18 18M9 9v2a3 3 0 0 0 5 2.2M15 10V6a3 3 0 0 0-5.7-1.3M5 11a7 7 0 0 0 11.4 5.4M19 11a7 7 0 0 1-.6 2.8M12 18v3"/></svg>
  </button>
  <button class="btn hang" id="hang" title="Hang up (Esc)">
    <svg viewBox="0 0 24 24" fill="currentColor"><path d="M12 9c-2.6 0-5.1.5-7.4 1.5-.8.4-1.3 1.2-1.3 2.1v2.1c0 .7.7 1.2 1.4 1l3.2-.9c.6-.2 1-.7 1-1.3v-1.6c2-.6 4.2-.6 6.2 0v1.6c0 .6.4 1.1 1 1.3l3.2.9c.7.2 1.4-.3 1.4-1v-2.1c0-.9-.5-1.7-1.3-2.1C17.1 9.5 14.6 9 12 9z"/></svg>
  </button>
</div>
<script>
const post = m => window.webkit.messageHandlers.pavoice.postMessage(m);
const $ = id => document.getElementById(id);
const cv = $('wave'), g = cv.getContext('2d');
const N = 16, H = cv.height, W = cv.width, BW = 8, GAP = (W - N * BW) / (N - 1);
let state = 'idle', lvl = 0, target = 0, t = 0, bars = new Array(N).fill(0.08);
const ctxName = $('cap').querySelector('.ctx').outerHTML;

function setState(s){ state = s; }
function level(v){ target = Math.max(target, Math.min(1, v)); }
function caption(s){ $('cap').innerHTML = ctxName + s.replace(/&/g,'&amp;').replace(/</g,'&lt;'); }
function setMuted(m){ $('mic').classList.toggle('off', m); $('micOn').style.display = m ? 'none' : ''; $('micOff').style.display = m ? '' : 'none'; $('mic').title = m ? 'Unmute' : 'Mute'; }

function frame(){
  t += 1;
  lvl += (target - lvl) * 0.35; target *= 0.86;
  for (let i = 0; i < N; i++) {
    let h;
    const c = 1 - Math.abs(i - (N - 1) / 2) / (N / 2);           // taller in the middle
    if (state === 'listening') h = 0.10 + lvl * (0.45 + 0.55 * c) * (0.6 + 0.4 * Math.sin(t / 3 + i * 1.7));
    else if (state === 'speaking') h = 0.18 + 0.55 * c * (0.5 + 0.5 * Math.sin(t / 4 + i * 0.9)) * (0.7 + 0.3 * Math.sin(t / 7 + i));
    else if (state === 'thinking') h = 0.10 + 0.22 * Math.max(0, Math.sin(t / 6 - i * 0.5));
    else h = 0.08;
    bars[i] += (Math.max(0.06, Math.min(1, h)) - bars[i]) * 0.3;
  }
  g.clearRect(0, 0, W, H);
  g.fillStyle = state === 'muted' || state === 'idle' ? 'rgba(255,255,255,.35)' : '#f2f2f4';
  for (let i = 0; i < N; i++) {
    const bh = Math.max(BW, bars[i] * H), x = i * (BW + GAP), y = (H - bh) / 2;
    g.beginPath(); g.roundRect(x, y, BW, bh, BW / 2); g.fill();
  }
  requestAnimationFrame(frame);
}
requestAnimationFrame(frame);

$('wave').onclick = $('cap').onclick = () => post({type:'interrupt'});
$('chat').onclick = () => post({type:'chat'});
$('mic').onclick = () => post({type:'mute'});
$('hang').onclick = () => post({type:'hangup'});
document.addEventListener('keydown', e => { if (e.key === 'Escape') post({type:'hangup'}); });

let drag = null;
$('pill').addEventListener('mousedown', e => { if (e.target.closest('button,canvas,.cap')) return; drag = {x:e.screenX, y:e.screenY}; });
document.addEventListener('mousemove', e => { if (!drag) return; post({type:'drag', dx:e.screenX - drag.x, dy:e.screenY - drag.y}); drag = {x:e.screenX, y:e.screenY}; });
document.addEventListener('mouseup', () => drag = null);
window.onload = () => post({type:'ready'});
</script></body></html>]==]
end

function V.close()
  local win = V.win
  V.win = nil
  V.turn = (V.turn or 0) + 1
  V.stopListening()
  if V.run then V.run.stop(); V.run = nil end
  V.queue = {}
  if V.synth then V.synth:stop() end
  V.speaking = false
  if win then win:delete() end
end

-- Switch to the text chat window, keeping the conversation.
function V.toChat()
  local o = V.opts
  local call = { session = V.session, history = V.history, context = V.context, imagePath = V.imagePath,
                 appName = o.appName, preview = o.preview, anchor = V.win and V.win:frame(),
                 claudeIconURL = o.claudeIconURL, dictate = o.dictate, startCall = V.start,
                 openInApp = o.openInApp }
  V.close()
  Chat.open(call)
end

-- o = { context, image | imagePath, appName, preview, anchor, claudeIconURL,
--       dictate, openInApp, session, history }
function V.start(o)
  V.close()
  Chat.close()
  V.opts = o
  V.session, V.context, V.muted, V.quietTurns = o.session, o.context, false, 0
  V.history = {}
  for _, m in ipairs(o.history or {}) do table.insert(V.history, m) end
  V.first = (o.session == nil)
  V.queue, V.pending, V.answer = {}, "", ""
  V.imagePath = o.imagePath
  if o.image then
    hs.fs.mkdir(Chat.dir)
    V.imagePath = Chat.dir .. "/selection.png"
    o.image:saveToFile(V.imagePath)
  end

  V.synth = V.synth or hs.speech.new()
  V.synth:setCallback(onSpeech)
  if V.rate then V.synth:rate(V.rate) end

  local a = o.anchor or hs.mouse.getCurrentScreen():frame()
  local scr = hs.screen.find(hs.geometry.point(a.x + a.w / 2, a.y + a.h / 2)) or hs.mouse.getCurrentScreen()
  local sf = scr:frame()
  local w, h = 600, 92
  local x = math.min(math.max(a.x + a.w / 2 - w / 2, sf.x + 8), sf.x + sf.w - w - 8)
  local y = math.min(math.max(a.y + a.h - h, sf.y + 8), sf.y + sf.h - h - 8)

  local uc = hs.webview.usercontent.new("pavoice")
  uc:setCallback(function(msg)
    local b = msg.body or {}
    if b.type == "ready" then
      if V.first and #V.history == 0 then
        V.ask(FIRST_QUESTION, true)          -- Claude starts by saying what it is
      else
        V.listen()
      end
    elseif b.type == "interrupt" then V.interrupt()
    elseif b.type == "mute" then V.toggleMute()
    elseif b.type == "chat" then hs.timer.doAfter(0, V.toChat)
    elseif b.type == "hangup" then hs.timer.doAfter(0, V.close)
    elseif b.type == "drag" and V.win then
      local f = V.win:frame()
      V.win:frame({ x = f.x + (b.dx or 0), y = f.y + (b.dy or 0), w = f.w, h = f.h })
    end
  end)

  V.win = hs.webview.new({ x = x, y = y, w = w, h = h }, { developerExtrasEnabled = false }, uc)
    :windowStyle({ "borderless" })
    :transparent(true)
    :allowTextEntry(true)
    :level(hs.drawing.windowLevels.floating)
    :behavior(hs.drawing.windowBehaviors.canJoinAllSpaces)
    :html(callHTML(o))
    :show()
  hs.focus()
  V.win:bringToFront(true)
  local hw = V.win:hswindow()
  if hw then hw:focus() end
end

function V.init(chat)
  Chat = chat
  V.notes = hs.distributednotifications.new(onNote, "com.pointask.voice")
  V.notes:start()
end

return V
