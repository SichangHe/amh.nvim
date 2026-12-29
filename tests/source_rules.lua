-- Rules for the source that no running test sees: `nvim --headless -u NONE -l tests/source_rules.lua`. Each names the fault it keeps out (docs/pitfalls.md).
-- Every rule is first tried on a line with that fault, so a rule that stopped working fails too.
local failures = 0
local function fail(msg) failures = failures + 1 print("FAIL " .. msg) end

-- One rule: `bad(line, path)` is true for a line with the fault.
local LONG = { voice = true, recent = true, stream = true, local_tts = true, remote_stt = true, player = true, handsfree = true, warm = true }
local rules = {
    {
        why = "`vim.fn.writefile` waits for the disk, which held up sounds: pass \"S\", or say on the line why it must wait (`-- fsync: ...`)",
        bad = function(l) return l:find("vim%.fn%.writefile%(") and not l:find('"[ab]*S[ab]*"%s*%)') and not l:find("%-%- fsync: ") end,
        old = { 'vim.fn.writefile({ text }, path)', 'vim.fn.writefile(lines, path, "a")' },
        good = { 'vim.fn.writefile({ text }, path, "S")', 'vim.fn.writefile(l, p, "a")   -- fsync: must survive a crash' },
    },
    {
        why = "a process started here can outlive a crashed Neovim with the microphone open: `voice.spawn`, `guard.wrap`, `:wait(`, or say on the line why it ends by itself (`-- ends: ...`)",
        bad = function(l, path)
            return LONG[vim.fn.fnamemodify(path, ":t:r")] and (l:find("vim%.system%(") or l:find("jobstart%(") or l:find("uv%.spawn%("))
                and not l:find('guard"?%)?%.wrap%(') and not l:find(":wait%(") and not l:find("%-%- ends: ") and not l:find('"%-%-max%-time"')
        end,
        old = { 'job = vim.system({ "ffmpeg", "-i", device })', "vim.fn.jobstart(cmd, opts)" },
        good = { 'vim.system(require("zulip.guard").wrap(cmd))', 'vim.system({ "tar", "-cf", tar })   -- ends: tar' },
        as = "lua/zulip/recent.lua",
    },
    {
        why = "a message sent through the API is unread for its own sender: `read_by_sender = true` (requests to the relay excepted)",
        bad = function(l) return l:find('type = "[%a]+", to = ') and l:find("content = ") and not l:find("read_by_sender = true") and not l:find("to = M%.relay_id") end,
        old = { 'return { type = "direct", to = ids, content = content }' },
        good = { 'return { type = "direct", to = ids, content = content, read_by_sender = true }' },
    },
    {
        why = "private: a folder of a real account, or a dated quote. This repository is public",
        everywhere = true,
        bad = function(l) return l:find("/home/%l") or l:find("/Users/%l") or l:find("/ssd%d/") or l:find("/mnt/") or l:find("🧑 *20%d%d") end,
        old = { "-- see /ho" .. "me/someone/notes", "-- 🧑 " .. "2026 \"it is slow\"" },
        good = { "-- see ~/notes" },
    },
}
for _, r in ipairs(rules) do
    for _, l in ipairs(r.old) do if not r.bad(l, r.as or "x.lua") then fail("the rule no longer finds: " .. l) end end
    for _, l in ipairs(r.good) do if r.bad(l, r.as or "x.lua") then fail("the rule refuses good code: " .. l) end end
end
local files = vim.split(vim.trim(vim.system({ "git", "ls-files" }, { text = true }):wait().stdout or ""), "\n")
if #files < 50 then fail("only " .. #files .. " files found") end
for _, path in ipairs(files) do
    if path ~= "tests/source_rules.lua" and (path:find("%.lua$") or path:find("%.md$") or path:find("%.sh$") or path:find("%.yml$") or path:find("^tests/fake/")) then
        for n, l in ipairs(vim.fn.readfile(path)) do
            for _, r in ipairs(rules) do
                local code = path:find("^lua/") and not l:find("^%s*%-%-")
                if (r.everywhere or code) and r.bad(l, path) then fail(("%s:%d: %s"):format(path, n, r.why)) end
            end
        end
    end
end

-- LuaJIT ignores a second declaration of a function with another signature, without an error, so a running Neovim would call the new library the old way after an update:
-- a changed signature needs a new name. `tests/ffi_signatures.txt` holds the published signatures; lines are only added
-- (`nvim --headless -u NONE -l tests/source_rules.lua --print` prints today's).
local function signatures(cdef)
    local out = {}
    for decl in cdef:gmatch("([^;]+);") do
        decl = vim.trim((decl:gsub("//[^\n]*", ""):gsub("%s+", " ")))
        local name = decl:match("([%a_][%w_]*) ?%(")
        if name then out[name] = decl end
    end
    return out
end
local function changed(known, now)
    local out = {}
    for name, decl in pairs(now) do
        if known[name] ~= decl then out[#out + 1] = name .. (known[name] and ": another signature needs a new name" or ": add its line to tests/ffi_signatures.txt") end
    end
    return out
end
if #changed(signatures("int f(int a);"), signatures("int f(int a, int b);")) ~= 1 then fail("a changed signature is not found") end
local src = table.concat(vim.fn.readfile("lua/zulip/core.lua"), "\n")
local now = signatures(src:match("ffi%.cdef%(%[%[(.-)%]%]%)"))
if vim.tbl_count(now) < 50 then fail("only " .. vim.tbl_count(now) .. " functions found in core.lua") end
if arg[1] == "--print" then
    local lines = vim.tbl_map(function(d) return d .. ";" end, vim.tbl_values(now)) table.sort(lines) io.stdout:write(table.concat(lines, "\n"), "\n") os.exit(0)
end
for _, m in ipairs(changed(signatures(table.concat(vim.fn.readfile("tests/ffi_signatures.txt"), "\n")), now)) do fail("core.lua " .. m) end

if failures > 0 then print("FAILED " .. failures) os.exit(1) end
print("source_rules ok")
os.exit(0)
