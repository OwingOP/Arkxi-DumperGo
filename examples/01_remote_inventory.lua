-- Example 1: remote inventory.
-- Prints every RemoteEvent / RemoteFunction / Bindable the place exposes, how many
-- scripts reference each one, and the call lines found in the decompiled code.
-- Useful for documenting a networking layer or finding remotes nothing uses.

local URL = "https://raw.githubusercontent.com/OwingSaki/Arkxi-DumperGo/main/Arkxi-DumperGo.lua"
local Dump = getgenv().ArkxiDump or loadstring(game:HttpGet(URL))()

local rows = {}
for _, remote in ipairs(Dump.remotes) do
    rows[#rows + 1] = remote
end
table.sort(rows, function(a, b)
    if a.class ~= b.class then return a.class < b.class end
    return a.path < b.path
end)

local unused = 0
print(string.format("%d remotes found", #rows))
for _, remote in ipairs(rows) do
    local refs = Dump.xref[remote.name]
    local scriptCount = refs and #refs.scripts or 0
    if scriptCount == 0 and not (refs and #refs.calls > 0) then unused = unused + 1 end

    print(string.format("[%s] %s  (%d referencing scripts)", remote.class, remote.path, scriptCount))
    if refs then
        for _, call in ipairs(refs.calls) do
            print("    " .. call)
        end
    end
end
print(string.format("%d remote(s) have no static reference (dynamic lookup, or the script was not decompiled)", unused))
