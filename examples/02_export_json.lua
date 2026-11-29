-- Example 2: export a machine-readable summary.
-- Writes remotes, interaction targets, scripts and the remote cross-reference to a
-- JSON file you can feed to documentation generators, diff tools or CI checks.

local URL = "https://raw.githubusercontent.com/OwingSaki/Arkxi-DumperGo/main/Arkxi-DumperGo.lua"
local Dump = getgenv().ArkxiDump or loadstring(game:HttpGet(URL))()

local HttpService = game:GetService("HttpService")

local summary = {
    tool = "Arkxi-DumperGo " .. Dump.version,
    gameName = Dump.gameName,
    placeId = Dump.placeId,
    remotes = {},
    targets = {},
    scripts = {},
    references = {},
}

for _, r in ipairs(Dump.remotes) do
    summary.remotes[#summary.remotes + 1] = { class = r.class, name = r.name, path = r.path }
end
for _, t in ipairs(Dump.worldTargets) do
    summary.targets[#summary.targets + 1] = { class = t.class, name = t.name, path = t.path }
end
for _, s in ipairs(Dump.scripts) do
    summary.scripts[#summary.scripts + 1] = {
        class = s.class, name = s.name, path = s.path, running = s.running,
    }
end
for remoteName, ref in pairs(Dump.xref) do
    summary.references[remoteName] = { scripts = ref.scripts, calls = ref.calls }
end

local ok, json = pcall(HttpService.JSONEncode, HttpService, summary)
if not ok then
    return warn("could not encode summary: " .. tostring(json))
end

local fileName = "ArkxiDump_" .. tostring(game.PlaceId) .. ".json"
writefile(fileName, json)
print(string.format("wrote %s (%d bytes)", fileName, #json))
