<p align="center">
  <img src="assets/banner.png" alt="Arkxi-DumperGo: dump, export, explore" width="100%">
</p>

# Arkxi-DumperGo

An inspection and documentation tool for Roblox places. Run it in a game and it produces a structured, sorted map of how the place is built: remotes, interactable objects, scripts, and which scripts use which remotes. It also hands your own tooling a ready-to-use `Dump` table.

Typical uses:

- **Document a place.** Get an inventory of remotes, prompts, seats, spawns and configuration values without clicking through Explorer.
- **Audit networking.** See every remote, who references it, and the call sites, so you can spot unused remotes or missing validation work.
- **Review interactables.** Find prompts with no text, disabled prompts or oversized activation distances (see the audit example).
- **Track changes between updates.** Output is sorted, so two dumps of the same place diff cleanly (ignore the header timestamp).
- **Study client code.** Every readable client script is saved as its own `.lua` file next to a path header.
- **Feed AI-assisted workflows.** The small map file is sized to paste into a chat, with scripts available on request.

It only reads what your client can already see. Server scripts and ServerStorage are never visible.

## Quick start

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/OwingOP/Arkxi-DumperGo/main/Arkxi-DumperGo.lua"))()
```

Wait for the `Complete!` message, then open your executor's `workspace` folder.

## Output

```
workspace/
├── <Game Name> DUMPED.txt        small map, safe to paste into a chat
└── <Game Name>/
    └── Scripts/
        ├── ReplicatedStorage/ShopConfig.lua
        ├── Players/Client.lua
        └── ...                   one .lua per script, grouped by service
```

`<Game Name> DUMPED.txt` contains:

| Section | What it is |
|---|---|
| Header | Place and Game ID, executor, `StreamingEnabled` warning, which executor functions were available |
| 1 | Class summary |
| 2 | Remotes and bindables, with copy-paste Luau paths |
| 3 | Workspace interaction targets: prompts, click detectors, seats, spawns, parts named like shops, chests or NPCs, with coordinates |
| 4 | Every collected instance, sorted by service and path (values, attributes and tags included) |
| 5 | Scripts and remotes found outside the tree (running scripts, nil-parented, optional GC) |
| 6 | Remote cross-reference: for each remote, the scripts that mention it and the `FireServer` / `InvokeServer` / `OnClientEvent` lines |
| 7 | Script index: every script and the file it was saved to |

Paths are valid Luau, for example `game:GetService("ReplicatedStorage").Remotes["Buy Item"]`.

Prefer one file with everything? Set `alsoWriteFullTxt = true` to also get `<Game Name> FULL.txt`. It is written automatically when the executor has no `makefolder`.

A full dump of a large place can be several MB, more than most chat windows accept in one paste. That is why the map and the per-script files are separate: paste the map first, then only the scripts you need.

## Use the result in your own tooling

The file returns a table, also stored in `getgenv().ArkxiDump`:

```lua
local Dump = loadstring(game:HttpGet("https://raw.githubusercontent.com/OwingOP/Arkxi-DumperGo/main/Arkxi-DumperGo.lua"))()

for _, remote in ipairs(Dump.remotes) do
    print(remote.class, remote.path)
end

