-- Point and Ask for Claude
--
-- Press the hotkey (Ctrl + Option + Space) or pick "Point and Ask…" from the
-- menu bar icon. Hover over anything on screen: it gets a blue outline.
-- Click to select it. A chat bar appears: type your question, press Enter,
-- and it goes to Claude with a screenshot of what you picked and its text.
--
-- While hovering:  ↑ or scroll up = select the bigger thing around it
--                  ↓ or scroll down = go back to the smaller thing
--                  Esc = cancel

local M = {}
local Chat = require("point-and-ask-chat")
local Voice = require("point-and-ask-voice")
local okS, Settings = pcall(require, "point-and-ask-settings")
if not okS then print("Settings window: " .. tostring(Settings)); Settings = nil end
M.chat, M.voice, M.settings = Chat, Voice, Settings

-- Settings you can change ------------------------------------------------
M.hotkeyMods   = { "ctrl", "alt" }   -- Ctrl + Option ...
M.hotkeyKey    = "space"             -- ... + Space
M.hotkeyLabel  = "⌃⌥Space"
M.claudeBundle = "com.anthropic.claudefordesktop"
M.newChat      = true   -- open a fresh chat (Cmd+N) before pasting
M.autoSend     = true   -- press Enter in Claude for you
M.includeText  = true   -- also send the text found inside what you picked
M.maxTextChars = 3000
M.uploadDelay  = 1.2    -- seconds to wait for the image to attach in Claude
M.listenOnOpen = false  -- start dictation as soon as the chat bar opens
M.attachShot   = false  -- also attach a screenshot when the selection has text
M.answerHere   = true   -- answer in a small floating window (false = open the Claude app)
----------------------------------------------------------------------------

-- Settings changed in the Settings window are saved here and restored on start.
local PREFS = { "answerHere", "listenOnOpen", "includeText", "attachShot", "newChat", "autoSend" }
function M.savePrefs()
  for _, k in ipairs(PREFS) do hs.settings.set("pointAsk.pref." .. k, M[k]) end
  hs.settings.set("pointAsk.pref.model", Chat.model)
end
function M.loadPrefs()
  for _, k in ipairs(PREFS) do
    local v = hs.settings.get("pointAsk.pref." .. k)
    if v ~= nil then M[k] = v end
  end
  Chat.model = hs.settings.get("pointAsk.pref.model") or Chat.model
end

local ax     = hs.axuielement
local types  = hs.eventtap.event.types
local props  = hs.eventtap.event.properties
local myPid  = hs.processInfo.processID

local BLUE   = { red = 0.20, green = 0.52, blue = 1.00 }

local state = {}   -- everything for the current pick; reset by stopPicking()

---------------------------------------------------------------------------
-- Accessibility helpers
---------------------------------------------------------------------------

local function frameOf(el)
  if not el then return nil end
  local f = el:attributeValue("AXFrame")
  if not (f and f.w) then
    local p, s = el:attributeValue("AXPosition"), el:attributeValue("AXSize")
    if p and s then f = { x = p.x, y = p.y, w = s.w, h = s.h } end
  end
  if f and f.w and f.h and f.w >= 4 and f.h >= 4 then return f end
  return nil
end

local function elementAt(pos)
  local el = ax.systemElementAtPosition(pos)
  if not el then return nil end
  local ok, pid = pcall(function() return el:pid() end)
  if ok and pid == myPid then return nil end   -- never pick our own overlay
  -- Walk up until we find something with a usable frame.
  local tries = 0
  while el and not frameOf(el) and tries < 5 do
    el = el:attributeValue("AXParent")
    tries = tries + 1
  end
  return el
end

