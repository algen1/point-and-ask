-- Kokoro voices for Point and Ask voice calls (local add-on, not in the GitHub repo).
--
-- Kokoro-82M is an open-source (Apache 2.0) voice model that runs on this Mac:
-- no API key, no daily limit, no internet. A small server (voice/kokoro-server.py)
-- keeps the model loaded so each sentence takes well under a second.

local K = {}
local HOME = os.getenv("HOME")
K.root    = HOME .. "/Library/Application Support/PointAsk/kokoro"
K.python  = K.root .. "/venv/bin/python"
K.script  = hs.configdir .. "/voice/kokoro-server.py"   -- next to this file (works inside the app too)
K.dir     = HOME .. "/Library/Caches/point-and-ask/tts"
K.enabled = true                 -- calls use only Kokoro
K.voice   = "af_bella"           -- and only Bella
K.speed   = hs.settings.get("pointAsk.kokoro.speed") or 1.0

K.voices = {   -- the English voices, best-rated first
  { "af_bella", "Bella — Warm · US" }, { "af_heart", "Heart — Soft · US" },
  { "af_nicole", "Nicole — Whispery · US" }, { "af_aoede", "Aoede — Bright · US" },
  { "af_kore", "Kore — Clear · US" }, { "af_sarah", "Sarah — Calm · US" },
  { "af_nova", "Nova — Crisp · US" }, { "af_sky", "Sky — Light · US" },
  { "am_fenrir", "Fenrir — Deep male" }, { "am_michael", "Michael — Steady male" },
  { "am_puck", "Puck — Lively male" }, { "am_echo", "Echo — Mellow male" },
  { "bf_emma", "Emma — Warm · UK" }, { "bf_isabella", "Isabella — Clear · UK" },
  { "bm_george", "George — Male · UK" }, { "bm_fable", "Fable — Storyteller · UK" },
}

local n = 0
local server, port, waiting = nil, nil, {}

function K.installed()
  return hs.fs.attributes(K.python) ~= nil and hs.fs.attributes(K.root .. "/models/kokoro-v1.0.onnx") ~= nil
end

-- Install Bella (voice/install-bella.sh). onStep(text) for progress, onDone(ok, err).
function K.install(onStep, onDone)
  if K.installer and K.installer:isRunning() then return end
  local errText = ""
  K.installer = hs.task.new("/bin/bash", function(code)
    K.installer = nil
    if code == 0 and K.installed() then
      onDone(true); K.start()
    else
      onDone(false, (errText ~= "" and errText or ("exit " .. tostring(code))):sub(-300))
    end
  end, function(_, out, err)
    for line in (out or ""):gmatch("[^\n]+") do
      local t = line:match("^STEP (.*)"); if t then onStep(t) end
    end
    if err and err ~= "" then errText = (errText .. err):sub(-600) end
    return true
  end, { hs.configdir .. "/voice/install-bella.sh" })
  K.installer:start()
end

function K.save()
  hs.settings.set("pointAsk.kokoro.enabled", K.enabled)
  hs.settings.set("pointAsk.kokoro.voice", K.voice)
  hs.settings.set("pointAsk.kokoro.speed", K.speed)
end

-- Start the server if it isn't running. cb(port) once it's ready, cb(nil, err) if it can't start.
function K.start(cb)
  cb = cb or function() end
  if port and server and server:isRunning() then return cb(port) end
  table.insert(waiting, cb)
  if server and server:isRunning() then return end         -- still loading
  if not K.installed() then
    local w = waiting; waiting = {}
    for _, f in ipairs(w) do f(nil, "Kokoro isn't installed") end
    return
  end
  port = nil
  local errText = ""
  server = hs.task.new(K.python, function(code, _, err)
    server, port = nil, nil
    local w = waiting; waiting = {}
    for _, f in ipairs(w) do f(nil, "Kokoro stopped (" .. tostring(code) .. ") " .. (err or errText)) end
  end, function(_, out, err)
    if err and err ~= "" then errText = (errText .. err):sub(-500) end
    local p = out and out:match("PORT (%d+)")
    if p and not port then
      port = tonumber(p)
      local w = waiting; waiting = {}
      for _, f in ipairs(w) do f(port) end
    end
    return true
  end, { "-I", K.script })
  if server:start() then
    hs.settings.set("pointAsk.kokoro.pid", server:pid())
  else
    server = nil
    local w = waiting; waiting = {}
    for _, f in ipairs(w) do f(nil, "couldn't start Kokoro") end
  end
end

function K.stop()
  if server then pcall(function() server:terminate() end) end
  server, port = nil, nil
end

-- Make audio for `text`. cb(path) on success, cb(nil, error) on failure.
-- Same shape as Gemini.synth, so calls can use either.
function K.synth(text, cb)
  hs.fs.mkdir(HOME .. "/Library/Caches/point-and-ask")
  hs.fs.mkdir(K.dir)
  n = n + 1
  local out = string.format("%s/k%d-%d.wav", K.dir, os.time(), n)
  K.start(function(p, err)
    if not p then return cb(nil, err) end
    local body = hs.json.encode({ text = text, voice = K.voice, speed = K.speed, out = out })
    hs.http.asyncPost("http://127.0.0.1:" .. p .. "/synth", body, { ["Content-Type"] = "application/json" },
      function(status, resp)
        if status == 200 then cb(out) else
          os.remove(out)
          local ok, j = pcall(hs.json.decode, resp or "")
          cb(nil, "Kokoro: " .. ((ok and j and j.error) or ("HTTP " .. tostring(status))))
        end
      end)
  end)
end

function K.preview()
  K.synth("Hi! This is how I'll sound on your calls.", function(path, err)
    if path then
      hs.task.new("/usr/bin/afplay", function() os.remove(path) end, { path }):start()
    else
      hs.alert.show(err or "Kokoro voice failed", 5)
    end
  end)
end

-- Menu for the menu bar item.
function K.menu()
  local voices = {}
  for _, v in ipairs(K.voices) do
    table.insert(voices, { title = v[2], checked = (K.voice == v[1]), fn = function()
      K.voice = v[1]; K.save(); K.preview()
    end })
  end
  local speeds = {}
  for _, s in ipairs({ { 0.9, "Relaxed" }, { 1.0, "Normal" }, { 1.1, "Brisk" }, { 1.2, "Fast" } }) do
    table.insert(speeds, { title = s[2], checked = math.abs(K.speed - s[1]) < 0.01, fn = function()
      K.speed = s[1]; K.save(); K.preview()
    end })
  end
  return {
    { title = "Use Kokoro voice (on this Mac)", checked = K.enabled, fn = function() K.enabled = not K.enabled; K.save() end },
    { title = "Kokoro voice", menu = voices },
    { title = "Speaking speed", menu = speeds },
    { title = "Hear a sample", fn = function() K.preview() end },
  }
end

-- A Hammerspoon reload leaves the previous server running: stop it (only if it's ours).
do
  local old = hs.settings.get("pointAsk.kokoro.pid")
  if old then
    local cmd = hs.execute("/bin/ps -o command= -p " .. math.floor(old)) or ""
    if cmd:find("kokoro-server.py", 1, true) then hs.execute("/bin/kill " .. math.floor(old)) end
    hs.settings.clear("pointAsk.kokoro.pid")
  end
end

-- Load the model in the background now, so the first call doesn't wait.
K.warmup = hs.timer.doAfter(2, function() K.start() end)   -- kept in K so it isn't garbage-collected

return K
