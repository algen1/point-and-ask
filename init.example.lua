-- Hammerspoon config.
require("hs.ipc")   -- lets the `hs` command line tool talk to Hammerspoon
pointAndAsk = require("point-and-ask")
pointAndAsk.init()

-- Reload when a .lua file in ~/.hammerspoon is saved.
configWatcher = hs.pathwatcher.new(os.getenv("HOME") .. "/.hammerspoon/", function(files)
  for _, f in ipairs(files) do
    if f:sub(-4) == ".lua" then hs.reload(); return end
  end
end):start()
