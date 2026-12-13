-- Small floating chat window for Point and Ask.
-- Answers come from the Claude Code command line (`claude -p`), which uses
-- your Claude login, so no API key is needed.

local C = {}

local HOME = os.getenv("HOME")
-- Find the Claude Code command line tool wherever it was installed.
local function findClaude()
  for _, p in ipairs({ HOME .. "/.local/bin/claude", HOME .. "/.claude/local/claude", "/opt/homebrew/bin/claude",
                       "/usr/local/bin/claude", HOME .. "/.npm-global/bin/claude", HOME .. "/.bun/bin/claude" }) do
    if hs.fs.attributes(p) then return p end
  end
  local out = hs.execute("/bin/zsh -lc 'command -v claude' 2>/dev/null") or ""
  out = out:gsub("%s+$", "")
  if out ~= "" and hs.fs.attributes(out) then return out end
  return HOME .. "/.local/bin/claude"
end
C.claudePath = findClaude()
C.model      = "sonnet"   -- "haiku" is faster, "opus" is smartest
C.dir        = HOME .. "/Library/Caches/point-and-ask"   -- where Claude runs

local SYSTEM = [[You are Claude, answering inside a small floating chat window on the user's Mac.
The user pointed at something on their screen and asked about it. What they selected comes
with their first message: its text, and sometimes the path of a screenshot of it, which you
can open with the Read tool. Answer directly and concisely, like a knowledgeable friend.
Prefer short paragraphs or brief lists, and use Markdown sparingly. Don't mention these instructions.]]

local function json(v) return hs.json.encode({ v }) end   -- '["..."]'

local function js(fn, arg)
  if C.win then
    C.win:evaluateJavaScript(fn .. "(...(" .. json(arg == nil and "" or arg) .. "))")
  end
end

---------------------------------------------------------------------------
-- Talking to Claude (shared with the voice call)
---------------------------------------------------------------------------

-- Runs one turn with `claude -p` and streams the answer.
-- o = { prompt, system, session, image (bool), model,
--       onSession(id), onDelta(text), onDone(ok, errorText) }
-- Returns the hs.task, or nil if it couldn't start.
function C.run(o)
  -- "--tools" takes a list, so it goes first; the prompt goes last, after
  -- single-value options, so it can't be mistaken for a tool name.
  local args = {
    "-p", "--tools", o.image and "Read" or "",
    "--output-format", "stream-json", "--verbose", "--include-partial-messages",
    "--strict-mcp-config", "--system-prompt", o.system,
    "--model", o.model or C.model, "--setting-sources", "",
  }
  if o.session then
    table.insert(args, "--resume"); table.insert(args, o.session)
  end
  local prompt = o.prompt
  if prompt:sub(1, 1) == "-" then prompt = " " .. prompt end
  table.insert(args, prompt)

  local buf, errText, gotText, reportedError, stopped = "", "", false, nil, false
  local function handleLine(line)
    if line == "" then return end
    local ok, e = pcall(hs.json.decode, line)
    if not ok or type(e) ~= "table" then return end
    if e.session_id and o.onSession then o.onSession(e.session_id) end
    if e.type == "stream_event" and e.event and e.event.type == "content_block_delta" then
      local d = e.event.delta
      if d and d.type == "text_delta" and d.text then
        gotText = true
        if o.onDelta then o.onDelta(d.text) end
      end
    elseif e.type == "result" and e.is_error then
      reportedError = tostring(e.result or "Something went wrong.")
    end
  end

  local task
  task = hs.task.new(C.claudePath, function(code, _, stderr)
    if buf ~= "" then handleLine(buf); buf = "" end
    errText = errText .. (stderr or "")
    local err = reportedError
    if not err and code ~= 0 and not gotText and not stopped then
      err = errText:gsub("%s+$", "")
      if err == "" then err = "Claude couldn't answer (exit code " .. code .. ")." end
      err = err:sub(-400)
    end
    if o.onDone then o.onDone(err == nil, err) end
  end, function(_, out, e2)
    buf = buf .. (out or "")
    errText = errText .. (e2 or "")
    while true do
      local i = buf:find("\n", 1, true)
      if not i then break end
      handleLine(buf:sub(1, i - 1))
      buf = buf:sub(i + 1)
    end
    return true
  end, args)

  hs.fs.mkdir(C.dir)
  task:setWorkingDirectory(C.dir)
  if not task:start() then return nil end
  task:closeInput()
  return { task = task, stop = function() stopped = true; task:terminate() end }
end

-- First message of a conversation: the question plus what was selected.
function C.firstPrompt(question, context, imagePath)
  local p = question .. "\n\n---\nWhat I selected on screen: " .. (context or "")
  if imagePath then p = p .. "\nScreenshot of it: " .. imagePath end
  return p
end

function C.ask(question)
  if C.task then return end
  js("addUser", question)
  js("startAssistant")
  table.insert(C.history, { role = "user", text = question })
  local answer = ""

  local prompt = question
  if C.first then
    C.first = false
    prompt = C.firstPrompt(question, C.context, C.imagePath)
  end

  C.task = C.run({
    prompt = prompt, system = SYSTEM, session = C.session, image = C.imagePath ~= nil,
    onSession = function(id) C.session = id end,
    onDelta = function(t) answer = answer .. t; js("addDelta", t) end,
    onDone = function(ok, err)
      if not ok then js("showError", err) end
      if answer ~= "" then table.insert(C.history, { role = "assistant", text = answer }) end
      js("endAssistant")
      C.task = nil
    end,
  })
  if not C.task then
    js("showError", "Couldn't start Claude Code. Install it from claude.com/claude-code and sign in, then try again.")
    js("endAssistant")
  end
end

function C.stop()
  if C.task then C.task.stop() end
end

---------------------------------------------------------------------------
-- The window
---------------------------------------------------------------------------

local function esc(s)
  return (tostring(s or ""):gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"):gsub('"', "&quot;"))
end

local function chatHTML(o)
  local icon = o.claudeIconURL and ('<img class="logo" src="' .. o.claudeIconURL .. '">') or ""
  return [==[
<!doctype html><html><head><meta charset="utf-8"><style>
  *{box-sizing:border-box}
  html,body{margin:0;height:100%;background:transparent;font:16px -apple-system,system-ui,sans-serif;color:#ececee;overflow:hidden}
  .win{position:absolute;inset:8px;border-radius:28px;background:rgba(26,26,28,.98);
       border:1px solid rgba(255,255,255,.10);box-shadow:0 18px 50px rgba(0,0,0,.55);
       display:flex;flex-direction:column;overflow:hidden}
  .head{height:64px;flex:none;display:flex;align-items:center;justify-content:space-between;padding:0 14px;cursor:grab;user-select:none}
  .round{all:unset;width:40px;height:40px;border-radius:20px;background:rgba(255,255,255,.08);color:#d6d6da;
         display:flex;align-items:center;justify-content:center;cursor:pointer;font-size:20px}
  .round:hover{background:rgba(255,255,255,.14)}
  .who{display:flex;align-items:center;gap:8px;padding:6px 14px 6px 6px;border-radius:22px;background:rgba(255,255,255,.07);font-weight:600}
  .who .logo{width:30px;height:30px;border-radius:15px}
  .menu{position:absolute;top:64px;right:18px;background:#2c2c2f;border:1px solid rgba(255,255,255,.1);border-radius:12px;
        padding:6px;display:none;z-index:5;box-shadow:0 8px 24px rgba(0,0,0,.4)}
  .menu.show{display:block}
  .menu div{padding:8px 12px;border-radius:8px;cursor:pointer;font-size:14px;white-space:nowrap}
  .menu div:hover{background:rgba(255,255,255,.08)}
  .ctx{margin:0 18px 6px;align-self:flex-start;max-width:calc(100% - 36px);font-size:13px;color:#9a9aa0;
       background:rgba(255,255,255,.06);border-radius:10px;padding:6px 10px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
  .ctx b{color:#d8d8dc;font-weight:600}
  .msgs{flex:1;overflow-y:auto;padding:8px 18px 12px;display:flex;flex-direction:column;gap:14px}
  .user{align-self:flex-end;max-width:80%;background:#3a3a3d;border-radius:20px;padding:10px 16px;white-space:pre-wrap;word-wrap:break-word}
  .bot{display:flex;gap:10px;align-items:flex-start}
  .bot .logo{width:30px;height:30px;border-radius:15px;flex:none;margin-top:2px}
  .bot .body{flex:1;min-width:0;line-height:1.5;word-wrap:break-word}
  .body p{margin:0 0 10px}.body p:last-child{margin-bottom:0}
  .body ul,.body ol{margin:0 0 10px;padding-left:22px}.body li{margin:3px 0}
  .body h4{margin:6px 0 8px;font-size:16px}
  .body code{background:rgba(255,255,255,.09);border-radius:5px;padding:1px 5px;font:13px ui-monospace,Menlo,monospace}
  .body pre{background:#111113;border-radius:10px;padding:10px 12px;overflow-x:auto;margin:0 0 10px}
  .body pre code{background:none;padding:0}
  .body a{color:#8ab4ff}
  .typing{color:#8a8a8e}
  .err{color:#ff8a80;font-size:14px;white-space:pre-wrap}
  .input{margin:0 12px 12px;flex:none;height:64px;border-radius:32px;background:rgba(48,48,51,.98);
         border:1px solid rgba(255,255,255,.08);display:flex;align-items:center;gap:8px;padding:0 10px 0 20px}
  input{all:unset;flex:1;min-width:0;font-size:17px;color:#f2f2f2;caret-color:#fff}
  input::placeholder{color:#8a8a8e}
  .mic{all:unset;width:42px;height:42px;border-radius:21px;background:rgba(255,255,255,.08);color:#c8c8cc;
       display:flex;align-items:center;justify-content:center;cursor:pointer}
  .mic.on{background:#d97757;color:#fff}
  .send{all:unset;width:46px;height:46px;border-radius:23px;background:#fff;color:#1c1c1e;display:flex;
        align-items:center;justify-content:center;cursor:pointer;opacity:.35}
  .send.on{opacity:1}
  svg{width:20px;height:20px}
</style></head><body>
<div class="win">
  <div class="head" id="head">
    <button class="round" id="close" title="Close (Esc)">✕</button>
    <div class="who">]==] .. icon .. [==[Claude</div>
    <button class="round" id="more" title="More">⋯</button>
  </div>
  <div class="menu" id="menu">
    <div id="openVoice">Talk in the Claude app (voice mode)</div>
    <div id="openApp">Continue in the Claude app</div>
    <div id="copy">Copy last answer</div>
  </div>
  <div class="ctx" id="ctx"><b>]==] .. esc(o.appName) .. [==[</b>&nbsp; ]==] .. esc(o.preview) .. [==[</div>
  <div class="msgs" id="msgs"></div>
  <div class="input">
    <input id="q" placeholder="Message Claude" autofocus>
    <button class="mic" id="mic" title="Dictate (or press Fn twice)">
      <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">
        <rect x="9" y="3" width="6" height="11" rx="3"/><path d="M5 11a7 7 0 0 0 14 0M12 18v3"/></svg>
    </button>
    <button class="send" id="go" title="Send"></button>
  </div>
</div>
<script>
const post = m => window.webkit.messageHandlers.pachat.postMessage(m);
const $ = id => document.getElementById(id);
const q = $('q'), go = $('go'), msgs = $('msgs'), mic = $('mic');
const LOGO = ]==] .. json(o.claudeIconURL or "") .. [==[[0];
const UP = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linecap="round" stroke-linejoin="round"><path d="M12 19V5M5 12l7-7 7 7"/></svg>';
const STOP = '<svg viewBox="0 0 24 24"><rect x="6" y="6" width="12" height="12" rx="2" fill="currentColor"/></svg>';
const WAVE = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round"><path d="M4 10v4M8 7v10M12 4v16M16 7v10M20 10v4"/></svg>';
let busy = false, cur = null, raw = '', lastAnswer = '';

function esc(s){return s.replace(/&/g,'&amp;').replace(/</g,'&lt;').replace(/>/g,'&gt;')}
function inline(s){
  s = esc(s);
  return s.replace(/`([^`]+)`/g,'<code>$1</code>')
          .replace(/\*\*([^*]+)\*\*/g,'<b>$1</b>')
          .replace(/(^|[^*])\*([^*\n]+)\*/g,'$1<i>$2</i>')
          .replace(/\[([^\]]+)\]\((https?:[^)\s]+)\)/g,'<a href="$2">$1</a>');
}
function block(t){
  let html = '', list = null, para = [];
  const flush = () => { if (para.length) { html += '<p>' + para.map(inline).join('<br>') + '</p>'; para = []; } };
  const endList = () => { if (list) { html += '</' + list + '>'; list = null; } };
  for (const l of t.split('\n')) {
    let m;
    if ((m = l.match(/^\s*[-*•]\s+(.*)/))) { flush(); if (list !== 'ul') { endList(); html += '<ul>'; list = 'ul'; } html += '<li>' + inline(m[1]) + '</li>'; }
    else if ((m = l.match(/^\s*\d+[.)]\s+(.*)/))) { flush(); if (list !== 'ol') { endList(); html += '<ol>'; list = 'ol'; } html += '<li>' + inline(m[1]) + '</li>'; }
    else if ((m = l.match(/^#{1,6}\s+(.*)/))) { flush(); endList(); html += '<h4>' + inline(m[1]) + '</h4>'; }
    else if (l.trim() === '') { flush(); endList(); }
    else { endList(); para.push(l); }
  }
  flush(); endList(); return html;
}
function md(src){
  return src.split('```').map((p, i) => {
    if (i % 2 === 0) return block(p);
    const nl = p.indexOf('\n');
    return '<pre><code>' + esc((nl >= 0 ? p.slice(nl + 1) : p).replace(/\n$/, '')) + '</code></pre>';
  }).join('');
}
const atBottom = () => msgs.scrollHeight - msgs.scrollTop - msgs.clientHeight < 40;
const scroll = (force) => { if (force || atBottom()) msgs.scrollTop = msgs.scrollHeight; };

function paintGo(){ const t = q.value.trim() !== ''; go.innerHTML = busy ? STOP : (t ? UP : WAVE); go.title = busy ? 'Stop' : (t ? 'Send' : 'Start a voice call'); go.classList.add('on'); }
function setBusy(b){ busy = b; paintGo(); }
function addUser(t){ const d = document.createElement('div'); d.className = 'user'; d.textContent = t; msgs.appendChild(d); scroll(true); }
function startAssistant(){
  raw = ''; setBusy(true);
  const d = document.createElement('div'); d.className = 'bot';
  d.innerHTML = (LOGO ? '<img class="logo" src="' + LOGO + '">' : '') + '<div class="body"><span class="typing">Thinking…</span></div>';
  msgs.appendChild(d); cur = d.querySelector('.body'); scroll(true);
}
function addDelta(t){ if (!cur) startAssistant(); const s = atBottom(); raw += t; cur.innerHTML = md(raw); if (s) scroll(true); }
function showError(t){ if (!cur) startAssistant(); cur.innerHTML = (raw ? md(raw) : '') + '<div class="err">' + esc(t) + '</div>'; scroll(true); }
function endAssistant(){ if (cur && !raw && !cur.querySelector('.err')) cur.innerHTML = '<span class="typing">(stopped)</span>'; if (raw) lastAnswer = raw; cur = null; setBusy(false); q.focus(); }

function send(){ if (busy) { post({type:'stop'}); return; } const t = q.value.trim(); if (!t) { post({type:'call'}); return; } q.value = ''; paintGo(); post({type:'send', text:t}); }
go.onclick = send;
q.addEventListener('input', paintGo);
q.addEventListener('keydown', e => { if (e.key === 'Enter' && !e.shiftKey) { e.preventDefault(); send(); } });
document.addEventListener('keydown', e => { if (e.key === 'Escape') post({type:'close'}); });
$('close').onclick = () => post({type:'close'});
$('more').onclick = e => { e.stopPropagation(); $('menu').classList.toggle('show'); };
document.addEventListener('click', e => {
  $('menu').classList.remove('show');
  const a = e.target.closest('a'); if (a) { e.preventDefault(); post({type:'link', url:a.href}); }
});
$('openApp').onclick = () => post({type:'openApp'});
$('openVoice').onclick = () => post({type:'openApp', voice:true});
$('copy').onclick = () => post({type:'copy', text:lastAnswer});
mic.onclick = () => { q.focus(); mic.classList.add('on'); post({type:'mic'}); };
q.addEventListener('blur', () => mic.classList.remove('on'));

// Drag the window by its header.
let drag = null;
$('head').addEventListener('mousedown', e => { if (e.target.closest('button')) return; drag = {x:e.screenX, y:e.screenY}; });
document.addEventListener('mousemove', e => { if (!drag) return; post({type:'drag', dx:e.screenX - drag.x, dy:e.screenY - drag.y}); drag = {x:e.screenX, y:e.screenY}; });
document.addEventListener('mouseup', () => drag = null);

setBusy(false);
window.onload = () => { q.focus(); post({type:'ready'}); };
</script></body></html>]==]
end

function C.close()
  C.stop()
  if C.win then C.win:delete(); C.win = nil end
end

-- o = { question, context, image, appName, preview, anchor, claudeIconURL, dictate, openInApp }
function C.open(o)
  C.close()
  hs.fs.mkdir(C.dir)
  C.session, C.context, C.opts = o.session, o.context, o
  C.first = (o.session == nil)
  C.history = {}
  for _, m in ipairs(o.history or {}) do table.insert(C.history, m) end
  C.imagePath = nil
  if o.image then
    C.imagePath = C.dir .. "/selection.png"
    o.image:saveToFile(C.imagePath)
  elseif o.imagePath then
    C.imagePath = o.imagePath
  end

  -- Place it where the chat bar was, growing upwards, and keep it on screen.
  local a = o.anchor or hs.mouse.getCurrentScreen():frame()
  local sf = hs.screen.find(hs.geometry.point(a.x + a.w / 2, a.y + a.h / 2))
  sf = (sf or hs.mouse.getCurrentScreen()):frame()
  local w, h = 600, 620
  local x = math.min(math.max(a.x + a.w / 2 - w / 2, sf.x + 8), sf.x + sf.w - w - 8)
  local y = math.min(math.max(a.y + a.h - h, sf.y + 8), sf.y + sf.h - h - 8)

  local uc = hs.webview.usercontent.new("pachat")
  uc:setCallback(function(msg)
    local b = msg.body or {}
    if b.type == "ready" then
      for _, m in ipairs(C.history) do                -- show an earlier conversation
        if m.role == "user" then js("addUser", m.text)
        else js("startAssistant"); js("addDelta", m.text); js("endAssistant") end
      end
      if C.pending then local qn = C.pending; C.pending = nil; C.ask(qn) end
    elseif b.type == "send" then C.ask(b.text)
    elseif b.type == "stop" then C.stop()
    elseif b.type == "mic" then if o.dictate then o.dictate() end
    elseif b.type == "link" then hs.urlevent.openURL(b.url)
    elseif b.type == "copy" then if b.text and b.text ~= "" then hs.pasteboard.setContents(b.text) end
    elseif b.type == "drag" and C.win then
      local f = C.win:frame()
      C.win:frame({ x = f.x + (b.dx or 0), y = f.y + (b.dy or 0), w = f.w, h = f.h })
    elseif b.type == "openApp" then
      local qn, hist, voice = o.question, C.history, b.voice
      hs.timer.doAfter(0, function()
        C.close()
        if o.openInApp then o.openInApp(qn, { history = hist, voice = voice }) end
      end)
    elseif b.type == "call" and o.startCall and not C.task then
      local call = { session = C.session, history = C.history, context = C.context,
                     imagePath = C.imagePath, appName = o.appName, preview = o.preview,
                     anchor = C.win and C.win:frame(), claudeIconURL = o.claudeIconURL,
                     dictate = o.dictate, openInApp = o.openInApp }
      hs.timer.doAfter(0, function() C.close(); o.startCall(call) end)
    elseif b.type == "close" then
      hs.timer.doAfter(0, C.close)
    end
  end)

  C.pending = o.question
  C.win = hs.webview.new({ x = x, y = y, w = w, h = h }, { developerExtrasEnabled = false }, uc)
    :windowStyle({ "borderless" })
    :transparent(true)
    :allowTextEntry(true)
    :level(hs.drawing.windowLevels.floating)
    :behavior(hs.drawing.windowBehaviors.canJoinAllSpaces)
    :html(chatHTML(o))
    :show()
  hs.focus()
  C.win:bringToFront(true)
  local hw = C.win:hswindow()
  if hw then hw:focus() end
end

return C