local function collectText(el)
  local parts, seen, total = {}, 0, 0
  local function walk(e, depth)
    if not e or depth > 6 or seen > 300 or total > M.maxTextChars then return end
    seen = seen + 1
    for _, attr in ipairs({ "AXTitle", "AXValue", "AXDescription" }) do
      local v = e:attributeValue(attr)
      if type(v) == "string" then
        v = v:gsub("^%s+", ""):gsub("%s+$", "")
        if v ~= "" and parts[#parts] ~= v then
          table.insert(parts, v)
          total = total + #v
        end
      end
    end
    local kids = e:attributeValue("AXChildren")
    if type(kids) == "table" then
      for _, k in ipairs(kids) do walk(k, depth + 1) end
    end
  end
  walk(el, 0)
  local text = table.concat(parts, "\n")
  if #text > M.maxTextChars then text = text:sub(1, M.maxTextChars) .. "…" end
  return text
end

local function appNameOf(el)
  local ok, pid = pcall(function() return el:pid() end)
  if not ok then return "an app" end
  local app = hs.application.applicationForPID(pid)
  return app and app:name() or "an app"
end

---------------------------------------------------------------------------
-- Overlay: blue outline, "Claude" tag and the hint bar
---------------------------------------------------------------------------

local function newCanvas(frame)
  local c = hs.canvas.new(frame)
  c:level(hs.canvas.windowLevels.overlay)
  c:behavior({ "canJoinAllSpaces", "stationary" })
  return c
end

local PILL   = { white = 0.15, alpha = 0.97 }   -- dark pill background
local EDGE   = { white = 1, alpha = 0.10 }      -- faint pill border

local claudeIcon = hs.image.imageFromAppBundle("com.anthropic.claudefordesktop")
M.claudeIcon = claudeIcon
M.claudeIconURL = claudeIcon and claudeIcon:setSize({ w = 84, h = 84 }):encodeAsURLString(false, "PNG") or nil

local iconCache = {}
local function appInfo(el)
  local ok, pid = pcall(function() return el:pid() end)
  if not ok or not pid then return "App", nil end
  if not iconCache[pid] then
    local app = hs.application.applicationForPID(pid)
    local name = app and app:name() or "App"
    local bid = app and app:bundleID()
    iconCache[pid] = { name = name, icon = bid and hs.image.imageFromAppBundle(bid) or nil }
  end
  return iconCache[pid].name, iconCache[pid].icon
end

local function styled(text, size, bold, color)
  return hs.styledtext.new(text, {
    font = { name = bold and "Helvetica Neue Bold" or "Helvetica Neue", size = size },
    color = color or { white = 1 } })
end

local function showHint()
  local sf = hs.mouse.getCurrentScreen():frame()
  local w, h = 660, 64
  local c = newCanvas({ x = sf.x + (sf.w - w) / 2, y = sf.y + 80, w = w, h = h })
  c:appendElements(
    { type = "rectangle", action = "strokeAndFill",
      roundedRectRadii = { xRadius = h / 2, yRadius = h / 2 },
      fillColor = PILL, strokeColor = EDGE, strokeWidth = 1 },
    { type = "image", image = claudeIcon, frame = { x = 14, y = 12, w = 40, h = 40 } },
    { type = "text", frame = { x = 68, y = 19, w = 380, h = 30 },
      text = styled("Hover anything, click to select", 20, false, { white = 0.55 }) },
    { type = "text", frame = { x = w - 210, y = 23, w = 190, h = 24 },
      text = hs.styledtext.new("↑ ↓ resize   ·   esc", {
        font = { name = "Helvetica Neue", size = 13 }, color = { white = 0.38 },
        paragraphStyle = { alignment = "right" } }) })
  c:show()
  state.hint = c
end

local function drawTag(f, name, icon, preview)
  local label = styled(name, 18, true)
  if preview and preview ~= "" then
    label = label .. styled("  " .. preview, 18, false, { white = 0.62 })
  end
  local tw = hs.drawing.getTextDrawingSize(label).w
  local w, h = math.ceil(tw) + (icon and 56 or 28), 40
  local key = name .. "\0" .. (preview or "")
  if state.tag and state.tagName ~= key then state.tag:delete(); state.tag = nil end
  if not state.tag then
    state.tag = newCanvas({ x = 0, y = 0, w = w, h = h })
    state.tag:appendElements(
      { type = "rectangle", action = "strokeAndFill",
        roundedRectRadii = { xRadius = 12, yRadius = 12 },
        fillColor = PILL, strokeColor = EDGE, strokeWidth = 1 })
    if icon then
      state.tag:appendElements({ type = "image", image = icon, frame = { x = 9, y = 7, w = 26, h = 26 } })
    end
    state.tag:appendElements({ type = "text", text = label,
      frame = { x = icon and 43 or 14, y = 9, w = tw + 4, h = 26 } })
    state.tagName = key
  end
  -- Sit on the top-left corner of the outline, or just inside it near the top of the screen.
  local sf = hs.mouse.getCurrentScreen():fullFrame()
  local y = f.y - h - 6
  if y < sf.y + 4 then y = f.y + 6 end
  state.tag:topLeft({ x = math.max(f.x - 2, sf.x + 4), y = y })
  state.tag:show()
end

local function drawHighlight(f, name, icon, preview)
  if not state.box then
    state.box = newCanvas(f)
    state.box:appendElements({
      type = "rectangle", action = "strokeAndFill",
      roundedRectRadii = { xRadius = 6, yRadius = 6 },
      fillColor = { white = 1, alpha = 0.06 },
      strokeColor = { white = 1, alpha = 0.95 },
      strokeWidth = 2 })
  end
  state.box:frame({ x = f.x - 2, y = f.y - 2, w = f.w + 4, h = f.h + 4 })
  state.box:show()
  drawTag(f, name, icon, preview)
end

local function hideOverlay()
  for _, k in ipairs({ "box", "tag", "hint" }) do
    if state[k] then state[k]:delete(); state[k] = nil end
  end
end

---------------------------------------------------------------------------
-- Hover / pick mode
---------------------------------------------------------------------------

local function setCurrent(el)
  local f = frameOf(el)
  if not f then return end
  state.current = el
  drawHighlight(f, appInfo(el))
end

local function updateHover()
  if not state.picking then return end
  local m = hs.mouse.absolutePosition()
  local el = elementAt(m)
  if el and not (state.base and el == state.base) then
    state.base = el
    state.stack = {}            -- moved to something new: forget ↑/↓ history
    setCurrent(el)
  end
end

local function grow()
  local cur = state.current
  if not cur then return end
  local parent = cur:attributeValue("AXParent")
  local role = parent and parent:attributeValue("AXRole")
  if parent and frameOf(parent) and role ~= "AXApplication" then
    table.insert(state.stack, cur)
    setCurrent(parent)
  end
end

local function shrink()
  local prev = table.remove(state.stack or {})
  if prev then setCurrent(prev) end
end

local stopPicking, onPicked

function stopPicking()
  state.picking = false
  if state.tap then state.tap:stop(); state.tap = nil end
  hideOverlay()
end

local function onEvent(e)
  local t = e:getType()
  if t == types.mouseMoved then
    if not state.pending then
      state.pending = true
      hs.timer.doAfter(0.03, function() state.pending = false; updateHover() end)
    end
    return false
  elseif t == types.leftMouseDown then
    state.clicked = true
    return true                                  -- swallow: don't click the app
  elseif t == types.leftMouseUp then
    if state.clicked then
      local el = state.current
      hs.timer.doAfter(0, function()
        stopPicking()
        if el then onPicked(el) end
      end)
      return true
    end
    return false
  elseif t == types.rightMouseDown then
    hs.timer.doAfter(0, stopPicking)
    return true
  elseif t == types.scrollWheel then
    local now = hs.timer.secondsSinceEpoch()
    if now - (state.lastScroll or 0) > 0.18 then
      local d = e:getProperty(props.scrollWheelEventDeltaAxis1)
      if d > 0 then state.lastScroll = now; grow()
      elseif d < 0 then state.lastScroll = now; shrink() end
    end
    return true
  elseif t == types.keyDown then
    local code = e:getKeyCode()
    if code == hs.keycodes.map.escape then hs.timer.doAfter(0, stopPicking)
    elseif code == hs.keycodes.map.up then grow()
    elseif code == hs.keycodes.map.down then shrink() end
    return true                                  -- swallow keys while picking
  end
  return false
end

function M.start()
  if state.picking then stopPicking(); return end
  if M.closeBar then M.closeBar() end
  Chat.close()
  Voice.close()
  if not hs.accessibilityState(true) then
    hs.alert.show("Allow Hammerspoon in System Settings → Privacy & Security → Accessibility")
    return
  end
  state = { picking = true, stack = {} }
  showHint()
  state.tap = hs.eventtap.new({
    types.mouseMoved, types.leftMouseDown, types.leftMouseUp,
    types.rightMouseDown, types.scrollWheel, types.keyDown }, onEvent)
  state.tap:start()
  updateHover()
end

---------------------------------------------------------------------------
-- After a pick: screenshot + chat bar
---------------------------------------------------------------------------

local function screenFor(f)
  local cx, cy = f.x + f.w / 2, f.y + f.h / 2
  for _, s in ipairs(hs.screen.allScreens()) do
    local sf = s:fullFrame()
    if cx >= sf.x and cx < sf.x + sf.w and cy >= sf.y and cy < sf.y + sf.h then
      return s
    end
  end
  return hs.screen.mainScreen()
end

local function snapshot(f)
  local s = screenFor(f)
  local sf = s:fullFrame()
  local x1 = math.max(f.x, sf.x)
  local y1 = math.max(f.y, sf.y)
  local x2 = math.min(f.x + f.w, sf.x + sf.w)
  local y2 = math.min(f.y + f.h, sf.y + sf.h)
  if x2 - x1 < 2 or y2 - y1 < 2 then return nil end
  return s:snapshot({ x = x1 - sf.x, y = y1 - sf.y, w = x2 - x1, h = y2 - y1 })
end

-- Find the first accessibility element in the Claude app that matches test(role, label).
local function findInClaude(test)
  local app = hs.application.applicationsForBundleID(M.claudeBundle)[1]
  if not app then return nil end
  local n, found = 0, nil
  local function walk(e, d)
    if found or d > 60 or n > 12000 then return end
    n = n + 1
    local role = e:attributeValue("AXRole") or ""
    local label = (e:attributeValue("AXTitle") or "") .. " " .. (e:attributeValue("AXDescription") or "")
    if test(role, label) then found = e; return end
    for _, c in ipairs(e:attributeValue("AXChildren") or {}) do walk(c, d + 1) end
  end
  walk(hs.axuielement.applicationElement(app), 0)
  return found
end

-- Call cb(el) once test matches, checking every 0.25s for up to `secs`; cb(nil) on timeout.
local function waitForClaude(test, secs, cb)
  local tries = math.floor(secs / 0.25)
  local function try()
    local el = findInClaude(test)
    if el or tries <= 0 then return cb(el) end
    tries = tries - 1
    hs.timer.doAfter(0.25, try)
  end
  try()
end

local function isChatBox(role, label) return role == "AXTextArea" and label:find("Write your prompt", 1, true) end
local function isVoiceButton(role, label) return role == "AXButton" and label:lower():find("voice mode", 1, true) end

-- Open a new chat in the Claude app (the Claude tab, never a Code session), paste the
-- screenshot and message, send, and with voice=true start Claude's own voice mode.
local function sendToClaude(img, message, voice)
  local saved = hs.pasteboard.readAllData()
  local function restore()
    hs.timer.doAfter(1.5, function() if saved and next(saved) then hs.pasteboard.writeAllData(saved) end end)
  end
  hs.application.launchOrFocusByBundleID(M.claudeBundle)

  hs.timer.doAfter(0.6, function()
    local app = hs.application.applicationsForBundleID(M.claudeBundle)[1]
    if not app then hs.alert.show("Couldn't open the Claude app"); return end
    app:activate()
    app:selectMenuItem({ "Go", "Claude" })                 -- the chat tab, not Code
    hs.timer.doAfter(0.6, function()
      if M.newChat then
        if not app:selectMenuItem({ "File", "New Chat" }) then app:selectMenuItem({ "File", "New Session" }) end
      end
      waitForClaude(isChatBox, 6, function(box)
        if not box then
          hs.alert.show("Couldn't find Claude's chat box. Open a new chat and try again.")
          return
        end
        box:setAttributeValue("AXFocused", true)
        if img then
          hs.pasteboard.writeObjects(img)
          hs.eventtap.keyStroke({ "cmd" }, "v")            -- paste the screenshot
        end
        hs.timer.doAfter(img and M.uploadDelay or 0.1, function()
          hs.pasteboard.setContents(message)
          hs.eventtap.keyStroke({ "cmd" }, "v")            -- paste the message
          hs.timer.doAfter(0.3, function()
            if M.autoSend or voice then hs.eventtap.keyStroke({}, "return") end
            restore()
            if not voice then return end
            hs.timer.doAfter(1.0, function()
              waitForClaude(isVoiceButton, 8, function(btn)
                if btn then btn:performAction("AXPress")
                else hs.alert.show("Tap the voice button in Claude to keep talking") end
              end)
            end)
          end)
        end)
      end)
    end)
  end)
end

-- What gets pasted into the Claude app: the selection, plus the conversation so far.
local function handoffMessage(question, context, extra)
  extra = extra or {}
  local hist = extra.history or {}
  local parts = {}
  if #hist > 0 then
    table.insert(parts, "I was asking about something on my screen: " .. context)
    table.insert(parts, "\nOur conversation so far:")
    for i = math.max(1, #hist - 11), #hist do
      local m = hist[i]
      local t = m.text or ""
      if #t > 800 then t = t:sub(1, 800) .. "…" end
      table.insert(parts, (m.role == "user" and "Me: " or "You: ") .. t)
    end
    table.insert(parts, extra.voice and "\nI'm switching to voice now. Please pick up from here, briefly."
                                     or "\nLet's continue here.")
  else
    table.insert(parts, (question or (extra.voice and "I want to talk about this. Say briefly what you see, then I'll ask."
                                                   or "Tell me about this.")))
    table.insert(parts, "\n---\nSelected on screen: " .. context)
  end
  return table.concat(parts, "\n")
end

local function chatBarHTML(thumb, appName, icon)
  return [[
<!doctype html><html><head><meta charset="utf-8"><style>
  html,body{margin:0;background:transparent;font:20px -apple-system,system-ui,sans-serif;overflow:hidden}
  .bar{margin:8px;height:68px;padding:0 10px 0 12px;border-radius:34px;box-sizing:border-box;
       background:rgba(38,38,40,.97);border:1px solid rgba(255,255,255,.10);
       box-shadow:0 10px 30px rgba(0,0,0,.5);display:flex;align-items:center;gap:12px}
  .logo{width:42px;height:42px;border-radius:21px;flex:none}
  .thumb{height:40px;width:64px;object-fit:cover;object-position:left center;border-radius:7px;flex:none;
         background:#1c1c1e;border:1px solid rgba(255,255,255,.18)}
  input{all:unset;flex:1;min-width:0;color:#f2f2f2;font-size:20px;caret-color:#fff}
  input::placeholder{color:#8a8a8e}
  .send{all:unset;flex:none;width:44px;height:44px;border-radius:22px;background:#fff;color:#1c1c1e;
        display:flex;align-items:center;justify-content:center;cursor:pointer;opacity:.35;transition:opacity .15s}
  .send.on{opacity:1}
  .send svg{width:20px;height:20px}
  .mic{all:unset;flex:none;width:40px;height:40px;border-radius:20px;background:rgba(255,255,255,.10);
       color:#c8c8cc;display:flex;align-items:center;justify-content:center;cursor:pointer}
  .mic:hover{background:rgba(255,255,255,.16)}
  .mic.on{background:#d97757;color:#fff}
  .mic svg{width:19px;height:19px}
  .x{all:unset;position:absolute;left:6px;top:2px;width:22px;height:22px;border-radius:11px;z-index:2;
     background:#3a3a3c;border:1px solid rgba(255,255,255,.18);color:#c8c8cc;cursor:pointer;
     display:flex;align-items:center;justify-content:center;box-shadow:0 2px 6px rgba(0,0,0,.45)}
  .x:hover{background:#4a4a4d;color:#fff}
  .x svg{width:10px;height:10px}
</style></head><body>
<button class="x" id="x" title="Close (Esc)"><svg viewBox="0 0 10 10" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"><path d="M2 2l6 6M8 2l-6 6"/></svg></button>
<div class="bar">
  ]] .. (icon and ('<img class="logo" src="' .. icon .. '">') or "") .. [[
  ]] .. (thumb and ('<img class="thumb" src="' .. thumb .. '">') or "") .. [[
  <input id="q" placeholder="Ask Claude about this…" title="From ]] .. appName .. [[" autofocus>
  <button class="mic" id="mic" title="Dictate (or press Fn twice)">
    <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"
         stroke-linecap="round" stroke-linejoin="round"><rect x="9" y="3" width="6" height="11" rx="3"/>
      <path d="M5 11a7 7 0 0 0 14 0M12 18v3"/></svg>
  </button>
  <button class="send on" id="go" title="Start a voice call"></button>
</div>
<script>
  const q = document.getElementById('q'), go = document.getElementById('go');
  const post = (m) => window.webkit.messageHandlers.pointask.postMessage(m);
  const UP = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linecap="round" stroke-linejoin="round"><path d="M12 19V5M5 12l7-7 7 7"/></svg>';
  const WAVE = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round"><path d="M4 10v4M8 7v10M12 4v16M16 7v10M20 10v4"/></svg>';
  const paint = () => { const t = q.value.trim() !== ''; go.innerHTML = t ? UP : WAVE; go.title = t ? 'Send to Claude' : 'Start a voice call'; };
  const ask = () => { if (q.value.trim()) post({type:'ask', text:q.value}); };
  q.addEventListener('input', paint); paint();
  q.addEventListener('keydown', e => {
    if (e.key === 'Enter' && !e.shiftKey) { e.preventDefault(); ask(); }
    if (e.key === 'Escape') post({type:'cancel'});
  });
  go.onclick = () => q.value.trim() ? ask() : post({type:'call'});
  document.getElementById('x').onclick = () => post({type:'cancel'});
  const mic = document.getElementById('mic');
  mic.onclick = () => { q.focus(); mic.classList.add('on'); post({type:'mic'}); };
  q.addEventListener('blur', () => mic.classList.remove('on'));
  window.onload = () => q.focus();
  setTimeout(() => q.focus(), 50);
</script></body></html>]]
end

local function escapeHTML(s)
  return (s:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"):gsub('"', "&quot;"))
end

function M.closeBar()
  hideOverlay()
  if M.bar then M.bar:delete(); M.bar = nil end
  if M.barEsc then M.barEsc:delete(); M.barEsc = nil end
end

-- Turn on macOS Dictation for the chat bar's text box.
function M.startDictation()
  hs.timer.doAfter(0.15, function()
    local me = hs.application.applicationForPID(myPid)
    if not (me and me:selectMenuItem("Start Dictation", true)) then
      hs.alert.show("Turn on Dictation in System Settings → Keyboard, then try again")
    end
  end)
end

local function showChatBar(f, img, onAsk, onCall)
  -- Close any old bar, but keep the outline and tag on the new selection.
  if M.bar then M.bar:delete(); M.bar = nil end
  if M.barEsc then M.barEsc:delete(); M.barEsc = nil end
  local s = screenFor(f)
  local sf = s:frame()
  local w, h = 640, 84
  local x = math.min(math.max(f.x + f.w / 2 - w / 2, sf.x + 8), sf.x + sf.w - w - 8)
  local y = f.y + f.h + 8                                -- below the selection...
  if y + h > sf.y + sf.h then y = f.y - h - 8 end        -- ...or above it
  if y < sf.y then y = sf.y + sf.h - h - 40 end          -- ...or near the bottom

  local uc = hs.webview.usercontent.new("pointask")
  uc:setCallback(function(msg)
    local body = msg.body or {}
    if body.type == "mic" then M.startDictation(); return end
    -- Don't delete the webview from inside its own callback.
    hs.timer.doAfter(0, function()
      M.closeBar()
      if body.type == "ask" then onAsk(body.text)
      elseif body.type == "call" and onCall then onCall() end
    end)
  end)

  local thumb = nil
  if img then                       -- small copy for the preview, 80px tall
    local sz = img:size()
    local k = math.min(1, 80 / sz.h, 1200 / sz.w)   -- keep proportions
    thumb = img:setSize({ w = sz.w * k, h = sz.h * k }, true)
                :encodeAsURLString(false, "PNG")
  end
  M.lastBarFrame = { x = x, y = y, w = w, h = h }
  M.bar = hs.webview.new({ x = x, y = y, w = w, h = h }, { developerExtrasEnabled = false }, uc)
    :windowStyle({ "borderless" })
    :transparent(true)
    :allowTextEntry(true)
    :level(hs.drawing.windowLevels.floating)
    :behavior(hs.drawing.windowBehaviors.canJoinAllSpaces)
    :html(chatBarHTML(thumb, escapeHTML(M.lastApp or "an app"), M.claudeIconURL))
    :show()
  hs.focus()
  M.bar:bringToFront(true)
  local win = M.bar:hswindow()
  if win then win:focus() end
  if M.listenOnOpen then hs.timer.doAfter(0.35, M.startDictation) end
  -- Esc also works if the bar loses focus.
  M.barEsc = hs.hotkey.bind({}, "escape", function() M.closeBar() end)
end

-- One short line of the selected text for the tag, like "Typing works and Dictation…"
local function previewOf(text)
  local line = text:gsub("%s+", " "):gsub("^ ", "")
  local max = 34
  if utf8.len(line) and utf8.len(line) > max then
    line = line:sub(1, utf8.offset(line, max + 1) - 1):gsub(" $", "") .. "…"
  end
  return line
end

function onPicked(el)
  local f = frameOf(el)
  if not f then return end
  M.lastApp = appNameOf(el)
  local name, icon = appInfo(el)
  local role = el:attributeValue("AXRoleDescription") or el:attributeValue("AXRole") or "item"
  local text = collectText(el)
  local hasText = text ~= ""

  -- Give the outline a moment to disappear before the screenshot.
  hs.timer.doAfter(0.12, function()
    -- Text selections send their text; a screenshot only when there's no text
    -- (pictures, icons) or when "Also attach a screenshot" is on.
    local img = (not hasText or M.attachShot) and snapshot(f) or nil

    -- Keep the outline on what you picked, with the app and the text in the tag.
    state.box, state.tag, state.tagName = nil, nil, nil
    drawHighlight(f, name, icon, hasText and previewOf(text) or nil)

    local preview = hasText and previewOf(text) or "Screenshot"
    local context = "a " .. role .. " in " .. M.lastApp ..
      ((hasText and M.includeText) and (". Text it contains:\n" .. text) or ".")
    local function opts(question)
      return {
        question = question, context = context, image = img,
        appName = M.lastApp, preview = preview, anchor = M.lastBarFrame,
        claudeIconURL = M.claudeIconURL, dictate = M.startDictation,
        startCall = Voice.start,
        openInApp = function(q, extra)
          extra = extra or {}
          sendToClaude(img, handoffMessage(q or question, context, extra), extra.voice)
        end,
      }
    end
    showChatBar(f, (not hasText) and img or nil, function(question)
      if not M.answerHere then return opts(question).openInApp() end
      Chat.open(opts(question))
    end, function()
      Voice.start(opts(nil))                    -- call button: talk about it
    end)
  end)
end

---------------------------------------------------------------------------
-- Menu bar icon and hotkey
---------------------------------------------------------------------------

function M.debugState() return state end   -- for troubleshooting

-- Quit: close any windows, stop Bella's voice server, then quit Hammerspoon,
-- which runs Point and Ask. Open Hammerspoon (or log in) to start it again.
function M.quit()
  pcall(stopPicking)
  pcall(Chat.close)
  pcall(Voice.close)
  if Settings then pcall(Settings.close) end
  if Voice.kokoro then pcall(Voice.kokoro.stop) end
  -- Keep the timer in M: an unreferenced timer can be garbage-collected before it fires.
  M.quitTimer = hs.timer.doAfter(0.2, function()
    local me = hs.application.applicationForPID(hs.processInfo.processID)
    if me then me:kill() end
    M.quitTimer = hs.timer.doAfter(1.0, function() os.exit(0) end)   -- if it's still running
  end)
end

function M.init()
  M.loadPrefs()
  if Settings then Settings.init(M, Chat, Voice) end
  Voice.init(Chat)
  M.hotkey = hs.hotkey.bind(M.hotkeyMods, M.hotkeyKey, M.start)

-- Menu bar icon: a pointer with little "click" sparks.
function M.menuIcon()
  local k = 2                                   -- draw at 2x for Retina
  local c = hs.canvas.new({ x = 0, y = 0, w = 18 * k, h = 18 * k })
  local white = { white = 1, alpha = 1 }
  local function line(x1, y1, x2, y2)
    return { type = "segments", action = "stroke", strokeColor = white, strokeWidth = 1.5 * k,
             strokeCapStyle = "round", coordinates = { { x = x1 * k, y = y1 * k }, { x = x2 * k, y = y2 * k } } }
  end
  c:appendElements(
    line(7, 1.2, 7, 3.6),          -- spark: up
    line(2.4, 2.4, 4.1, 4.1),      -- spark: up-left
    line(1.2, 7, 3.6, 7),          -- spark: left
    line(11.6, 2.4, 10.2, 3.8),    -- spark: up-right
    line(2.4, 11.6, 3.8, 10.2),    -- spark: down-left
    { type = "segments", action = "stroke", closed = true, strokeColor = white, strokeWidth = 1.5 * k,
      strokeJoinStyle = "round",
      coordinates = { { x = 7 * k, y = 7 * k }, { x = 9.8 * k, y = 16.4 * k }, { x = 11.5 * k, y = 12.6 * k },
                      { x = 15.6 * k, y = 11.2 * k } } })      -- the pointer
  local img = c:imageFromCanvas()
  c:delete()
  return img:setSize({ w = 18, h = 18 })
end

  M.menu = hs.menubar.new()
  M.menu:setIcon(M.menuIcon(), true)          -- template: follows light/dark menu bar
  M.menu:setTooltip("Point and Ask for Claude")
  M.menu:setMenu(function()
    return {
      { title = "Point and Ask…   " .. M.hotkeyLabel, fn = function() hs.timer.doAfter(0.2, M.start) end },
      { title = "-" },
      { title = "Settings…", shortcut = ",", fn = function() if Settings then Settings.open() end end },
      { title = "Voice settings…", fn = function() if Settings then Settings.open("voice") end end },
      { title = "-" },
      { title = "Open Claude", fn = function() hs.application.launchOrFocusByBundleID(M.claudeBundle) end },
      { title = "Reload", fn = hs.reload },
      { title = "-" },
      { title = "Quit Point and Ask", shortcut = "q", fn = M.quit },
    }
  end)

  hs.alert.show("Point and Ask ready: " .. M.hotkeyLabel)
  M.firstRun()
end

-- First launch: start at login, ask for Accessibility, and offer to install Bella.
function M.firstRun()
  if not hs.settings.get("pointAsk.welcomed") then
    hs.settings.set("pointAsk.welcomed", true)
    pcall(hs.autoLaunch, true)
    local K = Voice.kokoro
    if Settings and K and not K.installed() then
      M.welcomeTimer = hs.timer.doAfter(1.5, function() Settings.open("voice") end)
    end
  end
  if not hs.accessibilityState() then
    hs.accessibilityState(true)              -- shows the macOS prompt
    hs.alert.show("Allow Point and Ask in Accessibility. If it still does nothing, quit and reopen it.", 8)
    -- macOS only applies the grant to a fresh process, so restart once it's on.
    local tries = 0
    M.axTimer = hs.timer.doEvery(2, function()
      tries = tries + 1
      if hs.accessibilityState() then M.axTimer:stop(); hs.relaunch()
      elseif tries > 300 then M.axTimer:stop() end
    end)
  end
end

return M
