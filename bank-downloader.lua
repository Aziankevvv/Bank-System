-- Offline installer for CC:Tweaked. Keep install.txt and the five .lua files
-- together on a data disk, or run the standalone release Bank-Setup.lua.
local dir = fs.getDir(shell.getRunningProgram())
local installer = assert(loadfile(fs.combine(dir, "install.txt")))
installer(function(name)
    local f = assert(fs.open(fs.combine(dir, name), "r"), "Missing file - "..name)
    local data = f.readAll()
    f.close()
    return data
end)
