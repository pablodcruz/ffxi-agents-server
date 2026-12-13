-- Run from the repository root: lua tests/agentbridge-hud.lua (or texlua).
-- Load the actual addon into a stub environment, without registering live
-- callbacks, loading private config, opening sockets or starting the game.
local file = assert(io.open('ashita/addons/agentbridge/agentbridge.lua', 'rb'))
local source = file:read('*a') .. '\nreturn bridge, display_activity_event, refresh_goal_overlay\n'
file:close()

local log = {}
local env = {
    addon = {},
    require = function() return {} end,
    ashita = {
        memory = { find = function() return 0 end },
        events = { register = function() end },
    },
    T = function(t) return setmetatable(t, { __index = { append = table.insert } }) end,
    os = { date = function() return '12:34:56' end },
    print = function(line) table.insert(log, line) end,
    ipairs = ipairs, math = math, string = string, table = table, tostring = tostring,
}
string.fmt = string.format
local chunk
if _VERSION == 'Lua 5.1' then
    chunk = setfenv(assert(loadstring(source)), env)
else
    chunk = assert(load(source, 'agentbridge', 't', env))
end
local state, activity, goal = chunk()
state.activity_font, state.goal_font = { text = '' }, {}

local function plain(text)
    local result = text:gsub('|c%x%x%x%x%x%x%x%x|', ''):gsub('|r', '')
    for row in result:gmatch('[^\n]+') do assert(#row <= 82, row) end
    return result
end

goal()
assert(not state.goal_font.visible and state.goal_font.text == '')
state.goal_overlay_enabled = true
for _, sample in ipairs({
    { 0, 10000, 0, 0 }, { 7531, 10000, 75, 15 }, { 9999, 10000, 99, 19 },
    { 10000, 10000, 100, 20 }, { 999999999, 1, 100, 20 },
}) do
    state.goal_current_gil, state.goal_target_gil = sample[1], sample[2]
    goal()
    local message = plain(state.goal_font.text)
    local bars, dots, pct = message:match('%[(#*)(%-*)%]%s+(%d+)%%$')
    assert(state.goal_font.visible and tonumber(pct) == sample[3], message)
    assert(#bars == sample[4] and #bars + #dots == 20)
end
assert(plain(state.goal_font.text):find('999,999,999 / 1 GIL', 1, true))
for _, title in ipairs({ 'CURRENT GOAL: LEVEL 75', 'GOAL: LEVEL 75', 'LEVEL 75' }) do
    state.goal_title, state.goal_progress_label = title, 'LEVEL 74 | 200/500 EXP'
    goal()
    assert(plain(state.goal_font.text) == 'GOAL      LEVEL 75\nPROGRESS  LEVEL 74 | 200/500 EXP')
    assert(state.goal_title == title and state.goal_progress_label == 'LEVEL 74 | 200/500 EXP')
end
state.goal_title = string.rep('é', 48)
state.goal_progress_label = '|cFF010203|fake|r' .. string.rep('x', 90) .. ' | COMPLETE'
goal()
local banner = plain(state.goal_font.text)
assert(banner:find(string.rep('é', 25) .. '...' .. string.rep('é', 9), 1, true))
assert(not state.goal_font.text:find('|cFF010203|', 1, true) and banner:match('COMPLETE$'))
state.goal_overlay_enabled = false
goal()
assert(not state.goal_font.visible and state.goal_font.text == '')

activity('Agent movement hidden')
state.activity_feed_enabled = true
activity('Unrelated chat')
assert(#state.activity_lines == 0 and state.activity_font.text == '' and #log == 0)
activity('Agent movement old')
activity('Agent activity feed enabled.')
activity('Agent heading set to 1.0000 radians.')
activity('Agent target selected: ' .. string.rep('z', 96) .. ' (123).')
activity('Agent gameplay command queued: /check.')
activity('Agent confirm pulse queued.')
activity('Agent movement stopped:\n  arrived')
local feed = plain(state.activity_font.text)
assert(#state.activity_lines == 6 and not feed:find('old', 1, true))
assert(feed:match('^AGENT ACTIVITY %- LOCAL ONLY') and feed:match('selected: z+%.%.%.z+ %(123%).'))
local channels = { 'FEED', 'HEADING', 'TARGET', 'COMMAND', 'INPUT', 'MOVE' }
local n = 0
for marker, channel in feed:gmatch('\n([ >]) 12:34:56  (%u+)') do
    n = n + 1
    assert(channel == channels[n] and (marker == '>') == (n == 6), feed)
end
assert(n == 6 and feed:match('stopped: arrived$'))
assert(state.activity_lines[6] == '[12:34:56] movement stopped: arrived')
assert(log[7] == '[Agent Activity] movement stopped: arrived')
print('PASS: AgentBridge goal and six-entry local feed (mock fonts)')
