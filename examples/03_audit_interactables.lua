-- Example 3: audit interactable objects.
-- Checks every ProximityPrompt and ClickDetector the dump found for common setup
-- problems: missing prompt text, disabled prompts, very large activation distances.
-- Read-only, so it is safe to run in any place you are testing or reviewing.

local URL = "https://raw.githubusercontent.com/OwingSaki/Arkxi-DumperGo/main/Arkxi-DumperGo.lua"
local Dump = getgenv().ArkxiDump or loadstring(game:HttpGet(URL))()

local MAX_PROMPT_DISTANCE = 20
local MAX_CLICK_DISTANCE = 100

local issues = {}
local function report(inst, message)
    issues[#issues + 1] = inst:GetFullName() .. " - " .. message
end

for _, prompt in ipairs(Dump.getTargets("ProximityPrompt")) do
    if prompt.Parent then
        if prompt.ActionText == "" then
            report(prompt, "empty ActionText")
        end
        if not prompt.Enabled then
            report(prompt, "prompt is disabled")
        end
        if prompt.MaxActivationDistance > MAX_PROMPT_DISTANCE then
            report(prompt, "activation distance " .. prompt.MaxActivationDistance
                .. " (limit " .. MAX_PROMPT_DISTANCE .. ")")
        end
    end
end

for _, detector in ipairs(Dump.getTargets("ClickDetector")) do
    if detector.Parent and detector.MaxActivationDistance > MAX_CLICK_DISTANCE then
        report(detector, "activation distance " .. detector.MaxActivationDistance
            .. " (limit " .. MAX_CLICK_DISTANCE .. ")")
    end
end

table.sort(issues)
for _, line in ipairs(issues) do
    print(line)
end
print(string.format("audit finished: %d issue(s)", #issues))
