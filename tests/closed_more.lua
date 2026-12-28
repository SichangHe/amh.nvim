--- The names of closed threads that do not fit into the ping's answer come from the messages it points to (`closedMore`), each read once:
--- `nvim --headless -u NONE -l tests/closed_more.lua`.
vim.opt.rtp:prepend(vim.fn.getcwd())
local api, events, voice = require("zulip.api"), require("zulip.events"), require("zulip.voice")
local bad = false
local function ck(name, got, want)
    local ok = vim.deep_equal(got, want)
    bad = bad or not ok
    print((ok and "ok   " or "FAIL ") .. name .. (ok and "" or ": " .. vim.inspect(got)))
end
local more, bodies, reads, deliver = nil, { [11] = '{"closed_more":["gamma"]}', [12] = '{"closed_more":["delta"]}' }, {}, nil
api.connect = function(_, on_done) api.account = { user_id = 1, site = "https://x" }; on_done() end
events.start = function(on_events) deliver = on_events; vim.schedule(function() on_events(nil) end) end
api.request = function(method, path, params, on_done)
    if path == "/get_stream_id" then return on_done(nil, { stream_id = 7 }) end
    local id = tonumber(path:match("^/messages/(%d+)$"))
    if id then
        reads[#reads + 1] = id
        return vim.schedule(function()
            if bodies[id] then on_done(nil, { message = { content = bodies[id] } }) else on_done("no such message") end
        end)
    end
    if method == "POST" and params.topic == "ping" then
        local request = vim.json.decode(params.content)
        vim.schedule(function()
            deliver({ { type = "message", message = { id = 1, stream_id = 7, subject = "ping", content = vim.json.encode({ voice = 1, op = "result", of = "ping", id = request.id, priorities = { alpha = 1 }, closed = { "beta" }, closedMore = more }) } } })
        end)
        return on_done(nil, { id = 1 })
    end
    on_done(nil, { messages = {} })
end
local hrtime_ms, ahead_ms = vim.uv.now, 60001
vim.uv.now = function() return hrtime_ms() + ahead_ms end
local function ping()
    ahead_ms = ahead_ms + 60001   -- asked at most once a minute
    voice.refresh_priorities(function() end)
    vim.wait(300, function() return false end)
    local names = vim.tbl_keys(voice.closed)
    table.sort(names)
    return names
end
ck("without further messages, as before", ping(), { "beta" })
more = { 11, 12 }
ck("with two further messages", ping(), { "beta", "delta", "gamma" })
ck("the same ones again", ping(), { "beta", "delta", "gamma" })
ck("each was read once", #reads, 2)
more = { 12, 13 }
ck("one cannot be read: the names known before stay", ping(), { "beta", "delta", "gamma" })
bodies[13] = '{"closed_more":[]}'
ck("a thread opened again is no longer closed", ping(), { "beta", "delta" })
if bad then os.exit(1) end
print("closed more ok")