local refs = Dump.xref["BuyItem"]
if refs then
    print(#refs.scripts .. " scripts reference BuyItem")
    for _, call in ipairs(refs.calls) do print(call) end
end
```

| Field / function | Meaning |
|---|---|
| `Dump.getRemote(name)` | First remote or bindable with that name, or `nil` |
| `Dump.getRemotes(name)` | All remotes and bindables with that name |
| `Dump.getTargets(class)` | All interaction-target instances of a class, e.g. `"ProximityPrompt"` |
| `Dump.remotes` | List of `{ class, name, path, inst, detail }` |
| `Dump.worldTargets` | List of `{ class, name, path, inst, detail }` |
| `Dump.scripts` | List of `{ class, name, path, inst, running, service }` |
| `Dump.xref` | `remoteName -> { scripts = { paths }, calls = { "line   <path>" } }` |
| `Dump.entries` | Every collected instance |
| `Dump.extras` | Things found outside the tree |
| `Dump.stats` | Counters: decompiled, failed, skipped, duplicate, stock |
| `Dump.file`, `Dump.folder`, `Dump.fullFile` | Where the output was written |

If `getgenv().ArkxiDump` already exists, the examples reuse it instead of scanning again.

### Examples

| File | What it does |
|---|---|
| [`examples/01_remote_inventory.lua`](examples/01_remote_inventory.lua) | Prints every remote with its reference count and call sites |
| [`examples/02_export_json.lua`](examples/02_export_json.lua) | Exports remotes, targets, scripts and the cross-reference to a JSON file |
| [`examples/03_audit_interactables.lua`](examples/03_audit_interactables.lua) | Flags prompts and click detectors with missing text, disabled state or oversized distances |
| [`examples/04_generate_remote_index.lua`](examples/04_generate_remote_index.lua) | Generates a `Remotes` index module mapping names to paths |

All four are read-only except for writing their own output file.

## Settings

Change options without editing the file. Set this before running the dumper:

```lua
getgenv().ArkxiDumperConfig = {
    maxDecompiles = 300,
    scanGC = true,
    alsoWriteFullTxt = true,
}
loadstring(game:HttpGet("https://raw.githubusercontent.com/OwingOP/Arkxi-DumperGo/main/Arkxi-DumperGo.lua"))()
```

| Option | Default | Meaning |
|---|---|---|
| `writeScriptFolder` | `true` | Write `<Game>/Scripts/...` |
| `alsoWriteFullTxt` | `false` | Also write one file with all sources |
| `asciiFileName` | `true` | Strip emoji and non-ASCII from file names |
| `stripBracketTags` | `true` | `[UPDATE] Game` becomes `Game` |
| `dumpScripts` | `true` | Decompile scripts |
| `maxDecompiles` | `120` | Hard cap, `0` = unlimited |
| `maxTotalScriptBytes` | `6 MB` | Total decompiled source ceiling |
| `decompileTimeout` | `8` | Seconds per script before giving up |
| `skipStockScripts` | `true` | Ignore PlayerModule, ChatScript and other Roblox defaults |
| `dedupeByHash` | `true` | Skip scripts with identical bytecode (needs `getscripthash`) |
| `scanRunning` | `true` | Add `getrunningscripts` / `getloadedmodules` results |
| `scanGC` | `false` | `getgc()` pass, can freeze large places |
| `scanNil` | `false` | `getnilinstances()` pass |
| `dumpModuleReturns` | `false` | `require` config-style modules and print their tables (runs the place's own code) |
| `buildRemoteXref` | `true` | Section 6 cross-reference |
| `maxWorldTargets` | `800` | Cap for section 3 |
| `frameBudget` | `0.008` | Seconds of work per frame before yielding |
| `includeAttributes`, `includeTags`, `includeCoordinates` | `true` | Extra detail on each line |
| `collectFolders`, `collectSounds`, `collectAnimations` | `true` | Turn off to shrink section 4 |

## Requirements

Any executor that exposes the usual UNC-style functions works. Missing functions are skipped and listed in the dump header:

`writefile` (required to save files), `makefolder` / `isfolder` (script folder), `decompile` (script sources), `getscripthash` (dedupe), `getrunningscripts` / `getloadedmodules` (priority), `getgc` / `getnilinstances` (optional scans), `setclipboard` (last-resort output).

## Limits

- `StreamingEnabled` places only expose the area streamed in around you. The header tells you when this applies.
- Decompiled code is only as good as your executor's decompiler.
- Server scripts are not visible to clients.
- Scripts are capped by `maxDecompiles` and `maxTotalScriptBytes`. Running scripts and LocalScripts are decompiled first.
- The remote cross-reference is static and heuristic: a variable named like a remote counts as a hit, and remotes looked up dynamically are not matched.

## Contributing

Issues and pull requests are welcome. Keep it a single self-contained file with no dependencies, wrap anything executor-specific in a capability check, and never let one failure lose the whole dump.

## Responsible use

Use it on places you own or have permission to study, and follow Roblox's Terms of Use and each experience's rules. You are responsible for how you use the output.

## License

MIT, see [LICENSE](LICENSE).
