--[[
AgentBridge exposes a narrow, localhost-only JSON-lines interface for an AI
agent operating on a private LandSandBoat server.

It intentionally does not support arbitrary GM commands, chat, arbitrary
console commands, scripts, packet injection, or remote network binding.
Dedicated private-server operations expose only validated LandSandBoat !pos
service travel and a few exact, guarded normal-client packet flows.
--]]

addon.name = 'agentbridge';
addon.author = 'FFXI Agent Lab';
addon.version = '0.32.12';
addon.desc = 'Local observation and allowlisted gameplay bridge for private-server agents.';

require 'common';

local ffi = require 'ffi';
local fonts = require 'fonts';
local json = require 'json';
local socket = require 'socket';

local bridge =
{
    listener = nil,
    client = nil,
    client_buffer = '',
    config = nil,
    events = T{},
    next_event_id = 1,
    control_enabled = false,
    control_changed_at = 0,
    control_reason = 'addon_load',
    movement = nil,
    next_movement_check = 0,
    input_pulse = nil,
    heading_hold = nil,
    activity_feed_enabled = false,
    activity_font = nil,
    activity_lines = T{},
    goal_overlay_enabled = false,
    goal_font = nil,
    goal_current_gil = 0,
    goal_target_gil = 10000,
    goal_title = nil,
    goal_progress_label = nil,
    merchant_context_server_id = nil,
    merchant_catalog = {},
    fishing = nil,
};

local allowed_commands =
{
    ['!agentquestsafety'] = true,
    ['!agentquestmarker'] = true,
    ['/attack'] = true,
    ['/attackoff'] = true,
    ['/check'] = true,
    ['/equip'] = true,
    ['/follow'] = true,
    ['/heal'] = true,
    ['/item'] = true,
    ['/ja'] = true,
    ['/jobability'] = true,
    ['/lockon'] = true,
    ['/ma'] = true,
    ['/magic'] = true,
    ['/pet'] = true,
    ['/ra'] = true,
    ['/range'] = true,
    ['/refa'] = true,
    ['/ta'] = true,
    ['/target'] = true,
    ['/trade'] = true,
    ['/weaponskill'] = true,
    ['/ws'] = true,
};

local allowed_input_actions =
{
    forward = 0x48,
    backward = 0x50,
    turn_left = 0x4B,
    turn_right = 0x4D,
    camera_left = 0xCB,
    camera_right = 0xCD,
};

local allowed_menu_actions =
{
    cancel = 0x01,
    confirm = 0x1C,
    down = 0xD0,
    left = 0xCB,
    open_context_menu = 0x4E,
    open_equipment = 0x12,
    open_items = 0x17,
    open_job_abilities = 0x24,
    open_magic = 0x32,
    open_main_menu = 0x4A,
    open_weapon_skills = 0x11,
    right = 0xCD,
    show_interface = 0x46,
    up = 0xC8,
};

local modified_menu_actions =
{
    open_equipment = true,
    open_items = true,
    open_job_abilities = true,
    open_magic = true,
    open_weapon_skills = true,
};

local allowed_teleport_reasons =
{
    combat_position = true,
    quest_npc = true,
    vendor = true,
    travel_node = true,
    stuck_recovery = true,
};

local job_change_npc_names =
{
    ['Moogle'] = true,
    ['Nomad Moogle'] = true,
    ['Green Thumb Moogle'] = true,
    ['Pilgrim Moogle'] = true,
};

-- Repository-controlled NPC-sale allowlist. Keep this duplicated in the host
-- wrapper so neither side can expand the destructive scope independently.
local allowed_npc_sale_items =
{
    [90] = true,    -- Rusty Bucket
    [574] = true,   -- Fruit Seeds
    [894] = true,   -- Beetle Jaw
    [2016] = true,  -- Loam
    [4508] = true,  -- Royal Jelly
    [505] = true,   -- Sheepskin
    [573] = true,   -- Vegetable Seeds
    [575] = true,   -- Grain Seeds
    [768] = true,   -- Flint Stone
    [847] = true,   -- Bird Feather
    [852] = true,   -- Lizard Skin
    [856] = true,   -- Rabbit Hide
    [881] = true,   -- Crab Shell
    [882] = true,   -- Sheep Tooth
    [924] = true,   -- Fiend Blood
    [925] = true,   -- Giant Stinger
    [926] = true,   -- Lizard Tail
    [936] = true,   -- Rock Salt
    [953] = true,   -- Treant Bulb
    [4570] = true,  -- Bird Egg
    [12385] = true, -- Acheron Shield
    [4401] = true,  -- Moat Carp
    [4360] = true,  -- Bastore Sardine
    [4385] = true,  -- Zafmlug Bass
    [4443] = true,  -- Cobalt Jellyfish
    [4514] = true,  -- Quus
    [4426] = true,  -- Tricolored Carp
    [4427] = true,  -- Gold Carp
    [4472] = true,  -- Crayfish
    [13454] = true, -- Copper Ring
    [14117] = true, -- Rusty Leggings
    [14242] = true, -- Rusty Subligar
    [508] = true,   -- Goblin Helm
    [511] = true,   -- Goblin Mask
    [642] = true,   -- Zinc Ore
    [750] = true,   -- Silver Beastcoin
    [846] = true,   -- Insect Wing
    [912] = true,   -- Beehive Chip
    [922] = true,   -- Bat Wing
    [1984] = true,  -- Snapping Mole
    [4358] = true,  -- Hare Meat
    [4362] = true,  -- Lizard Egg
    [4366] = true,  -- La Theine Cabbage
    [4368] = true,  -- Two-Leaf Mandragora Bud
    [4370] = true,  -- Honey
    [4372] = true,  -- Giant Sheep Meat
    [4387] = true,  -- Wild Onion
    [4400] = true,  -- Land Crab Meat
    [4468] = true,  -- Pamamas
    [5187] = true,  -- Elshimo Coconut
    [12464] = true, -- Headgear
    [12592] = true, -- Doublet
    [12631] = true, -- Hume Tunic
    [12720] = true, -- Gloves
    [12754] = true, -- Hume M Gloves
    [12848] = true, -- Brais
    [12864] = true, -- Slacks
    [12883] = true, -- Hume Slacks
    [12976] = true, -- Gaiters
    [13005] = true, -- Hume M Boots
    [17051] = true, -- Yew Wand
    [17296] = true, -- Pebble
    [17868] = true, -- Humus
};

-- Exact general-shop purchases that may bypass client menu traversal. The
-- server still owns the live merchant container, price check, gil deduction,
-- inventory-capacity check, and item grant. Pinning NPC, item, shop index, and
-- price on both sides prevents this narrow operation from becoming an
-- arbitrary vendor packet primitive.
local allowed_vendor_purchases =
{
    [17735725] = -- Gelzerio, Bastok Mines
    {
        [17391] = true, -- Willow Fishing Rod
        [17395] = true, -- Lugworm
    },
    [17739798] = -- Zhikkom, Bastok Markets
    {
        [16535] = true, -- Bronze Sword
    },
    [17739806] = -- Zaira, Bastok Markets
    {
        [4762] = true, -- Aero
        [4767] = true, -- Stone
        [4772] = true, -- Thunder
        [4777] = true, -- Water
        [4828] = true, -- Poison
        [4838] = true, -- Bio
        [4843] = true, -- Burn
        [4844] = true, -- Frost
        [4845] = true, -- Choke
        [4846] = true, -- Rasp
        [4847] = true, -- Shock
        [4848] = true, -- Drown
        [4861] = true, -- Sleep
        [4862] = true, -- Blind
    },
    [17739811] = -- Raghd, Bastok Markets
    {
        [13454] = true, -- Copper Ring (Mom, the Adventurer)
    },
    [17793068] = -- Chutarmire, Selbina
    {
        [4768] = true, -- Stone II
        [4778] = true, -- Water II
        [4797] = true, -- Stonega
        [4807] = true, -- Waterga
    },
    [17801278] = -- Toji Mumosulah, Kazham
    {
        [16998] = true, -- Ball of Insect Paste
    },
};

-- Exact multi-count NPC quest handoffs that may bypass the client trade menu.
-- LandSandBoat still validates the live inventory slot and quantity, target
-- identity and distance, then runs the normal NPC onTrade quest handler.
local allowed_npc_item_trades =
{
    [17793039] = -- Abelard, Selbina
    {
        [9082] = 3, -- Bee Pollen x3 (Rhapsodies of Vana'diel: Set Free)
    },
};

local interface_hidden_signature = ashita.memory.find(
    'FFXiMain.dll',
    0,
    '8B4424046A016A0050B9????????E8????????F6D81BC040C3',
    0,
    0
);

local function interface_visibility_snapshot()
    if (interface_hidden_signature == 0) then
        return { observable = false, hidden = false };
    end
    local ok, hidden = pcall(function ()
        local ptr = ashita.memory.read_uint32(interface_hidden_signature + 10);
        if (ptr == 0) then
            error('interface visibility pointer is unavailable');
        end
        return ashita.memory.read_uint8(ptr + 0xB4) == 1;
    end);
    return
    {
        observable = ok,
        hidden = ok and hidden or false,
    };
end

local function close_client()
    if (bridge.client ~= nil) then
        bridge.client:close();
    end
    bridge.client = nil;
    bridge.client_buffer = '';
end

local function stop_listener()
    close_client();
    if (bridge.listener ~= nil) then
        bridge.listener:close();
    end
    bridge.listener = nil;
end

local function read_config()
    local path = addon.path .. '/config.json';
    local file = io.open(path, 'rb');
    if (file == nil) then
        print('[AgentBridge] Missing config.json. Copy config.example.json and set a strong token.');
        return nil;
    end

    local content = file:read('*a');
    file:close();

    local ok, config = pcall(json.decode, content);
    if (not ok or type(config) ~= 'table') then
        print('[AgentBridge] config.json is not valid JSON.');
        return nil;
    end

    if (config.bind_host ~= '127.0.0.1') then
        print('[AgentBridge] Refusing to bind outside 127.0.0.1.');
        return nil;
    end
    if (type(config.bind_port) ~= 'number' or config.bind_port < 1024 or config.bind_port > 65535) then
        print('[AgentBridge] bind_port must be between 1024 and 65535.');
        return nil;
    end
    if (type(config.token) ~= 'string' or #config.token < 24 or config.token:find('replace%-with') == 1) then
        print('[AgentBridge] token must be replaced with at least 24 characters.');
        return nil;
    end
    if (config.activity_feed_enabled ~= nil and type(config.activity_feed_enabled) ~= 'boolean') then
        print('[AgentBridge] activity_feed_enabled must be true or false.');
        return nil;
    end
    local overlay_coordinates =
    {
        'overlay_position_x',
        'goal_overlay_position_y',
        'activity_overlay_position_y',
    };
    for _, key in ipairs(overlay_coordinates) do
        local value = config[key];
        if (
            value ~= nil and
            (type(value) ~= 'number' or value < 0 or value > 4096 or value ~= math.floor(value))
        ) then
            print(('[AgentBridge] %s must be an integer from 0 through 4096.'):fmt(key));
            return nil;
        end
    end
    return config;
end

-- Presentation only. Keep the renderer here: the addon updater ships this file
-- alone. Never put font markup in the six saved lines or the goal snapshot.
local hud_columns = 82; -- Two goal rows and six activity entries, without wrapping.
local hud_gold = 'FFFFD683';
local hud_mint = 'FF85E9D5';
local hud_muted = 'FFB6C9DF';

local function hud_color(argb, text)
    if (text == '') then return ''; end
    return '|c' .. argb .. '|' .. text .. '|r';
end

local function hud_label(value, limit)
    -- Leave ordinary " | " separators intact, but not Ashita color/reset tags.
    local text = value:gsub('%c', ' '):gsub('|([cCrR])', '| %1');
    if (#text <= limit) then
        return text;
    end

    -- Retain the end (e.g. an outcome or rate) as well as the subject.
    -- Byte budgets are conservative; don't split a UTF-8 character at a cut.
    local tail_bytes = 18;
    local left = limit - 3 - tail_bytes;
    while (left > 0 and text:sub(left + 1, left + 1):match('[\128-\191]')) do
        left = left - 1;
    end
    local tail = text:sub(-tail_bytes):gsub('^[\128-\191]+', '');
    return text:sub(1, left) .. '...' .. tail;
end

local activity_channels =
{
    { 'movement ', 'MOVE' },
    { 'target ', 'TARGET' },
    { 'heading ', 'HEADING' },
    { 'gameplay command ', 'COMMAND' },
    { 'activity feed ', 'FEED' },
};

local function activity_text(lines)
    local rows =
    {
        hud_color(hud_mint, 'AGENT ACTIVITY - LOCAL ONLY') .. hud_color(hud_gold, '    > LATEST'),
    };
    for i, line in ipairs(lines) do
        local clock, detail = line:match('^%[(.-)%] (.+)$');
        detail = detail or line;
        local channel = 'INPUT'; -- Pulse summaries start with the input name.
        for _, pair in ipairs(activity_channels) do
            if (detail:sub(1, #pair[1]) == pair[1]) then
                channel = pair[2];
                detail = detail:sub(#pair[1] + 1);
                break;
            end
        end
        local latest = i == #lines;
        rows[#rows + 1] =
            hud_color(latest and hud_gold or hud_muted, (latest and '> ' or '  ') .. (clock or '--:--:--')) ..
            hud_color(hud_mint, ('  %-7s  '):fmt(channel)) .. hud_label(detail, hud_columns - 21);
    end
    return table.concat(rows, '\n');
end

local function display_activity_event(message)
    if (not bridge.activity_feed_enabled) then
        return;
    end

    local display = message
        :gsub('%c', ' ')
        :gsub('%s+', ' ')
        :match('^%s*(.-)%s*$')
        :sub(1, 180);
    local visible =
        display:find('^Agent movement ') ~= nil or
        display:find('^Agent target ') ~= nil or
        display:find('^Agent gameplay command ') ~= nil or
        display:find('^Agent heading ') ~= nil or
        display:find('^Agent .- pulse ') ~= nil or
        display:find('^Agent activity feed ') ~= nil;
    if (visible) then
        local summary = display:gsub('^Agent ', '');
        print(('[Agent Activity] %s'):fmt(summary));
        bridge.activity_lines:append(('[%s] %s'):fmt(os.date('%H:%M:%S'), summary));
        while (#bridge.activity_lines > 6) do
            table.remove(bridge.activity_lines, 1);
        end
        if (bridge.activity_font ~= nil) then
            bridge.activity_font.text = activity_text(bridge.activity_lines);
        end
    end
end

local function format_integer(value)
    local text = tostring(math.floor(value));
    while (true) do
        local updated, count = text:gsub('^(-?%d+)(%d%d%d)', '%1,%2');
        text = updated;
        if (count == 0) then
            return text;
        end
    end
end

local function goal_text(title, progress, current, target)
    if (title ~= nil and progress ~= nil) then
        -- The level and fishing overlays already supply their own prefixes.
        title = title:match('^CURRENT GOAL:%s+(.+)$') or title:match('^GOAL:%s+(.+)$') or title;
        title = hud_label(title, hud_columns - 10);
        progress = hud_label(progress, hud_columns - 10);
    else
        -- Only the legacy gil goal has a numeric progress contract. Don't
        -- infer a percentage from unrelated balances in custom goals.
        local percent = math.min(100, math.floor(current * 100 / target));
        local filled = math.floor(percent / 5);
        title = 'EARN ' .. format_integer(target) .. ' GIL BEFORE QUESTING';
        progress = format_integer(current) .. ' / ' .. format_integer(target) .. ' GIL   [' ..
            hud_color(hud_mint, string.rep('#', filled)) ..
            hud_color(hud_muted, string.rep('-', 20 - filled)) .. '] ' ..
            hud_color(hud_gold, ('%3d%%'):fmt(percent));
    end
    return hud_color(hud_gold, 'GOAL      ') .. title .. '\n' ..
        hud_color(hud_mint, 'PROGRESS  ') .. progress;
end

local function refresh_goal_overlay()
    if (bridge.goal_font == nil) then
        return;
    end
    bridge.goal_font.visible = bridge.goal_overlay_enabled;
    if (not bridge.goal_overlay_enabled) then
        bridge.goal_font.text = '';
        return;
    end
    bridge.goal_font.text = goal_text(
        bridge.goal_title, bridge.goal_progress_label, bridge.goal_current_gil, bridge.goal_target_gil
    );
end

local function add_event(mode, message)
    if (type(message) ~= 'string' or #message == 0) then
        return;
    end

    message = message:gsub('[\r\n]', ' '):sub(1, 512);
    bridge.events:append(
    {
        id = bridge.next_event_id,
        timestamp = os.time(),
        mode = mode,
        message = message,
    });
    bridge.next_event_id = bridge.next_event_id + 1;

    while (#bridge.events > 100) do
        table.remove(bridge.events, 1);
    end
    if (mode == -1) then
        display_activity_event(message);
    end
end

local function stop_movement(reason)
    pcall(function ()
        local auto_follow = AshitaCore:GetMemoryManager():GetAutoFollow();
        auto_follow:SetIsAutoRunning(0);
        auto_follow:SetTargetIndex(0);
        auto_follow:SetTargetServerId(0);
        auto_follow:SetFollowTargetIndex(0);
        auto_follow:SetFollowTargetServerId(0);
        auto_follow:SetFollowDeltaX(0);
        auto_follow:SetFollowDeltaZ(0);
        auto_follow:SetFollowDeltaY(0);
        auto_follow:SetFollowDeltaW(1);
    end);

    local was_active = bridge.movement ~= nil;
    bridge.movement = nil;
    bridge.next_movement_check = 0;
    if (was_active) then
        add_event(-1, ('Agent movement stopped: %s'):fmt(reason or 'requested'));
    end
    return was_active;
end

local function stop_input_pulse(reason)
    local was_active = bridge.input_pulse ~= nil;
    local action = was_active and bridge.input_pulse.action or 'input';
    bridge.input_pulse = nil;
    if (was_active) then
        add_event(-1, ('Agent %s pulse stopped: %s'):fmt(action, reason or 'requested'));
    end
    return was_active;
end

local function stop_heading_hold(reason)
    local was_active = bridge.heading_hold ~= nil;
    bridge.heading_hold = nil;
    if (was_active) then
        add_event(-1, ('Agent heading hold stopped: %s'):fmt(reason or 'requested'));
    end
    return was_active;
end

local function emergency_stop(reason)
    if (bridge.fishing ~= nil and bridge.fishing.active) then
        bridge.fishing.active = false;
        bridge.fishing.stop_reason = reason or 'emergency_stop';
        bridge.fishing.stopped_at = os.time();
        add_event(-1, ('Agent fishing bot stopped: %s.'):fmt(bridge.fishing.stop_reason));
    end
    bridge.control_enabled = false;
    bridge.control_changed_at = os.time();
    bridge.control_reason = reason or 'emergency_stop';
    stop_movement(bridge.control_reason);
    stop_input_pulse(bridge.control_reason);
    stop_heading_hold(bridge.control_reason);
    AshitaCore:GetChatManager():QueueCommand(1, '/attackoff');
    add_event(-1, ('Agent control disabled: %s'):fmt(bridge.control_reason));
end

local function require_control_enabled()
    if (not bridge.control_enabled) then
        error('Agent writes are disabled. Explicitly enable control before targeting, moving, or acting.');
    end
end

local function control_snapshot()
    local auto_running = false;
    pcall(function ()
        auto_running = AshitaCore:GetMemoryManager():GetAutoFollow():GetIsAutoRunning() > 0;
    end);
    local movement = nil;
    if (bridge.movement ~= nil) then
        movement =
        {
            kind = bridge.movement.kind,
            server_id = bridge.movement.server_id,
            name = bridge.movement.name,
            target_x = bridge.movement.target_x,
            target_y = bridge.movement.target_y,
            started_at = bridge.movement.started_at,
            deadline = bridge.movement.deadline,
            stop_distance = bridge.movement.stop_distance,
            best_distance = bridge.movement.best_distance,
            last_progress_at = bridge.movement.last_progress_at,
        };
    end
    return
    {
        enabled = bridge.control_enabled,
        changed_at = bridge.control_changed_at,
        reason = bridge.control_reason,
        auto_running = auto_running,
        movement = movement,
        input_active = bridge.input_pulse ~= nil,
        heading_active = bridge.heading_hold ~= nil,
        activity_feed_enabled = bridge.activity_feed_enabled,
    };
end

local function activity_overlay_snapshot()
    local manager_visible = false;
    local object_visible = false;
    pcall(function ()
        manager_visible = AshitaCore:GetFontManager():GetVisible();
    end);
    if (bridge.activity_font ~= nil) then
        pcall(function ()
            object_visible = bridge.activity_font.visible == true;
        end);
    end
    return
    {
        present = bridge.activity_font ~= nil,
        manager_visible = manager_visible,
        object_visible = object_visible,
        line_count = #bridge.activity_lines,
    };
end

local function goal_overlay_snapshot()
    local manager_visible = false;
    local object_visible = false;
    pcall(function ()
        manager_visible = AshitaCore:GetFontManager():GetVisible();
    end);
    if (bridge.goal_font ~= nil) then
        pcall(function ()
            object_visible = bridge.goal_font.visible == true;
        end);
    end
    return
    {
        present = bridge.goal_font ~= nil,
        enabled = bridge.goal_overlay_enabled,
        manager_visible = manager_visible,
        object_visible = object_visible,
        current_gil = bridge.goal_current_gil,
        target_gil = bridge.goal_target_gil,
        title = bridge.goal_title,
        progress_label = bridge.goal_progress_label,
        local_overlay_only = true,
    };
end

local function recent_events(limit)
    limit = math.floor(tonumber(limit) or 20);
    limit = math.clamp(limit, 0, 100);

    local result = T{};
    local first = math.max(1, #bridge.events - limit + 1);
    for index = first, #bridge.events do
        result:append(bridge.events[index]);
    end
    return result;
end

local function entity_snapshot(index, entity_manager)
    if (index == nil or index <= 0) then
        return nil;
    end

    local server_id = entity_manager:GetServerId(index);
    if (server_id == 0) then
        return nil;
    end

    local distance_squared = math.max(0, entity_manager:GetDistance(index));
    return
    {
        index = index,
        server_id = server_id,
        name = entity_manager:GetName(index) or '',
        distance = math.sqrt(distance_squared),
        hp_percent = entity_manager:GetHPPercent(index),
        status = entity_manager:GetStatus(index),
        entity_type = entity_manager:GetType(index),
        heading = entity_manager:GetHeading(index),
        position =
        {
            x = entity_manager:GetLocalPositionX(index),
            y = entity_manager:GetLocalPositionY(index),
            z = entity_manager:GetLocalPositionZ(index),
        },
    };
end

local function party_snapshot(party)
    local result = T{};
    for index = 0, 17 do
        if (party:GetMemberIsActive(index) > 0 and party:GetMemberServerId(index) > 0) then
            result:append(
            {
                slot = index,
                name = party:GetMemberName(index) or '',
                server_id = party:GetMemberServerId(index),
                target_index = party:GetMemberTargetIndex(index),
                hp = party:GetMemberHP(index),
                hp_percent = party:GetMemberHPPercent(index),
                mp = party:GetMemberMP(index),
                mp_percent = party:GetMemberMPPercent(index),
                tp = party:GetMemberTP(index),
                zone_id = party:GetMemberZone(index),
                main_job = party:GetMemberMainJob(index),
                main_job_level = party:GetMemberMainJobLevel(index),
                sub_job = party:GetMemberSubJob(index),
                sub_job_level = party:GetMemberSubJobLevel(index),
            });
        end
    end
    return result;
end

local function current_target(target)
    local slot = target:GetIsSubTargetActive() ~= 0 and 1 or 0;
    return tonumber(target:GetTargetIndex(slot)) or 0, slot;
end

local function observe(params)
    local memory = AshitaCore:GetMemoryManager();
    local player = memory:GetPlayer();
    local party = memory:GetParty();
    local target = memory:GetTarget();
    local entities = memory:GetEntity();

    local radius = math.clamp(tonumber(params.radius) or 20, 1, 50);
    local max_entities = math.floor(math.clamp(tonumber(params.max_entities) or 32, 1, 64));
    local event_limit = math.floor(math.clamp(tonumber(params.event_limit) or 10, 0, 50));
    local player_index = party:GetMemberTargetIndex(0);
    local target_index, target_slot = current_target(target);
    local nearby = T{};
    local entity_map_size = entities:GetEntityMapSize();

    for index = 0, entity_map_size - 1 do
        if (index ~= player_index and entities:GetServerId(index) > 0) then
            local distance_squared = math.max(0, entities:GetDistance(index));
            if (distance_squared <= radius * radius) then
                local snapshot = entity_snapshot(index, entities);
                if (snapshot ~= nil and snapshot.name ~= '') then
                    nearby:append(snapshot);
                end
            end
        end
    end

    table.sort(nearby, function (left, right)
        return left.distance < right.distance;
    end);
    while (#nearby > max_entities) do
        table.remove(nearby);
    end

    return
    {
        observed_at = os.time(),
        login_status = player:GetLoginStatus(),
        player = entity_snapshot(player_index, entities),
        target = entity_snapshot(target_index, entities),
        target_slot = target_slot,
        subtarget_active = target:GetIsSubTargetActive() ~= 0,
        party = party_snapshot(party),
        nearby_entities = nearby,
        recent_events = recent_events(event_limit),
        control = control_snapshot(),
    };
end

local function resource_entry_name(entry, fallback)
    if (entry == nil) then
        return fallback;
    end

    local ok, name = pcall(function ()
        return entry.Name[1];
    end);
    if (not ok or type(name) ~= 'string' or #name == 0) then
        return fallback;
    end
    return name:sub(1, 128);
end

local function buff_name(resource_manager, id)
    local ok, name = pcall(function ()
        return resource_manager:GetString('buffs.names', id);
    end);
    if (not ok or type(name) ~= 'string' or #name == 0) then
        return ('Unknown status %d'):fmt(id);
    end
    return name:sub(1, 128);
end

-- Read the focused menu's internal name using the same pointer chain as
-- Ashita v4's official autologin addon. This is observation only; failures
-- return an empty string instead of exposing or dereferencing arbitrary data.
local function current_menu_name()
    local ok, value = pcall(function ()
        local ptr = AshitaCore:GetPointerManager():Get('menu');
        if (ptr == 0) then return ''; end
        ptr = ashita.memory.read_uint32(ptr);
        if (ptr == 0) then return ''; end
        ptr = ashita.memory.read_uint32(ptr);
        if (ptr == 0) then return ''; end
        ptr = ashita.memory.read_uint32(ptr + 0x04);
        if (ptr == 0) then return ''; end
        return ashita.memory.read_string(ptr + 0x46, 16) or '';
    end);
    if (not ok or type(value) ~= 'string') then
        return '';
    end
    return value:sub(1, 16);
end

local function fishing_skill_snapshot()
    local player = AshitaCore:GetMemoryManager():GetPlayer();
    local ok, skill = pcall(function ()
        return player:GetCraftSkill(0);
    end);
    if (not ok or skill == nil) then
        return { observable = false, skill = 0, rank = 0, capped = false };
    end
    local skill_ok, skill_value = pcall(function () return skill:GetSkill(); end);
    local rank_ok, rank_value = pcall(function () return skill:GetRank(); end);
    local capped_ok, capped_value = pcall(function () return skill:IsCapped(); end);
    return
    {
        observable = skill_ok,
        skill = skill_ok and (tonumber(skill_value) or 0) or 0,
        rank = rank_ok and (tonumber(rank_value) or 0) or 0,
        capped = capped_ok and capped_value == true or false,
        raw = tonumber(skill.Raw) or 0,
    };
end

local function character_state(params)
    local memory = AshitaCore:GetMemoryManager();
    local player = memory:GetPlayer();
    local login_status = tonumber(player:GetLoginStatus()) or 0;
    if (login_status ~= 2) then
        error('Character state is unavailable until a character is logged in.');
    end

    local resources = AshitaCore:GetResourceManager();
    local target = memory:GetTarget();
    local inventory = memory:GetInventory();
    local menu_open = target:GetIsMenuOpen() ~= 0;
    local selected_item_id = tonumber(inventory:GetSelectedItemId()) or 0;
    local selected_item_index = tonumber(inventory:GetSelectedItemIndex()) or 0;
    local selected_item_name = inventory:GetSelectedItemName() or '';
    if (type(selected_item_name) ~= 'string') then
        selected_item_name = '';
    end
    local result =
    {
        observed_at = os.time(),
        login_status = login_status,
        player =
        {
            hp_max = tonumber(player:GetHPMax()),
            mp_max = tonumber(player:GetMPMax()),
            main_job_id = tonumber(player:GetMainJob()),
            main_job_level = tonumber(player:GetMainJobLevel()),
            sub_job_id = tonumber(player:GetSubJob()),
            sub_job_level = tonumber(player:GetSubJobLevel()),
            exp_current = tonumber(player:GetExpCurrent()),
            exp_needed = tonumber(player:GetExpNeeded()),
            attack = tonumber(player:GetAttack()),
            defense = tonumber(player:GetDefense()),
            title_id = tonumber(player:GetTitle()),
            rank = tonumber(player:GetRank()),
            rank_points = tonumber(player:GetRankPoints()),
            nation_id = tonumber(player:GetNation()),
            zoning = player:GetIsZoning() ~= 0,
            fishing_skill = fishing_skill_snapshot(),
        },
        menu_open = menu_open,
        menu_name = menu_open and current_menu_name() or '',
        interface_visibility = interface_visibility_snapshot(),
        activity_overlay = activity_overlay_snapshot(),
        goal_overlay = goal_overlay_snapshot(),
        selected_item =
        {
            active = menu_open and selected_item_id > 0,
            item_id = selected_item_id,
            slot = selected_item_index,
            name = selected_item_name:sub(1, 128),
        },
        equipment = T{},
        statuses = T{},
    };

    local equipment_slot_names =
    {
        [0] = 'main',
        [1] = 'sub',
        [2] = 'range',
        [3] = 'ammo',
        [4] = 'head',
        [5] = 'body',
        [6] = 'hands',
        [7] = 'legs',
        [8] = 'feet',
        [9] = 'neck',
        [10] = 'waist',
        [11] = 'ear1',
        [12] = 'ear2',
        [13] = 'ring1',
        [14] = 'ring2',
        [15] = 'back',
    };
    for equipment_slot = 0, 15 do
        local equipment_entry = inventory:GetEquippedItem(equipment_slot);
        local packed_index = equipment_entry ~= nil and tonumber(equipment_entry.Index) or 0;
        local equipped =
        {
            slot_id = equipment_slot,
            slot_name = equipment_slot_names[equipment_slot],
            equipped = packed_index > 0,
            container_id = 0,
            container_slot = 0,
            item_id = 0,
            name = '',
        };
        if (packed_index > 0) then
            equipped.container_id = bit.band(packed_index, 0xFF00) / 0x0100;
            equipped.container_slot = packed_index % 0x0100;
            local item = inventory:GetContainerItem(
                equipped.container_id,
                equipped.container_slot
            );
            if (item ~= nil and tonumber(item.Id) ~= nil and tonumber(item.Id) > 0) then
                equipped.item_id = tonumber(item.Id);
                local ok, resource_item = pcall(function ()
                    return resources:GetItemById(equipped.item_id);
                end);
                equipped.name = resource_entry_name(
                    ok and resource_item or nil,
                    ('Unknown item %d'):fmt(equipped.item_id)
                );
            end
        end
        result.equipment:append(equipped);
    end

    -- Buff ids are the current effects. Status-icon ids and timers are the
    -- client timer-display slots. The SDK does not document the status timer
    -- unit, so it is deliberately returned as an unconverted raw value.
    local buffs = player:GetBuffs();
    local status_icons = player:GetStatusIcons();
    local status_timers = player:GetStatusTimers();
    for index = 0, 31 do
        local buff_id = tonumber(buffs[index]) or -1;
        local status_icon_id = tonumber(status_icons[index]) or -1;
        if (buff_id > 0 or status_icon_id > 0) then
            local name_id = buff_id > 0 and buff_id or status_icon_id;
            result.statuses:append(
            {
                slot = index,
                buff_id = buff_id,
                status_icon_id = status_icon_id,
                name = buff_name(resources, name_id),
                timer_raw = tonumber(status_timers[index]) or 0,
            });
        end
    end

    if (params.include_recasts ~= false) then
        local max_recasts = math.floor(math.clamp(tonumber(params.max_recasts) or 32, 1, 64));
        local recast = memory:GetRecast();
        result.recasts = T{};

        for index = 0, 31 do
            if (#result.recasts >= max_recasts) then
                break;
            end
            local timer = tonumber(recast:GetAbilityTimer(index)) or 0;
            local timer_id = tonumber(recast:GetAbilityTimerId(index)) or 0;
            if (timer > 0 and (timer_id ~= 0 or index == 0)) then
                local fallback = index == 0 and 'Job one-hour ability' or ('Unknown ability %d'):fmt(timer_id);
                local ok, ability = pcall(function ()
                    return resources:GetAbilityByTimerId(timer_id);
                end);
                result.recasts:append(
                {
                    kind = 'ability',
                    slot = index,
                    timer_id = timer_id,
                    name = resource_entry_name(ok and ability or nil, fallback),
                    timer_ticks = timer,
                    seconds = timer / 60,
                });
            end
        end

        for spell_id = 0, 1024 do
            if (#result.recasts >= max_recasts) then
                break;
            end
            local timer = tonumber(recast:GetSpellTimer(spell_id)) or 0;
            if (timer > 0) then
                local ok, spell = pcall(function ()
                    return resources:GetSpellById(spell_id);
                end);
                result.recasts:append(
                {
                    kind = 'spell',
                    spell_id = spell_id,
                    name = resource_entry_name(ok and spell or nil, ('Unknown spell %d'):fmt(spell_id)),
                    timer_ticks = timer,
                    seconds = timer / 60,
                });
            end
        end
    end

    if (params.inventory_container ~= nil) then
        local container = math.floor(tonumber(params.inventory_container) or -1);
        if (container < 0 or container > 16) then
            error('inventory_container must be between 0 and 16.');
        end

        local max_items = math.floor(math.clamp(tonumber(params.max_items) or 40, 1, 80));
        local container_max = tonumber(inventory:GetContainerCountMax(container)) or 0;
        local snapshot =
        {
            container_id = container,
            count = tonumber(inventory:GetContainerCount(container)) or 0,
            capacity = container_max,
            items = T{},
            truncated = false,
        };

        for slot = 0, math.min(container_max, 80) do
            local item = inventory:GetContainerItem(container, slot);
            if (item ~= nil and tonumber(item.Id) ~= nil and tonumber(item.Id) > 0) then
                if (#snapshot.items >= max_items) then
                    snapshot.truncated = true;
                    break;
                end
                local item_id = tonumber(item.Id);
                local ok, resource_item = pcall(function ()
                    return resources:GetItemById(item_id);
                end);
                snapshot.items:append(
                {
                    slot = slot,
                    item_id = item_id,
                    name = resource_entry_name(ok and resource_item or nil, ('Unknown item %d'):fmt(item_id)),
                    count = tonumber(item.Count) or 0,
                    flags = tonumber(item.Flags) or 0,
                });
            end
        end
        result.inventory = snapshot;
    end

    return result;
end

local fishing_zone_allowlist =
{
    [234] = true, -- Bastok Mines: fixed starter-fishing zone for this bot.
    [235] = true, -- Bastok Markets: Moat Carp progression through fishing skill 10.
    [236] = true, -- Port Bastok: fixed starter-fishing zone with accessible docks.
};

local fishing_bait_allowlist =
{
    [17395] =
    {
        command = '/equip ammo "Lugworm"',
        name = 'Lugworm',
    },
    [17396] =
    {
        command = '/equip ammo "Little Worm"',
        name = 'Little Worm',
    },
    [16998] =
    {
        command = '/equip ammo "Insect Ball"',
        name = 'Insect Ball',
    },
};

local function equipped_item_id(inventory, equipment_slot)
    local equipment = inventory:GetEquippedItem(equipment_slot);
    local packed_index = equipment ~= nil and tonumber(equipment.Index) or 0;
    if (packed_index <= 0) then return 0; end
    local container = bit.band(packed_index, 0xFF00) / 0x0100;
    local slot = packed_index % 0x0100;
    local item = inventory:GetContainerItem(container, slot);
    return item ~= nil and (tonumber(item.Id) or 0) or 0;
end

local function main_inventory_item_count(inventory, item_id)
    local total = 0;
    local capacity = tonumber(inventory:GetContainerCountMax(0)) or 0;
    for slot = 1, math.min(capacity, 80) do
        local item = inventory:GetContainerItem(0, slot);
        if item ~= nil and tonumber(item.Id) == item_id then
            total = total + (tonumber(item.Count) or 0);
        end
    end
    return total;
end

local update_fishing_overlay;

local function ensure_fishing_item_equipped(bot, inventory, equipment_slot, item_id, command, label, now)
    local started_key = ('rearm_%u_started_at'):fmt(equipment_slot);
    local attempt_key = ('rearm_%u_last_attempt_at'):fmt(equipment_slot);
    if (equipped_item_id(inventory, equipment_slot) == item_id) then
        bot[started_key] = nil;
        bot[attempt_key] = nil;
        return true;
    end
    if (main_inventory_item_count(inventory, item_id) <= 0) then
        return false;
    end
    if bot[started_key] == nil then
        bot[started_key] = now;
    end
    if
        now - bot[started_key] <= 20.0 and
        (bot[attempt_key] == nil or now - bot[attempt_key] >= 3.0)
    then
        bot[attempt_key] = now;
        AshitaCore:GetChatManager():QueueCommand(1, command);
        update_fishing_overlay(bot, ('Fishing re-equipping %s'):fmt(label));
        add_event(-1, ('Agent fishing bot re-equipping %s from main inventory.'):fmt(label));
    end
    if now - bot[started_key] <= 20.0 then
        return nil;
    end
    return false;
end

update_fishing_overlay = function(bot, label)
    local skill = fishing_skill_snapshot().skill;
    bridge.goal_overlay_enabled = true;
    bridge.goal_current_gil = 0;
    bridge.goal_target_gil = 1;
    bridge.goal_title = ('GOAL: FISHING SKILL %u'):fmt(bot.target_skill);
    bridge.goal_progress_label = label or
        ('Fishing %.1f / %u | casts %u | hooks %u'):fmt(
            skill,
            bot.target_skill,
            bot.casts,
            bot.hooks
        );
    refresh_goal_overlay();
end

local function fishing_status_snapshot()
    local bot = bridge.fishing;
    if (bot == nil) then
        return
        {
            active = false,
            status = 'idle',
            fishing_skill = fishing_skill_snapshot(),
        };
    end
    local now = socket.gettime();
    local memory = AshitaCore:GetMemoryManager();
    local inventory = memory:GetInventory();
    return
    {
        active = bot.active,
        status = bot.active and 'running' or 'stopped',
        phase = bot.phase,
        pending_special = bot.pending_special,
        hook_packet_layout = bot.hook_packet_layout,
        started_at = bot.started_at_epoch,
        stopped_at = bot.stopped_at,
        stop_reason = bot.stop_reason,
        elapsed_seconds = math.max(0, math.floor(now - bot.started_at)),
        target_skill = bot.target_skill,
        maximum_seconds = bot.maximum_seconds,
        maximum_casts = bot.maximum_casts,
        minimum_free_inventory_slots = bot.minimum_free_inventory_slots,
        fishing_skill = fishing_skill_snapshot(),
        inventory =
        {
            count = tonumber(inventory:GetContainerCount(0)) or 0,
            capacity = tonumber(inventory:GetContainerCountMax(0)) or 0,
        },
        equipment =
        {
            rod_item_id = equipped_item_id(inventory, 2),
            bait_item_id = equipped_item_id(inventory, 3),
        },
        counters =
        {
            casts = bot.casts,
            hooks = bot.hooks,
            reel_requests = bot.reel_requests,
            catches = bot.catches,
            failures = bot.failures,
            timeouts = bot.timeouts,
        },
        private_server_only = true,
        normal_server_catch_checks = true,
    };
end

local function stop_fishing_bot(reason)
    local bot = bridge.fishing;
    if (bot == nil or not bot.active) then
        return fishing_status_snapshot();
    end
    bot.active = false;
    bot.stop_reason = reason or 'requested';
    bot.stopped_at = os.time();
    bot.phase = 'stopped';
    update_fishing_overlay(
        bot,
        bot.stop_reason == 'target_skill' and
            ('Fishing %.1f reached | COMPLETE'):fmt(fishing_skill_snapshot().skill) or
            ('Fishing stopped | %s'):fmt(bot.stop_reason)
    );
    add_event(-1, ('Agent fishing bot stopped: %s.'):fmt(bot.stop_reason));
    return fishing_status_snapshot();
end

local function start_fishing_bot(params)
    require_control_enabled();
    if (params.confirmation ~= 'START PRIVATE SERVER FISHING BOT') then
        error('Fishing bot start requires the exact confirmation phrase.');
    end
    if (bridge.fishing ~= nil and bridge.fishing.active) then
        error('A fishing bot run is already active.');
    end
    local memory = AshitaCore:GetMemoryManager();
    local player = memory:GetPlayer();
    local party = memory:GetParty();
    local target = memory:GetTarget();
    local inventory = memory:GetInventory();
    if (player:GetLoginStatus() ~= 2 or player:GetIsZoning() ~= 0) then
        error('Fishing bot requires a logged-in character that is not zoning.');
    end
    if (target:GetIsMenuOpen() ~= 0) then
        error('Fishing bot requires all menus and dialogue to be closed.');
    end
    local player_index = party:GetMemberTargetIndex(0);
    local entities = memory:GetEntity();
    if (player_index <= 0 or entities:GetStatus(player_index) ~= 0) then
        error('Fishing bot requires the character to be idle.');
    end
    local zone_id = tonumber(party:GetMemberZone(0)) or 0;
    if (fishing_zone_allowlist[zone_id] ~= true) then
        error('Fishing bot is allowlisted only for the validated Bastok starter zones.');
    end
    local bait_item_id = math.floor(tonumber(params.bait_item_id) or 17396);
    local bait = fishing_bait_allowlist[bait_item_id];
    if bait == nil then
        error('Fishing bot bait_item_id is not in the narrow starter-bait allowlist.');
    end
    if equipped_item_id(inventory, 2) ~= 17391 then
        error('Fishing bot requires an equipped Willow Fishing Rod.');
    end
    if
        equipped_item_id(inventory, 3) ~= bait_item_id and
        main_inventory_item_count(inventory, bait_item_id) <= 0
    then
        error(('Fishing bot requires the requested %s bait in Inventory.'):fmt(bait.name));
    end
    local target_skill = math.floor(tonumber(params.target_skill) or 10);
    local maximum_seconds = math.floor(tonumber(params.maximum_seconds) or 1800);
    local maximum_casts = math.floor(tonumber(params.maximum_casts) or 100);
    local minimum_free = math.floor(tonumber(params.minimum_free_inventory_slots) or 3);
    if (target_skill < 1 or target_skill > 100) then
        error('Fishing target_skill must be an integer from 1 through 100.');
    end
    if (maximum_seconds < 60 or maximum_seconds > 3600) then
        error('Fishing maximum_seconds must be from 60 through 3600.');
    end
    if (maximum_casts < 1 or maximum_casts > 200) then
        error('Fishing maximum_casts must be from 1 through 200.');
    end
    if (minimum_free < 1 or minimum_free > 10) then
        error('Fishing minimum_free_inventory_slots must be from 1 through 10.');
    end
    local current_skill = fishing_skill_snapshot().skill;
    if (current_skill >= target_skill) then
        error('Fishing skill already meets or exceeds the requested target.');
    end
    local capacity = tonumber(inventory:GetContainerCountMax(0)) or 0;
    local count = tonumber(inventory:GetContainerCount(0)) or 0;
    if (capacity - count < minimum_free) then
        error('Fishing bot cannot start without the configured Inventory headroom.');
    end

    local now = socket.gettime();
    bridge.fishing =
    {
        active = true,
        phase = 'cooldown',
        started_at = now,
        started_at_epoch = os.time(),
        stopped_at = nil,
        stop_reason = nil,
        next_action_at = now + 1.0,
        phase_deadline = 0,
        pending_special = 0,
        target_skill = target_skill,
        bait_item_id = bait_item_id,
        bait_command = bait.command,
        bait_name = bait.name,
        maximum_seconds = maximum_seconds,
        maximum_casts = maximum_casts,
        minimum_free_inventory_slots = minimum_free,
        casts = 0,
        hooks = 0,
        reel_requests = 0,
        catches = 0,
        failures = 0,
        timeouts = 0,
        last_overlay_at = 0,
    };
    update_fishing_overlay(bridge.fishing);
    add_event(-1, ('Agent fishing bot started: skill %.1f to %u, maximum %u casts.'):fmt(
        current_skill,
        target_skill,
        maximum_casts
    ));
    return fishing_status_snapshot();
end

local function append_u16(packet, value)
    value = math.floor(tonumber(value) or 0);
    packet[#packet + 1] = value % 0x100;
    packet[#packet + 1] = math.floor(value / 0x100) % 0x100;
end

local function append_u32(packet, value)
    value = math.floor(tonumber(value) or 0);
    for shift = 0, 3 do
        packet[#packet + 1] = math.floor(value / (0x100 ^ shift)) % 0x100;
    end
end

local function read_u32_le(data, offset)
    -- Packet offsets are zero-based in the protocol documentation, while
    -- Lua string indexes are one-based.  Decode explicitly so the fishing
    -- token is independent of the host `struct` module's native-long rules.
    local b1, b2, b3, b4 = data:byte(offset + 1, offset + 4);
    if b4 == nil then return 0; end
    return b1 + (b2 * 0x100) + (b3 * 0x10000) + (b4 * 0x1000000);
end

local function send_fishing_reel_packet(special)
    local memory = AshitaCore:GetMemoryManager();
    local party = memory:GetParty();
    local entities = memory:GetEntity();
    local player_index = tonumber(party:GetMemberTargetIndex(0)) or 0;
    local server_id = player_index > 0 and tonumber(entities:GetServerId(player_index)) or 0;
    if (server_id <= 0 or player_index <= 0) then
        return false;
    end
    -- Fixed normal-client 0x110 RequestEndMiniGame packet. Stamina zero asks
    -- LandSandBoat to run its ordinary ReelCheck; the server still owns catch,
    -- bait, rod-break, inventory, and fishing skill-up outcomes.
    local packet = { 0x10, 0x15, 0x00, 0x00 };
    append_u32(packet, server_id);
    append_u32(packet, 0);
    append_u16(packet, player_index);
    packet[#packet + 1] = 3;
    packet[#packet + 1] = 0;
    append_u32(packet, special);
    AshitaCore:GetPacketManager():AddOutgoingPacket(0x110, packet);
    return true;
end

local function send_fishing_start_packet()
    local memory = AshitaCore:GetMemoryManager();
    local party = memory:GetParty();
    local entities = memory:GetEntity();
    local player_index = tonumber(party:GetMemberTargetIndex(0)) or 0;
    local server_id = player_index > 0 and tonumber(entities:GetServerId(player_index)) or 0;
    if (server_id <= 0 or player_index <= 0) then
        return false;
    end
    -- Normal 0x01A Fish action. LandSandBoat's StartFishing initializes the
    -- cast token, hook delay, fatigue timer, equipment checks, and animation.
    local packet = { 0x1A, 0x1C, 0x00, 0x00 };
    append_u32(packet, server_id);
    append_u16(packet, player_index);
    append_u16(packet, 0x0E);
    for _ = 1, 4 do append_u32(packet, 0); end
    AshitaCore:GetPacketManager():AddOutgoingPacket(0x01A, packet);
    return true;
end

local function send_fishing_hook_check_packet()
    local memory = AshitaCore:GetMemoryManager();
    local party = memory:GetParty();
    local entities = memory:GetEntity();
    local player_index = tonumber(party:GetMemberTargetIndex(0)) or 0;
    local server_id = player_index > 0 and tonumber(entities:GetServerId(player_index)) or 0;
    if (server_id <= 0 or player_index <= 0) then
        return false;
    end
    -- Fixed normal-client 0x110 RequestCheckHook packet. Sending the ordinary
    -- fishing request directly avoids the client's camera/collision-dependent
    -- `/fish` pre-check while preserving every LandSandBoat server check and
    -- outcome, including zone catches, bait loss, rod breakage, and skill-ups.
    local packet = { 0x10, 0x15, 0x00, 0x00 };
    append_u32(packet, server_id);
    append_u32(packet, 0);
    append_u16(packet, player_index);
    packet[#packet + 1] = 2;
    packet[#packet + 1] = 0;
    append_u32(packet, 0);
    AshitaCore:GetPacketManager():AddOutgoingPacket(0x110, packet);
    return true;
end

local function send_fishing_release_packet()
    local memory = AshitaCore:GetMemoryManager();
    local party = memory:GetParty();
    local entities = memory:GetEntity();
    local player_index = tonumber(party:GetMemberTargetIndex(0)) or 0;
    local server_id = player_index > 0 and tonumber(entities:GetServerId(player_index)) or 0;
    if (server_id <= 0 or player_index <= 0) then
        return false;
    end
    local packet = { 0x10, 0x15, 0x00, 0x00 };
    append_u32(packet, server_id);
    append_u32(packet, 0);
    append_u16(packet, player_index);
    packet[#packet + 1] = 4;
    packet[#packet + 1] = 0;
    append_u32(packet, 0);
    AshitaCore:GetPacketManager():AddOutgoingPacket(0x110, packet);
    return true;
end

local function monitor_fishing_bot()
    local bot = bridge.fishing;
    if (bot == nil or not bot.active) then return; end
    local now = socket.gettime();
    local memory = AshitaCore:GetMemoryManager();
    local player = memory:GetPlayer();
    local inventory = memory:GetInventory();
    if (not bridge.control_enabled) then stop_fishing_bot('control_disabled'); return; end
    if (player:GetLoginStatus() ~= 2) then stop_fishing_bot('disconnect'); return; end
    if (player:GetIsZoning() ~= 0) then stop_fishing_bot('zoning'); return; end
    if (now - bot.started_at >= bot.maximum_seconds) then stop_fishing_bot('time_limit'); return; end
    if (fishing_skill_snapshot().skill >= bot.target_skill) then stop_fishing_bot('target_skill'); return; end
    local capacity = tonumber(inventory:GetContainerCountMax(0)) or 0;
    local count = tonumber(inventory:GetContainerCount(0)) or 0;
    if (capacity - count < bot.minimum_free_inventory_slots) then
        stop_fishing_bot('inventory_pressure'); return;
    end
    -- Let the current hook/reel/release sequence finish before inspecting
    -- equipment. If the active bait stack empties (or a spare rod exists),
    -- re-equip the exact allowlisted item during cooldown instead of stopping
    -- while an identical stack is still available in main inventory.
    if (bot.phase == 'cooldown') then
        local rod_ready = ensure_fishing_item_equipped(
            bot,
            inventory,
            2,
            17391,
            '/equip range "Willow Fish. Rod"',
            'Willow Fishing Rod',
            now
        );
        if rod_ready == false then stop_fishing_bot('missing_rod'); return; end
        if rod_ready == nil then return; end

        local bait_ready = ensure_fishing_item_equipped(
            bot,
            inventory,
            3,
            bot.bait_item_id,
            bot.bait_command,
            bot.bait_name,
            now
        );
        if bait_ready == false then stop_fishing_bot('missing_bait'); return; end
        if bait_ready == nil then return; end
    end

    if (now - bot.last_overlay_at >= 2.0) then
        update_fishing_overlay(bot);
        bot.last_overlay_at = now;
    end

    if (bot.phase == 'hooked' and now >= bot.next_action_at) then
        if (send_fishing_reel_packet(bot.pending_special)) then
            bot.reel_requests = bot.reel_requests + 1;
            bot.phase = 'resolving';
            bot.phase_deadline = now + 5.0;
            add_event(-1, ('Agent fishing reel request %u queued.'):fmt(bot.reel_requests));
        else
            stop_fishing_bot('player_identity_unavailable');
        end
        return;
    end
    if (bot.phase == 'starting' and now >= bot.next_action_at) then
        if (not send_fishing_hook_check_packet()) then
            stop_fishing_bot('player_identity_unavailable');
            return;
        end
        bot.phase = 'queued';
        bot.phase_deadline = now + 8.0;
        add_event(-1, ('Agent fishing cast %u hook check queued.'):fmt(bot.casts));
        return;
    end
    if (bot.phase == 'queued' and now >= bot.phase_deadline) then
        bot.timeouts = bot.timeouts + 1;
        send_fishing_release_packet();
        bot.phase = 'cooldown';
        bot.next_action_at = now + 6.0;
        return;
    end
    if (bot.phase == 'resolving' and now >= bot.phase_deadline) then
        send_fishing_release_packet();
        bot.phase = 'cooldown';
        bot.next_action_at = now + 6.0;
        return;
    end
    if (bot.phase == 'cooldown' and now >= bot.next_action_at) then
        if (bot.casts >= bot.maximum_casts) then stop_fishing_bot('cast_limit'); return; end
        local party = memory:GetParty();
        local entities = memory:GetEntity();
        local player_index = party:GetMemberTargetIndex(0);
        if (memory:GetTarget():GetIsMenuOpen() ~= 0 or player_index <= 0 or entities:GetStatus(player_index) ~= 0) then
            bot.next_action_at = now + 2.0;
            return;
        end
        if (not send_fishing_start_packet()) then
            stop_fishing_bot('player_identity_unavailable');
            return;
        end
        bot.casts = bot.casts + 1;
        bot.phase = 'starting';
        -- LandSandBoat's ordinary hook delay is 7-13 Vana'diel seconds; a
        -- fixed 13-second real-time wait safely clears the server threshold.
        bot.next_action_at = now + 13.0;
        add_event(-1, ('Agent fishing cast %u started.'):fmt(bot.casts));
    end
end

local function find_target(params)
    local memory = AshitaCore:GetMemoryManager();
    local entities = memory:GetEntity();
    local target = memory:GetTarget();
    local entity_map_size = entities:GetEntityMapSize();
    local requested_id = tonumber(params.server_id);
    local requested_name = type(params.name) == 'string' and params.name:lower() or nil;
    local max_distance = math.clamp(tonumber(params.max_distance) or 30, 1, 50);

    for index = 0, entity_map_size - 1 do
        local server_id = entities:GetServerId(index);
        if (server_id > 0 and entities:GetDistance(index) <= max_distance * max_distance) then
            local name = entities:GetName(index) or '';
            local matches = false;
            if (requested_id ~= nil) then
                -- An explicit server ID must disambiguate duplicate entity names.
                matches = server_id == requested_id;
            elseif (requested_name ~= nil) then
                matches = name:lower() == requested_name;
            end
            if (matches) then
                target:SetTarget(index, true);
                local snapshot = entity_snapshot(index, entities);
                add_event(-1, ('Agent target selected: %s (%u).'):fmt(
                    snapshot.name,
                    snapshot.server_id
                ));
                return snapshot;
            end
        end
    end

    error('No matching entity was found within the requested distance.');
end

local function clear_target()
    require_control_enabled();
    stop_movement('target_clear');
    local target = AshitaCore:GetMemoryManager():GetTarget();
    target:SetTarget(0, true);
    local target_index, target_slot = current_target(target);
    add_event(-1, 'Agent target lock cleared.');
    return
    {
        cleared = target_index == 0,
        target_index = target_index,
        target_slot = target_slot,
        subtarget_active = target:GetIsSubTargetActive() ~= 0,
        control = control_snapshot(),
    };
end

local function set_heading(params)
    require_control_enabled();
    stop_movement('heading_change');

    local heading = tonumber(params.heading);
    if (heading == nil or heading ~= heading or heading < -math.pi or heading > math.pi) then
        error('heading must be a finite number from -pi through pi.');
    end

    local memory = AshitaCore:GetMemoryManager();
    local player = memory:GetPlayer();
    local target = memory:GetTarget();
    if (player:GetLoginStatus() ~= 2) then
        error('Cannot set heading until a character is logged in.');
    end
    if (target:GetIsMenuOpen() ~= 0) then
        error('Cannot set heading while an in-game menu or dialogue is open.');
    end

    local party = memory:GetParty();
    local entities = memory:GetEntity();
    local player_index = party:GetMemberTargetIndex(0);
    if (player_index <= 0 or entities:GetServerId(player_index) == 0) then
        error('Could not resolve the local player entity.');
    end

    target:SetTarget(0, true);
    bridge.heading_hold = { heading = heading };
    entities:SetLocalPositionYaw(player_index, heading);
    entities:SetHeading(player_index, heading);
    add_event(-1, ('Agent heading set to %.4f radians.'):fmt(heading));
    return
    {
        heading = entities:GetHeading(player_index),
        local_position_yaw = entities:GetLocalPositionYaw(player_index),
        requested_heading = heading,
        player = entity_snapshot(player_index, entities),
        control = control_snapshot(),
    };
end

local function apply_heading_hold()
    local hold = bridge.heading_hold;
    if (hold == nil) then
        return;
    end

    local memory = AshitaCore:GetMemoryManager();
    local player = memory:GetPlayer();
    local target = memory:GetTarget();
    if (not bridge.control_enabled or player:GetLoginStatus() ~= 2) then
        stop_heading_hold('control_disabled_or_logged_out');
        return;
    end
    if (target:GetIsMenuOpen() ~= 0) then
        stop_heading_hold('menu_open');
        return;
    end

    local party = memory:GetParty();
    local entities = memory:GetEntity();
    local player_index = party:GetMemberTargetIndex(0);
    if (player_index <= 0 or entities:GetServerId(player_index) == 0) then
        stop_heading_hold('player_unavailable');
        return;
    end

    entities:SetLocalPositionYaw(player_index, hold.heading);
    entities:SetHeading(player_index, hold.heading);
end

local function start_confirm_pulse(params)
    require_control_enabled();

    local memory = AshitaCore:GetMemoryManager();
    local player = memory:GetPlayer();
    local target = memory:GetTarget();
    if (player:GetLoginStatus() ~= 2) then
        error('Cannot inject confirm input until a character is logged in.');
    end
    if (bridge.input_pulse ~= nil) then
        error('A confirm input pulse is already active.');
    end

    local mode = type(params.mode) == 'string' and params.mode:lower() or 'target';
    local entity = nil;
    if (mode == 'target') then
        params.max_distance = math.clamp(tonumber(params.max_distance) or 6, 1, 6);
        entity = find_target(params);
        if (entity.entity_type ~= 1 and entity.entity_type ~= 2 and entity.entity_type ~= 3) then
            error('The requested interaction target is not an NPC or world object.');
        end
        bridge.merchant_context_server_id = entity.server_id;
        bridge.merchant_catalog = {};
    elseif (mode == 'confirm') then
        error('Confirm mode requires the host MCP input adapter.');
    else
        error('Interaction mode must be target or confirm.');
    end

    stop_movement('interaction');
    bridge.input_pulse =
    {
        key = 0x1C,
        action = 'confirm',
        mode = mode,
        down_frames = 2,
        deadline = socket.gettime() + 0.08,
        release_frames = 2,
        requested_at = socket.gettime(),
    };
    add_event(-1, ('Agent confirm pulse queued (%s).'):fmt(mode));
    return
    {
        queued = true,
        mode = mode,
        entity = entity,
        menu_open = target:GetIsMenuOpen() ~= 0,
        control = control_snapshot(),
    };
end

local function start_input_pulse(params)
    require_control_enabled();
    stop_movement('directional_input');

    local memory = AshitaCore:GetMemoryManager();
    local player = memory:GetPlayer();
    local target = memory:GetTarget();
    if (player:GetLoginStatus() ~= 2) then
        error('Cannot inject directional input until a character is logged in.');
    end
    if (target:GetIsMenuOpen() ~= 0) then
        error('Cannot inject directional input while an in-game menu or dialogue is open.');
    end
    if (bridge.input_pulse ~= nil) then
        error('An input pulse is already active.');
    end

    local action = type(params.action) == 'string' and params.action:lower() or '';
    local key = allowed_input_actions[action];
    if (key == nil) then
        error('Directional input action is outside the AgentBridge allowlist.');
    end
    local duration_ms = math.floor(tonumber(params.duration_ms) or 250);
    if (duration_ms < 50 or duration_ms > 1000) then
        error('duration_ms must be between 50 and 1000.');
    end

    target:SetTarget(0, true);
    local now = socket.gettime();
    bridge.input_pulse =
    {
        key = key,
        action = action,
        down_frames = 2,
        deadline = now + (duration_ms / 1000),
        release_frames = 2,
        requested_at = now,
    };
    add_event(-1, ('Agent %s pulse queued for %u ms.'):fmt(action, duration_ms));
    return
    {
        queued = true,
        action = action,
        key = key,
        duration_ms = duration_ms,
        input_source = 'agentbridge_directinput',
        control = control_snapshot(),
    };
end

local function start_menu_pulse(params)
    require_control_enabled();
    stop_movement('menu_input');

    local memory = AshitaCore:GetMemoryManager();
    local player = memory:GetPlayer();
    local target = memory:GetTarget();
    if (player:GetLoginStatus() ~= 2) then
        error('Cannot inject menu input until a character is logged in.');
    end
    if (bridge.input_pulse ~= nil) then
        error('An input pulse is already active.');
    end

    local action = type(params.action) == 'string' and params.action:lower() or '';
    local key = allowed_menu_actions[action];
    if (key == nil) then
        error('Menu input action is outside the AgentBridge allowlist.');
    end

    local menu_open = target:GetIsMenuOpen() ~= 0;
    local requires_closed_menu =
        action == 'open_main_menu' or
        action == 'show_interface' or
        modified_menu_actions[action] == true;
    if (requires_closed_menu and menu_open) then
        error('Opening a shortcut menu or showing the interface requires all menus to be closed.');
    end
    if (not requires_closed_menu and not menu_open) then
        error('Confirm, cancel, directional input, and the context menu require an open menu or dialogue.');
    end
    local interface_visibility = interface_visibility_snapshot();
    if (action == 'show_interface') then
        if (not interface_visibility.observable) then
            error('Interface visibility is unavailable; refusing a blind Scroll Lock toggle.');
        end
        if (not interface_visibility.hidden) then
            error('The FFXI interface is already visible.');
        end
    end

    local now = socket.gettime();
    bridge.input_pulse =
    {
        key = key,
        modifier_keys = modified_menu_actions[action] and { 0x1D } or nil,
        action = 'menu ' .. action,
        down_frames = 2,
        deadline = now + 0.08,
        release_frames = 2,
        requested_at = now,
    };
    add_event(-1, ('Agent menu %s pulse queued.'):fmt(action));
    return
    {
        queued = true,
        action = action,
        key = key,
        modifier_keys = bridge.input_pulse.modifier_keys,
        input_source = 'agentbridge_directinput',
        menu_open = menu_open,
        interface_visibility = interface_visibility,
        control = control_snapshot(),
    };
end

local function start_movement(params)
    require_control_enabled();

    local timeout_seconds = math.clamp(tonumber(params.timeout_seconds) or 10, 1, 20);
    local stuck_seconds = math.clamp(tonumber(params.stuck_seconds) or 3, 1, 8);
    local stop_distance = math.clamp(tonumber(params.stop_distance) or 3, 1, 10);
    local max_start_distance = math.clamp(tonumber(params.max_start_distance) or 25, 2, 40);
    if (stop_distance >= max_start_distance) then
        error('stop_distance must be smaller than max_start_distance.');
    end

    params.max_distance = max_start_distance;
    local entity = find_target(params);
    if (entity.distance <= stop_distance) then
        stop_movement('already_within_stop_distance');
        return
        {
            started = false,
            reason = 'already_within_stop_distance',
            entity = entity,
            control = control_snapshot(),
        };
    end

    stop_movement('replaced');
    local now = socket.gettime();
    local auto_follow = AshitaCore:GetMemoryManager():GetAutoFollow();
    auto_follow:SetTargetIndex(entity.index);
    auto_follow:SetTargetServerId(entity.server_id);
    auto_follow:SetFollowTargetIndex(entity.index);
    auto_follow:SetFollowTargetServerId(entity.server_id);
    auto_follow:SetFollowDeltaX(0);
    auto_follow:SetFollowDeltaZ(0);
    auto_follow:SetFollowDeltaY(0);
    auto_follow:SetFollowDeltaW(1);
    auto_follow:SetIsAutoRunning(1);

    bridge.movement =
    {
        kind = 'entity',
        index = entity.index,
        server_id = entity.server_id,
        name = entity.name,
        started_at = now,
        deadline = now + timeout_seconds,
        stop_distance = stop_distance,
        stuck_seconds = stuck_seconds,
        best_distance = entity.distance,
        last_progress_at = now,
    };
    bridge.next_movement_check = now + 0.1;
    add_event(-1, ('Agent movement started toward %s (%u).'):fmt(entity.name, entity.server_id));
    return
    {
        started = true,
        entity = entity,
        control = control_snapshot(),
    };
end

local function player_position()
    local memory = AshitaCore:GetMemoryManager();
    local player_index = memory:GetParty():GetMemberTargetIndex(0);
    local entities = memory:GetEntity();
    if (player_index <= 0 or entities:GetServerId(player_index) == 0) then
        return nil;
    end
    return
        entities:GetLocalPositionX(player_index),
        entities:GetLocalPositionY(player_index),
        entities:GetLocalPositionZ(player_index);
end

local function drive_toward_position(x, y)
    local px, py = player_position();
    if (px == nil) then
        error('Player position is unavailable.');
    end

    local dx = x - px;
    local dy = y - py;
    local distance = math.sqrt((dx * dx) + (dy * dy));
    if (distance > 0.01) then
        dx = dx / distance;
        dy = dy / distance;
    end

    local auto_follow = AshitaCore:GetMemoryManager():GetAutoFollow();
    auto_follow:SetTargetIndex(0);
    auto_follow:SetTargetServerId(0);
    auto_follow:SetFollowTargetIndex(0);
    auto_follow:SetFollowTargetServerId(0);
    auto_follow:SetFollowDeltaX(dx);
    auto_follow:SetFollowDeltaZ(0);
    auto_follow:SetFollowDeltaY(dy);
    auto_follow:SetFollowDeltaW(1);
    auto_follow:SetIsAutoRunning(1);
    return distance;
end

local function start_position_movement(params)
    require_control_enabled();

    local target_x = tonumber(params.x);
    local target_y = tonumber(params.y);
    if (target_x == nil or target_y == nil or target_x ~= target_x or target_y ~= target_y) then
        error('x and y must be finite world coordinates.');
    end
    if (math.abs(target_x) > 10000 or math.abs(target_y) > 10000) then
        error('x and y are outside the supported world-coordinate range.');
    end

    local timeout_seconds = math.clamp(tonumber(params.timeout_seconds) or 15, 1, 60);
    local stuck_seconds = math.clamp(tonumber(params.stuck_seconds) or 3, 1, 8);
    local stop_distance = math.clamp(tonumber(params.stop_distance) or 1, 0.5, 5);
    local max_start_distance = math.clamp(tonumber(params.max_start_distance) or 60, 2, 100);
    local px, py, pz = player_position();
    if (px == nil) then
        error('Player position is unavailable.');
    end
    local dx = target_x - px;
    local dy = target_y - py;
    local distance = math.sqrt((dx * dx) + (dy * dy));
    if (distance > max_start_distance) then
        error('Position waypoint is beyond max_start_distance.');
    end
    if (distance <= stop_distance) then
        stop_movement('already_within_stop_distance');
        return
        {
            started = false,
            reason = 'already_within_stop_distance',
            target = { x = target_x, y = target_y, z = pz },
            distance = distance,
            control = control_snapshot(),
        };
    end

    stop_movement('replaced');
    local now = socket.gettime();
    drive_toward_position(target_x, target_y);
    bridge.movement =
    {
        kind = 'position',
        target_x = target_x,
        target_y = target_y,
        started_at = now,
        deadline = now + timeout_seconds,
        stop_distance = stop_distance,
        stuck_seconds = stuck_seconds,
        best_distance = distance,
        last_progress_at = now,
    };
    bridge.next_movement_check = now + 0.1;
    add_event(-1, ('Agent movement started toward waypoint (%.2f, %.2f).'):fmt(target_x, target_y));
    return
    {
        started = true,
        target = { x = target_x, y = target_y, z = pz },
        distance = distance,
        control = control_snapshot(),
    };
end

local function service_teleport(params)
    require_control_enabled();

    local memory = AshitaCore:GetMemoryManager();
    local player = memory:GetPlayer();
    local target = memory:GetTarget();
    if (player:GetLoginStatus() ~= 2) then
        error('Service teleport requires a logged-in private-server character.');
    end
    if (target:GetIsMenuOpen() ~= 0) then
        error('Service teleport requires all in-game menus and dialogue to be closed.');
    end

    local party = memory:GetParty();
    local entities = memory:GetEntity();
    local player_index = party:GetMemberTargetIndex(0);
    local reason = type(params.reason) == 'string' and params.reason:lower() or '';
    local requested_zone_id = tonumber(params.zone_id);
    local player_status = player_index > 0 and entities:GetStatus(player_index) or -1;
    local mounted_quest_navigation =
        player_status == 85 and
        reason == 'quest_npc' and
        requested_zone_id == party:GetMemberZone(0);
    if (
        player_index <= 0 or
        entities:GetServerId(player_index) == 0 or
        (player_status ~= 0 and not mounted_quest_navigation)
    ) then
        error('Service teleport requires the character to be idle.');
    end
    if (params.confirmation ~= 'TELEPORT PRIVATE SERVER CHARACTER') then
        error('Service teleport requires the exact confirmation phrase.');
    end

    if (not allowed_teleport_reasons[reason]) then
        error('Service teleport reason is not allowlisted.');
    end

    local x = tonumber(params.x);
    local horizontal_y = tonumber(params.y);
    local elevation = tonumber(params.z);
    local zone_id = requested_zone_id;
    if (
        x == nil or horizontal_y == nil or elevation == nil or zone_id == nil or
        x ~= x or horizontal_y ~= horizontal_y or elevation ~= elevation or zone_id ~= zone_id or
        math.abs(x) > 10000 or math.abs(horizontal_y) > 10000 or math.abs(elevation) > 10000 or
        zone_id < 0 or zone_id > 298 or zone_id ~= math.floor(zone_id)
    ) then
        error('Service teleport coordinates or zone are invalid.');
    end

    stop_movement('service_teleport');
    stop_input_pulse('service_teleport');
    stop_heading_hold('service_teleport');
    target:SetTarget(0, true);

    -- LandSandBoat !pos uses x, elevation, horizontal-y, zone while
    -- AgentBridge observations expose x/y as the horizontal plane and z as
    -- elevation.
    local current_zone_id = party:GetMemberZone(0);
    local same_zone = current_zone_id == zone_id;
    local command;
    if (same_zone) then
        command = ('!pos %.3f %.3f %.3f'):fmt(
            x,
            elevation,
            horizontal_y
        );
    else
        command = ('!pos %.3f %.3f %.3f %u'):fmt(
            x,
            elevation,
            horizontal_y,
            zone_id
        );
    end
    if (mounted_quest_navigation) then
        -- While mounted, FFXI downgrades QueueCommand('!pos ...') to ordinary
        -- /say text. Send the same authenticated client chat packet directly
        -- so LandSandBoat's normal GM command handler receives it. Outgoing
        -- 0x0B5 is: four-byte header, kind, padding byte, then the message.
        local packet_size = math.ceil((6 + #command + 1) / 4) * 4;
        -- FFXI's packet header stores size in two-byte words.
        local packet = { 0xB5, packet_size / 2, 0x00, 0x00, 0x00, 0x00 };
        for index = 1, #command do
            packet[#packet + 1] = command:byte(index);
        end
        while #packet < packet_size do
            packet[#packet + 1] = 0x00;
        end
        AshitaCore:GetPacketManager():AddOutgoingPacket(0x0B5, packet);
    else
        AshitaCore:GetChatManager():QueueCommand(1, command);
    end
    add_event(
        -1,
        ('Agent private-server service teleport queued (%s, zone %u, %s).'):fmt(
            reason,
            zone_id,
            same_zone and 'same-zone' or 'cross-zone'
        )
    );
    return
    {
        queued = true,
        destination = { x = x, y = horizontal_y, z = elevation },
        zone_id = zone_id,
        same_zone = same_zone,
        reason = reason,
        private_server_only = true,
        control = control_snapshot(),
    };
end

local function private_server_bastok_mission(params)
    require_control_enabled();

    local memory = AshitaCore:GetMemoryManager();
    local player = memory:GetPlayer();
    local target = memory:GetTarget();
    if (player:GetLoginStatus() ~= 2) then
        error('Bastok mission command requires a logged-in private-server character.');
    end
    if (target:GetIsMenuOpen() ~= 0) then
        error('Bastok mission command requires all menus and dialogue to be closed.');
    end
    if (params.confirmation ~= 'ADVANCE PRIVATE SERVER BASTOK MISSION') then
        error('Bastok mission command requires the exact confirmation phrase.');
    end

    local party = memory:GetParty();
    local entities = memory:GetEntity();
    local player_index = party:GetMemberTargetIndex(0);
    if (
        player_index <= 0 or
        entities:GetServerId(player_index) == 0 or
        entities:GetStatus(player_index) ~= 0
    ) then
        error('Bastok mission command requires the character to be idle.');
    end

    local action = type(params.action) == 'string' and params.action:lower() or '';
    local command;
    local mission_id = tonumber(params.mission_id) or 0;
    if (action == 'status') then
        command = '!agentmission status';
        mission_id = 0;
    elseif (
        action == 'begin' and
        (mission_id == 10 or mission_id == 11 or mission_id == 12) and
        mission_id == math.floor(mission_id)
    ) then
        command = ('!agentmission begin %u'):fmt(mission_id);
    elseif (action == 'donate') then
        local quantity = tonumber(params.quantity) or 0;
        if (
            mission_id < 4096 or mission_id > 4103 or
            mission_id ~= math.floor(mission_id) or
            quantity < 1 or quantity > 99 or quantity ~= math.floor(quantity)
        ) then
            error('Bastok crystal donation is outside the allowlist.');
        end
        command = ('!agentmission donate %u %u'):fmt(mission_id, quantity);
    else
        error('Bastok mission command action or mission ID is not allowlisted.');
    end

    stop_movement('private_server_bastok_mission');
    stop_input_pulse('private_server_bastok_mission');
    stop_heading_hold('private_server_bastok_mission');
    target:SetTarget(0, true);
    AshitaCore:GetChatManager():QueueCommand(1, command);
    add_event(
        -1,
        ('Agent private-server Bastok mission command queued: %s%s.'):fmt(
            action,
            mission_id > 0 and (' ' .. tostring(mission_id)) or ''
        )
    );
    return
    {
        queued = true,
        action = action,
        mission_id = mission_id,
        quantity = action == 'donate' and tonumber(params.quantity) or 0,
        private_server_only = true,
        control = control_snapshot(),
    };
end

local function private_server_vendor_transaction(params)
    require_control_enabled();

    local memory = AshitaCore:GetMemoryManager();
    local player = memory:GetPlayer();
    local target = memory:GetTarget();
    if (player:GetLoginStatus() ~= 2) then
        error('Private-server vendor transaction requires a logged-in character.');
    end
    if (target:GetIsMenuOpen() ~= 0) then
        error('Private-server vendor transaction requires all menus and dialogue to be closed.');
    end
    if (params.confirmation ~= 'TRANSACT WITH NEARBY PRIVATE SERVER VENDOR') then
        error('Private-server vendor transaction requires the exact confirmation phrase.');
    end

    local party = memory:GetParty();
    local entities = memory:GetEntity();
    local player_index = party:GetMemberTargetIndex(0);
    if (
        player_index <= 0 or
        entities:GetServerId(player_index) == 0 or
        entities:GetStatus(player_index) ~= 0
    ) then
        error('Private-server vendor transaction requires the character to be idle.');
    end

    local action = type(params.action) == 'string' and params.action:lower() or '';
    local item_id = tonumber(params.item_id) or 0;
    local quantity = tonumber(params.quantity) or 0;
    local allowed_items =
    {
        [14326] = true, -- Garish slacks
        [14425] = true, -- Garish tunic
        [14857] = true, -- Garish mitts
        [15164] = true, -- Garish crown
        [15314] = true, -- Garish pumps
        [16545] = true, -- Broadsword
        [16536] = true, -- Iron Sword
        [12385] = true, -- Acheron Shield
        [8711] = true,  -- Copper Voucher
        [17391] = true, -- Willow Fishing Rod
        [17396] = true, -- Little Worm
        [574] = true,   -- Fruit Seeds
        [894] = true,   -- Beetle Jaw
        [2016] = true,  -- Loam
        [4508] = true,  -- Royal Jelly
        [90] = true,    -- Rusty Bucket
        [4401] = true,  -- Moat Carp
        [4426] = true,  -- Tricolored Carp
        [4427] = true,  -- Gold Carp
        [4472] = true,  -- Crayfish
        [13454] = true, -- Copper Ring
        [14117] = true, -- Rusty Leggings
        [14242] = true, -- Rusty Subligar
    };
    local purchasable_items =
    {
        [14326] = true,
        [14425] = true,
        [14857] = true,
        [15164] = true,
        [15314] = true,
        [16545] = true,
        [16536] = true,
        [12385] = true,
        [17391] = true,
        [17396] = true,
    };
    if (
        (action ~= 'status' and action ~= 'buy' and action ~= 'sell' and action ~= 'voucher') or
        not allowed_items[item_id] or
        quantity < 1 or
        quantity > (item_id == 17396 and 99 or
            ((item_id == 574 or item_id == 894 or item_id == 2016 or item_id == 4508 or
                item_id == 4401 or item_id == 4426 or item_id == 4427 or item_id == 4472) and 12 or 4)) or
        quantity ~= math.floor(quantity)
    ) then
        error('Private-server vendor transaction is outside the exact allowlist.');
    end
    local stackable_sale = item_id == 574 or item_id == 894 or item_id == 2016 or item_id == 4508 or
        item_id == 4401 or item_id == 4426 or item_id == 4427 or item_id == 4472;
    if (action == 'sell' and not stackable_sale and quantity ~= 1) then
        error('Private-server non-stackable resale requires quantity=1.');
    end
    if (action == 'voucher' and (item_id ~= 8711 or quantity ~= 1)) then
        error('Private-server voucher exchange requires Copper Voucher 8711 and quantity=1.');
    end
    if action == 'buy' and not purchasable_items[item_id] then
        error('Private-server purchase requires an allowlisted item.');
    end
    local sale_item = item_id == 90 or stackable_sale or item_id == 12385 or
        item_id == 13454 or item_id == 14117 or item_id == 14242;
    if (action == 'sell' and not sale_item) then
        error('Private-server resale requires an allowlisted item with a normal NPC value.');
    end

    stop_movement('private_server_vendor_transaction');
    stop_input_pulse('private_server_vendor_transaction');
    stop_heading_hold('private_server_vendor_transaction');
    target:SetTarget(0, true);
    AshitaCore:GetChatManager():QueueCommand(
        1,
        ('!agentshop %s %u %u'):fmt(action, item_id, quantity)
    );
    add_event(
        -1,
        ('Agent private-server vendor transaction queued: %s item=%u quantity=%u.'):fmt(
            action,
            item_id,
            quantity
        )
    );
    return
    {
        queued = true,
        action = action,
        item_id = item_id,
        quantity = quantity,
        private_server_only = true,
        proximity_enforced_by_server = true,
        control = control_snapshot(),
    };
end

local function private_server_nm_reposition(params)
    require_control_enabled();

    local memory = AshitaCore:GetMemoryManager();
    local player = memory:GetPlayer();
    local party = memory:GetParty();
    local target = memory:GetTarget();
    local entities = memory:GetEntity();
    if (player:GetLoginStatus() ~= 2) then
        error('Private-server NM reposition requires a logged-in character.');
    end
    if (target:GetIsMenuOpen() ~= 0) then
        error('Private-server NM reposition requires all menus and dialogue to be closed.');
    end
    if (params.confirmation ~= 'REPOSITION NEARBY PRIVATE SERVER NM') then
        error('Private-server NM reposition requires the exact confirmation phrase.');
    end
    if (party:GetMemberZone(0) ~= 198) then
        error('Private-server NM reposition is limited to Maze of Shakhrami zone 198.');
    end

    local player_index = party:GetMemberTargetIndex(0);
    if (
        player_index <= 0 or
        entities:GetServerId(player_index) == 0 or
        entities:GetStatus(player_index) ~= 0
    ) then
        error('Private-server NM reposition requires the character to be idle.');
    end

    local mob_id = tonumber(params.mob_id) or 0;
    local allowed_names =
    {
        [17588674] = 'Argus',
        [17588685] = 'Leech King',
    };
    local expected_name = allowed_names[mob_id];
    if (expected_name == nil or mob_id ~= math.floor(mob_id)) then
        error('Private-server NM reposition is outside the exact mob allowlist.');
    end

    local found = nil;
    local entity_map_size = entities:GetEntityMapSize();
    for index = 0, entity_map_size - 1 do
        if (entities:GetServerId(index) == mob_id) then
            found = entity_snapshot(index, entities);
            break;
        end
    end
    if (
        found == nil or found.name ~= expected_name or
        found.hp_percent <= 0 or found.distance > 10
    ) then
        error('Private-server NM reposition requires the exact live NM within ten yalms.');
    end

    stop_movement('private_server_nm_reposition');
    stop_input_pulse('private_server_nm_reposition');
    stop_heading_hold('private_server_nm_reposition');
    target:SetTarget(0, true);
    AshitaCore:GetChatManager():QueueCommand(1, ('!agentnmhere %u'):fmt(mob_id));
    add_event(-1, ('Agent private-server NM reposition queued: %s (%u).'):fmt(
        expected_name,
        mob_id
    ));
    return
    {
        queued = true,
        name = expected_name,
        mob_id = mob_id,
        distance = found.distance,
        private_server_only = true,
        naturally_spawned_required_by_server = true,
        proximity_enforced_by_server = true,
        control = control_snapshot(),
    };
end

local function private_server_rdm30_gear(params)
    require_control_enabled();

    local memory = AshitaCore:GetMemoryManager();
    local player = memory:GetPlayer();
    local target = memory:GetTarget();
    if player:GetLoginStatus() ~= 2 then
        error('RDM30 gear transaction requires a logged-in private-server character.');
    end
    if target:GetIsMenuOpen() ~= 0 then
        error('RDM30 gear transaction requires all menus and dialogue to be closed.');
    end
    if params.confirmation ~= 'APPLY PRIVATE SERVER RDM30 GEAR STEP' then
        error('RDM30 gear transaction requires the exact confirmation phrase.');
    end

    local party = memory:GetParty();
    local entities = memory:GetEntity();
    local player_index = party:GetMemberTargetIndex(0);
    if
        player_index <= 0 or
        entities:GetServerId(player_index) == 0 or
        entities:GetStatus(player_index) ~= 0
    then
        error('RDM30 gear transaction requires the character to be idle.');
    end

    -- Queue exactly one fixed step per request. Ashita only reliably submits
    -- one GM command per frame, so the host verifies each item before sending
    -- the next step.
    local commands =
    {
        charge = '!delcurrency spark_of_eminence 1077',
        adjust = '!delcurrency spark_of_eminence 48',
        remove_seers_crown = '!delitem 15163',
        remove_seers_tunic = '!delitem 14424',
        remove_seers_mitts = '!delitem 14856',
        remove_seers_slacks = '!delitem 14325',
        remove_seers_pumps = '!delitem 15313',
        crown = '!additem 15164 1',
        tunic = '!additem 14425 1',
        mitts = '!additem 14857 1',
        slacks = '!additem 14326 1',
        pumps = '!additem 15314 1',
        broadsword = '!additem 16545 1',
    };
    local step = type(params.step) == 'string' and params.step:lower() or '';
    local command = commands[step];
    if command == nil then
        error('RDM30 gear transaction step is outside the exact allowlist.');
    end
    stop_movement('private_server_rdm30_gear');
    stop_input_pulse('private_server_rdm30_gear');
    stop_heading_hold('private_server_rdm30_gear');
    target:SetTarget(0, true);
    AshitaCore:GetChatManager():QueueCommand(1, command);
    add_event(-1, ('Agent queued exact RDM30 gear step: %s.'):fmt(step));
    return
    {
        queued = true,
        step = step,
        private_server_only = true,
        exact_checkpoint = true,
        control = control_snapshot(),
    };
end

local function private_server_rdm_spell(params)
    require_control_enabled();

    local memory = AshitaCore:GetMemoryManager();
    local player = memory:GetPlayer();
    local target = memory:GetTarget();
    if player:GetLoginStatus() ~= 2 then
        error('RDM spell transaction requires a logged-in private-server character.');
    end
    if target:GetIsMenuOpen() ~= 0 then
        error('RDM spell transaction requires all menus and dialogue to be closed.');
    end
    if params.confirmation ~= 'BUY PRIVATE SERVER RDM SPELL' then
        error('RDM spell transaction requires the exact confirmation phrase.');
    end

    local party = memory:GetParty();
    local entities = memory:GetEntity();
    local player_index = party:GetMemberTargetIndex(0);
    if
        player_index <= 0 or
        entities:GetServerId(player_index) == 0 or
        entities:GetStatus(player_index) ~= 0
    then
        error('RDM spell transaction requires the character to be idle.');
    end

    local commands =
    {
        dia_ii = '!agentspell buy 24',
        enthunder = '!agentspell buy 104',
    };
    local spell = type(params.spell) == 'string' and params.spell:lower() or '';
    local command = commands[spell];
    if command == nil then
        error('RDM spell transaction is outside the exact allowlist.');
    end

    stop_movement('private_server_rdm_spell');
    stop_input_pulse('private_server_rdm_spell');
    stop_heading_hold('private_server_rdm_spell');
    target:SetTarget(0, true);
    AshitaCore:GetChatManager():QueueCommand(1, command);
    add_event(-1, ('Agent queued exact RDM spell purchase: %s.'):fmt(spell));
    return
    {
        queued = true,
        spell = spell,
        private_server_only = true,
        proximity_enforced_by_server = true,
        normal_vendor_cost = true,
        control = control_snapshot(),
    };
end

local function private_server_rdm_spell_grant(params)
    require_control_enabled();

    local memory = AshitaCore:GetMemoryManager();
    local player = memory:GetPlayer();
    local target = memory:GetTarget();
    if player:GetLoginStatus() ~= 2 then
        error('RDM utility spell grant requires a logged-in private-server character.');
    end
    if target:GetIsMenuOpen() ~= 0 then
        error('RDM utility spell grant requires all menus and dialogue to be closed.');
    end
    if params.confirmation ~= 'GRANT PRIVATE SERVER RDM SPELL' then
        error('RDM utility spell grant requires the exact confirmation phrase.');
    end

    local party = memory:GetParty();
    local entities = memory:GetEntity();
    local player_index = party:GetMemberTargetIndex(0);
    if
        player_index <= 0 or
        entities:GetServerId(player_index) == 0 or
        entities:GetStatus(player_index) ~= 0
    then
        error('RDM utility spell grant requires the character to be idle.');
    end

    local commands =
    {
        cure_ii = '!agentspell grant 2',
        cure_iii = '!agentspell grant 3',
        raise = '!agentspell grant 12',
        slow = '!agentspell grant 56',
        haste = '!agentspell grant 57',
        paralyze = '!agentspell grant 58',
        silence = '!agentspell grant 59',
        regen = '!agentspell grant 108',
        refresh = '!agentspell grant 109',
        gravity = '!agentspell grant 216',
        sleep = '!agentspell grant 253',
        sleep_ii = '!agentspell grant 259',
        dispel = '!agentspell grant 260',
    };
    local spell = type(params.spell) == 'string' and params.spell:lower() or '';
    local command = commands[spell];
    if command == nil then
        error('RDM utility spell grant is outside the exact allowlist.');
    end

    stop_movement('private_server_rdm_spell_grant');
    stop_input_pulse('private_server_rdm_spell_grant');
    stop_heading_hold('private_server_rdm_spell_grant');
    target:SetTarget(0, true);
    AshitaCore:GetChatManager():QueueCommand(1, command);
    add_event(-1, ('Agent queued exact RDM utility spell grant: %s.'):fmt(spell));
    return
    {
        queued = true,
        spell = spell,
        private_server_only = true,
        self_only = true,
        level_gate_enforced_by_server = true,
        arbitrary_spell_input = false,
        control = control_snapshot(),
    };
end

local function private_server_reload_agentspell(params)
    require_control_enabled();

    local memory = AshitaCore:GetMemoryManager();
    local player = memory:GetPlayer();
    local target = memory:GetTarget();
    if player:GetLoginStatus() ~= 2 then
        error('AgentSpell reload requires a logged-in private-server character.');
    end
    if target:GetIsMenuOpen() ~= 0 then
        error('AgentSpell reload requires all menus and dialogue to be closed.');
    end
    if params.confirmation ~= 'RELOAD PRIVATE SERVER AGENTSPELL' then
        error('AgentSpell reload requires the exact confirmation phrase.');
    end

    local party = memory:GetParty();
    local entities = memory:GetEntity();
    local player_index = party:GetMemberTargetIndex(0);
    if
        player_index <= 0 or
        entities:GetServerId(player_index) == 0 or
        entities:GetStatus(player_index) ~= 0
    then
        error('AgentSpell reload requires the character to be idle.');
    end

    stop_movement('private_server_reload_agentspell');
    stop_input_pulse('private_server_reload_agentspell');
    stop_heading_hold('private_server_reload_agentspell');
    target:SetTarget(0, true);
    AshitaCore:GetChatManager():QueueCommand(1, '!agentreload');
    add_event(-1, 'Agent queued exact AgentSpell module reload.');
    return
    {
        queued = true,
        private_server_only = true,
        exact_module = 'agentspell',
        arbitrary_module_input = false,
        control = control_snapshot(),
    };
end

local function cancel_new_adventurer_status(params)
    require_control_enabled();

    local memory = AshitaCore:GetMemoryManager();
    local player = memory:GetPlayer();
    local target = memory:GetTarget();
    if (player:GetLoginStatus() ~= 2) then
        error('Canceling New Adventurer status requires a logged-in private-server character.');
    end
    if (target:GetIsMenuOpen() ~= 0) then
        error('Canceling New Adventurer status requires all menus and dialogue to be closed.');
    end
    if (params.confirmation ~= 'CANCEL PRIVATE SERVER NEW ADVENTURER STATUS') then
        error('Canceling New Adventurer status requires the exact confirmation phrase.');
    end

    local party = memory:GetParty();
    local entities = memory:GetEntity();
    local player_index = party:GetMemberTargetIndex(0);
    if (
        player_index <= 0 or
        entities:GetServerId(player_index) == 0 or
        entities:GetStatus(player_index) ~= 0
    ) then
        error('Canceling New Adventurer status requires the character to be idle.');
    end

    stop_movement('cancel_new_adventurer_status');
    stop_input_pulse('cancel_new_adventurer_status');
    stop_heading_hold('cancel_new_adventurer_status');
    target:SetTarget(0, true);

    -- Normal FFXI outgoing config packet 0x0DC. The selected flag is bit 26,
    -- NewAdventurerOffFlg, and SetFlg=1 sets that off-flag. LandSandBoat also
    -- enforces that this setting can only transition from false to true.
    local packet =
    {
        0xDC, 0x0A, 0x00, 0x00,
        0x00, 0x00, 0x00, 0x04,
        0x00, 0x00, 0x00, 0x00,
        0x00, 0x00, 0x00, 0x00,
        0x01, 0x00, 0x00, 0x00,
    };
    AshitaCore:GetPacketManager():AddOutgoingPacket(0x0DC, packet);
    add_event(-1, 'Agent private-server New Adventurer cancellation queued.');
    return
    {
        queued = true,
        private_server_only = true,
        irreversible = true,
        packet_id = 0x0DC,
        normal_client_packet = true,
        control = control_snapshot(),
    };
end

local function monitor_movement()
    if (bridge.movement == nil) then
        return;
    end

    local now = socket.gettime();
    if (now < bridge.next_movement_check) then
        return;
    end
    bridge.next_movement_check = now + 0.1;

    local memory = AshitaCore:GetMemoryManager();
    if (memory:GetPlayer():GetLoginStatus() ~= 2) then
        stop_movement('not_logged_in');
        return;
    end

    local movement = bridge.movement;
    local distance;
    if (movement.kind == 'position') then
        local px, py = player_position();
        if (px == nil) then
            stop_movement('player_position_unavailable');
            return;
        end
        local dx = movement.target_x - px;
        local dy = movement.target_y - py;
        distance = math.sqrt((dx * dx) + (dy * dy));
    else
        local entities = memory:GetEntity();
        if (entities:GetServerId(movement.index) ~= movement.server_id) then
            stop_movement('target_lost');
            return;
        end
        distance = math.sqrt(math.max(0, entities:GetDistance(movement.index)));
    end
    if (distance <= movement.stop_distance) then
        stop_movement('arrived');
        return;
    end
    if (now >= movement.deadline) then
        stop_movement('timeout');
        return;
    end

    if (distance <= movement.best_distance - 0.5) then
        movement.best_distance = distance;
        movement.last_progress_at = now;
    elseif (now - movement.last_progress_at >= movement.stuck_seconds) then
        stop_movement('no_progress');
        return;
    end

    if (movement.kind == 'position') then
        drive_toward_position(movement.target_x, movement.target_y);
    end
    if (memory:GetAutoFollow():GetIsAutoRunning() == 0) then
        stop_movement('client_stopped');
    end
end

local function validate_command(command)
    if (type(command) ~= 'string') then
        error('Command must be a string.');
    end

    command = command:match('^%s*(.-)%s*$');
    if (#command == 0 or #command > 200) then
        error('Command must contain between 1 and 200 characters.');
    end
    local is_agent_quest_safety_command =
        command == '!agentquestsafety on' or
        command == '!agentquestsafety off' or
        command == '!agentquestsafety status';
    local is_agent_quest_marker_command = command == '!agentquestmarker coal1';
    if (command:find('[\r\n;|]') ~= nil or (command:sub(1, 1) == '!' and not is_agent_quest_safety_command and not is_agent_quest_marker_command)) then
        error('Command chaining, control characters, and GM commands are blocked.');
    end

    local verb = command:match('^(%S+)');
    if (verb == nil or allowed_commands[verb:lower()] ~= true) then
        error('Command is outside the AgentBridge gameplay allowlist.');
    end
    return command;
end

local function start_roe_objective(params)
    require_control_enabled();
    if (params.confirmation ~= 'START PRIVATE SERVER ROE OBJECTIVE') then
        error('Starting a RoE objective requires the exact private-server confirmation phrase.');
    end

    local memory = AshitaCore:GetMemoryManager();
    local player = memory:GetPlayer();
    local target = memory:GetTarget();
    if (player:GetLoginStatus() ~= 2) then
        error('Cannot start a RoE objective until a character is logged in.');
    end
    if (player:GetIsZoning() ~= 0) then
        error('Cannot start a RoE objective while zoning.');
    end
    if (target:GetIsMenuOpen() ~= 0) then
        error('Cannot start a RoE objective while an in-game menu or dialogue is open.');
    end

    local objective_id = tonumber(params.objective_id);
    if (
        objective_id == nil or objective_id ~= math.floor(objective_id) or
        objective_id < 1 or objective_id > 4095
    ) then
        error('RoE objective_id must be an integer from 1 through 4095.');
    end

    stop_movement('roe_objective');
    stop_heading_hold('roe_objective');
    local packet =
    {
        0x0C, 0x05, 0x00, 0x00,
        objective_id % 0x0100,
        math.floor(objective_id / 0x0100),
        0x00, 0x00,
    };
    AshitaCore:GetPacketManager():AddOutgoingPacket(0x10C, packet);
    add_event(-1, ('Agent requested RoE objective %d.'):fmt(objective_id));
    return
    {
        queued = true,
        objective_id = objective_id,
        packet_id = 0x10C,
        normal_client_packet = true,
    };
end

local function change_job(params)
    require_control_enabled();
    if (params.confirmation ~= 'CHANGE PRIVATE SERVER JOB') then
        error('Job change requires the exact private-server confirmation phrase.');
    end

    local memory = AshitaCore:GetMemoryManager();
    local player = memory:GetPlayer();
    local target = memory:GetTarget();
    local entities = memory:GetEntity();
    if (player:GetLoginStatus() ~= 2) then
        error('Job change requires a logged-in private-server character.');
    end
    if (player:GetIsZoning() ~= 0) then
        error('Job change is unavailable while zoning.');
    end
    if (target:GetIsMenuOpen() ~= 0) then
        error('Job change requires all in-game menus and dialogue to be closed.');
    end

    local slot = type(params.slot) == 'string' and params.slot:lower() or '';
    if (slot ~= 'main' and slot ~= 'sub') then
        error('Job change slot must be main or sub.');
    end
    local job_id = tonumber(params.job_id);
    if (
        job_id == nil or job_id ~= math.floor(job_id) or
        job_id < 1 or job_id > 22
    ) then
        error('Job change job_id must be an integer from 1 through 22.');
    end
    if (
        (slot == 'main' and tonumber(player:GetSubJob()) == job_id) or
        (slot == 'sub' and tonumber(player:GetMainJob()) == job_id)
    ) then
        error('The requested job conflicts with the other active job slot.');
    end

    local nearby_moogle = nil;
    for index = 0, entities:GetEntityMapSize() - 1 do
        local name = entities:GetName(index) or '';
        local distance_squared = math.max(0, entities:GetDistance(index));
        if (
            entities:GetServerId(index) > 0 and
            distance_squared <= 36 and
            job_change_npc_names[name] == true
        ) then
            nearby_moogle = entity_snapshot(index, entities);
            break;
        end
    end
    if (nearby_moogle == nil) then
        error('Job change requires a recognized Moogle within six yalms.');
    end

    stop_movement('job_change');
    stop_input_pulse('job_change');
    stop_heading_hold('job_change');
    target:SetTarget(0, true);

    -- Normal FFXI outgoing job-change packet 0x100. Offset 0x04 is the
    -- requested main job and 0x05 is the requested support job; zero leaves
    -- the other slot unchanged.
    local packet =
    {
        0x00, 0x05, 0x00, 0x00,
        slot == 'main' and job_id or 0x00,
        slot == 'sub' and job_id or 0x00,
        0x00, 0x00,
    };
    AshitaCore:GetPacketManager():AddOutgoingPacket(0x100, packet);
    add_event(
        -1,
        ('Agent requested %s job %u near %s.'):fmt(
            slot,
            job_id,
            nearby_moogle.name
        )
    );
    return
    {
        queued = true,
        slot = slot,
        job_id = job_id,
        moogle = nearby_moogle,
        packet_id = 0x100,
        normal_client_packet = true,
    };
end

local function move_inventory_item(params)
    require_control_enabled();

    local memory = AshitaCore:GetMemoryManager();
    local player = memory:GetPlayer();
    local target = memory:GetTarget();
    local inventory = memory:GetInventory();
    if (player:GetLoginStatus() ~= 2) then
        error('Item transfer requires a logged-in private-server character.');
    end
    if (player:GetIsZoning() ~= 0) then
        error('Item transfer is unavailable while zoning.');
    end
    if (target:GetIsMenuOpen() ~= 0) then
        error('Item transfer requires all in-game menus and dialogue to be closed.');
    end
    if (params.confirmation ~= 'MOVE PRIVATE SERVER INVENTORY ITEM') then
        error('Item transfer requires the exact private-server confirmation phrase.');
    end

    local allowed_containers =
    {
        [0] = true, -- Inventory
        [6] = true, -- Mog Sack
        [7] = true, -- Mog Case
        [8] = true, -- Mog Wardrobe
        [9] = true, -- Mog Safe 2
    };
    local source_container = tonumber(params.source_container);
    local destination_container = tonumber(params.destination_container);
    local source_slot = tonumber(params.source_slot);
    local item_id = tonumber(params.item_id);
    local quantity = tonumber(params.quantity);
    if (
        source_container == nil or source_container ~= math.floor(source_container) or
        destination_container == nil or destination_container ~= math.floor(destination_container) or
        not allowed_containers[source_container] or
        not allowed_containers[destination_container] or
        source_container == destination_container
    ) then
        error('Item transfer containers must be different allowlisted container IDs.');
    end
    if (
        source_slot == nil or source_slot ~= math.floor(source_slot) or
        source_slot < 1 or source_slot > 80
    ) then
        error('Item transfer source_slot must be an integer from 1 through 80.');
    end
    if (
        item_id == nil or item_id ~= math.floor(item_id) or
        item_id < 1 or item_id > 65534
    ) then
        error('Item transfer item_id must be an integer from 1 through 65534.');
    end
    if (
        quantity == nil or quantity ~= math.floor(quantity) or
        quantity < 1 or quantity > 999999
    ) then
        error('Item transfer quantity must be an integer from 1 through 999999.');
    end

    local source_item = inventory:GetContainerItem(source_container, source_slot);
    if (
        source_item == nil or
        tonumber(source_item.Id) ~= item_id or
        (tonumber(source_item.Count) or 0) < quantity
    ) then
        error('The exact source slot, item ID, and quantity are no longer available.');
    end
    for equipment_slot = 0, 15 do
        local equipment_entry = inventory:GetEquippedItem(equipment_slot);
        local packed_index = equipment_entry ~= nil and tonumber(equipment_entry.Index) or 0;
        if (
            packed_index > 0 and
            bit.band(packed_index, 0xFF00) / 0x0100 == source_container and
            packed_index % 0x0100 == source_slot
        ) then
            error('Equipped items must be unequipped before an item transfer.');
        end
    end

    local destination_capacity =
        tonumber(inventory:GetContainerCountMax(destination_container)) or 0;
    if (destination_capacity <= 0) then
        error('The destination container is not unlocked.');
    end

    stop_movement('item_transfer');
    stop_input_pulse('item_transfer');
    stop_heading_hold('item_transfer');

    -- LandSandBoat GP_CLI_COMMAND_ITEM_MOVE (0x029):
    -- uint32 quantity, uint8 source container, uint8 destination container,
    -- uint8 source slot, uint8 destination slot (0xFF selects a free slot).
    local packet =
    {
        0x29, 0x06, 0x00, 0x00,
        quantity % 0x0100,
        math.floor(quantity / 0x0100) % 0x0100,
        math.floor(quantity / 0x010000) % 0x0100,
        math.floor(quantity / 0x01000000) % 0x0100,
        source_container,
        destination_container,
        source_slot,
        0xFF,
    };
    AshitaCore:GetPacketManager():AddOutgoingPacket(0x029, packet);
    add_event(
        -1,
        ('Agent moved exact item %u x%u from container %u to %u.'):fmt(
            item_id,
            quantity,
            source_container,
            destination_container
        )
    );
    return
    {
        queued = true,
        item_id = item_id,
        quantity = quantity,
        source_container = source_container,
        source_slot = source_slot,
        destination_container = destination_container,
        packet_id = 0x029,
        normal_client_packet = true,
    };
end

local function sell_inventory_item(params)
    require_control_enabled();

    local memory = AshitaCore:GetMemoryManager();
    local player = memory:GetPlayer();
    local inventory = memory:GetInventory();
    if (player:GetLoginStatus() ~= 2) then
        error('Inventory sale requires a logged-in private-server character.');
    end
    if (player:GetIsZoning() ~= 0) then
        error('Inventory sale is unavailable while zoning.');
    end
    if (params.confirmation ~= 'SELL PRIVATE SERVER INVENTORY ITEM') then
        error('Inventory sale requires the exact private-server confirmation phrase.');
    end

    local source_slot = tonumber(params.source_slot);
    local item_id = tonumber(params.item_id);
    local quantity = tonumber(params.quantity);
    if (
        source_slot == nil or source_slot ~= math.floor(source_slot) or
        source_slot < 1 or source_slot > 80
    ) then
        error('Inventory sale source_slot must be an integer from 1 through 80.');
    end
    if (
        item_id == nil or item_id ~= math.floor(item_id) or
        item_id < 1 or item_id > 65534 or
        allowed_npc_sale_items[item_id] ~= true
    ) then
        error('Inventory sale item_id is outside the repository-controlled allowlist.');
    end
    if (
        quantity == nil or quantity ~= math.floor(quantity) or
        quantity < 1 or quantity > 99
    ) then
        error('Inventory sale quantity must be an integer from 1 through 99.');
    end

    local source_item = inventory:GetContainerItem(0, source_slot);
    if (
        source_item == nil or
        tonumber(source_item.Id) ~= item_id or
        (tonumber(source_item.Count) or 0) < quantity
    ) then
        error('The exact inventory slot, item ID, and quantity are no longer available.');
    end
    for equipment_slot = 0, 15 do
        local equipment_entry = inventory:GetEquippedItem(equipment_slot);
        local packed_index = equipment_entry ~= nil and tonumber(equipment_entry.Index) or 0;
        if (
            packed_index > 0 and
            bit.band(packed_index, 0xFF00) / 0x0100 == 0 and
            packed_index % 0x0100 == source_slot
        ) then
            error('Equipped items cannot be sold.');
        end
    end

    stop_movement('inventory_sale');
    stop_input_pulse('inventory_sale');
    stop_heading_hold('inventory_sale');

    -- Normal FFXI NPC-sale request (0x084) followed by its affirmative
    -- confirmation (0x085). LandSandBoat rechecks the slot, item ID, quantity,
    -- NoSale/locked/reserved state, packet ordering, and stack bounds.
    local request_packet =
    {
        0x84, 0x06, 0x00, 0x00,
        quantity, 0x00, 0x00, 0x00,
        item_id % 0x0100,
        math.floor(item_id / 0x0100),
        source_slot,
        0x00,
    };
    local confirm_packet =
    {
        0x85, 0x04, 0x00, 0x00,
        0x01, 0x00, 0x00, 0x00,
    };
    AshitaCore:GetPacketManager():AddOutgoingPacket(0x084, request_packet);
    AshitaCore:GetPacketManager():AddOutgoingPacket(0x085, confirm_packet);
    add_event(
        -1,
        ('Agent sold allowlisted inventory item %u x%u.'):fmt(
            item_id,
            quantity
        )
    );
    return
    {
        queued = true,
        source_container = 0,
        source_slot = source_slot,
        item_id = item_id,
        quantity = quantity,
        request_packet_id = 0x084,
        confirmation_packet_id = 0x085,
        normal_client_packets = true,
    };
end

local function buy_vendor_item(params)
    require_control_enabled();

    local memory = AshitaCore:GetMemoryManager();
    local player = memory:GetPlayer();
    local target = memory:GetTarget();
    local inventory = memory:GetInventory();
    if (player:GetLoginStatus() ~= 2) then
        error('Vendor purchase requires a logged-in private-server character.');
    end
    if (player:GetIsZoning() ~= 0) then
        error('Vendor purchase is unavailable while zoning.');
    end
    if (params.confirmation ~= 'BUY PRIVATE SERVER VENDOR ITEM') then
        error('Vendor purchase requires the exact private-server confirmation phrase.');
    end
    local menu_name = current_menu_name();
    if (
        target:GetIsMenuOpen() == 0 or
        (
            menu_name ~= 'menu    shopmain' and
            menu_name ~= 'menu    shop    ' and
            menu_name ~= 'menu    shopbuy '
        )
    ) then
        error('Vendor purchase requires an active general-shop merchant context.');
    end

    local npc_server_id = tonumber(params.npc_server_id);
    local item_id = tonumber(params.item_id);
    local maximum_price = tonumber(params.maximum_price);
    local quantity = tonumber(params.quantity);
    local npc_catalog = allowed_vendor_purchases[npc_server_id];
    local purchase_allowed = npc_catalog ~= nil and npc_catalog[item_id] == true;
    local purchase = bridge.merchant_catalog[item_id];
    if (
        npc_server_id == nil or npc_server_id ~= math.floor(npc_server_id) or
        not purchase_allowed or purchase == nil
    ) then
        error('Vendor purchase is not present in both the allowlist and live merchant catalog.');
    end
    if (
        maximum_price == nil or maximum_price ~= math.floor(maximum_price) or
        maximum_price < purchase.unit_price or
        quantity == nil or quantity ~= 1
    ) then
        error('Vendor purchase exceeds the caller price cap or has an invalid quantity.');
    end

    if (tonumber(bridge.merchant_context_server_id) ~= npc_server_id) then
        error('The exact allowlisted merchant did not establish this shop context.');
    end
    local gil = inventory:GetContainerItem(0, 0);
    if (gil == nil or (tonumber(gil.Count) or 0) < purchase.unit_price) then
        error('The exact vendor purchase is unaffordable.');
    end
    local inventory_capacity = tonumber(inventory:GetContainerCountMax(0)) or 0;
    local inventory_count = tonumber(inventory:GetContainerCount(0)) or 0;
    if (inventory_capacity <= 0 or inventory_count >= inventory_capacity) then
        error('The main inventory has no free slot for the vendor purchase.');
    end

    stop_movement('vendor_purchase');
    stop_input_pulse('vendor_purchase');
    stop_heading_hold('vendor_purchase');

    -- LandSandBoat GP_CLI_COMMAND_SHOP_BUY (0x083):
    -- uint32 quantity, uint16 shop number, uint16 merchant-container index,
    -- uint8 property-item index, then three padding bytes. The live server
    -- resolves the item and authoritative price from its merchant container.
    local shop_index = purchase.shop_index;
    local packet =
    {
        0x83, 0x04, 0x00, 0x00,
        quantity, 0x00, 0x00, 0x00,
        0x00, 0x00,
        shop_index % 0x0100,
        math.floor(shop_index / 0x0100) % 0x0100,
        0x00, 0x00, 0x00, 0x00,
    };
    AshitaCore:GetPacketManager():AddOutgoingPacket(0x083, packet);
    add_event(
        -1,
        ('Agent requested exact vendor item %u x1 from NPC %u.'):fmt(
            item_id,
            npc_server_id
        )
    );
    return
    {
        queued = true,
        item_id = item_id,
        quantity = quantity,
        npc_server_id = npc_server_id,
        shop_item_index = shop_index,
        unit_price = purchase.unit_price,
        maximum_price = maximum_price,
        packet_id = 0x083,
        normal_client_packet = true,
    };
end

local function trade_npc_item_stack(params)
    require_control_enabled();

    local memory = AshitaCore:GetMemoryManager();
    local player = memory:GetPlayer();
    local target = memory:GetTarget();
    local entities = memory:GetEntity();
    local inventory = memory:GetInventory();
    if player:GetLoginStatus() ~= 2 then
        error('NPC item trade requires a logged-in private-server character.');
    end
    if player:GetIsZoning() ~= 0 or target:GetIsMenuOpen() ~= 0 then
        error('NPC item trade requires a stable character and closed menus.');
    end
    if params.confirmation ~= 'TRADE EXACT PRIVATE SERVER NPC ITEM STACK' then
        error('NPC item trade requires the exact private-server confirmation phrase.');
    end

    local npc_server_id = tonumber(params.npc_server_id);
    local npc_index = tonumber(params.npc_index);
    local source_slot = tonumber(params.source_slot);
    local item_id = tonumber(params.item_id);
    local quantity = tonumber(params.quantity);
    local npc_catalog = allowed_npc_item_trades[npc_server_id];
    if (
        npc_server_id == nil or npc_server_id ~= math.floor(npc_server_id) or
        npc_index == nil or npc_index ~= math.floor(npc_index) or
        npc_index < 0 or npc_index >= entities:GetEntityMapSize() or
        source_slot == nil or source_slot ~= math.floor(source_slot) or
        source_slot < 1 or source_slot > 80 or
        item_id == nil or item_id ~= math.floor(item_id) or
        quantity == nil or quantity ~= math.floor(quantity) or
        npc_catalog == nil or npc_catalog[item_id] ~= quantity
    ) then
        error('NPC item trade is outside the repository-controlled exact allowlist.');
    end
    if (
        tonumber(entities:GetServerId(npc_index)) ~= npc_server_id or
        math.max(0, tonumber(entities:GetDistance(npc_index)) or 999) > 36
    ) then
        error('The exact allowlisted NPC is not active within six yalms.');
    end
    local source_item = inventory:GetContainerItem(0, source_slot);
    if (
        source_item == nil or
        tonumber(source_item.Id) ~= item_id or
        (tonumber(source_item.Count) or 0) < quantity
    ) then
        error('The exact inventory slot, item ID, and quantity are unavailable.');
    end

    stop_movement('npc_item_trade');
    stop_input_pulse('npc_item_trade');
    stop_heading_hold('npc_item_trade');

    local packet = { 0x36, 0x10, 0x00, 0x00 };
    for shift = 0, 3 do
        table.insert(packet, math.floor(npc_server_id / (0x0100 ^ shift)) % 0x0100);
    end
    for item_index = 0, 9 do
        local item_quantity = item_index == 0 and quantity or 0;
        for shift = 0, 3 do
            table.insert(packet, math.floor(item_quantity / (0x0100 ^ shift)) % 0x0100);
        end
    end
    table.insert(packet, source_slot);
    for _ = 1, 9 do table.insert(packet, 0x00); end
    table.insert(packet, npc_index % 0x0100);
    table.insert(packet, math.floor(npc_index / 0x0100) % 0x0100);
    table.insert(packet, 0x01);
    table.insert(packet, 0x00);
    table.insert(packet, 0x00);
    table.insert(packet, 0x00);

    AshitaCore:GetPacketManager():AddOutgoingPacket(0x036, packet);
    add_event(-1, ('Agent traded exact NPC item %u x%u to NPC %u.'):fmt(
        item_id,
        quantity,
        npc_server_id
    ));
    return
    {
        queued = true,
        npc_server_id = npc_server_id,
        npc_index = npc_index,
        source_slot = source_slot,
        item_id = item_id,
        quantity = quantity,
        packet_id = 0x036,
        normal_client_packet = true,
    };
end

local function trade_maat_genkai_items(params)
    require_control_enabled();

    local memory = AshitaCore:GetMemoryManager();
    local player = memory:GetPlayer();
    local target = memory:GetTarget();
    local entities = memory:GetEntity();
    local inventory = memory:GetInventory();
    local npc_server_id = 17772593;
    local expected_item_ids = { 1089, 1090, 1088 };
    if player:GetLoginStatus() ~= 2 or player:GetIsZoning() ~= 0 or target:GetIsMenuOpen() ~= 0 then
        error('Maat Genkai trade requires a stable logged-in character and closed menus.');
    end
    if params.confirmation ~= 'TRADE EXACT MAAT GENKAI ITEMS' then
        error('Maat Genkai trade requires the exact confirmation phrase.');
    end

    local npc_index = tonumber(params.npc_index);
    local slots = { tonumber(params.mold_slot), tonumber(params.coal_slot), tonumber(params.papyrus_slot) };
    if (
        npc_index == nil or npc_index ~= math.floor(npc_index) or
        npc_index < 0 or npc_index >= entities:GetEntityMapSize() or
        tonumber(entities:GetServerId(npc_index)) ~= npc_server_id or
        math.max(0, tonumber(entities:GetDistance(npc_index)) or 999) > 36
    ) then
        error('Exact Maat is not active within six yalms.');
    end
    for index = 1, 3 do
        local slot = slots[index];
        if slot == nil or slot ~= math.floor(slot) or slot < 1 or slot > 80 then
            error('Maat Genkai trade contains an invalid inventory slot.');
        end
        local item = inventory:GetContainerItem(0, slot);
        if item == nil or tonumber(item.Id) ~= expected_item_ids[index] or tonumber(item.Count) ~= 1 then
            error('Maat Genkai trade item ID, slot, or quantity mismatch.');
        end
    end

    stop_movement('maat_genkai_trade');
    stop_input_pulse('maat_genkai_trade');
    stop_heading_hold('maat_genkai_trade');

    local packet = { 0x36, 0x10, 0x00, 0x00 };
    for shift = 0, 3 do
        table.insert(packet, math.floor(npc_server_id / (0x0100 ^ shift)) % 0x0100);
    end
    for item_index = 0, 9 do
        local quantity = item_index < 3 and 1 or 0;
        for shift = 0, 3 do
            table.insert(packet, math.floor(quantity / (0x0100 ^ shift)) % 0x0100);
        end
    end
    for index = 1, 3 do table.insert(packet, slots[index]); end
    for _ = 1, 7 do table.insert(packet, 0x00); end
    table.insert(packet, npc_index % 0x0100);
    table.insert(packet, math.floor(npc_index / 0x0100) % 0x0100);
    table.insert(packet, 0x03);
    table.insert(packet, 0x00);
    table.insert(packet, 0x00);
    table.insert(packet, 0x00);

    AshitaCore:GetPacketManager():AddOutgoingPacket(0x036, packet);
    add_event(-1, 'Agent traded exact Genkai item set to Maat.');
    return
    {
        queued = true,
        npc_server_id = npc_server_id,
        npc_index = npc_index,
        item_ids = expected_item_ids,
        source_slots = slots,
        packet_id = 0x036,
        normal_client_packet = true,
    };
end

local function dispatch(request)
    if (type(request) ~= 'table') then
        error('Request must be a JSON object.');
    end
    if (request.token ~= bridge.config.token) then
        error('Authentication failed.');
    end

    local params = type(request.params) == 'table' and request.params or {};
    if (request.operation == 'control_status') then
        return control_snapshot();
    elseif (request.operation == 'enable_control') then
        if (params.confirmation ~= 'ENABLE PRIVATE SERVER CONTROL') then
            error('Enabling control requires the exact confirmation phrase.');
        end
        if (AshitaCore:GetMemoryManager():GetPlayer():GetLoginStatus() ~= 2) then
            error('Cannot enable agent writes until a character is logged in.');
        end
        bridge.control_enabled = true;
        bridge.control_changed_at = os.time();
        bridge.control_reason = 'explicit_enable';
        add_event(-1, 'Agent control explicitly enabled.');
        return control_snapshot();
    elseif (request.operation == 'emergency_stop') then
        emergency_stop('emergency_stop');
        return control_snapshot();
    elseif (request.operation == 'set_activity_feed') then
        require_control_enabled();
        if (type(params.enabled) ~= 'boolean') then
            error('Activity feed enabled must be true or false.');
        end
        bridge.activity_feed_enabled = params.enabled;
        local state = params.enabled and 'enabled' or 'disabled';
        if (params.enabled) then
            add_event(-1, ('Agent activity feed %s.'):fmt(state));
        else
            print('[Agent Activity] feed disabled.');
            bridge.activity_lines = T{};
            if (bridge.activity_font ~= nil) then
                bridge.activity_font.text = '';
            end
            add_event(-1, ('Agent activity feed %s.'):fmt(state));
        end
        return
        {
            enabled = bridge.activity_feed_enabled,
            local_chat_only = true,
            stream_overlay = true,
            activity_overlay = activity_overlay_snapshot(),
            control = control_snapshot(),
        };
    elseif (request.operation == 'set_goal_overlay') then
        require_control_enabled();
        if (type(params.enabled) ~= 'boolean') then
            error('Goal overlay enabled must be true or false.');
        end
        local current_gil = tonumber(params.current_gil);
        local target_gil = tonumber(params.target_gil);
        local title = params.title;
        local progress_label = params.progress_label;
        if (
            current_gil == nil or current_gil ~= math.floor(current_gil) or
            current_gil < 0 or current_gil > 999999999
        ) then
            error('Goal overlay current_gil must be an integer between 0 and 999999999.');
        end
        if (
            target_gil == nil or target_gil ~= math.floor(target_gil) or
            target_gil < 1 or target_gil > 999999999
        ) then
            error('Goal overlay target_gil must be an integer between 1 and 999999999.');
        end
        if ((title == nil) ~= (progress_label == nil)) then
            error('Goal overlay title and progress_label must be provided together.');
        end
        if (title ~= nil) then
            if (
                type(title) ~= 'string' or #title < 1 or #title > 96 or
                title:find('[\r\n]') ~= nil
            ) then
                error('Goal overlay title must be a single-line string from 1 through 96 bytes.');
            end
            if (
                type(progress_label) ~= 'string' or #progress_label < 1 or
                #progress_label > 128 or progress_label:find('[\r\n]') ~= nil
            ) then
                error('Goal overlay progress_label must be a single-line string from 1 through 128 bytes.');
            end
        end
        bridge.goal_overlay_enabled = params.enabled;
        bridge.goal_current_gil = current_gil;
        bridge.goal_target_gil = target_gil;
        bridge.goal_title = title;
        bridge.goal_progress_label = progress_label;
        refresh_goal_overlay();
        add_event(
            -1,
            title ~= nil and
                ('Agent goal overlay %s: %s.'):fmt(
                    params.enabled and 'enabled' or 'disabled',
                    title
                ) or
                ('Agent gil goal overlay %s at %s of %s.'):fmt(
                    params.enabled and 'enabled' or 'disabled',
                    format_integer(current_gil),
                    format_integer(target_gil)
                )
        );
        return
        {
            enabled = bridge.goal_overlay_enabled,
            current_gil = bridge.goal_current_gil,
            target_gil = bridge.goal_target_gil,
            title = bridge.goal_title,
            progress_label = bridge.goal_progress_label,
            local_overlay_only = true,
            goal_overlay = goal_overlay_snapshot(),
            control = control_snapshot(),
        };
    elseif (request.operation == 'stop_movement') then
        stop_movement('requested');
        return control_snapshot();
    elseif (request.operation == 'observe') then
        return observe(params);
    elseif (request.operation == 'character_state') then
        return character_state(params);
    elseif (request.operation == 'fishing_bot_status') then
        return fishing_status_snapshot();
    elseif (request.operation == 'fishing_bot_start') then
        return start_fishing_bot(params);
    elseif (request.operation == 'fishing_bot_stop') then
        local snapshot = stop_fishing_bot('requested');
        send_fishing_release_packet();
        return snapshot;
    elseif (request.operation == 'recent_events') then
        return recent_events(params.limit);
    elseif (request.operation == 'target_entity') then
        require_control_enabled();
        return find_target(params);
    elseif (request.operation == 'clear_target') then
        return clear_target();
    elseif (request.operation == 'set_heading') then
        return set_heading(params);
    elseif (request.operation == 'interact') then
        return start_confirm_pulse(params);
    elseif (request.operation == 'input_action') then
        return start_input_pulse(params);
    elseif (request.operation == 'menu_input') then
        return start_menu_pulse(params);
    elseif (request.operation == 'move_to_entity') then
        return start_movement(params);
    elseif (request.operation == 'move_to_position') then
        return start_position_movement(params);
    elseif (request.operation == 'service_teleport') then
        return service_teleport(params);
    elseif (request.operation == 'private_server_bastok_mission') then
        return private_server_bastok_mission(params);
    elseif (request.operation == 'private_server_vendor_transaction') then
        return private_server_vendor_transaction(params);
    elseif (request.operation == 'private_server_nm_reposition') then
        return private_server_nm_reposition(params);
    elseif (request.operation == 'private_server_rdm30_gear') then
        return private_server_rdm30_gear(params);
    elseif (request.operation == 'private_server_rdm_spell') then
        return private_server_rdm_spell(params);
    elseif (request.operation == 'private_server_rdm_spell_grant') then
        return private_server_rdm_spell_grant(params);
    elseif (request.operation == 'private_server_reload_agentspell') then
        return private_server_reload_agentspell(params);
    elseif (request.operation == 'cancel_new_adventurer_status') then
        return cancel_new_adventurer_status(params);
    elseif (request.operation == 'start_roe_objective') then
        return start_roe_objective(params);
    elseif (request.operation == 'change_job') then
        return change_job(params);
    elseif (request.operation == 'move_inventory_item') then
        return move_inventory_item(params);
    elseif (request.operation == 'sell_inventory_item') then
        return sell_inventory_item(params);
    elseif (request.operation == 'buy_vendor_item') then
        return buy_vendor_item(params);
    elseif (request.operation == 'trade_npc_item_stack') then
        return trade_npc_item_stack(params);
    elseif (request.operation == 'trade_maat_genkai_items') then
        return trade_maat_genkai_items(params);
    elseif (request.operation == 'gameplay_command') then
        require_control_enabled();
        local command = validate_command(params.command);
        AshitaCore:GetChatManager():QueueCommand(1, command);
        local verb = command:match('^(%S+)') or 'gameplay command';
        add_event(-1, ('Agent gameplay command queued: %s.'):fmt(verb:lower()));
        return
        {
            queued = true,
            command = command,
        };
    end

    error('Unknown operation.');
end

local function respond(request)
    local response =
    {
        id = type(request) == 'table' and request.id or nil,
        ok = false,
    };

    local ok, value = pcall(dispatch, request);
    if (ok) then
        response.ok = true;
        response.result = value;
    else
        response.error = tostring(value);
    end

    bridge.client:settimeout(0.1);
    bridge.client:send(json.encode(response) .. '\n');
    close_client();
end

local function process_client()
    if (bridge.client == nil) then
        local client = bridge.listener:accept();
        if (client ~= nil) then
            bridge.client = client;
            bridge.client:settimeout(0);
            bridge.client_buffer = '';
        end
        return;
    end

    local chunk, receive_error, partial = bridge.client:receive(4096);
    local received = chunk or partial;
    if (received ~= nil and #received > 0) then
        bridge.client_buffer = bridge.client_buffer .. received;
    end

    if (#bridge.client_buffer > 16384) then
        close_client();
        return;
    end

    local newline = bridge.client_buffer:find('\n', 1, true);
    if (newline ~= nil) then
        local line = bridge.client_buffer:sub(1, newline - 1);
        local ok, request = pcall(json.decode, line);
        if (not ok) then
            request = {};
        end
        respond(request);
        return;
    end

    if (receive_error == 'closed') then
        close_client();
    end
end

ashita.events.register('load', 'load_cb', function ()
    bridge.config = read_config();
    if (bridge.config == nil) then
        return;
    end

    bridge.control_enabled = false;
    bridge.control_changed_at = os.time();
    bridge.control_reason = 'addon_load';
    bridge.activity_feed_enabled = bridge.config.activity_feed_enabled == true;
    bridge.activity_lines = T{};
    bridge.activity_font = fonts.new(
    {
        visible = true,
        font_family = 'Consolas',
        font_height = 17,
        color = 0xFFF5F8FC,
        position_x = bridge.config.overlay_position_x or 1400,
        position_y = bridge.config.activity_overlay_position_y or 1230,
        background =
        {
            visible = true,
            color = 0xE10B1726,
        },
    });
    bridge.goal_font = fonts.new(
    {
        visible = false,
        font_family = 'Consolas',
        font_height = 18,
        color = 0xFFF5F8FC,
        position_x = bridge.config.overlay_position_x or 1400,
        position_y = bridge.config.goal_overlay_position_y or 1160,
        background =
        {
            visible = true,
            color = 0xEA101D2D,
        },
    });
    refresh_goal_overlay();

    local listener, listen_error = socket.bind(bridge.config.bind_host, bridge.config.bind_port);
    if (listener == nil) then
        print(('[AgentBridge] Failed to listen: %s'):fmt(tostring(listen_error)));
        return;
    end

    bridge.listener = listener;
    bridge.listener:settimeout(0);
    print(('[AgentBridge] Listening on %s:%u with writes disabled.'):fmt(bridge.config.bind_host, bridge.config.bind_port));
    if (bridge.activity_feed_enabled) then
        print('[Agent Activity] feed enabled from config.');
    end
end);

ashita.events.register('unload', 'unload_cb', function ()
    emergency_stop('addon_unload');
    if (bridge.activity_font ~= nil) then
        bridge.activity_font:destroy();
        bridge.activity_font = nil;
    end
    if (bridge.goal_font ~= nil) then
        bridge.goal_font:destroy();
        bridge.goal_font = nil;
    end
    stop_listener();
end);

ashita.events.register('text_in', 'text_in_cb', function (event)
    add_event(event.mode, event.message_modified);
    local bot = bridge.fishing;
    if (bot ~= nil and bot.active and type(event.message_modified) == 'string') then
        local message = event.message_modified:gsub('%c', ' ');
        if
            message:find('You catch') ~= nil or
            message:find('You caught') ~= nil or
            message:find(' caught a ') ~= nil or
            message:find(' caught an ') ~= nil
        then
            bot.catches = bot.catches + 1;
            if (bot.phase == 'resolving') then
                send_fishing_release_packet();
                bot.phase = 'cooldown';
                bot.next_action_at = socket.gettime() + 6.0;
            end
        elseif
            message:find("didn't catch") ~= nil or
            message:find('lost your catch') ~= nil or
            message:find('line breaks') ~= nil or
            message:find('rod breaks') ~= nil
        then
            bot.failures = bot.failures + 1;
            if (bot.phase == 'resolving') then
                send_fishing_release_packet();
                bot.phase = 'cooldown';
                bot.next_action_at = socket.gettime() + 6.0;
            elseif (bot.phase == 'queued') then
                send_fishing_release_packet();
                bot.phase = 'cooldown';
                bot.next_action_at = socket.gettime() + 6.0;
            end
        end
    end
end);

ashita.events.register('packet_in', 'fishing_bot_packet_in_cb', function (event)
    local bot = bridge.fishing;
    if (
        bot == nil or not bot.active or bot.phase ~= 'queued' or
        event.id ~= 0x115 or type(event.data) ~= 'string' or event.size < 24
    ) then
        return;
    end
    -- Ashita builds differ on whether packet event data includes the four-byte
    -- FFXI header.  Prefer the documented full-packet offset (0x14), then use
    -- the payload-relative offset (0x10) only when the former is unavailable.
    local full_packet_special = read_u32_le(event.data, 0x14);
    if (full_packet_special > 0) then
        bot.pending_special = full_packet_special;
        bot.hook_packet_layout = 'full_packet';
    else
        bot.pending_special = read_u32_le(event.data, 0x10);
        bot.hook_packet_layout = 'payload';
    end
    bot.hooks = bot.hooks + 1;
    -- Reel in the packet callback, before the native fishing minigame can
    -- submit its own failed RequestEndMiniGame packet.  The old 0.8-second
    -- delay created a race that produced generic "lost your catch" results
    -- even though the server-issued intuition value was decoded correctly.
    -- This still sends the ordinary mode-3 packet with stamina zero, so
    -- LandSandBoat remains authoritative for catches, breaks, bait, and
    -- fishing skill-ups.
    if (send_fishing_reel_packet(bot.pending_special)) then
        bot.reel_requests = bot.reel_requests + 1;
        bot.phase = 'resolving';
        bot.phase_deadline = socket.gettime() + 5.0;
        add_event(-1, ('Agent fishing hook %u observed; reel request %u queued.'):fmt(
            bot.hooks,
            bot.reel_requests
        ));
    else
        stop_fishing_bot('player_identity_unavailable');
    end
end);

ashita.events.register('packet_in', 'merchant_catalog_packet_in_cb', function (event)
    if (event.id ~= 0x03C or type(event.data) ~= 'string' or event.size < 8) then
        return;
    end

    local item_offset = struct.unpack('H', event.data, 0x04 + 1);
    if (item_offset == 0) then
        bridge.merchant_catalog = {};
    end
    local entry_count = math.floor((event.size - 8) / 12);
    entry_count = math.clamp(entry_count, 0, 19);
    for entry = 0, entry_count - 1 do
        local base = 0x08 + (entry * 12);
        local unit_price = struct.unpack('L', event.data, base + 1);
        local item_id = struct.unpack('H', event.data, base + 0x04 + 1);
        local shop_index = struct.unpack('B', event.data, base + 0x06 + 1);
        if (item_id > 0 and unit_price > 0) then
            bridge.merchant_catalog[item_id] =
            {
                shop_index = shop_index,
                unit_price = unit_price,
            };
        end
    end
end);

ashita.events.register('key_state', 'key_state_cb', function (event)
    local pulse = bridge.input_pulse;
    if (pulse == nil) then
        return;
    end

    local memory = AshitaCore:GetMemoryManager();
    if (not bridge.control_enabled or memory:GetPlayer():GetLoginStatus() ~= 2) then
        stop_input_pulse('control_disabled_or_logged_out');
        return;
    end
    local pulse_keys = { pulse.key };
    if (pulse.modifier_keys ~= nil) then
        for _, modifier_key in ipairs(pulse.modifier_keys) do
            pulse_keys[#pulse_keys + 1] = modifier_key;
        end
    end
    if (event.data_raw == nil) then
        stop_input_pulse('keyboard_state_unavailable');
        return;
    end
    for _, pulse_key in ipairs(pulse_keys) do
        if (event.size <= pulse_key) then
            stop_input_pulse('keyboard_state_unavailable');
            return;
        end
    end

    local keys = ffi.cast('uint8_t*', event.data_raw);
    if (pulse.down_frames > 0 or socket.gettime() < pulse.deadline) then
        for _, pulse_key in ipairs(pulse_keys) do
            keys[pulse_key] = 0x80;
        end
        pulse.down_frames = math.max(0, pulse.down_frames - 1);
        return;
    end

    for _, pulse_key in ipairs(pulse_keys) do
        keys[pulse_key] = 0;
    end
    pulse.release_frames = pulse.release_frames - 1;
    if (pulse.release_frames <= 0) then
        add_event(-1, ('Agent %s pulse completed.'):fmt(pulse.action));
        bridge.input_pulse = nil;
    end
end);

ashita.events.register('d3d_present', 'present_cb', function ()
    apply_heading_hold();
    monitor_movement();
    monitor_fishing_bot();
    if (bridge.listener ~= nil) then
        process_client();
    end
end);
