addon.name      = 'mapnotes';
addon.author    = 'jcofer555';
addon.version   = '2.79';
addon.desc      = 'Pinned, editable text notes on zone maps, plus NM and placeholder timers.';

require 'common';
local imgui    = require 'imgui';
local settings = require 'settings';
local chat     = require 'chat';
local ffi      = require 'ffi';
local d3d8     = require 'd3d8';

---------------------------------------------------------------------------
-- Constants
---------------------------------------------------------------------------
local min_size_int      = 8;
local max_size_int      = 48;
local max_text_int      = 1024;     -- the longest wiki notes are over 512 characters
local panel_flags_int   = bit.bor(ImGuiWindowFlags_AlwaysAutoResize, ImGuiWindowFlags_NoSavedSettings);
local viewer_flags_int  = bit.bor(ImGuiWindowFlags_NoSavedSettings, ImGuiWindowFlags_NoScrollbar, ImGuiWindowFlags_NoScrollWithMouse);
-- NoMove on the map area so dragging on it never drags the whole window.
-- The map area scrolls when the map is bigger than the window.
local canvas_flags_int  = bit.bor(ImGuiWindowFlags_HorizontalScrollbar, ImGuiWindowFlags_NoMove, ImGuiWindowFlags_NoScrollWithMouse);
local map_size_default  = 512;      -- map size in pixels at 100%
local map_zoom_min      = 25;       -- percent
local map_zoom_max      = 400;
local viewer_width_int  = 560;      -- starting width of the map window
local pin_size_int      = 12;       -- pin diameter in pixels
local highlight_secs    = 4;        -- how long a picked note stays highlighted
local map_exts_arr      = { '.jpg', '.png', '.bmp', '.dds' };
local max_floors_int    = 40;
-- Minimap: a small map that stays open, follows you and switches to the full map with a button.
local minimap_flags_int = bit.bor(ImGuiWindowFlags_NoTitleBar, ImGuiWindowFlags_NoSavedSettings, ImGuiWindowFlags_NoScrollbar,
                                  ImGuiWindowFlags_NoScrollWithMouse, ImGuiWindowFlags_NoFocusOnAppearing);
local minicanvas_flags_int = bit.bor(ImGuiWindowFlags_NoScrollbar, ImGuiWindowFlags_NoScrollWithMouse);
local minimap_zoom_min  = 50;       -- percent of 512 pixels
local minimap_zoom_max  = 600;

local pin_color_arr     = { 0.85, 0.15, 0.15, 1.0 };    -- note hidden
local pin_shown_arr     = { 0.20, 0.45, 0.95, 1.0 };    -- note shown
local pin_lit_arr       = { 1.00, 0.80, 0.10, 1.0 };    -- note just picked
local bubble_bg_arr     = { 0.08, 0.08, 0.08, 0.88 };

-- Colors you can give your own pins (the note recorder and the note editor).
local dot_colors_arr    = {
    { key = 'red',    color = { 0.90, 0.15, 0.15, 1.0 } },
    { key = 'blue',   color = { 0.20, 0.45, 0.95, 1.0 } },
    { key = 'green',  color = { 0.20, 0.80, 0.25, 1.0 } },
    { key = 'yellow', color = { 1.00, 0.92, 0.15, 1.0 } },
    { key = 'orange', color = { 1.00, 0.55, 0.10, 1.0 } },
    { key = 'purple', color = { 0.65, 0.30, 0.95, 1.0 } },
    { key = 'pink',   color = { 1.00, 0.45, 0.80, 1.0 } },
    { key = 'cyan',   color = { 0.10, 0.85, 0.90, 1.0 } },
    { key = 'white',  color = { 0.95, 0.95, 0.95, 1.0 } },
    { key = 'black',  color = { 0.10, 0.10, 0.10, 1.0 } },
};
local dot_color_hash    = { };
for _, item in ipairs(dot_colors_arr) do dot_color_hash[item.key] = item.color; end

-- Ready-made note sets from the wiki (guides.lua). Their pins get their own colors.
local guide_order_arr   = { 'expcamps', 'cureburn', 'bstburn', 'bstsolo', 'coffers', 'clamming' };
local guide_color_hash  = {
    expcamps = { 0.15, 0.70, 0.30, 1.0 },   -- green
    cureburn = { 0.10, 0.85, 0.90, 1.0 },   -- cyan
    bstburn  = { 0.60, 0.30, 0.95, 1.0 },   -- purple
    bstsolo  = { 1.00, 0.45, 0.80, 1.0 },   -- pink
    coffers  = { 0.90, 0.50, 0.10, 1.0 },   -- orange
    clamming = { 0.50, 0.28, 0.10, 1.0 },   -- brown
};
-- Short names for the legend and the search window.
local guide_label_hash  = {
    expcamps = 'EXP camps',
    cureburn = 'Cure burn camps',
    bstburn  = 'BST burn camps',
    bstsolo  = 'BST solo camps',
    coffers  = 'Coffer spots',
    clamming = 'Clamming points',
};

-- Signature used by several public addons to read the name of the open game menu.
local menu_ptr_int = ashita.memory.find('FFXiMain.dll', 0, '8B480C85C974??8B510885D274??3B05', 16, 0);

---------------------------------------------------------------------------
-- Configuration
---------------------------------------------------------------------------
local default_settings_hash = T{
    font_size   = 14,       -- note text size for notes without their own size
    next_id     = 1,
    -- zones[zone_id_str][note_id_str] = { text, mx, my, floor, shown, size, char = true }
    -- mx/my are 0-1 across the map picture; floor is which map of the zone it is on.
    -- Only this character's own notes (char = true) are kept here. Every other note is shared
    -- by all characters in config\addons\mapnotes\shared_notes.lua (see state_hash.share).
    zones       = T{ },
    new_char    = false,    -- new notes are for this character only (otherwise shared)
    auto_open   = true,     -- open this map whenever the game's map opens
    replace_map = true,     -- ...and close the game's map (presses cancel for it)
    bst_game_map = true,    -- main job Beastmaster: Map in the game's menu keeps the game's own map (for its Widescan)
    grid_rulers = true,     -- keep the grid letters / numbers in view at the full map's edges
    me_fade     = 35,       -- % of your marker left visible while a target is marked (100 = no fade)
    map_zoom    = 100,      -- map size in percent of 512 pixels
    hug_map     = true,     -- the map window fits snugly around the map; resizing it resizes the map
    hide_typing = true,     -- hide Map Notes windows while you type in the game's chat line
    on_top      = true,     -- keep the map window (and note editor) above other windows
    hide_huds   = true,     -- hide XIUI and other text overlays while the map window is open
    show_me     = true,     -- arrow for you on the map
    show_party  = true,     -- dots for party members nearby
    show_alliance = false,  -- dots for alliance members nearby
    walk_route    = true,   -- the line to a note follows walkable paths
    far_party     = true,   -- ask the server where far-away members are, like the game's map does
    nm_alerts     = true,   -- chat lines (only you see them) for NM kills, pops and open windows
    follow_me   = false,    -- keep the map on your floor and centered on you
    guides_added  = T{ },   -- guides_added[key] = true once that set of wiki notes was added
    guides_hidden = T{ },   -- guides_hidden[key] = true hides that set's pins on the map
    guides_version = T{ },  -- guides_version[key] = version of that set that was added
    viewer_w    = nil,      -- map window size, remembered after you resize it
    viewer_h    = nil,
    minimap_on  = true,     -- small map that stays open; hides while the full map is open
    minimap_zoom = 150,     -- minimap map size in percent of 512 pixels
    minimap_w   = 230,      -- minimap window size and spot, remembered
    minimap_h   = 250,
    minimap_x   = nil,
    minimap_y   = nil,
    pad_close   = true,     -- Xbox B closes the full map (the note editor first)
    minimap_lock = true,    -- the minimap keeps its size; unlock it (lock button) to resize
    show_mobs   = true,     -- red dots for enemies near you (on both maps)
    show_npcs   = true,     -- green dots for NPCs near you
    show_pcs    = true,     -- blue dots for other players near you
    show_paths  = true,     -- recorded paths' notes (start pins and marks) on the maps
    show_trails = true,     -- recorded paths' dots (the trail you walked) on the maps
    show_mine   = true,     -- your own notes' pins on the maps
    -- zone_kinds[zone_str][kind] = true/false: show or hide a kind of pin on that map only
    -- (kind = 'mine', 'paths' or a wiki set key). Not set = follow the all-maps setting.
    zone_kinds  = T{ },
    -- The minimap's own choices, separate from the full map's.
    mini_show_mobs = true, mini_show_npcs = true, mini_show_pcs = true,
    mini_show_party = true, mini_show_alliance = false, mini_grid_on_me = true,
    target_line = true, mini_target_line = true,    -- a walking line from you to what you target
    mini_zone_kinds = T{ },
    ping_on_open = true,    -- party/alliance dots ping for a few seconds when the full map opens
    grid_on_me  = true,     -- your grid square (like J-6) shown above your marker
    grid_color  = 'gold',   -- its text color: gold or one of the pin colors
    grid_size   = 14,       -- its text size
    grid_outline = true,    -- dark edge around the letters
    grid_bg     = false,    -- dark box behind it
    grid_offset = 26,       -- how far above your arrow (pixels)
    pad_map     = true,     -- LT / RT on an Xbox controller flip between the zone's maps on the full map
};

local config_hash = settings.load(default_settings_hash);

local state_hash = {
    zones               = T{ },     -- every note you can see: shared ones plus this character's own
    manager_open_bool   = { false },
    view_zone_str       = nil,      -- zone listed in the manager; nil = follow the current zone
    edit_hash           = nil,      -- { zone_str, id_str, buffer }
    dirty_bool          = false,
    viewer_open_bool    = { false },
    viewer_zone_str     = nil,      -- zone shown in the map window
    viewer_floor_int    = 1,        -- which of the zone's map pictures is shown
    viewer_auto_bool    = false,    -- map window was opened by the game's map
    map_was_open_bool   = false,
    highlight_hash      = nil,      -- { zone_str, id_str, until_num } note to flash
    drag_key_str        = nil,      -- pin being dragged
    hid_fonts_bool      = false,    -- we hid Ashita's font manager and must show it again
    map_files_hash      = { },      -- map_files_hash[zone_str] = { path, ... } per floor
    textures_hash       = { },      -- textures_hash[path_str] = { ptr, id, w, h } or false
    map_zones_arr       = nil,      -- zone ids that have a map picture (found once)
    zone_filter_arr     = { '' },   -- text typed in the map window's zone search
    center_me_bool      = false,    -- scroll the map to you on the next frame
    center_spot_hash    = nil,      -- { zone_str, pic, mx, my } spot to scroll to on the next frame
    party_open_bool     = { false },-- party locations window
    search_open_bool    = { false },-- note search window
    search_text_arr     = { '' },
    search_kind_str     = 'all',    -- all | mine | a guides.lua key
    search_here_bool    = { false },-- only the zone shown in the map window
    flash_hash          = nil,      -- { name, until_num } member whose marker flashes on the map
    minimap_open_arr    = { true }, -- the minimap has no close box; minimap_on turns it off
};

---------------------------------------------------------------------------
-- Utilities
---------------------------------------------------------------------------
local function Log(message_str)
    print(chat.header(addon.name):append(chat.message(message_str)));
end

---------------------------------------------------------------------------
-- Shared notes: every character sees the same notes, kept in
-- config\addons\mapnotes\shared_notes.lua. A note with char = true belongs to one
-- character only and stays in that character's settings file.
-- (Inside do ... end: the file is at Lua's limit of 200 top-level locals.)
---------------------------------------------------------------------------
do
local share = {
    data  = { next_id = 1, guides_added = { }, guides_version = { }, migrated = { } },
    rev   = nil,    -- token written in the file's first line; changes on every write
    body  = nil,    -- the notes text we last wrote or read (to skip writes that change nothing)
    known = { },    -- 'zone:id' of shared notes as they were at the last read or write
    check_at = 0,
};
state_hash.share = share;

function share.Dir()
    return AshitaCore:GetInstallPath() .. '\\config\\addons\\mapnotes\\';
end

function share.Path()
    return share.Dir() .. 'shared_notes.lua';
end

-- The settings folder of the character you're on (like Name_12345), or 'defaults'.
function share.Folder()
    local ok_bool, path_str = pcall(settings.settings_path);
    if (not ok_bool or type(path_str) ~= 'string') then return 'defaults'; end
    return path_str:match('([^\\/]+)[\\/]*$') or 'defaults';
end

function share.NewId()
    local id_str = tostring(share.data.next_id);
    share.data.next_id = share.data.next_id + 1;
    return id_str;
end

function share.ReadRev()
    local file = io.open(share.Path(), 'r');
    if (file == nil) then return nil; end
    local line_str = file:read('*l') or '';
    file:close();
    return line_str:match('^%-%- mapnotes shared notes, rev (%S+)');
end

function share.ReadDisk()
    local path_str = share.Path();
    -- Only the new copy is there: the game stopped halfway through a save (see WriteFile).
    if (not ashita.fs.exists(path_str)) then path_str = path_str .. '.tmp'; end
    local ok_bool, result = pcall(dofile, path_str);
    if (ok_bool and type(result) == 'table') then return result; end
    return nil;
end

-- The file is written next to the old one and then takes its place, so a crash halfway
-- through a save (or another game window reading it) never leaves half a file.
function share.WriteFile(text_str)
    local path_str = share.Path();
    local tmp_str  = path_str .. '.tmp';
    local file = io.open(tmp_str, 'w');
    if (file == nil) then
        pcall(ashita.fs.create_directory, share.Dir());
        file = io.open(tmp_str, 'w');
    end
    if (file == nil) then return false; end
    local wrote_bool = file:write(text_str);
    if (not file:close() or not wrote_bool) then os.remove(tmp_str); return false; end
    os.remove(path_str);
    if (os.rename(tmp_str, path_str)) then return true; end
    -- The old file is held open by something: write over it instead.
    file = io.open(path_str, 'w');
    if (file == nil) then return false; end
    file:write(text_str);
    file:close();
    os.remove(tmp_str);
    return true;
end

-- A notes file that can't be read is about to be replaced: keep a copy of it.
function share.KeepDamaged()
    local file = io.open(share.Path(), 'rb');
    if (file == nil) then return; end
    local text_str = file:read('*a') or '';
    file:close();
    local copy_str = share.Dir() .. 'shared_notes_damaged_' .. os.date('%Y%m%d_%H%M%S') .. '.lua';
    file = io.open(copy_str, 'wb');
    if (file == nil) then return; end
    file:write(text_str);
    file:close();
    Log('The shared notes file could not be read. A copy of it was kept: ' .. copy_str);
end

-- Two notes with the same id: are they the same note?
function share.SameNote(a_hash, b_hash)
    return a_hash.text == b_hash.text and a_hash.floor == b_hash.floor
        and math.abs((tonumber(a_hash.mx) or 0) - (tonumber(b_hash.mx) or 0)) < 0.0001
        and math.abs((tonumber(a_hash.my) or 0) - (tonumber(b_hash.my) or 0)) < 0.0001;
end

-- Lua text for a value (notes hold strings, numbers, booleans and small tables).
function share.Ser(value, out_arr)
    local kind_str = type(value);
    if (kind_str == 'string') then
        table.insert(out_arr, ('%q'):format(value));
    elseif (kind_str == 'number') then
        if (value == math.floor(value) and math.abs(value) < 2^53) then
            table.insert(out_arr, ('%d'):format(value));
        else
            table.insert(out_arr, ('%.10g'):format(value));
        end
    elseif (kind_str == 'boolean') then
        table.insert(out_arr, tostring(value));
    elseif (kind_str == 'table') then
        table.insert(out_arr, '{');
        local n_int = #value;
        for i = 1, n_int do
            share.Ser(value[i], out_arr);
            table.insert(out_arr, ',');
        end
        local keys_arr = { };
        for k in pairs(value) do
            if (type(k) == 'string' or (type(k) == 'number' and (k < 1 or k > n_int or k ~= math.floor(k)))) then
                table.insert(keys_arr, k);
            end
        end
        table.sort(keys_arr, function (a, b) return tostring(a) < tostring(b); end);
        for _, k in ipairs(keys_arr) do
            if (type(k) == 'string' and k:match('^[%a_][%w_]*$')) then
                table.insert(out_arr, k .. '=');
            else
                table.insert(out_arr, '[');
                share.Ser(k, out_arr);
                table.insert(out_arr, ']=');
            end
            share.Ser(value[k], out_arr);
            table.insert(out_arr, ',');
        end
        table.insert(out_arr, '}');
    else
        table.insert(out_arr, 'nil');
    end
end

-- The file's text (without its first line), and the set of shared notes in it.
function share.Build()
    local out_arr = { 'return {\n', 'next_id = ', tostring(share.data.next_id), ',\n' };
    for _, key_str in ipairs({ 'guides_added', 'guides_version', 'migrated' }) do
        table.insert(out_arr, key_str .. ' = ');
        share.Ser(share.data[key_str] or { }, out_arr);
        table.insert(out_arr, ',\n');
    end
    table.insert(out_arr, 'zones = {\n');
    local known_hash = { };
    local zones_arr = { };
    for zone_str in pairs(state_hash.zones) do table.insert(zones_arr, zone_str); end
    table.sort(zones_arr, function (a, b) return (tonumber(a) or 0) < (tonumber(b) or 0); end);
    for _, zone_str in ipairs(zones_arr) do
        local ids_arr = { };
        for id_str, note_hash in pairs(state_hash.zones[zone_str]) do
            if (not note_hash.char) then table.insert(ids_arr, id_str); end
        end
        if (#ids_arr > 0) then
            table.sort(ids_arr, function (a, b) return (tonumber(a) or 0) < (tonumber(b) or 0); end);
            table.insert(out_arr, ('[%q] = {\n'):format(zone_str));
            for _, id_str in ipairs(ids_arr) do
                table.insert(out_arr, ('  [%q] = '):format(id_str));
                share.Ser(state_hash.zones[zone_str][id_str], out_arr);
                table.insert(out_arr, ',\n');
                known_hash[zone_str .. ':' .. id_str] = true;
            end
            table.insert(out_arr, '},\n');
        end
    end
    table.insert(out_arr, '},\n}\n');
    return table.concat(out_arr), known_hash;
end

-- Notes another game window (another character) saved since our last look are added in.
function share.MergeDisk(disk_hash)
    if (type(disk_hash) ~= 'table') then return; end
    share.data.next_id = math.max(share.data.next_id, tonumber(disk_hash.next_id) or 1);
    for name_str, v in pairs(disk_hash.migrated or { }) do share.data.migrated[name_str] = v; end
    for zone_str, notes_hash in pairs(disk_hash.zones or { }) do
        for id_str, note_hash in pairs(notes_hash) do
            local key_str = zone_str .. ':' .. id_str;
            local here_hash = state_hash.zones[zone_str];
            if (not share.known[key_str] and (here_hash == nil or here_hash[id_str] == nil)) then
                state_hash.zones[zone_str] = here_hash or T{ };
                state_hash.zones[zone_str][id_str] = T(note_hash);
            elseif (not share.known[key_str] and not share.SameNote(here_hash[id_str], note_hash)) then
                -- Both game windows gave a new note the same number: keep both.
                here_hash[share.NewId()] = T(note_hash);
            end
        end
    end
end

-- Writes the shared notes (if anything changed). Notes saved meanwhile by another
-- game window are kept.
function share.Write()
    local disk_rev = share.ReadRev();
    if (disk_rev ~= nil and disk_rev ~= share.rev) then share.MergeDisk(share.ReadDisk()); end
    local body_str, known_hash = share.Build();
    if (body_str == share.body and disk_rev == share.rev) then return; end
    local rev_str = ('%d-%d'):format(os.time(), math.random(100000, 999999));
    local text_str = '-- mapnotes shared notes, rev ' .. rev_str .. ' (notes every character sees)\n' .. body_str;
    if (not share.WriteFile(text_str)) then
        Log('Could not save the shared notes: ' .. share.Path());
        return;
    end
    share.rev, share.body, share.known = rev_str, body_str, known_hash;
end

-- Keeps this character's settings file holding just its own notes, and writes the shared file.
function share.Sync()
    if (share.loaded ~= true) then return; end
    local own_hash = T{ };
    for zone_str, notes_hash in pairs(state_hash.zones) do
        for id_str, note_hash in pairs(notes_hash) do
            if (note_hash.char) then
                own_hash[zone_str] = own_hash[zone_str] or T{ };
                own_hash[zone_str][id_str] = note_hash;
            end
        end
    end
    config_hash.zones = own_hash;
    config_hash.next_id = share.data.next_id;
    local ok_bool, err = pcall(share.Write);
    if (not ok_bool) then Log('Shared notes not saved: ' .. tostring(err)); end
end

-- Puts one character's notes into the shared set. Wiki sets are added once (from the first
-- character that has them); a note just like one already shared is skipped.
function share.Absorb(zones_hash, added_hash, version_hash)
    added_hash, version_hash = added_hash or { }, version_hash or { };
    local take_hash = { };
    for key_str, v in pairs(added_hash) do
        if (v == true and share.data.guides_added[key_str] ~= true) then take_hash[key_str] = true; end
    end
    local seen_hash = { };
    local function Sig(zone_str, note_hash)
        return ('%s|%s|%s|%.4f|%.4f'):format(zone_str, tostring(note_hash.text), tostring(note_hash.floor),
            tonumber(note_hash.mx) or 0, tonumber(note_hash.my) or 0);
    end
    for zone_str, notes_hash in pairs(state_hash.zones) do
        for _, note_hash in pairs(notes_hash) do
            if (note_hash.guide == nil) then seen_hash[Sig(zone_str, note_hash)] = true; end
        end
    end
    local groups_hash = { };
    local count_int = 0;
    for zone_str, notes_hash in pairs(zones_hash or { }) do
        if (type(notes_hash) == 'table') then
            for _, note_hash in pairs(notes_hash) do
                local take_bool = false;
                if (type(note_hash) ~= 'table' or note_hash.char) then
                    take_bool = false;
                elseif (note_hash.guide ~= nil) then
                    take_bool = take_hash[note_hash.guide] == true;
                else
                    local sig_str = Sig(zone_str, note_hash);
                    take_bool = not seen_hash[sig_str];
                    seen_hash[sig_str] = true;
                end
                if (take_bool) then
                    local id_str = share.NewId();
                    local copy_hash = T{ };
                    for k, v in pairs(note_hash) do copy_hash[k] = v; end
                    if (type(copy_hash.group) == 'string') then
                        groups_hash[copy_hash.group] = groups_hash[copy_hash.group] or ('r' .. id_str);
                        copy_hash.group = groups_hash[copy_hash.group];
                    end
                    state_hash.zones[zone_str] = state_hash.zones[zone_str] or T{ };
                    state_hash.zones[zone_str][id_str] = copy_hash;
                    if (copy_hash.guide == nil) then count_int = count_int + 1; end
                end
            end
        end
    end
    for key_str, v in pairs(added_hash) do
        if (take_hash[key_str]) then
            share.data.guides_added[key_str] = true;
            share.data.guides_version[key_str] = version_hash[key_str] or 1;
        elseif (v == false and share.data.guides_added[key_str] == nil) then
            share.data.guides_added[key_str] = false;
        end
    end
    return count_int;
end

-- Every other character's settings folder that was never shared yet: share its notes now.
function share.ScanOthers(current_str)
    local names_hash = { };
    local base_str = share.Dir();
    local get_fn = ashita.fs.get_directory or ashita.fs.get_dir;
    if (get_fn == nil) then return 0; end
    for _, args_arr in ipairs({ { base_str }, { base_str, '.*' }, { base_str, '.*settings\\.lua$', true } }) do
        local ok_bool, list_arr = pcall(get_fn, unpack(args_arr));
        if (ok_bool and type(list_arr) == 'table') then
            for _, entry_str in pairs(list_arr) do
                if (type(entry_str) == 'string') then
                    local name_str = entry_str:match('([^\\/]+)[\\/]settings%.lua$') or entry_str:match('^([^\\/]+)[\\/]*$');
                    if (name_str ~= nil) then names_hash[name_str] = true; end
                end
            end
        end
    end
    local count_int = 0;
    for name_str in pairs(names_hash) do
        local path_str = base_str .. name_str .. '\\settings.lua';
        if (name_str ~= current_str and not share.data.migrated[name_str] and ashita.fs.exists(path_str)) then
            local ok_bool, other_hash = pcall(dofile, path_str);
            if (ok_bool and type(other_hash) == 'table') then
                count_int = count_int + share.Absorb(other_hash.zones, other_hash.guides_added, other_hash.guides_version);
                share.data.migrated[name_str] = true;
            end
        end
    end
    return count_int;
end

-- On load and on a character change: the shared notes plus this character's own.
-- The first time, this character's old notes (and every other character's) become shared.
function share.LoadAll()
    local disk_hash = share.ReadDisk();
    if (disk_hash == nil) then
        share.KeepDamaged();
        disk_hash = { };
    end
    share.data = {
        next_id        = math.max(tonumber(disk_hash.next_id) or 1, tonumber(config_hash.next_id) or 1),
        guides_added   = disk_hash.guides_added or { },
        guides_version = disk_hash.guides_version or { },
        migrated       = disk_hash.migrated or { },
    };
    share.rev = share.ReadRev();
    share.body = nil;
    share.known = { };
    state_hash.zones = T{ };
    for zone_str, notes_hash in pairs(disk_hash.zones or { }) do
        state_hash.zones[zone_str] = T{ };
        for id_str, note_hash in pairs(notes_hash) do
            note_hash.char = nil;
            state_hash.zones[zone_str][id_str] = T(note_hash);
            share.known[zone_str .. ':' .. id_str] = true;
        end
    end

    -- This character's own notes (ids made unique against the shared ones).
    for zone_str, notes_hash in pairs(config_hash.zones or { }) do
        for id_str, note_hash in pairs(notes_hash) do
            if (type(note_hash) == 'table' and note_hash.char) then
                state_hash.zones[zone_str] = state_hash.zones[zone_str] or T{ };
                local new_id_str = id_str;
                if (state_hash.zones[zone_str][new_id_str] ~= nil or tonumber(id_str) == nil) then
                    new_id_str = share.NewId();
                else
                    share.data.next_id = math.max(share.data.next_id, tonumber(id_str) + 1);
                end
                state_hash.zones[zone_str][new_id_str] = note_hash;
            end
        end
    end

    local folder_str = share.Folder();
    local moved_int = 0;
    if (not config_hash.shared_moved) then
        if (not share.data.migrated[folder_str]) then
            moved_int = share.Absorb(config_hash.zones, config_hash.guides_added, config_hash.guides_version);
        end
        share.data.migrated[folder_str] = true;
        config_hash.shared_moved = true;
    end
    moved_int = moved_int + share.ScanOthers(folder_str);
    share.loaded = true;
    if (moved_int > 0) then
        Log(('%d of your notes are now shared by all your characters.'):fmt(moved_int));
    end
    share.Sync();
    settings.save();
end

-- Every few seconds: if another game window saved the shared notes, load its changes.
function share.Tick()
    if (share.loaded ~= true) then return; end
    local now_num = os.clock();
    if (now_num - share.check_at < 3) then return; end
    share.check_at = now_num;
    local disk_rev = share.ReadRev();
    if (disk_rev == nil or disk_rev == share.rev) then return; end
    if (state_hash.dirty_bool or imgui.IsMouseDown(0)) then return; end
    local disk_hash = share.ReadDisk();
    if (disk_hash == nil) then return; end
    share.data.next_id = math.max(share.data.next_id, tonumber(disk_hash.next_id) or 1);
    -- Shared notes: as the file has them. This character's own notes stay.
    local zones_hash = T{ };
    for zone_str, notes_hash in pairs(state_hash.zones) do
        for id_str, note_hash in pairs(notes_hash) do
            if (note_hash.char) then
                zones_hash[zone_str] = zones_hash[zone_str] or T{ };
                zones_hash[zone_str][id_str] = note_hash;
            end
        end
    end
    for zone_str, notes_hash in pairs(disk_hash.zones or { }) do
        for id_str, note_hash in pairs(notes_hash) do
            zones_hash[zone_str] = zones_hash[zone_str] or T{ };
            local own_hash = zones_hash[zone_str][id_str];
            if (own_hash ~= nil and not share.SameNote(own_hash, note_hash)) then
                -- Same number as one of this character's own notes: ours gets a new one.
                zones_hash[zone_str][share.NewId()] = own_hash;
                own_hash = nil;
                state_hash.dirty_bool = true;
            end
            if (own_hash == nil) then
                note_hash.char = nil;
                zones_hash[zone_str][id_str] = T(note_hash);
            end
        end
    end
    state_hash.zones = zones_hash;
    share.data.guides_added = disk_hash.guides_added or share.data.guides_added;
    share.data.guides_version = disk_hash.guides_version or share.data.guides_version;
    for name_str, v in pairs(disk_hash.migrated or { }) do share.data.migrated[name_str] = v; end
    share.rev = disk_rev;
    share.body, share.known = share.Build();
end

-- Makes a note (and the rest of its recorded path, if any) shared or for this character only.
function share.SetCharOnly(zone_str, id_str, char_bool)
    local notes_hash = state_hash.zones[zone_str];
    if (notes_hash == nil or notes_hash[id_str] == nil) then return; end
    local group_str = notes_hash[id_str].group;
    for other_id_str, note_hash in pairs(notes_hash) do
        if (other_id_str == id_str or (group_str ~= nil and note_hash.group == group_str)) then
            note_hash.char = char_bool or nil;
        end
    end
end

end

local function Save()
    state_hash.share.Sync();
    settings.save();
    state_hash.dirty_bool = false;
end

local function Clamp(value_num, low_num, high_num)
    return math.max(low_num, math.min(high_num, value_num));
end

-- ImGui size/position calls return either two numbers or one { x, y } table depending on the build.
-- Some values (like io.DisplaySize) come back as an ImVec2 userdata with .x and .y.
local function GetPair(a, b)
    if (type(a) == 'table') then return a.x or a[1], a.y or a[2]; end
    if (type(a) == 'userdata' or type(a) == 'cdata') then
        local ok_bool, x, y = pcall(function () return a.x, a.y; end);
        if (ok_bool) then return tonumber(x), tonumber(y); end
        return nil, nil;
    end
    return a, b;
end

local function GetMenuName()
    if (menu_ptr_int == 0) then return ''; end
    local sub_ptr_int = ashita.memory.read_uint32(menu_ptr_int);
    if (sub_ptr_int == 0) then return ''; end
    local sub_value_int = ashita.memory.read_uint32(sub_ptr_int);
    if (sub_value_int == 0) then return ''; end
    local header_int = ashita.memory.read_uint32(sub_value_int + 4);
    if (header_int == 0) then return ''; end
    local name_str = ashita.memory.read_string(header_int + 0x46, 16);
    return (name_str:gsub('%z', ''));
end

local function IsMapOpen()
    return GetMenuName():find('map', 1, true) ~= nil;
end

-- Returns nil while zoning or at character select.
local function GetZone()
    if (GetPlayerEntity() == nil) then return nil; end
    local zone_int = AshitaCore:GetMemoryManager():GetParty():GetMemberZone(0);
    if (zone_int == 0) then return nil; end
    return tostring(zone_int);
end

local function GetZoneName(zone_str)
    return AshitaCore:GetResourceManager():GetString('zones.names', tonumber(zone_str)) or ('Zone ' .. zone_str);
end

-- Older Ashita builds have SetWindowFontScale; newer ones size fonts with PushFont.
local function PushTextSize(size_int)
    if (imgui.SetWindowFontScale ~= nil) then
        imgui.SetWindowFontScale(1);
        imgui.SetWindowFontScale(size_int / imgui.GetFontSize());
        return false;
    end
    imgui.PushFont(imgui.GetFont(), size_int);
    return true;
end

local function PopTextSize(pushed_bool)
    if (pushed_bool) then imgui.PopFont(); else imgui.SetWindowFontScale(1); end
end

-- Wraps BeginCombo results so we know when one of our dropdowns is open.
local function ComboOpened(open_bool)
    if (open_bool) then state_hash.combo_open_bool = true; end
    return open_bool;
end

-- True while the game's chat line is open for typing.
local function ChatInputOpen()
    local ok_bool, open_int = pcall(function () return AshitaCore:GetChatManager():IsInputOpen(); end);
    return ok_bool and open_int ~= nil and open_int ~= 0 and open_int ~= false;
end

-- Keeps our window in front of every other ImGui window, other addons' too.
-- It waits while you're clicking or typing anywhere so it never steals a text box or a drag.
local function KeepOnTop()
    if (not config_hash.on_top) then return; end
    if (imgui.IsMouseDown(0) or imgui.IsMouseDown(1)) then return; end
    if (imgui.IsAnyItemActive ~= nil and imgui.IsAnyItemActive()) then return; end
    -- Taking focus closes any open dropdown, so leave focus alone while one is open.
    if (state_hash.combo_was_open_bool) then return; end
    imgui.SetNextWindowFocus();
end

-- Windows can't be dragged off the screen. While you drag a window by its title bar we place
-- it ourselves each frame (where the mouse puts it, held inside the screen), so it stops
-- smoothly at the edge. Any other time a window ends up past an edge (after a resize, or the
-- game window got smaller), it is moved back on screen once.
local offscreen_fix_hash = { };
local window_drag_hash   = { };      -- key -> { off_x, off_y, w, h } while being dragged
local screen_size_arr    = nil;

local function ClampToScreen(x, y, w, h)
    if (screen_size_arr == nil) then return x, y; end
    return math.max(0, math.min(x, screen_size_arr[1] - w)), math.max(0, math.min(y, screen_size_arr[2] - h));
end

local function BeforeWindow(key_str)
    local drag_hash = window_drag_hash[key_str];
    if (drag_hash ~= nil and imgui.IsMouseDown(0)) then
        local mouse_x, mouse_y = GetPair(imgui.GetMousePos());
        if (mouse_x ~= nil) then
            local x, y = ClampToScreen(mouse_x - drag_hash.off_x, mouse_y - drag_hash.off_y, drag_hash.w, drag_hash.h);
            -- Pulled onto the edges of nearby windows (ours and the other addons') and the screen.
            -- (winsnap.lua, shared with xmacro, eventtracker and infomanager. Looked up here rather
            -- than kept in a local: this file is close to Lua's limit of 200 top-level locals.)
            local snap_ok, snap_mod = pcall(require, 'winsnap');
            if (snap_ok and type(snap_mod) == 'table') then
                x, y = snap_mod.Snap('mapnotes:' .. key_str, x, y, drag_hash.w, drag_hash.h);
            end
            pcall(imgui.SetNextWindowPos, { x, y }, ImGuiCond_Always);
        end
        offscreen_fix_hash[key_str] = nil;
        return;
    end
    local pos_arr = offscreen_fix_hash[key_str];
    if (pos_arr == nil) then return; end
    offscreen_fix_hash[key_str] = nil;
    pcall(imgui.SetNextWindowPos, pos_arr, ImGuiCond_Always);
end

local function KeepOnScreen(key_str)
    pcall(function ()
        local screen_w, screen_h = GetPair(imgui.GetIO().DisplaySize);
        if (type(screen_w) ~= 'number' or screen_w <= 0) then return; end
        screen_size_arr = { screen_w, screen_h };
        local x, y = GetPair(imgui.GetWindowPos());
        local w, h = GetPair(imgui.GetWindowSize());
        if (x == nil or w == nil) then return; end
        -- Tell winsnap where this window is, so other windows (any addon's) can snap to it.
        local snap_ok, snap_mod = pcall(require, 'winsnap');
        if (snap_ok and type(snap_mod) == 'table') then snap_mod.Publish('mapnotes:' .. key_str, x, y, w, h); end
        local mouse_down_bool = imgui.IsMouseDown(0);

        local drag_hash = window_drag_hash[key_str];
        if (drag_hash ~= nil) then
            -- Let go, or the window is being resized rather than moved.
            if (not mouse_down_bool or math.abs(w - drag_hash.w) > 1 or math.abs(h - drag_hash.h) > 1) then
                window_drag_hash[key_str] = nil;
                drag_hash = nil;
            end
        elseif (imgui.IsMouseClicked ~= nil and imgui.IsMouseClicked(0) and imgui.IsWindowHovered()
            and not (imgui.IsAnyItemHovered ~= nil and imgui.IsAnyItemHovered())) then
            -- Pressed on the title bar or the window's background: a move may start.
            local mouse_x, mouse_y = GetPair(imgui.GetMousePos());
            if (mouse_x ~= nil) then
                window_drag_hash[key_str] = { off_x = mouse_x - x, off_y = mouse_y - y, w = w, h = h };
                return;
            end
        end
        if (drag_hash ~= nil or mouse_down_bool) then return; end

        local new_x, new_y = ClampToScreen(x, y, w, h);
        if (math.abs(new_x - x) > 0.5 or math.abs(new_y - y) > 0.5) then
            offscreen_fix_hash[key_str] = { new_x, new_y };
        end
    end);
end

-- "Always on top", with "Hide XIUI and other overlays" under it.
-- The overlay option only does anything while Always on top is on.
local function DrawOnTopOption(id_str, compact_bool)
    local top_arr = { config_hash.on_top == true };
    if (imgui.Checkbox('Always on top##mapnotes_top_' .. id_str, top_arr)) then
        config_hash.on_top = top_arr[1];
        state_hash.dirty_bool = true;
    end
    if (imgui.IsItemHovered()) then
        imgui.SetTooltip('Keeps the map window and the other Map Notes windows in front of other addon\nwindows and the game menus. Other windows still come forward while you click or drag them.');
    end
    if (not config_hash.on_top) then return; end
    if (compact_bool) then imgui.SameLine(); else imgui.Indent(20); end
    local huds_arr = { config_hash.hide_huds == true };
    if (imgui.Checkbox((compact_bool and 'Hide XIUI' or 'Hide XIUI and other overlays while the map is open') .. '##mapnotes_huds_' .. id_str, huds_arr)) then
        config_hash.hide_huds = huds_arr[1];
        state_hash.dirty_bool = true;
    end
    if (imgui.IsItemHovered()) then
        imgui.SetTooltip('XIUI draws on a layer that is always above every window, so it can only be kept\nout of the way by hiding it. It comes back as soon as you close the map.');
    end
    if (not compact_bool) then imgui.Unindent(20); end
end

-- XIUI (and HXUI) draw on ImGui's foreground layer, which paints over every window,
-- so no window can be raised above them. They do hide themselves while Ashita's font
-- manager is hidden (the same switch the autohide addon uses), so hide it while the
-- map window is open and show it again afterwards. Other addons' text hides too.
local function SetFontsVisible(visible_bool)
    pcall(function ()
        local font_mgr = AshitaCore:GetFontManager();
        if (font_mgr.SetVisible ~= nil) then
            font_mgr:SetVisible(visible_bool);
        elseif (font_mgr.SetHideObjects ~= nil) then
            font_mgr:SetHideObjects(not visible_bool);
        end
    end);
    -- On-screen pictures (primitives) too.
    pcall(function ()
        local prim_mgr = AshitaCore:GetPrimitiveManager();
        if (prim_mgr.SetVisible ~= nil) then
            prim_mgr:SetVisible(visible_bool);
        elseif (prim_mgr.SetHideObjects ~= nil) then
            prim_mgr:SetHideObjects(not visible_bool);
        end
    end);
end

local function FontsVisible()
    local ok_bool, visible_bool = pcall(function ()
        local font_mgr = AshitaCore:GetFontManager();
        if (font_mgr.GetVisible ~= nil) then return font_mgr:GetVisible(); end
        if (font_mgr.GetHideObjects ~= nil) then return not font_mgr:GetHideObjects(); end
        return true;
    end);
    return (not ok_bool) or visible_bool ~= false;
end

local function UpdateHudHiding()
    local want_bool = config_hash.on_top and config_hash.hide_huds and state_hash.viewer_open_bool[1];
    if (want_bool and not state_hash.hid_fonts_bool) then
        -- Only take over if it's showing now, so we never undo another addon's hiding.
        if (FontsVisible()) then
            SetFontsVisible(false);
            state_hash.hid_fonts_bool = true;
        end
    elseif (not want_bool and state_hash.hid_fonts_bool) then
        SetFontsVisible(true);
        state_hash.hid_fonts_bool = false;
    end
end

-- Game window size; only used to convert notes saved by version 1.x.
local function GetScreenSize()
    local ok_bool, w_num, h_num = pcall(function ()
        local config_mgr = AshitaCore:GetConfigurationManager();
        return config_mgr:GetFloat('boot', 'ffxi.registry', '0001', 1024),
               config_mgr:GetFloat('boot', 'ffxi.registry', '0002', 768);
    end);
    if (not ok_bool or w_num == nil or w_num <= 0 or h_num == nil or h_num <= 0) then
        return 1024, 768;
    end
    return w_num, h_num;
end

local function IsHighlighted(zone_str, id_str)
    local h_hash = state_hash.highlight_hash;
    if (h_hash == nil) then return false; end
    if (os.time() > h_hash.until_num) then
        state_hash.highlight_hash = nil;
        return false;
    end
    return h_hash.zone_str == zone_str and h_hash.id_str == id_str;
end

local function FileExists(path_str)
    local file = io.open(path_str, 'rb');
    if (file == nil) then return false; end
    file:close();
    return true;
end

local function FindFile(base_str)
    for _, ext_str in ipairs(map_exts_arr) do
        if (FileExists(base_str .. ext_str)) then return base_str .. ext_str; end
    end
    return nil;
end

-- Map pictures for a zone, one per floor, from the addon's maps folder:
-- maps\<zone id>.jpg for a one-map zone, or maps\<zone id>_1.jpg, _2.jpg, ... for floors.
-- maps\<zone name>.<ext> also works. Any of .png .jpg .bmp .dds.
local function FindMapFiles(zone_str)
    local cached_arr = state_hash.map_files_hash[zone_str];
    if (cached_arr ~= nil) then return cached_arr; end

    local dir_str   = addon.path .. 'maps\\';
    local files_arr = { };
    for _, name_str in ipairs({ zone_str, GetZoneName(zone_str) }) do
        local path_str = FindFile(dir_str .. name_str);
        if (path_str ~= nil) then
            table.insert(files_arr, path_str);
            break;
        end
    end
    for floor_int = 1, max_floors_int do
        local path_str = FindFile(('%s%s_%d'):fmt(dir_str, zone_str, floor_int));
        if (path_str == nil) then break; end
        table.insert(files_arr, path_str);
    end

    state_hash.map_files_hash[zone_str] = files_arr;
    return files_arr;
end

-- Loads (once) a map picture. Returns { ptr, id, w, h } or nil.
local function LoadTexture(path_str)
    local cached = state_hash.textures_hash[path_str];
    if (cached ~= nil) then return cached or nil; end
    state_hash.textures_hash[path_str] = false;

    local ok_bool, tex_hash = pcall(function ()
        local ptr_arr = ffi.new('IDirect3DTexture8*[1]');
        if (ffi.C.D3DXCreateTextureFromFileA(d3d8.get_device(), path_str, ptr_arr) ~= ffi.C.S_OK) then
            return nil;
        end
        local tex_ptr = ffi.cast('IDirect3DTexture8*', ptr_arr[0]);
        local res_int, desc = tex_ptr:GetLevelDesc(0);
        local w_int = (res_int == ffi.C.S_OK and desc ~= nil) and desc.Width or 512;
        local h_int = (res_int == ffi.C.S_OK and desc ~= nil) and desc.Height or 512;
        return { ptr = tex_ptr, id = tonumber(ffi.cast('uint32_t', tex_ptr)), w = w_int, h = h_int };
    end);

    if (not ok_bool or tex_hash == nil) then
        Log('Could not load map picture: ' .. path_str);
        return nil;
    end
    state_hash.textures_hash[path_str] = tex_hash;
    return tex_hash;
end

local function ReleaseTextures()
    for _, tex_hash in pairs(state_hash.textures_hash) do
        if (tex_hash) then pcall(function () tex_hash.ptr:Release(); end); end
    end
    state_hash.textures_hash = { };
    state_hash.map_files_hash = { };
    state_hash.map_zones_arr = nil;
end

---------------------------------------------------------------------------
-- Where you and your party are on the map
---------------------------------------------------------------------------
-- Map edges in game coordinates from the HorizonXI wiki, for the pictures it has them for.
local map_bounds_hash = (function ()
    local ok_bool, result = pcall(dofile, addon.path .. 'mapbounds.lua');
    if (ok_bool and type(result) == 'table') then return result; end
    return { };
end)();

-- Which 16-pixel cells of each multi-floor picture have rooms or paths drawn (mapink.lua).
local map_ink_hash = (function ()
    local ok_bool, result = pcall(dofile, addon.path .. 'mapink.lua');
    if (ok_bool and type(result) == 'table') then return result; end
    return { };
end)();

-- How many cells around a spot (3x3) have something drawn on picture n of a zone.
local function InkAt(zone_str, pic_int, mx_num, my_num)
    local ink_str = map_ink_hash[('%s_%d'):fmt(zone_str, pic_int)];
    if (ink_str == nil) then return 0; end
    local cx_int, cy_int = math.floor(mx_num * 32), math.floor(my_num * 32);
    local count_int = 0;
    for row_int = math.max(0, cy_int - 1), math.min(31, cy_int + 1) do
        local row_num = tonumber(ink_str:sub(row_int * 8 + 1, row_int * 8 + 8), 16) or 0;
        for col_int = math.max(0, cx_int - 1), math.min(31, cx_int + 1) do
            if (bit.band(row_num, bit.lshift(1, 31 - col_int)) ~= 0) then count_int = count_int + 1; end
        end
    end
    return count_int;
end

pcall(ffi.cdef, [[
    typedef int32_t (__thiscall* mapnotes_floor_f)(void* pThis, float X, float Y, float Z);
]]);

-- The game's own table of zone maps: one 14-byte entry per map with its scale and offsets.
-- Signatures and layout as used by the boussole addon (github.com/loonsies/boussole).
local map_table_sig_str  = '8A0D????????5333C05684C95774??8A5424188B7424148B7C2410B9';
local floor_func_sig_str = '8B542408568D4424108BF18B4C2410508B44240C';
local floor_this_sig_str = '8B7424148B4424108B7C240C8B0D';
local map_entry_size_int = 0x0E;
local map_entry_max_int  = 3000;

-- Unused or duplicate maps in the game's table (from Windower's ResourceExtractor).
local skip_floors_hash = {
    [2] = { [0] = true }, [29] = { [2] = true }, [30] = { [2] = true }, [44] = { [2] = true },
    [140] = { [15] = true }, [142] = { [0] = true }, [169] = { [3] = true }, [171] = { [0] = true },
    [173] = { [0] = true }, [174] = { [0] = true }, [191] = { [0] = true },
    [205] = { [18] = true }, [226] = { [0] = true }, [242] = { [0] = true },
};

local me_color_arr       = { 1.00, 0.85, 0.10, 1.0 };
local floor_check_secs   = 0.25;    -- how often to ask the game which floor someone is on
local flash_secs         = 5;       -- how long a picked member's marker flashes
local flash_color_arr    = { 1.00, 0.30, 0.90, 1.0 };

local pos_hash = {
    table_int    = nil,     -- address of the game's map table, 0 if not found
    floor_func   = nil,     -- the game's "which floor is this point on" function, false if not found
    floor_this   = nil,
    calib_hash   = { },     -- calib_hash[zone_str] = { pics = { [n] = edges }, floor_pic = { [floor_id] = n } }
    floor_memo   = { },     -- floor_memo[key] = { at, pic }
    marker_err   = false,
};

-- Shift held down (Shift + drag moves the minimap).
function pos_hash.ShiftDown()
    local ok_bool, down = pcall(function () return imgui.GetIO().KeyShift; end);
    return ok_bool and down == true;
end

-- Beastmaster is your main job (9; a subjob doesn't count).
function pos_hash.IsBst()
    local ok_bool, job_int = pcall(function () return AshitaCore:GetMemoryManager():GetPlayer():GetMainJob(); end);
    return ok_bool and job_int == 9;
end

-- The Game map button (Beastmaster only): opens the game's own map with the game's /map
-- command. Our maps step aside while it's open, and the minimap comes back once it's closed.
-- gmap = { at, from = menu open before, seen = the map has opened, gone = closed since }.
function pos_hash.OpenGameMap()
    pos_hash.gmap = { at = pos_hash.Now(), from = GetMenuName(), seen = IsMapOpen() };
    pos_hash.shut_at, pos_hash.shut_stage, pos_hash.shut_seen = nil, nil, nil;
    state_hash.viewer_open_bool[1] = false;
    state_hash.viewer_auto_bool = false;
    if (not pos_hash.gmap.seen) then AshitaCore:GetChatManager():QueueCommand(1, '/map'); end
end
function pos_hash.GameMapTick()
    local g = pos_hash.gmap;
    if (g == nil) then return; end
    local now_num, name_str = pos_hash.Now(), GetMenuName();
    if (IsMapOpen()) then g.seen, g.gone = true, nil; return; end
    if (not g.seen) then
        if (now_num - g.at < 2) then return; end
        if (menu_ptr_int ~= 0) then Log('The game\'s map did not open here.'); end
    else
        -- Widescan and the map's other lists are menus of their own: still in the map. It's
        -- closed when no menu is left (or only the one from before), steadily for a moment.
        if (name_str ~= '' and (name_str ~= g.from or g.from:find('map', 1, true))) then g.gone = nil; return; end
        g.gone = g.gone or now_num;
        if (now_num - g.gone < 0.3) then return; end
    end
    pos_hash.gmap = nil;
    if (not config_hash.minimap_on) then
        config_hash.minimap_on = true;
        state_hash.dirty_bool = true;
    end
end

-- Which map is being drawn ('full' or 'mini'): each has its own dot and pin choices.
pos_hash.ctx = 'full';
function pos_hash.Opt(key_str)
    local v = nil;
    if (pos_hash.ctx == 'mini') then v = config_hash['mini_' .. key_str]; end
    if (v == nil) then v = config_hash[key_str]; end
    return v;
end
-- A tooltip for text that may hold a percent sign (notes, wiki details). SetTooltip and
-- TextColored can read their text as a format string, where a stray % prints garbage or worse.
function pos_hash.Tip(text_str)
    imgui.BeginTooltip();
    imgui.TextUnformatted(text_str);
    imgui.EndTooltip();
end
function pos_hash.PlainColored(color_arr, text_str)
    imgui.PushStyleColor(ImGuiCol_Text, color_arr);
    imgui.TextUnformatted(text_str);
    imgui.PopStyleColor(1);
end
function pos_hash.SetOpt(key_str, value)
    config_hash[(pos_hash.ctx == 'mini') and ('mini_' .. key_str) or key_str] = value;
end

local function Signed(value_int, bits_int)
    local top_int = 2 ^ (bits_int - 1);
    if (value_int >= top_int) then return value_int - 2 * top_int; end
    return value_int;
end

local function GetMapTable()
    if (pos_hash.table_int == nil) then
        pos_hash.table_int = 0;
        pcall(function ()
            local addr_int = ashita.memory.find('FFXiMain.dll', 0, map_table_sig_str, 0, 0);
            if (addr_int ~= nil and addr_int ~= 0) then
                pos_hash.table_int = ashita.memory.read_uint32(addr_int + 0x1C) or 0;
            end
        end);
    end
    return pos_hash.table_int;
end

-- Which map picture each of the game's floors shows, where the order of the floor ids
-- doesn't follow the pictures. Found by matching the remapster map DATs (read only)
-- against the wiki pictures. Some zones have two floor ids that show the same picture.
local fixed_floor_pic_hash = {
    [26]  = { [1] = 1, [2] = 2, [3] = 3 },                           -- Tavnazian Safehold
    [140] = { [1] = 1, [15] = 2 },
    [142] = { [1] = 1, [2] = 2 },
    [143] = { [1] = 1, [2] = 2, [3] = 3 },
    [145] = { [1] = 1, [15] = 2 },
    [147] = { [1] = 1, [15] = 2 },
    [151] = { [1] = 1, [2] = 2, [3] = 3, [4] = 4, [5] = 5, [6] = 6, [15] = 7 },
    [157] = { [4] = 1, [5] = 2, [6] = 3, [7] = 4, [8] = 5, [9] = 6 },
    [158] = { [1] = 1, [2] = 2, [3] = 3 },
    [161] = { [2] = 2, [15] = 3 },
    [162] = { [1] = 1, [2] = 2, [3] = 3, [4] = 4 },
    [167] = { [15] = 1, [16] = 2, [17] = 3 },
    [176] = { [1] = 1, [2] = 2, [3] = 3, [4] = 4, [5] = 5 },         -- Sea Serpent Grotto
    [184] = { [1] = 1, [2] = 2, [3] = 3, [15] = 4 },
    [192] = { [1] = 1, [2] = 2, [3] = 3, [4] = 4 },
    [195] = { [14] = 2, [15] = 1, [16] = 2, [17] = 3 },              -- The Eldieme Necropolis
    [196] = { [1] = 1, [14] = 2, [15] = 2, [16] = 3, [17] = 4 },     -- Gusgen Mines
    [197] = { [14] = 3, [15] = 1, [16] = 2, [17] = 3 },              -- Crawler's Nest
    [198] = { [14] = 2, [15] = 1, [16] = 2 },                        -- Maze of Shakhrami
    [200] = { [1] = 1, [2] = 2, [3] = 3, [14] = 3, [16] = 4 },       -- Garlaige Citadel
    [238] = { [1] = 1 },
};

-- The game's maps for one zone, sorted by floor id: { floor, edges = { west, east, south, north } }.
local function GetGameZoneMaps(zone_int)
    local table_int = GetMapTable();
    local maps_arr  = { };
    if (table_int == 0) then return maps_arr; end
    local seen_hash = { };
    local skip_hash = skip_floors_hash[zone_int] or { };
    pcall(function ()
        local mem = ashita.memory;
        for i = 0, map_entry_max_int do
            local base_int = table_int + i * map_entry_size_int;
            if (mem.read_uint16(base_int) == zone_int) then
                local floor_int = mem.read_uint8(base_int + 0x02);
                local scale_int = math.abs(Signed(mem.read_uint8(base_int + 0x05), 8));
                if (scale_int > 0 and not seen_hash[floor_int] and not skip_hash[floor_int]) then
                    seen_hash[floor_int] = true;
                    -- Map pixel (0-512) = position * scale / 5 - offset; Y runs north to south.
                    local ox_int = Signed(mem.read_uint16(base_int + 0x0A), 16);
                    local oy_int = Signed(mem.read_uint16(base_int + 0x0C), 16);
                    local unit_num = 5 / scale_int;
                    table.insert(maps_arr, {
                        floor = floor_int,
                        edges = { ox_int * unit_num, (ox_int + 512) * unit_num, -(oy_int + 512) * unit_num, -oy_int * unit_num },
                    });
                end
            end
        end
    end);
    table.sort(maps_arr, function (a, b) return a.floor < b.floor; end);
    return maps_arr;
end

-- How far apart two sets of edges are, as a share of the map's width. The wiki's edges
-- are close to the game's but can be off by 10% or more (Upper Jeuno is off by 12%).
local function EdgesDiff(a_arr, b_arr)
    local span_num = math.abs(a_arr[2] - a_arr[1]);
    local worst_num = 0;
    for i = 1, 4 do worst_num = math.max(worst_num, math.abs(a_arr[i] - b_arr[i]) / span_num); end
    return worst_num;
end

-- Pso'Xja: the game has 16 map ids for 20 pictures and gives the basements (pictures 2, 4,
-- 7, 11, 17-20) no map of their own, so the picture is worked out from your position
-- instead. Each tower has its own middle (the game table's offsets), and height (z, which
-- grows going down) says which level of it. Picture 16 covers two places: the entrance part of
-- its tower and the part north-east of it, which is laid over the first (edges.alt).
pos_hash.psoxja_towers = {
    { x =  300, y =  -60, levels = { { 8, 1 }, { 999, 2 } } },
    { x =  140, y = -340, levels = { { 24, 3 }, { 999, 4 } } },
    { x =  260, y =  300, levels = { { 8, 5 }, { 24, 6 }, { 999, 7 } } },
    { x = -340, y = -220, levels = { { 8, 8 }, { 24, 9 }, { 38, 10 }, { 999, 11 } } },
    { x = -320, y =  300, levels = { { 8, 12 }, { 24, 13 }, { 40, 14 }, { 999, 15 } } },
    { x = -140, y =   20, levels = { { 8, 16 } } },
    { x =  -20, y =  180, levels = { { 8, 16 } } },
    { x =  100, y =   20, levels = { { 8, 17 } } },
    { x =  -20, y = -100, levels = { { 8, 18 } } },
    { x =  -20, y =   20, levels = { { 8, 19 }, { 999, 20 } } },
};

function pos_hash.PsoXjaPic(x_num, y_num, z_num)
    if (x_num == nil or y_num == nil or z_num == nil) then return nil; end
    local best, best_num = nil, 130;
    for _, tower in ipairs(pos_hash.psoxja_towers) do
        local d_num = math.max(math.abs(x_num - tower.x), math.abs(y_num - tower.y));
        if (d_num < best_num and z_num < tower.levels[#tower.levels][1]) then best, best_num = tower, d_num; end
    end
    if (best == nil) then return nil; end
    local pic_int = nil;
    for _, level in ipairs(best.levels) do
        if (z_num < level[1]) then pic_int = level[2]; break; end
    end
    local dx_num = x_num - best.x;
    -- The way out of the G-9 tower climbs past the level above it.
    if (pic_int == 8 and dx_num > 62) then pic_int = 9; end
    -- The two long side corridors of the F-7 tower slope from its top level to its lowest.
    if (best.x == -320 and z_num >= 8) then
        if (math.abs(dx_num) > 84) then pic_int = 15;
        elseif (pic_int == 13 and math.abs(dx_num) > 45 and y_num > 304 and y_num < 316) then
            pic_int = math.abs(dx_num) > 70 and 15 or 12;
        end
    end
    return pic_int;
end

function pos_hash.PsoXjaCalibration()
    local calib_hash = { pics = { }, floor_pic = { } };
    for _, tower in ipairs(pos_hash.psoxja_towers) do
        for _, level in ipairs(tower.levels) do
            local pic_int = level[2];
            calib_hash.floor_pic[pic_int] = pic_int;     -- GetGameFloor answers with the picture here
            calib_hash.pics[pic_int] = calib_hash.pics[pic_int] or { tower.x - 320, tower.x + 320, tower.y - 320, tower.y + 320 };
        end
    end
    -- Spots right of west and above south move by dx, dy before they're put on the picture.
    calib_hash.pics[16].alt = { west = -80, south = 100, dx = -120, dy = -160 };
    return calib_hash;
end

-- Works out, once per zone, where each of its map pictures sits in the world and
-- which of the game's floors each picture shows.
local function GetCalibration(zone_str)
    local calib_hash = pos_hash.calib_hash[zone_str];
    if (calib_hash ~= nil) then return calib_hash; end
    if (zone_str == '9') then
        pos_hash.calib_hash[zone_str] = pos_hash.PsoXjaCalibration();
        return pos_hash.calib_hash[zone_str];
    end
    calib_hash = { pics = { }, floor_pic = { } };

    local count_int = #FindMapFiles(zone_str);
    local maps_arr  = GetGameZoneMaps(tonumber(zone_str));
    local used_hash = { };

    -- Floors we know the picture of.
    local fixed_hash = fixed_floor_pic_hash[tonumber(zone_str)] or { };
    for i, map_hash in ipairs(maps_arr) do
        local pic_int = fixed_hash[map_hash.floor];
        if (pic_int ~= nil and pic_int <= count_int) then
            used_hash[i] = true;
            calib_hash.floor_pic[map_hash.floor] = pic_int;
            calib_hash.pics[pic_int] = calib_hash.pics[pic_int] or map_hash.edges;
        end
    end

    -- Pictures with wiki edges: find the game floor with about the same edges and use the
    -- game's exact edges. The wiki's are only used when the game's table can't be read.
    for n = 1, count_int do
        local edges_arr = map_bounds_hash[count_int == 1 and zone_str or ('%s_%d'):fmt(zone_str, n)];
        if (edges_arr ~= nil and calib_hash.pics[n] == nil) then
            calib_hash.pics[n] = edges_arr;
            -- The closest unused game map, if it's close enough to be the same one.
            local best_int, best_num = nil, 0.20;
            for i, map_hash in ipairs(maps_arr) do
                local diff_num = EdgesDiff(map_hash.edges, edges_arr);
                if (not used_hash[i] and diff_num < best_num) then best_int, best_num = i, diff_num; end
            end
            if (best_int ~= nil) then
                local map_hash = maps_arr[best_int];
                used_hash[best_int] = true;
                calib_hash.floor_pic[map_hash.floor] = n;
                calib_hash.pics[n] = map_hash.edges;
            end
        end
    end

    -- The rest go in order: the zone's next unused game map for the next picture.
    local next_int = 1;
    for n = 1, count_int do
        local has_floor_bool = false;
        for _, pic_int in pairs(calib_hash.floor_pic) do
            if (pic_int == n) then has_floor_bool = true; end
        end
        if (not has_floor_bool) then
            while (used_hash[next_int]) do next_int = next_int + 1; end
            local map_hash = maps_arr[next_int];
            if (map_hash ~= nil) then
                used_hash[next_int] = true;
                calib_hash.floor_pic[map_hash.floor] = n;
                -- The game's own edges are exact; the wiki's are only a fallback.
                calib_hash.pics[n] = map_hash.edges;
            end
        end
    end

    pos_hash.calib_hash[zone_str] = calib_hash;
    return calib_hash;
end

-- Asks the game which of the zone's maps a point is on. x, y are flat; z is height.
-- (In Pso'Xja: which picture, see PsoXjaPic.)
local function GetGameFloor(x_num, y_num, z_num)
    if (GetZone() == '9') then return pos_hash.PsoXjaPic(x_num, y_num, z_num); end
    if (pos_hash.floor_func == nil) then
        pos_hash.floor_func = false;
        pcall(function ()
            local func_int = ashita.memory.find('FFXiMain.dll', 0, floor_func_sig_str, 0, 0);
            local this_int = ashita.memory.find('FFXiMain.dll', 0, floor_this_sig_str, 0x0E, 0);
            if (func_int ~= nil and func_int ~= 0 and this_int ~= nil and this_int ~= 0) then
                pos_hash.floor_func = ffi.cast('mapnotes_floor_f', func_int);
                pos_hash.floor_this = this_int;
            end
        end);
    end
    if (not pos_hash.floor_func) then return nil; end
    local ok_bool, floor_int = pcall(function ()
        local obj_int = ashita.memory.read_uint32(ashita.memory.read_uint32(pos_hash.floor_this));
        if (obj_int == 0) then return nil; end
        return pos_hash.floor_func(ffi.cast('void*', obj_int), x_num, z_num, y_num);
    end);
    if (ok_bool and floor_int ~= nil) then return tonumber(floor_int); end
    return nil;
end

-- Which picture of the zone a position is on, or nil if we can't tell.
local function GetPictureFor(key_str, zone_str, x_num, y_num, z_num)
    local now_num  = os.clock();
    local memo_hash = pos_hash.floor_memo[key_str];
    if (memo_hash ~= nil and memo_hash.zone_str == zone_str and now_num - memo_hash.at < floor_check_secs) then
        return memo_hash.pic;
    end
    local calib_hash = GetCalibration(zone_str);
    local pic_int = nil;
    local floor_int = GetGameFloor(x_num, y_num, z_num);
    if (floor_int ~= nil) then pic_int = calib_hash.floor_pic[floor_int]; end
    -- One picture and nothing from the game to go on: it must be that one.
    if (pic_int == nil and #FindMapFiles(zone_str) == 1 and (floor_int == nil or next(calib_hash.floor_pic) == nil)) then pic_int = 1; end
    pos_hash.floor_memo[key_str] = { at = now_num, pic = pic_int, zone_str = zone_str };
    return pic_int;
end

-- Members too far away to be loaded: the server tells the game where they are when the
-- game's map asks (packet 0x0D2 out, one 0x0A0 back per member in the zone). We ask the
-- same way while our full map, minimap or party list is showing, and keep the answers here
-- by server id. (Times are wall-clock seconds, pos_hash.Now.)
local far_hash      = { };      -- far_hash[server id] = { zone_str, x, y, z, at }
local far_max_age   = 12;       -- seconds an answer stays good
local far_every_num = 2;        -- seconds between requests
local far_last_num  = 0;

local function GetFarSpot(party, i, zone_str)
    local id_int = party:GetMemberServerId(i);
    local far_spot = id_int ~= nil and far_hash[id_int] or nil;
    if (far_spot ~= nil and far_spot.zone_str == zone_str and pos_hash.Now() - far_spot.at < far_max_age) then
        return far_spot;
    end
    return nil;
end

local function RequestFarSpots()
    if (not config_hash.far_party) then return; end
    local mini_bool = pos_hash.Now() - (pos_hash.mini_drawn_at or -9) < 1;     -- the minimap is showing
    if (not (state_hash.viewer_open_bool[1] or state_hash.party_open_bool[1] or mini_bool)) then return; end
    if (not (config_hash.show_party or config_hash.show_alliance or config_hash.mini_show_party or config_hash.mini_show_alliance or state_hash.party_open_bool[1])) then return; end
    local now_num = pos_hash.Now();
    if (now_num - far_last_num < far_every_num) then return; end
    far_last_num = now_num;
    pcall(function ()
        local party = AshitaCore:GetMemoryManager():GetParty();
        local zone_int = party:GetMemberZone(0);
        if (zone_int == nil or zone_int == 0) then return; end
        -- Only worth asking when someone else is in this zone.
        local other_bool = false;
        for i = 1, 17 do
            if (party:GetMemberIsActive(i) == 1 and party:GetMemberZone(i) == zone_int) then other_bool = true; end
        end
        if (not other_bool) then return; end
        AshitaCore:GetPacketManager():AddOutgoingPacket(0xD2, {
            0xD2, 0x04, 0x00, 0x00,
            bit.band(zone_int, 0xFF), bit.band(bit.rshift(zone_int, 8), 0xFF), 0x00, 0x00,
        });
    end);
end

-- You, then party (1-5) and alliance (6-17) members in the same zone: loaded nearby, or
-- anywhere in the zone once the server has said where they are.
-- Each: { name, x, y, z, yaw, kind = 'me' | 'party' | 'alliance' }.
local function GetPeople(zone_str, only_me_bool)
    local people_arr = { };
    pcall(function ()
        local party  = AshitaCore:GetMemoryManager():GetParty();
        local entity = AshitaCore:GetMemoryManager():GetEntity();
        for i = 0, 17 do
            local kind_str = (i == 0 and 'me') or (i <= 5 and 'party') or 'alliance';
            local want_bool = (kind_str == 'me' and (only_me_bool or config_hash.show_me))
                           or (kind_str == 'party' and pos_hash.Opt('show_party'))
                           or (kind_str == 'alliance' and pos_hash.Opt('show_alliance'));
            local flash_hash = state_hash.flash_hash;
            if (flash_hash ~= nil and os.clock() < flash_hash.until_num and party:GetMemberName(i) == flash_hash.name) then
                want_bool = true;       -- a member picked in the list shows even if their dots are off
            end
            if (only_me_bool and i > 0) then want_bool = false; end
            if (want_bool and party:GetMemberIsActive(i) == 1 and tostring(party:GetMemberZone(i)) == zone_str) then
                local index_int = party:GetMemberTargetIndex(i);
                local added_bool = false;
                -- Render flag 0x200: the character is loaded near you, so its position is current.
                if (index_int ~= nil and index_int > 0 and bit.band(entity:GetRenderFlags0(index_int) or 0, 0x200) ~= 0) then
                    local x_num = entity:GetLocalPositionX(index_int);
                    local y_num = entity:GetLocalPositionY(index_int);
                    if (x_num ~= 0 or y_num ~= 0) then
                        added_bool = true;
                        table.insert(people_arr, {
                            name = party:GetMemberName(i), kind = kind_str, trust = index_int >= 0x700,
                            x = x_num, y = y_num, z = entity:GetLocalPositionZ(index_int),
                            yaw = entity:GetLocalPositionYaw(index_int),
                        });
                    end
                end
                local far_spot = (not added_bool and i > 0) and GetFarSpot(party, i, zone_str) or nil;
                if (far_spot ~= nil) then
                    table.insert(people_arr, {
                        name = party:GetMemberName(i), kind = kind_str, far = true,
                        x = far_spot.x, y = far_spot.y, z = far_spot.z, yaw = 0,
                    });
                end
            end
        end
    end);
    return people_arr;
end

-- Spot on the map picture (0-1) for a world position, or nil.
local function WorldToMap(edges_arr, x_num, y_num)
    if (edges_arr == nil) then return nil; end
    local w_num, e_num, s_num, n_num = edges_arr[1], edges_arr[2], edges_arr[3], edges_arr[4];
    if (e_num == w_num or n_num == s_num) then return nil; end
    local alt = edges_arr.alt;
    if (alt ~= nil and x_num > alt.west and y_num > alt.south) then x_num, y_num = x_num + alt.dx, y_num + alt.dy; end
    return (x_num - w_num) / (e_num - w_num), (n_num - y_num) / (n_num - s_num);
end

-- Map grid square like the game's, for example "H-8": 32-pixel squares starting 16 pixels in.
local function GridName(mx_num, my_num)
    if (mx_num == nil) then return '?'; end
    local col_int = Clamp(math.floor((mx_num * 512 - 16) / 32), 0, 25);
    local row_int = math.max(1, math.floor((my_num * 512 - 16) / 32) + 1);
    return ('%s-%d'):fmt(string.char(65 + col_int), row_int);
end

-- Everyone in your party and alliance, wherever they are. Position is nil unless loaded near you.
-- Each: { slot, name, kind, zone_str, x, y, z }.
local function GetMembers()
    local members_arr = { };
    pcall(function ()
        local party  = AshitaCore:GetMemoryManager():GetParty();
        local entity = AshitaCore:GetMemoryManager():GetEntity();
        for i = 0, 17 do
            if (party:GetMemberIsActive(i) == 1) then
                local member_hash = {
                    slot = i, name = party:GetMemberName(i),
                    kind = (i == 0 and 'me') or (i <= 5 and 'party') or 'alliance',
                    zone_str = tostring(party:GetMemberZone(i)),
                };
                local index_int = party:GetMemberTargetIndex(i);
                if (index_int ~= nil and index_int > 0 and bit.band(entity:GetRenderFlags0(index_int) or 0, 0x200) ~= 0) then
                    local x_num, y_num = entity:GetLocalPositionX(index_int), entity:GetLocalPositionY(index_int);
                    if (x_num ~= 0 or y_num ~= 0) then
                        member_hash.x, member_hash.y, member_hash.z = x_num, y_num, entity:GetLocalPositionZ(index_int);
                    end
                end
                if (member_hash.x == nil and i > 0) then
                    local far_spot = GetFarSpot(party, i, member_hash.zone_str);
                    if (far_spot ~= nil) then
                        member_hash.x, member_hash.y, member_hash.z, member_hash.far = far_spot.x, far_spot.y, far_spot.z, true;
                    end
                end
                table.insert(members_arr, member_hash);
            end
        end
    end);
    return members_arr;
end

-- Picture number and spot (0-1) for a member with a known position in a zone, or nil.
local function GetSpotFor(key_str, zone_str, x_num, y_num, z_num)
    local pic_int = GetPictureFor(key_str, zone_str, x_num, y_num, z_num);
    if (pic_int == nil) then return nil; end
    local mx_num, my_num = WorldToMap(GetCalibration(zone_str).pics[pic_int], x_num, y_num);
    if (mx_num == nil) then return nil; end
    return pic_int, mx_num, my_num;
end

-- Your own spot: picture number and mx, my. Nil when you're not in that zone or it can't be placed.
local function GetMySpot(zone_str)
    if (GetZone() ~= zone_str) then return nil; end
    local people_arr = GetPeople(zone_str, true);
    local me_hash = people_arr[1];
    if (me_hash == nil or me_hash.kind ~= 'me') then return nil; end
    local pic_int = GetPictureFor('me', zone_str, me_hash.x, me_hash.y, me_hash.z);
    if (pic_int == nil) then return nil; end
    local mx_num, my_num = WorldToMap(GetCalibration(zone_str).pics[pic_int], me_hash.x, me_hash.y);
    if (mx_num == nil) then return nil; end
    return pic_int, pos_hash.SmoothMe(zone_str, pic_int, mx_num, my_num);
end

local function ToColor(color_arr)
    if (imgui.GetColorU32 ~= nil) then return imgui.GetColorU32(color_arr); end
    local r, g, b, a = math.floor(color_arr[1] * 255), math.floor(color_arr[2] * 255), math.floor(color_arr[3] * 255), math.floor(color_arr[4] * 255);
    return bit.bor(bit.lshift(a, 24), bit.lshift(b, 16), bit.lshift(g, 8), r);
end

-- A small button with a padlock drawn on it (the game font has no lock symbol).
-- Closed lock = locked. Returns true when clicked.
function pos_hash.LockButton(id_str, locked_bool)
    local clicked_bool = imgui.SmallButton('    ##' .. id_str);
    local ok_bool, x0, y0, x1, y1 = pcall(function ()
        local ax, ay = GetPair(imgui.GetItemRectMin());
        local bx, by = GetPair(imgui.GetItemRectMax());
        return ax, ay, bx, by;
    end);
    if (not ok_bool or type(x0) ~= 'number' or type(x1) ~= 'number') then return clicked_bool; end
    local dl = imgui.GetWindowDrawList();
    local cx, h = (x0 + x1) / 2, y1 - y0;
    local col = ToColor(locked_bool and { 1.0, 0.82, 0.3, 1 } or { 0.85, 0.85, 0.85, 1 });
    local body_top = y0 + h * 0.48;
    if (locked_bool) then
        dl:AddRect({ cx - 3, y0 + h * 0.15 }, { cx + 3, body_top + 3 }, col, 3, 0, 1.5);
    else
        -- Open: the shackle is lifted and swung to the right.
        dl:AddRect({ cx, y0 + h * 0.05 }, { cx + 6, body_top + 1 }, col, 3, 0, 1.5);
    end
    dl:AddRectFilled({ cx - 5, body_top }, { cx + 5, y1 - h * 0.1 }, col, 1);
    return clicked_bool;
end

---------------------------------------------------------------------------
-- Dots for what's around you (enemies, NPCs, other players), your marker, and
-- the switches that show or hide each kind of dot. Kept in pos_hash because the
-- file is at Lua's limit of 200 top-level locals.
---------------------------------------------------------------------------
pos_hash.ent_colors = {
    -- The same colors as the game's own map (sampled from its screenshots).
    mob = { 1.00, 0.00, 0.00, 1.0 },    -- enemies: red     (255, 0, 0)
    npc = { 0.00, 0.78, 0.18, 1.0 },    -- NPCs: green      (0, 200, 45)
    pc  = { 0.00, 0.49, 1.00, 1.0 },    -- other players: blue (0, 125, 255)
};
pos_hash.ent_list    = { };     -- { idx, kind, name } of everything loaded near you
pos_hash.ent_scan_at = 0;
pos_hash.ent_pic     = { };     -- ent_pic[index] = { zone, at, pic } which floor an entity is on
pos_hash.in_mog_bool = false;   -- you're inside a Mog House (from the zone-in packet)

-- Who is loaded near you. The list is refreshed 10 times a second (by the wall clock:
-- os.clock counts CPU time, which can run far slower than real time, so the list used to
-- lag seconds behind); spots are read fresh every frame so the dots move smoothly.
function pos_hash.ScanEntities(zone_str)
    local now_num = pos_hash.Now();
    if (pos_hash.ent_zone == zone_str and now_num - pos_hash.ent_scan_at < 0.1) then return pos_hash.ent_list; end
    pos_hash.ent_scan_at, pos_hash.ent_zone = now_num, zone_str;
    local list_arr = { };
    do  -- every kind is listed; each map picks which to draw
        pcall(function ()
            local party  = AshitaCore:GetMemoryManager():GetParty();
            local entity = AshitaCore:GetMemoryManager():GetEntity();
            -- You, your party and alliance have their own markers.
            local skip_hash = { };
            for i = 0, 17 do
                if (party:GetMemberIsActive(i) == 1) then
                    local idx = party:GetMemberTargetIndex(i);
                    if (idx ~= nil and idx > 0) then skip_hash[idx] = true; end
                end
            end
            for idx = 1, 0x8FF do
                local render_int = (not skip_hash[idx]) and (entity:GetRenderFlags0(idx) or 0) or 0;
                -- 0x200: loaded and drawn; 0x4000: hidden.
                if (bit.band(render_int, 0x200) ~= 0 and bit.band(render_int, 0x4000) == 0) then
                    local flags_int = entity:GetSpawnFlags(idx) or 0;
                    local kind_str;
                    if (bit.band(flags_int, 0x10) ~= 0) then kind_str = 'mob';
                    elseif (bit.band(flags_int, 0x01) ~= 0 or (idx >= 0x400 and idx < 0x700)) then kind_str = 'pc';
                    else kind_str = 'npc'; end
                    local name_str = entity:GetName(idx);
                    -- Names starting with _ are doors and other unnamed objects; the game's map leaves those out too.
                    if (name_str ~= nil and name_str ~= '' and name_str:sub(1, 1) ~= '_') then
                        local status_int = entity:GetStatus(idx) or 0;
                        local dead_bool = kind_str == 'mob' and ((entity:GetHPPercent(idx) or 0) == 0 or status_int == 2 or status_int == 3);
                        if (not dead_bool) then table.insert(list_arr, { idx = idx, kind = kind_str, name = name_str }); end
                    end
                end
            end
        end);
    end
    pos_hash.ent_list = list_arr;
    return list_arr;
end

-- Draws the dots; returns the name under the mouse, if any.
function pos_hash.DrawEntities(draw_list, zone_str, floor_int, origin_x, origin_y, side_num, mouse_x, mouse_y)
    local list_arr = pos_hash.ScanEntities(zone_str);
    if (#list_arr == 0) then return nil; end
    local calib_hash = GetCalibration(zone_str);
    local edges_arr = calib_hash.pics[floor_int];
    if (edges_arr == nil) then return nil; end
    local multi_bool = #FindMapFiles(zone_str) > 1;
    local entity = AshitaCore:GetMemoryManager():GetEntity();
    local color_hash = { };
    for key_str, color_arr in pairs(pos_hash.ent_colors) do color_hash[key_str] = ToColor(color_arr); end
    local now_num, tip_str = pos_hash.Now(), nil;
    local want_hash = { mob = pos_hash.Opt('show_mobs'), npc = pos_hash.Opt('show_npcs'), pc = pos_hash.Opt('show_pcs') };
    for _, ent in ipairs(list_arr) do
        local x_num, y_num = entity:GetLocalPositionX(ent.idx), entity:GetLocalPositionY(ent.idx);
        if (want_hash[ent.kind] and x_num ~= nil and (x_num ~= 0 or y_num ~= 0)) then
            local on_bool = true;
            if (multi_bool) then
                -- Which floor: asked about 3 times a second per entity (staggered so it's spread out).
                local memo = pos_hash.ent_pic[ent.idx];
                if (memo == nil or memo.zone ~= zone_str or now_num - memo.at > 0.3) then
                    local game_floor = GetGameFloor(x_num, y_num, entity:GetLocalPositionZ(ent.idx));
                    memo = { zone = zone_str, at = now_num + (ent.idx % 8) * 0.02, pic = game_floor and calib_hash.floor_pic[game_floor] or nil };
                    pos_hash.ent_pic[ent.idx] = memo;
                end
                on_bool = (memo.pic == floor_int);
            end
            local mx_num, my_num = nil, nil;
            if (on_bool) then mx_num, my_num = WorldToMap(edges_arr, x_num, y_num); end
            if (mx_num ~= nil and mx_num >= -0.02 and mx_num <= 1.02 and my_num >= -0.02 and my_num <= 1.02) then
                local cx, cy = origin_x + mx_num * side_num, origin_y + my_num * side_num;
                -- Small solid dots with no edge, like the game's map.
                draw_list:AddCircleFilled({ cx, cy }, 2.2, color_hash[ent.kind], 8);
                if (mouse_x ~= nil and math.abs(mouse_x - cx) <= 5 and math.abs(mouse_y - cy) <= 5) then tip_str = ent.name; end
            end
        end
    end
    return tip_str;
end

-- Your current target (enemy, NPC, player, party member) gets a pulsing ring with crosshair
-- ticks around its dot, on both maps, even when that kind of dot is turned off.
-- The target that gets the target mark, or nil (nothing targeted, or you target yourself).
function pos_hash.MarkTargetIdx()
    local ok_bool, idx = pcall(function ()
        local mm = AshitaCore:GetMemoryManager();
        local t_idx = mm:GetTarget():GetTargetIndex(0);
        if (t_idx == nil or t_idx <= 0) then return nil; end
        local my_idx = mm:GetParty():GetMemberTargetIndex(0);
        if (t_idx == my_idx) then return nil; end
        local entity = mm:GetEntity();
        if (bit.band(entity:GetRenderFlags0(t_idx) or 0, 0x200) == 0) then return nil; end
        return t_idx;
    end);
    if (ok_bool) then return idx; end
    return nil;
end

function pos_hash.DrawTarget(draw_list, zone_str, floor_int, origin_x, origin_y, side_num)
    local idx = pos_hash.MarkTargetIdx();
    if (idx == nil) then return; end
    local entity = AshitaCore:GetMemoryManager():GetEntity();
    if (bit.band(entity:GetRenderFlags0(idx) or 0, 0x200) == 0) then return; end
    local x_num, y_num = entity:GetLocalPositionX(idx), entity:GetLocalPositionY(idx);
    if (x_num == nil or (x_num == 0 and y_num == 0)) then return; end
    local calib_hash = GetCalibration(zone_str);
    if (#FindMapFiles(zone_str) > 1) then
        local game_floor = GetGameFloor(x_num, y_num, entity:GetLocalPositionZ(idx));
        if (game_floor == nil or calib_hash.floor_pic[game_floor] ~= floor_int) then return; end
    end
    local mx_num, my_num = WorldToMap(calib_hash.pics[floor_int], x_num, y_num);
    if (mx_num == nil or mx_num < -0.02 or mx_num > 1.02 or my_num < -0.02 or my_num > 1.02) then return; end
    local cx, cy = origin_x + mx_num * side_num, origin_y + my_num * side_num;
    -- Its dot, in its own color (drawn even if that kind is hidden).
    local flags_int = entity:GetSpawnFlags(idx) or 0;
    local kind_str = (bit.band(flags_int, 0x10) ~= 0 and 'mob') or ((bit.band(flags_int, 0x01) ~= 0 or (idx >= 0x400 and idx < 0x700)) and 'pc') or 'npc';
    local color_arr = pos_hash.ent_colors[kind_str];
    -- Like the game's own map: four short blue bars around the target (a + with the middle
    -- left open), in the game map's player blue, no outline.
    local mark_int = ToColor({ 0, 125 / 255, 1.0, 1.0 });
    for _, d in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
        draw_list:AddLine({ cx + d[1] * 3.5, cy + d[2] * 3.5 }, { cx + d[1] * 7, cy + d[2] * 7 }, mark_int, 2);
    end
    draw_list:AddCircleFilled({ cx, cy }, 2.2, ToColor(color_arr), 8);
end

-- Your spot glides instead of jumping, so following you looks smooth. Big jumps
-- (another floor, a warp) snap straight there.
function pos_hash.SmoothMe(zone_str, pic_int, mx_num, my_num)
    local s = pos_hash.me_smooth;
    local now_num = pos_hash.Now();
    if (s == nil or s.zone ~= zone_str or s.pic ~= pic_int or now_num - s.at > 0.5
        or math.abs(s.mx - mx_num) + math.abs(s.my - my_num) > 0.03) then
        pos_hash.me_smooth = { zone = zone_str, pic = pic_int, mx = mx_num, my = my_num, at = now_num };
        return mx_num, my_num;
    end
    local dt_num = now_num - s.at;
    if (dt_num > 0) then
        local a_num = 1 - math.exp(-dt_num * 14);
        s.mx = s.mx + (mx_num - s.mx) * a_num;
        s.my = s.my + (my_num - s.my) * a_num;
        s.at = now_num;
    end
    return s.mx, s.my;
end

-- Text with a dark outline so it reads on the parchment.
function pos_hash.OutlinedText(draw_list, x, y, text_str, color_int)
    local edge_int = ToColor({ 0, 0, 0, 0.95 });
    for _, off in ipairs({ { -1, 0 }, { 1, 0 }, { 0, -1 }, { 0, 1 }, { 1, 1 } }) do
        draw_list:AddText({ x + off[1], y + off[2] }, edge_int, text_str);
    end
    draw_list:AddText({ x, y }, color_int, text_str);
end

-- Your marker, with (if on) your grid square above it.
function pos_hash.DrawMe(draw_list, cx, cy, yaw_num, mx_num, my_num)
    -- The game's own marker: a teal teardrop pin with a light edge, its point the way you
    -- face and a dark dot in its round end.
    local dx, dy = math.cos(yaw_num or 0), math.sin(yaw_num or 0);
    local px, py = -dy, dx;
    local hx, hy = cx - dx * 3, cy - dy * 3;            -- round end, just behind you
    local r_num  = 4.5;
    local tip    = { cx + dx * 9, cy + dy * 9 };
    local side_a = { hx + px * r_num, hy + py * r_num };
    local side_b = { hx - px * r_num, hy - py * r_num };
    -- Dimmed while someone else has the target mark, so their dot is easier to see.
    local a = pos_hash.MarkTargetIdx() ~= nil and Clamp(config_hash.me_fade or 35, 0, 100) / 100 or 1;
    if (a <= 0) then
        if (pos_hash.Opt('grid_on_me') and mx_num ~= nil) then pos_hash.DrawGridLabel(draw_list, cx, cy, GridName(mx_num, my_num)); end
        return;
    end
    local shade_int = ToColor({ 0.00, 0.10, 0.10, 0.45 * a });
    local edge_int  = ToColor({ 0.80, 0.95, 0.92, a });     -- light edge  (200, 240, 232)
    local fill_int  = ToColor({ 0.30, 0.78, 0.70, a });     -- teal        (76, 200, 178)
    local rim_int   = ToColor({ 0.16, 0.53, 0.47, a });     -- darker teal (40, 136, 120)
    local dot_int   = ToColor({ 0.00, 0.10, 0.10, a });     -- dark center (0, 24, 24)
    -- A soft dark shadow so it stands out on the parchment, then the light edge.
    draw_list:AddCircleFilled({ hx, hy }, r_num + 2.5, shade_int, 16);
    draw_list:AddLine(tip, side_a, shade_int, 4);
    draw_list:AddLine(tip, side_b, shade_int, 4);
    draw_list:AddCircleFilled({ hx, hy }, r_num + 1.3, edge_int, 16);
    draw_list:AddLine(tip, side_a, edge_int, 2.5);
    draw_list:AddLine(tip, side_b, edge_int, 2.5);
    -- Teal body, then the dark dot ringed in darker teal.
    draw_list:AddTriangleFilled(tip, side_a, side_b, fill_int);
    draw_list:AddCircleFilled({ hx, hy }, r_num, fill_int, 16);
    draw_list:AddCircleFilled({ hx, hy }, 2.6, rim_int, 12);
    draw_list:AddCircleFilled({ hx, hy }, 1.9, dot_int, 12);
    if (pos_hash.Opt('grid_on_me') and mx_num ~= nil) then pos_hash.DrawGridLabel(draw_list, cx, cy, GridName(mx_num, my_num)); end
end

-- The grid square above your arrow, in the style you picked (color, size, edge, box, height).
pos_hash.grid_colors_arr = { 'gold', 'white', 'yellow', 'orange', 'red', 'pink', 'purple', 'blue', 'cyan', 'green', 'black' };
function pos_hash.GridColor()
    return dot_color_hash[config_hash.grid_color or ''] or me_color_arr;
end
function pos_hash.DrawGridLabel(draw_list, cx, cy, text_str)
    local pushed_bool = PushTextSize(Clamp(config_hash.grid_size or 14, 8, 32));
    local ok_bool, err = pcall(function ()
        local w_num, h_num = GetPair(imgui.CalcTextSize(text_str));
        w_num, h_num = w_num or 20, h_num or 14;
        local x = cx - w_num / 2;
        local y = cy - (config_hash.grid_offset or 26) - h_num / 2;
        if (config_hash.grid_bg) then
            draw_list:AddRectFilled({ x - 4, y - 2 }, { x + w_num + 4, y + h_num + 2 }, ToColor({ 0, 0, 0, 0.65 }), 4);
        end
        if (config_hash.grid_outline ~= false) then
            pos_hash.OutlinedText(draw_list, x, y, text_str, ToColor(pos_hash.GridColor()));
        else
            draw_list:AddText({ x, y }, ToColor(pos_hash.GridColor()), text_str);
        end
    end);
    PopTextSize(pushed_bool);
    if (not ok_bool) then error(err); end
end

-- How strongly your own marker fades while a target is marked: a slider showing how much of
-- it stays visible (100% = no fade). Used in the manager and the grid Style popup.
function pos_hash.DrawFadeSlider(id_str)
    local fade_arr = { Clamp(config_hash.me_fade or 35, 0, 100) };
    if (imgui.SliderInt('Me while targeting##mapnotes_me_fade_' .. id_str, fade_arr, 0, 100, '%d%%')) then
        config_hash.me_fade = fade_arr[1];
        state_hash.dirty_bool = true;
    end
    if (imgui.IsItemHovered()) then
        imgui.SetTooltip('How visible your own marker stays while something you target has the target mark.\n100% = no fade, 0% = hidden until you clear your target. /mn fade <0-100>');
    end
end

-- The map pictures have the grid letters (A-O) printed along the top and the numbers (1-15)
-- down the left, so they scroll out of view when you zoom in, and get tiny when you zoom out.
-- This keeps them readable at the edges of the map area: a strip along the top whenever the
-- printed letters are scrolled away or too small, and the same down the left for the numbers.
-- Each square is 32 of the picture's 512 pixels, starting 16 in (the same grid as GridName).
-- config grid_rulers (default on), /mn rulers.
function pos_hash.DrawRulers(origin_x, origin_y, side_num, scroll_x, scroll_y)
    if (config_hash.grid_rulers == false or side_num == nil or side_num <= 0) then return; end
    local dl = imgui.GetWindowDrawList();
    local wx, wy = GetPair(imgui.GetWindowPos());
    local ww, wh = GetPair(imgui.GetWindowSize());
    if (wx == nil or ww == nil) then return; end
    local px = side_num / 512;                                -- screen pixels per picture pixel
    local small_bool = side_num < 512 * 0.75;                 -- printed labels too small to read
    local margin_num = 16 * px;                               -- the printed label strip
    local top_bool  = small_bool or (scroll_y or 0) > margin_num * 0.5;
    local left_bool = small_bool or (scroll_x or 0) > margin_num * 0.5;
    if (not top_bool and not left_bool) then return; end
    local th = imgui.GetTextLineHeight ~= nil and imgui.GetTextLineHeight() or 14;
    local band_h = th + 4;
    local band_w = (GetPair(imgui.CalcTextSize('15')) or 14) + 8;
    local bg_int   = ToColor({ 0.10, 0.08, 0.05, 0.70 });
    local text_int = ToColor({ 1.00, 0.92, 0.70, 1.00 });
    local step_px = 32 * px;                                  -- one square on screen
    if (top_bool) then
        local x0 = wx + (left_bool and band_w or 0);
        dl:AddRectFilled({ x0, wy }, { wx + ww, wy + band_h }, bg_int);
        local every = math.max(1, math.ceil(((GetPair(imgui.CalcTextSize('M')) or 10) + 6) / step_px));
        for c = 0, 14, every do
            local cx = origin_x + (16 + 32 * c + 16) * px;
            if (cx > x0 + 4 and cx < wx + ww - 4) then
                local t = string.char(65 + c);
                local tw = GetPair(imgui.CalcTextSize(t)) or 8;
                dl:AddText({ cx - tw / 2, wy + 2 }, text_int, t);
            end
        end
    end
    if (left_bool) then
        local y0 = wy + (top_bool and band_h or 0);
        dl:AddRectFilled({ wx, y0 }, { wx + band_w, wy + wh }, bg_int);
        local every = math.max(1, math.ceil((th + 2) / step_px));
        for r = 1, 15, every do
            local cy = origin_y + (16 + 32 * (r - 1) + 16) * px;
            if (cy > y0 + th / 2 and cy < wy + wh - th / 2) then
                local t = tostring(r);
                local tw = GetPair(imgui.CalcTextSize(t)) or 8;
                dl:AddText({ wx + (band_w - tw) / 2, cy - th / 2 }, text_int, t);
            end
        end
    end
    if (top_bool and left_bool) then
        dl:AddRectFilled({ wx, wy }, { wx + band_w, wy + band_h }, bg_int);
    end
end

-- Settings for that label (the Style button next to "Grid above me").
function pos_hash.DrawGridStyle()
    local changed_bool = false;
    imgui.TextUnformatted('Grid above me');
    imgui.PushItemWidth(130);
    if (ComboOpened(imgui.BeginCombo('Color##mapnotes_grid_color', config_hash.grid_color or 'gold'))) then
        for _, key_str in ipairs(pos_hash.grid_colors_arr) do
            imgui.TextColored(dot_color_hash[key_str] or me_color_arr, 'o');
            imgui.SameLine(0, 4);
            if (imgui.Selectable(key_str .. '##mapnotes_grid_c_' .. key_str, config_hash.grid_color == key_str)) then
                config_hash.grid_color = key_str;
                changed_bool = true;
            end
        end
        imgui.EndCombo();
    end
    local size_arr = { Clamp(config_hash.grid_size or 14, 8, 32) };
    if (imgui.SliderInt('Text size##mapnotes_grid_size', size_arr, 8, 32)) then config_hash.grid_size = size_arr[1]; changed_bool = true; end
    local off_arr = { Clamp(config_hash.grid_offset or 26, 10, 60) };
    if (imgui.SliderInt('Height##mapnotes_grid_off', off_arr, 10, 60)) then config_hash.grid_offset = off_arr[1]; changed_bool = true; end
    if (imgui.IsItemHovered()) then imgui.SetTooltip('How far above your arrow it sits.'); end
    pos_hash.DrawFadeSlider('style');
    imgui.PopItemWidth();
    local edge_arr = { config_hash.grid_outline ~= false };
    if (imgui.Checkbox('Dark edge##mapnotes_grid_edge', edge_arr)) then config_hash.grid_outline = edge_arr[1]; changed_bool = true; end
    imgui.SameLine();
    local bg_arr = { config_hash.grid_bg == true };
    if (imgui.Checkbox('Box behind##mapnotes_grid_bg', bg_arr)) then config_hash.grid_bg = bg_arr[1]; changed_bool = true; end
    if (imgui.Button('Reset##mapnotes_grid_reset')) then
        config_hash.grid_color, config_hash.grid_size, config_hash.grid_outline, config_hash.grid_bg, config_hash.grid_offset = 'gold', 14, true, false, 26;
        changed_bool = true;
    end
    if (changed_bool) then state_hash.dirty_bool = true; end
end

-- Which kind of pin a note is: a wiki set key, 'paths' (Record path) or 'mine'.
function pos_hash.NoteKind(note_hash)
    if (note_hash.guide ~= nil) then return note_hash.guide; end
    if (type(note_hash.group) == 'string' and note_hash.group:sub(1, 1) == 'r') then return 'paths'; end
    return 'mine';
end

-- Is a kind of pin shown on all maps (the manager's setting)?
function pos_hash.KindShownAll(kind_str)
    if (kind_str == 'paths') then return config_hash.show_paths ~= false; end
    if (kind_str == 'trails') then return config_hash.show_trails ~= false; end
    if (kind_str == 'mine') then return config_hash.show_mine ~= false; end
    return not config_hash.guides_hidden[kind_str];
end

-- Is a kind of pin shown on this map? A choice made on the map wins over the all-maps one.
function pos_hash.KindShown(kind_str, zone_str)
    local zone_hash = zone_str ~= nil and (config_hash[pos_hash.ctx == 'mini' and 'mini_zone_kinds' or 'zone_kinds'] or { })[zone_str] or nil;
    if (zone_hash ~= nil and zone_hash[kind_str] ~= nil) then return zone_hash[kind_str] == true; end
    return pos_hash.KindShownAll(kind_str);
end

function pos_hash.SetKindShown(kind_str, zone_str, shown_bool)
    local table_str = pos_hash.ctx == 'mini' and 'mini_zone_kinds' or 'zone_kinds';
    config_hash[table_str] = config_hash[table_str] or T{ };
    local kinds_hash = config_hash[table_str];
    kinds_hash[zone_str] = kinds_hash[zone_str] or T{ };
    -- Same as the all-maps setting: no need to remember it for this map.
    if (shown_bool == pos_hash.KindShownAll(kind_str)) then shown_bool = nil; end
    kinds_hash[zone_str][kind_str] = shown_bool;
    state_hash.dirty_bool = true;
end

-- The manager's all-maps switch: it also clears the per-map choices for that kind.
function pos_hash.SetKindAll(kind_str, shown_bool)
    if (kind_str == 'paths') then config_hash.show_paths = shown_bool;
    elseif (kind_str == 'trails') then config_hash.show_trails = shown_bool;
    elseif (kind_str == 'mine') then config_hash.show_mine = shown_bool;
    else config_hash.guides_hidden[kind_str] = not shown_bool; end
    for _, zone_hash in pairs(config_hash.zone_kinds or { }) do zone_hash[kind_str] = nil; end
    for _, zone_hash in pairs(config_hash.mini_zone_kinds or { }) do zone_hash[kind_str] = nil; end
    state_hash.dirty_bool = true;
end

-- Pins left off the map: waiting for their floor, or a kind you hid (on this map or all maps).
function pos_hash.NoteHidden(note_hash, zone_str)
    if (note_hash.pending and not note_hash.guess) then return true; end
    return not pos_hash.KindShown(pos_hash.NoteKind(note_hash), zone_str);
end

-- Every kind of dot or pin with its color and a checkbox to show or hide it.
-- flow_bool: put them side by side, wrapping when the line is full (the map's legend);
-- otherwise one per line (the minimap's menu).
function pos_hash.DrawDotToggles(id_str, flow_bool, zone_str)
    local items_arr = { };
    local function Add(label_str, color_arr, get_func, set_func, tip_str)
        table.insert(items_arr, { label = label_str, color = color_arr, get = get_func, set = set_func, tip = tip_str });
        return items_arr[#items_arr];
    end
    local function Flag(key_str) return function () return pos_hash.Opt(key_str) == true; end, function (v) pos_hash.SetOpt(key_str, v); end; end
    -- Pins: shown or hidden on this map only (the notes manager sets all maps at once).
    local map_tip_str = '\n(This zone on the ' .. (pos_hash.ctx == 'mini' and 'minimap' or 'full map') .. ' only. The notes manager, /mn, sets all maps.)';
    local function Kind(kind_str, label_str, color_arr, tip_str)
        Add(label_str, color_arr,
            function () return pos_hash.KindShown(kind_str, zone_str); end,
            function (v) if (zone_str ~= nil) then pos_hash.SetKindShown(kind_str, zone_str, v); else pos_hash.SetKindAll(kind_str, v); end end,
            (tip_str or ('Show the ' .. label_str .. ' pins.')) .. (zone_str ~= nil and map_tip_str or ''));
    end
    Kind('mine', 'Your notes', pin_color_arr, 'Show your own notes.');
    for _, key_str in ipairs(guide_order_arr) do Kind(key_str, guide_label_hash[key_str], guide_color_hash[key_str]); end
    Kind('trails', 'Recorded paths', dot_color_hash.red, 'Show the dots of the paths you saved with Record path.\n(Their notes have their own Path notes checkbox next to Show all / Hide all notes.)');
    local g, s = Flag('show_mobs');         Add('Enemies', pos_hash.ent_colors.mob, g, s);
    g, s = Flag('show_npcs');         Add('NPCs', pos_hash.ent_colors.npc, g, s);
    g, s = Flag('show_pcs');          Add('Players', pos_hash.ent_colors.pc, g, s, 'Other players near you (not in your party).');
    g, s = Flag('show_party');        Add('Party', pos_hash.ent_colors.pc, g, s, 'Party members: blue dots for players, green for Trusts.');
    g, s = Flag('show_alliance');     Add('Alliance', pos_hash.ent_colors.pc, g, s);
    g, s = Flag('target_line');       Add('Line to target', pos_hash.target_route_color, g, s, 'When you target something, a yellow dashed line shows the way to walk to it.');
    g, s = Flag('grid_on_me');        Add('Grid above me', pos_hash.GridColor(), g, s, 'Show your grid square (like J-6) above your arrow.').style = true;
    if (pos_hash.ctx ~= 'mini') then
        g, s = Flag('ping_on_open');  Add('Ping party on open', pos_hash.ent_colors.pc, g, s, 'When the full map opens, party and alliance dots ping for a few seconds\n(only those whose dots are turned on).');
    end

    for i, item in ipairs(items_arr) do
        if (flow_bool and i > 1) then
            imgui.SameLine();
            local avail_w = GetPair(imgui.GetContentRegionAvail());
            local text_w  = GetPair(imgui.CalcTextSize(item.label));
            if (avail_w ~= nil and text_w ~= nil and avail_w < text_w + 48) then imgui.NewLine(); end
        end
        imgui.TextColored(item.color, 'o');
        imgui.SameLine(0, 2);
        local value_arr = { item.get() };
        if (imgui.Checkbox(('%s##mapnotes_dot_%s_%d'):fmt(item.label, id_str, i), value_arr)) then
            item.set(value_arr[1]);
            pos_hash.ent_scan_at = 0;       -- pick up the change right away
            state_hash.dirty_bool = true;
        end
        if (item.tip ~= nil and imgui.IsItemHovered()) then imgui.SetTooltip(item.tip); end
        if (item.style) then
            -- Its look: color, size, edge, box, height.
            imgui.SameLine(0, 4);
            local popup_str = '##mapnotes_grid_style_' .. id_str;
            if (imgui.SmallButton('Style##mapnotes_grid_style_btn_' .. id_str)) then imgui.OpenPopup(popup_str); end
            if (imgui.IsItemHovered()) then imgui.SetTooltip('Color, size and look of the grid square above your arrow.'); end
            if (ComboOpened(imgui.BeginPopup(popup_str))) then
                pos_hash.DrawGridStyle();
                imgui.EndPopup();
            end
        end
    end
end

-- Xbox controller on the full map: LT / RT flip to the previous / next map of the zone.
-- While the full map is open the triggers don't reach the game; the sticks and every other
-- button do (except B, which closes the map: see the xinput_button event).
pcall(ffi.cdef, [[
    typedef struct { uint16_t wButtons; uint8_t bLeftTrigger; uint8_t bRightTrigger;
                     int16_t sThumbLX; int16_t sThumbLY; int16_t sThumbRX; int16_t sThumbRY; } mapnotes_pad_t;
    typedef struct { uint32_t dwPacketNumber; mapnotes_pad_t Gamepad; } mapnotes_xstate_t;
]]);
pos_hash.pad = { };

function pos_hash.PadActive()
    return config_hash.pad_map and state_hash.viewer_open_bool[1] and not state_hash.typing_bool and not ChatInputOpen();
end

-- Wall-clock seconds (os.clock counts CPU time, which runs fast when the game is busy).
pcall(ffi.cdef, 'uint32_t GetTickCount(void);');
function pos_hash.Now()
    local ok_bool, ms = pcall(function () return ffi.C.GetTickCount(); end);
    if (ok_bool and ms ~= nil) then return tonumber(ms) / 1000; end
    return os.clock();
end

-- Starts a ping ('full' or 'mini') for 3 seconds.
function pos_hash.Ping(which_str)
    pos_hash.ping_hash = pos_hash.ping_hash or { };
    pos_hash.ping_hash[which_str] = pos_hash.Now() + 3;
end

function pos_hash.PadState(e)
    local pad = pos_hash.pad;
    if (not pos_hash.PadActive() or e.state == nil) then
        pad.lt_down, pad.rt_down = false, false;
        return;
    end
    -- Only LT and RT: previous / next map of the zone (each pull counts once).
    local g = ffi.cast('mapnotes_xstate_t*', e.state).Gamepad;
    local lt_bool = (tonumber(g.bLeftTrigger) or 0) > 128;
    local rt_bool = (tonumber(g.bRightTrigger) or 0) > 128;
    if (lt_bool and not pad.lt_down) then pad.floor_step = (pad.floor_step or 0) - 1; end
    if (rt_bool and not pad.rt_down) then pad.floor_step = (pad.floor_step or 0) + 1; end
    pad.lt_down, pad.rt_down = lt_bool, rt_bool;
    -- Keep the triggers from the game while the map is open.
    if (e.state_modified ~= nil) then
        local m = ffi.cast('mapnotes_xstate_t*', e.state_modified).Gamepad;
        m.bLeftTrigger, m.bRightTrigger = 0, 0;
    end
end

-- The zone-in packet says whether you're in a Mog House (its room number at 0xAA;
-- 0x01FF everywhere else). The Mog House has no map, so the minimap hides there.
function pos_hash.OnZoneIn(e)
    if (e.size < 0xAC) then return; end
    local ptr = ffi.cast('const uint8_t*', e.data);
    local room_int = ffi.cast('const uint16_t*', ptr + 0xAA)[0];
    pos_hash.in_mog_bool = (room_int ~= 0x01FF and room_int ~= 0);
end

-- Draws you (an arrow pointing where you face) and party/alliance dots on the shown picture.
local function DrawPeople(zone_str, floor_int, origin_x, origin_y, side_num)
    if (GetZone() ~= zone_str) then return; end
    local draw_list = imgui.GetWindowDrawList();
    if (draw_list == nil) then return; end
    local calib_hash = GetCalibration(zone_str);
    local mouse_x, mouse_y = GetPair(imgui.GetMousePos());
    local tip_str = nil;
    local people_arr = GetPeople(zone_str);

    -- Enemies, NPCs and other players first, under everyone else.
    local ok_bool, ent_tip = pcall(pos_hash.DrawEntities, draw_list, zone_str, floor_int, origin_x, origin_y, side_num, mouse_x, mouse_y);
    if (ok_bool and ent_tip ~= nil) then tip_str = ent_tip; end

    -- Party next so your arrow is drawn on top.
    for i = #people_arr, 1, -1 do
        local who_hash = people_arr[i];
        local key_str  = who_hash.kind == 'me' and 'me' or ('p' .. who_hash.name);
        local on_pic, mx_num, my_num = nil, nil, nil;
        if (who_hash.kind == 'me') then
            on_pic, mx_num, my_num = GetMySpot(zone_str);      -- smoothed, so it glides
        elseif (GetPictureFor(key_str, zone_str, who_hash.x, who_hash.y, who_hash.z) == floor_int) then
            on_pic = floor_int;
            mx_num, my_num = WorldToMap(calib_hash.pics[floor_int], who_hash.x, who_hash.y);
        end
        if (on_pic == floor_int) then
            if (mx_num ~= nil and mx_num >= -0.05 and mx_num <= 1.05 and my_num >= -0.05 and my_num <= 1.05) then
                local cx = origin_x + mx_num * side_num;
                local cy = origin_y + my_num * side_num;
                if (who_hash.kind == 'me') then
                    -- Facing: yaw 0 is east and turns toward south, which is down on the map.
                    pos_hash.DrawMe(draw_list, cx, cy, who_hash.yaw, mx_num, my_num);
                else
                    -- Party and alliance members are small dots like everyone else on the game's map:
                    -- blue for players, green for Trusts.
                    local color_arr = who_hash.trust and pos_hash.ent_colors.npc or pos_hash.ent_colors.pc;
                    draw_list:AddCircleFilled({ cx, cy }, 2.2, ToColor(color_arr), 8);
                end
                -- Ping: rings spreading out from party and alliance dots for a few seconds
                -- (on opening the full map, or the minimap's Ping button). Members whose
                -- dots are turned off on this map aren't drawn, so they don't ping either.
                local ping_until = (pos_hash.ping_hash or { })[pos_hash.ctx];
                if (who_hash.kind ~= 'me' and ping_until ~= nil and pos_hash.Now() < ping_until) then
                    local base_arr = who_hash.trust and pos_hash.ent_colors.npc or pos_hash.ent_colors.pc;
                    for k = 0, 1 do
                        local phase_num = ((os.clock() * 1.2) + k * 0.5) % 1;
                        draw_list:AddCircle({ cx, cy }, 4 + phase_num * 20, ToColor({ 0, 0, 0, 0.6 * (1 - phase_num) }), 24, 3.5);
                        draw_list:AddCircle({ cx, cy }, 4 + phase_num * 20, ToColor({ base_arr[1], base_arr[2], base_arr[3], 1 - phase_num }), 24, 2);
                    end
                end
                -- Picked in the party list: pulsing rings for a few seconds.
                local flash_hash = state_hash.flash_hash;
                if (flash_hash ~= nil and flash_hash.name == who_hash.name) then
                    local now_num = os.clock();
                    if (now_num < flash_hash.until_num) then
                        local phase_num = (now_num * 2) % 1;
                        local ring_arr  = { flash_color_arr[1], flash_color_arr[2], flash_color_arr[3], 1 - phase_num };
                        draw_list:AddCircle({ cx, cy }, 8 + phase_num * 22, ToColor(ring_arr), 24, 3);
                        if (math.floor(now_num * 4) % 2 == 0) then
                            draw_list:AddCircleFilled({ cx, cy }, 7, ToColor(flash_color_arr), 12);
                        end
                        draw_list:AddText({ cx + 10, cy - 8 }, ToColor(flash_color_arr), who_hash.name or '');
                    else
                        state_hash.flash_hash = nil;
                    end
                end
                if (mouse_x ~= nil and math.abs(mouse_x - cx) <= 8 and math.abs(mouse_y - cy) <= 8) then
                    tip_str = who_hash.kind == 'me' and ('You (' .. (who_hash.name or '') .. ')') or who_hash.name;
                end
            end
        end
    end
    -- What you're targeting: a ring around its dot.
    pcall(pos_hash.DrawTarget, draw_list, zone_str, floor_int, origin_x, origin_y, side_num);
    if (tip_str ~= nil and imgui.IsWindowHovered()) then pos_hash.Tip(tip_str); end
end

-- The selected note: a faint dashed line runs from you to it on the map.
local target_color_arr = { 1.0, 1.0, 1.0, 1.0 };      -- dash core and labels
local target_edge_arr  = { 0.0, 0.0, 0.0, 0.85 };     -- dark border so dashes stand out on the parchment

local function SetTarget(zone_str, id_str)
    state_hash.target_hash = (zone_str ~= nil and id_str ~= nil) and { zone_str = zone_str, id_str = id_str } or nil;
end

-- World position of a note: its game position, or its map spot turned back into one.
local function NoteWorld(zone_str, note_hash)
    if (note_hash.wx ~= nil) then return note_hash.wx, note_hash.wy, note_hash.wz; end
    local edges_arr = GetCalibration(zone_str).pics[note_hash.floor or 1];
    if (edges_arr == nil) then return nil; end
    return edges_arr[1] + note_hash.mx * (edges_arr[2] - edges_arr[1]),
           edges_arr[4] - note_hash.my * (edges_arr[4] - edges_arr[3]), nil;
end

-- Everything about the line to the target, or nil when there's nothing to draw.
local function GetTargetInfo(zone_str)
    local t = state_hash.target_hash;
    if (t == nil or t.zone_str ~= zone_str) then return nil; end
    local note_hash = (state_hash.zones[zone_str] or { })[t.id_str];
    if (note_hash == nil) then state_hash.target_hash = nil; return nil; end
    if (GetZone() ~= zone_str) then return nil; end
    local me_hash = GetPeople(zone_str, true)[1];
    if (me_hash == nil or me_hash.kind ~= 'me') then return nil; end
    local info = { note = note_hash, me = me_hash };
    info.my_pic = GetPictureFor('me', zone_str, me_hash.x, me_hash.y, me_hash.z);
    -- Pins still waiting for their floor have no picture yet.
    info.placed = not note_hash.pending or note_hash.guess == true;
    info.pic = info.placed and (note_hash.floor or 1) or nil;
    info.wx, info.wy = NoteWorld(zone_str, note_hash);
    if (info.wx ~= nil) then
        local dx, dy = info.wx - me_hash.x, info.wy - me_hash.y;
        info.dist = math.sqrt(dx * dx + dy * dy);
    end
    return info;
end

---------------------------------------------------------------------------
-- Walking routes. nav\<zone>.nav holds a walk graph made from the server's navmesh
-- (LandSandBoat's xiNavmeshes): spots you can stand on and which ones connect.
-- The line to a note follows the shortest walk through it instead of a straight line.
---------------------------------------------------------------------------
local nav_hash   = { };     -- nav_hash[zone] = graph, or false when the zone has none
local route_hash = nil;     -- the last route worked out

local function LoadNav(zone_str)
    local nav = nav_hash[zone_str];
    if (nav ~= nil) then return nav or nil; end
    nav_hash[zone_str] = false;
    local file = io.open(addon.path .. 'nav\\' .. zone_str .. '.nav', 'rb');
    if (file == nil) then return nil; end
    local data_str = file:read('*a');
    file:close();
    if (data_str == nil or #data_str < 16 or data_str:sub(1, 4) ~= 'MNNV') then return nil; end
    local ok_bool, graph = pcall(function ()
        local base = ffi.cast('const uint8_t*', data_str);
        local head = ffi.cast('const uint32_t*', base);
        local n_int, e_int = tonumber(head[2]), tonumber(head[3]);
        local o_int = 16;
        local graph = { data = data_str, n = n_int };      -- keep the string alive
        graph.pos  = ffi.cast('const int16_t*', base + o_int);  o_int = o_int + n_int * 6;
        graph.offs = ffi.cast('const uint32_t*', base + o_int); o_int = o_int + (n_int + 1) * 4;
        graph.adj  = ffi.cast('const uint16_t*', base + o_int); o_int = o_int + e_int * 2;
        graph.part = ffi.cast('const uint16_t*', base + o_int); o_int = o_int + n_int * 2;
        graph.size = ffi.cast('const uint16_t*', base + o_int);
        return graph;
    end);
    if (not ok_bool) then return nil; end
    nav_hash[zone_str] = graph;
    return graph;
end

local function NavPos(nav, i)
    return nav.pos[i * 3] / 4, nav.pos[i * 3 + 1] / 4, nav.pos[i * 3 + 2] / 4;
end

-- The walk-graph spot nearest a position, staying off stray little islands. With
-- part_int, only spots of that part count. z_num (height) may be nil.
local function NavNearest(nav, x_num, y_num, z_num, part_int, want_pic, zone_str)
    local best_arr = { };
    for i = 0, nav.n - 1 do
        if (part_int == nil or nav.part[i] == part_int) then
            local nx, ny, nz = NavPos(nav, i);
            local d_num = math.sqrt((nx - x_num) ^ 2 + (ny - y_num) ^ 2);
            if (z_num ~= nil) then d_num = d_num + math.abs(nz - z_num) * 0.7; end
            if (nav.size[i] < 30) then d_num = d_num + 1000; end
            if (#best_arr < 12 or d_num < best_arr[#best_arr][1]) then
                table.insert(best_arr, { d_num, i });
                table.sort(best_arr, function (a, b) return a[1] < b[1]; end);
                if (#best_arr > 12) then table.remove(best_arr); end
            end
        end
    end
    if (#best_arr == 0) then return nil; end
    -- A note on a given map: take the nearest spot the game says is on that map.
    if (want_pic ~= nil and zone_str ~= nil) then
        local calib_hash = GetCalibration(zone_str);
        for _, cand in ipairs(best_arr) do
            local nx, ny, nz = NavPos(nav, cand[2]);
            local floor_int = GetGameFloor(nx, ny, nz);
            if (floor_int ~= nil and calib_hash.floor_pic[floor_int] == want_pic) then return cand[2], cand[1]; end
        end
    end
    return best_arr[1][2], best_arr[1][1];
end

-- Shortest walk from node a to node b (A*). Returns a list of node ids, or nil.
local function NavPath(nav, a_int, b_int)
    local bx, by, bz = NavPos(nav, b_int);
    local g = { [a_int] = 0 };
    local came = { };
    local done = { };
    local heap = { { 0, a_int } };
    local function push(f_num, i)
        table.insert(heap, { f_num, i });
        local c = #heap;
        while (c > 1) do
            local p = math.floor(c / 2);
            if (heap[p][1] <= heap[c][1]) then break; end
            heap[p], heap[c] = heap[c], heap[p];
            c = p;
        end
    end
    local function pop()
        local top = heap[1];
        local last = table.remove(heap);
        if (#heap > 0) then
            heap[1] = last;
            local c = 1;
            while (true) do
                local l, r, m = c * 2, c * 2 + 1, c;
                if (l <= #heap and heap[l][1] < heap[m][1]) then m = l; end
                if (r <= #heap and heap[r][1] < heap[m][1]) then m = r; end
                if (m == c) then break; end
                heap[m], heap[c] = heap[c], heap[m];
                c = m;
            end
        end
        return top;
    end
    local steps_int = 0;
    while (#heap > 0) do
        local cur = pop()[2];
        if (cur == b_int) then
            local path_arr = { cur };
            while (came[cur] ~= nil) do cur = came[cur]; table.insert(path_arr, 1, cur); end
            return path_arr;
        end
        if (not done[cur]) then
            done[cur] = true;
            steps_int = steps_int + 1;
            if (steps_int > 60000) then return nil; end
            local cx, cy, cz = NavPos(nav, cur);
            for k = nav.offs[cur], nav.offs[cur + 1] - 1 do
                local nb = nav.adj[k];
                if (not done[nb]) then
                    local nx, ny, nz = NavPos(nav, nb);
                    local g_num = g[cur] + math.sqrt((nx - cx) ^ 2 + (ny - cy) ^ 2 + (nz - cz) ^ 2);
                    if (g[nb] == nil or g_num < g[nb]) then
                        g[nb] = g_num;
                        came[nb] = cur;
                        push(g_num + math.sqrt((nx - bx) ^ 2 + (ny - by) ^ 2 + (nz - bz) ^ 2), nb);
                    end
                end
            end
        end
    end
    return nil;
end

-- The route from you to the selected note: a list of { x, y, z, pic } points, worked
-- out again when the target changes or you've moved a few yalms.
local function GetRoute(zone_str, info)
    local nav = LoadNav(zone_str);
    if (nav == nil or info.wx == nil) then return nil; end
    -- info.key: a route to something other than the selected note (your target), kept apart.
    local t = info.key ~= nil and { id_str = info.key } or state_hash.target_hash;
    local me = info.me;
    local r = info.key ~= nil and pos_hash.target_route or route_hash;
    if (r ~= nil and r.zone_str == zone_str and r.id_str == t.id_str and r.note_mx == info.note.mx and r.note_my == info.note.my
        and math.abs(r.me_x - me.x) < 3 and math.abs(r.me_y - me.y) < 3 and math.abs(r.me_z - me.z) < 3) then
        return r.points;
    end
    if (r ~= nil and os.clock() - (r.at or 0) < 0.5 and r.zone_str == zone_str and r.id_str == t.id_str) then
        return r.points;    -- don't work it out more than twice a second
    end
    local route = { zone_str = zone_str, id_str = t.id_str, note_mx = info.note.mx, note_my = info.note.my,
                    me_x = me.x, me_y = me.y, me_z = me.z, at = os.clock() };
    if (info.key ~= nil) then pos_hash.target_route = route; else route_hash = route; end
    local multi_bool = #FindMapFiles(zone_str) > 1;
    local b_int = NavNearest(nav, info.wx, info.wy, info.note.wz, nil, multi_bool and info.pic or nil, zone_str);
    if (b_int == nil) then return nil; end
    local a_int = NavNearest(nav, me.x, me.y, me.z, nil);
    -- Start on the same walkable area as the note when there's a close spot on it.
    if (a_int ~= nil and nav.part[a_int] ~= nav.part[b_int]) then
        local a2_int = NavNearest(nav, me.x, me.y, me.z, nav.part[b_int]);
        if (a2_int ~= nil) then
            local ax, ay = NavPos(nav, a2_int);
            if (math.sqrt((ax - me.x) ^ 2 + (ay - me.y) ^ 2) < 25) then a_int = a2_int; end
        end
    end
    if (a_int == nil) then return nil; end
    local ids_arr = NavPath(nav, a_int, b_int);
    if (ids_arr == nil) then return nil; end
    local calib_hash = GetCalibration(zone_str);
    local function pic_for(x_num, y_num, z_num)
        if (not multi_bool) then return 1; end
        local floor_int = GetGameFloor(x_num, y_num, z_num);
        return floor_int ~= nil and calib_hash.floor_pic[floor_int] or nil;
    end
    local points = { { x = me.x, y = me.y, z = me.z, pic = info.my_pic or pic_for(me.x, me.y, me.z) } };
    for _, i in ipairs(ids_arr) do
        local x_num, y_num, z_num = NavPos(nav, i);
        table.insert(points, { x = x_num, y = y_num, z = z_num, pic = pic_for(x_num, y_num, z_num) });
    end
    table.insert(points, { x = info.wx, y = info.wy, z = info.note.wz or points[#points].z, pic = info.pic or points[#points].pic });
    -- Soften the zigzag from spot to spot (ends stay put; corners on other maps too).
    for _ = 1, 2 do
        local soft = { points[1] };
        for k = 2, #points - 1 do
            local p, c, q = points[k - 1], points[k], points[k + 1];
            if (p.pic == c.pic and q.pic == c.pic) then
                table.insert(soft, { x = (p.x + 2 * c.x + q.x) / 4, y = (p.y + 2 * c.y + q.y) / 4, z = c.z, pic = c.pic });
            else
                table.insert(soft, c);
            end
        end
        table.insert(soft, points[#points]);
        points = soft;
    end
    local len_num = 0;
    for k = 2, #points do
        len_num = len_num + math.sqrt((points[k].x - points[k - 1].x) ^ 2 + (points[k].y - points[k - 1].y) ^ 2);
    end
    route.length = len_num;
    route.points = points;
    return points;
end

-- Dashes along a list of screen points, keeping the dash pattern going across corners.
-- Points with skip = true break the line (parts on another map).
local function DrawDashedPath(draw_list, pts, color_int, edge_int)
    local dash_num, gap_num = 12, 7;
    for pass_int = 1, 2 do
        local phase_num = 0;    -- distance into the current dash + gap
        for k = 2, #pts do
            local p, q = pts[k - 1], pts[k];
            if (not p.skip and not q.skip) then
                local dx, dy = q[1] - p[1], q[2] - p[2];
                local len_num = math.sqrt(dx * dx + dy * dy);
                local d_num = 0;
                local steps_int = 0;    -- safety net: a line never takes more than this many pieces
                while (d_num < len_num and steps_int < 4000) do
                    steps_int = steps_int + 1;
                    local in_dash_bool = phase_num < dash_num;
                    local left_num = in_dash_bool and (dash_num - phase_num) or (dash_num + gap_num - phase_num);
                    -- Rounding can leave a sliver so small that adding it doesn't move d_num at all,
                    -- which used to loop forever and freeze the game. Skip to the next dash or gap instead.
                    if (left_num < 0.001 or d_num + left_num <= d_num) then
                        phase_num = in_dash_bool and dash_num or 0;
                        in_dash_bool = phase_num < dash_num;
                        left_num = in_dash_bool and dash_num or gap_num;
                    end
                    local e_num = math.min(len_num, d_num + left_num);
                    if (in_dash_bool and e_num > d_num) then
                        local p1 = { p[1] + dx * d_num / len_num, p[2] + dy * d_num / len_num };
                        local p2 = { p[1] + dx * e_num / len_num, p[2] + dy * e_num / len_num };
                        if (pass_int == 1) then draw_list:AddLine(p1, p2, edge_int, 6); else draw_list:AddLine(p1, p2, color_int, 3); end
                    end
                    phase_num = (phase_num + (e_num - d_num)) % (dash_num + gap_num);
                    d_num = e_num;
                end
            end
        end
    end
end

local function DrawRingLabel(draw_list, x, y, text_str, color_int, edge_int)
    draw_list:AddCircle({ x, y }, 8, edge_int, 16, 5);
    draw_list:AddCircle({ x, y }, 8, color_int, 16, 2.5);
    draw_list:AddText({ x + 11, y - 6 }, edge_int, text_str);
    draw_list:AddText({ x + 10, y - 7 }, color_int, text_str);
end

-- Draws the walking route on the picture being viewed. Parts of the route on another map
-- of the zone (another floor) aren't drawn; where the route leaves or joins this map a
-- ring says which map it goes to. end_str names the far end ('note' unless given).
local function DrawRoute(zone_str, floor_int, origin_x, origin_y, side_num, points, draw_list, color_int, edge_int, end_str)
    end_str = end_str or 'note';
    local edges_arr = GetCalibration(zone_str).pics[floor_int];
    if (edges_arr == nil) then return false; end
    local multi_bool = #FindMapFiles(zone_str) > 1;
    local pts = { };
    for _, pt in ipairs(points) do
        local mx_num, my_num = WorldToMap(edges_arr, pt.x, pt.y);
        local here_bool = (not multi_bool) or pt.pic == floor_int or pt.pic == nil;
        table.insert(pts, { origin_x + mx_num * side_num, origin_y + my_num * side_num, skip = not here_bool, pic = pt.pic });
    end
    DrawDashedPath(draw_list, pts, color_int, edge_int);
    if (multi_bool) then
        for k = 2, #pts do
            local p, q = pts[k - 1], pts[k];
            if (not p.skip and q.skip and q.pic ~= nil) then
                DrawRingLabel(draw_list, p[1], p[2], ('to map %d'):fmt(q.pic), color_int, edge_int);
            elseif (p.skip and not q.skip and p.pic ~= nil) then
                DrawRingLabel(draw_list, q[1], q[2], ('from map %d'):fmt(p.pic), color_int, edge_int);
            end
        end
        if (pts[1].skip) then DrawRingLabel(draw_list, pts[1][1], pts[1][2], pts[1].pic and ('you (map %d)'):fmt(pts[1].pic) or 'you', color_int, edge_int); end
        if (pts[#pts].skip) then DrawRingLabel(draw_list, pts[#pts][1], pts[#pts][2], pts[#pts].pic and ('%s (map %d)'):fmt(end_str, pts[#pts].pic) or end_str, color_int, edge_int); end
    end
    return true;
end

-- Draws the line on the picture being viewed. When you or the note are on another map of
-- the zone (another floor), that end is drawn as a hollow ring where it would be on this
-- picture, labeled with the map it's really on, so you know to change floors.
local function DrawTargetLine(zone_str, floor_int, origin_x, origin_y, side_num)
    local info = GetTargetInfo(zone_str);
    if (info == nil) then return; end
    local draw_list = imgui.GetWindowDrawList();
    if (draw_list == nil) then return; end
    local edges_arr = GetCalibration(zone_str).pics[floor_int];
    if (edges_arr == nil) then return; end
    local multi_bool = #FindMapFiles(zone_str) > 1;

    local me_mx, me_my = WorldToMap(edges_arr, info.me.x, info.me.y);
    local me_ghost_bool = multi_bool and info.my_pic ~= floor_int;
    local t_mx, t_my, t_ghost_bool;
    if (info.pic == floor_int) then
        t_mx, t_my, t_ghost_bool = info.note.mx, info.note.my, false;
    elseif (info.wx ~= nil) then
        t_mx, t_my = WorldToMap(edges_arr, info.wx, info.wy);
        t_ghost_bool = true;
    end
    if (me_mx == nil or t_mx == nil) then return; end

    local color_int = imgui.GetColorU32(target_color_arr);
    local edge_int  = imgui.GetColorU32(target_edge_arr);
    -- Follow the walk graph when there is one; a straight line otherwise.
    if (config_hash.walk_route) then
        local ok_bool, points = pcall(GetRoute, zone_str, info);
        if (ok_bool and points ~= nil and DrawRoute(zone_str, floor_int, origin_x, origin_y, side_num, points, draw_list, color_int, edge_int)) then
            return;
        end
    end
    local ax, ay = origin_x + me_mx * side_num, origin_y + me_my * side_num;
    local bx, by = origin_x + t_mx * side_num, origin_y + t_my * side_num;
    DrawDashedPath(draw_list, { { ax, ay }, { bx, by } }, color_int, edge_int);
    if (me_ghost_bool) then
        DrawRingLabel(draw_list, ax, ay, info.my_pic and ('you (map %d)'):fmt(info.my_pic) or 'you', color_int, edge_int);
    end
    if (t_ghost_bool) then
        DrawRingLabel(draw_list, bx, by, info.pic and ('note (map %d)'):fmt(info.pic) or 'note (map not known yet)', color_int, edge_int);
    end
end

-- A line from you to what you're targeting, along walkable paths like the line to a note
-- (or straight when there's no walk graph). Turned on or off per map ("Line to target").
pos_hash.target_route_color = { 1.00, 0.85, 0.20, 1.0 };
function pos_hash.DrawTargetRoute(zone_str, floor_int, origin_x, origin_y, side_num)
    if (not pos_hash.Opt('target_line') or GetZone() ~= zone_str) then return; end
    local idx = AshitaCore:GetMemoryManager():GetTarget():GetTargetIndex(0);
    if (idx == nil or idx <= 0) then return; end
    local entity = AshitaCore:GetMemoryManager():GetEntity();
    if (bit.band(entity:GetRenderFlags0(idx) or 0, 0x200) == 0) then return; end
    local me = GetPeople(zone_str, true)[1];
    if (me == nil or me.kind ~= 'me') then return; end
    if (idx == AshitaCore:GetMemoryManager():GetParty():GetMemberTargetIndex(0)) then return; end
    local wx, wy, wz = entity:GetLocalPositionX(idx), entity:GetLocalPositionY(idx), entity:GetLocalPositionZ(idx);
    if (wx == nil or (wx == 0 and wy == 0)) then return; end
    local draw_list = imgui.GetWindowDrawList();
    local calib_hash = GetCalibration(zone_str);
    local multi_bool = #FindMapFiles(zone_str) > 1;
    local pic_int = 1;
    if (multi_bool) then
        local game_floor = GetGameFloor(wx, wy, wz);
        pic_int = game_floor ~= nil and calib_hash.floor_pic[game_floor] or nil;
    end
    local mx_num, my_num = nil, nil;
    if (pic_int ~= nil) then mx_num, my_num = WorldToMap(calib_hash.pics[pic_int], wx, wy); end
    -- The target's spot is rounded so a creeping mob doesn't redo the route every frame.
    local info = {
        key = 'target' .. idx, me = me, wx = wx, wy = wy, pic = pic_int,
        my_pic = GetPictureFor('me', zone_str, me.x, me.y, me.z),
        note = { mx = mx_num and math.floor(mx_num * 200) / 200, my = my_num and math.floor(my_num * 200) / 200, wz = wz },
    };
    local color_int = ToColor(pos_hash.target_route_color);
    local edge_int  = ToColor(target_edge_arr);
    if (config_hash.walk_route) then
        local ok_bool, points = pcall(GetRoute, zone_str, info);
        if (ok_bool and points ~= nil and DrawRoute(zone_str, floor_int, origin_x, origin_y, side_num, points, draw_list, color_int, edge_int, 'target')) then
            return;
        end
    end
    -- Straight line, when both ends are on the map being shown.
    local edges_arr = calib_hash.pics[floor_int];
    if (edges_arr == nil or (multi_bool and (pic_int ~= floor_int or info.my_pic ~= floor_int))) then return; end
    local ax, ay = WorldToMap(edges_arr, me.x, me.y);
    local bx, by = WorldToMap(edges_arr, wx, wy);
    if (ax == nil or bx == nil) then return; end
    DrawDashedPath(draw_list, { { origin_x + ax * side_num, origin_y + ay * side_num }, { origin_x + bx * side_num, origin_y + by * side_num } }, color_int, edge_int);
end

-- Every zone id with at least one map picture. Looked up once, the first time it is needed.
local function GetMapZones()
    if (state_hash.map_zones_arr ~= nil) then return state_hash.map_zones_arr; end
    local zones_arr = { };
    for zone_int = 1, 300 do
        local zone_str = tostring(zone_int);
        if (#FindMapFiles(zone_str) > 0) then table.insert(zones_arr, zone_str); end
    end
    state_hash.map_zones_arr = zones_arr;
    return zones_arr;
end

---------------------------------------------------------------------------
-- Core Logic
---------------------------------------------------------------------------
local function GetNotes(zone_str)
    return state_hash.zones[zone_str] or T{ };
end

local function GetSortedIds(notes_hash)
    local ids_arr = { };
    for id_str in pairs(notes_hash) do table.insert(ids_arr, id_str); end
    table.sort(ids_arr, function (a, b) return tonumber(a) < tonumber(b); end);
    return ids_arr;
end

-- Every zone that has at least one note, sorted by name.
local function GetNotedZones()
    local zones_arr = { };
    for zone_str, notes_hash in pairs(state_hash.zones) do
        if (next(notes_hash) ~= nil) then
            table.insert(zones_arr, {
                zone_str  = zone_str,
                name_str  = GetZoneName(zone_str),
                count_int = #GetSortedIds(notes_hash),
            });
        end
    end
    table.sort(zones_arr, function (a, b)
        if (a.name_str == b.name_str) then return tonumber(a.zone_str) < tonumber(b.zone_str); end
        return a.name_str < b.name_str;
    end);
    return zones_arr;
end

-- Version 1.x saved notes in screen pixels over the game's map. Place them on the
-- map picture using the same layout the 1.x viewer drew it with.
local function MigrateNotes()
    local screen_w, screen_h = GetScreenSize();
    local pic_size = screen_h * (config_hash.map_scale or 0.85);
    local pic_x = (screen_w - pic_size) / 2 + (config_hash.map_x or 0);
    local pic_y = (screen_h - pic_size) / 2 + (config_hash.map_y or 0);
    local changed_bool = false;

    for _, notes_hash in pairs(state_hash.zones) do
        for _, note_hash in pairs(notes_hash) do
            if (note_hash.mx == nil or note_hash.my == nil) then
                note_hash.mx = Clamp(((note_hash.x or 0) - pic_x) / pic_size, 0, 1);
                note_hash.my = Clamp(((note_hash.y or 0) - pic_y) / pic_size, 0, 1);
                note_hash.x, note_hash.y = nil, nil;
                changed_bool = true;
            end
            if (note_hash.floor == nil) then note_hash.floor = 1; changed_bool = true; end
            if (note_hash.shown == nil) then note_hash.shown = false; changed_bool = true; end
            if (note_hash.size == nil) then note_hash.size = 0; changed_bool = true; end
        end
    end
    if (changed_bool) then Save(); end
end

local function OpenEditor(zone_str, id_str)
    local note_hash = GetNotes(zone_str)[id_str];
    if (note_hash == nil) then return; end
    state_hash.edit_hash = { zone_str = zone_str, id_str = id_str, buffer = { note_hash.text } };
end

local function OpenViewer(zone_str, floor_int)
    if (zone_str == nil) then return; end
    -- Look for map pictures again in case some were added since the last try.
    local old_files_arr = state_hash.map_files_hash[zone_str];
    state_hash.map_files_hash[zone_str] = nil;
    local new_files_arr = FindMapFiles(zone_str);
    if (old_files_arr ~= nil and #old_files_arr ~= #new_files_arr) then
        pos_hash.calib_hash[zone_str] = nil;        -- work out where the new pictures belong
        state_hash.map_zones_arr = nil;             -- and list the zone in the dropdown
    end
    for _, path_str in ipairs(new_files_arr) do
        if (state_hash.textures_hash[path_str] == false) then state_hash.textures_hash[path_str] = nil; end   -- try a failed one again
    end
    pos_hash.pad.hold, pos_hash.pad.hold_pic = floor_int ~= nil, nil;     -- opened on a given map: Follow me waits
    if (floor_int ~= nil) then
        state_hash.viewer_floor_int = floor_int;
    else
        -- Your own zone opens on the floor you're on, scrolled to you.
        local my_pic_int = GetMySpot(zone_str);
        if (my_pic_int ~= nil) then
            state_hash.viewer_floor_int = my_pic_int;
            state_hash.center_me_bool = true;
        elseif (state_hash.viewer_zone_str ~= zone_str) then
            state_hash.viewer_floor_int = 1;
        end
    end
    -- Opening the full map pings your party and alliance so they're easy to spot.
    if (not state_hash.viewer_open_bool[1] and config_hash.ping_on_open ~= false) then
        pos_hash.Ping('full');
    end
    state_hash.viewer_zone_str     = zone_str;
    state_hash.viewer_open_bool[1] = true;
    state_hash.viewer_auto_bool    = false;
end

-- Adds a note. Defaults: the current zone, the floor the map window shows, near the map center.
local function AddNote(text_str, zone_str, floor_int, mx_num, my_num)
    zone_str = zone_str or GetZone();
    if (zone_str == nil) then
        Log('Cannot add a note right now.');
        return;
    end
    if (floor_int == nil) then
        floor_int = (state_hash.viewer_zone_str == zone_str) and state_hash.viewer_floor_int or 1;
    end

    state_hash.zones[zone_str] = state_hash.zones[zone_str] or T{ };

    local id_str     = tostring(state_hash.share.data.next_id);
    local offset_num = (state_hash.share.data.next_id % 8) * 0.03;
    state_hash.share.data.next_id = state_hash.share.data.next_id + 1;
    state_hash.zones[zone_str][id_str] = T{
        text  = text_str or 'New note',
        mx    = mx_num or (0.4 + offset_num),
        my    = my_num or (0.4 + offset_num),
        floor = floor_int,
        shown = true,       -- a new note starts open so you can see where it went
        size  = 0,          -- 0 = use the global size
        char  = config_hash.new_char or nil,   -- true = this character only
    };
    Save();

    OpenViewer(zone_str, floor_int);
    if (text_str == nil) then OpenEditor(zone_str, id_str); end
end

local function DeleteNote(zone_str, id_str)
    if (state_hash.zones[zone_str] == nil) then return; end
    state_hash.zones[zone_str][id_str] = nil;
    local edit_hash = state_hash.edit_hash;
    if (edit_hash ~= nil and edit_hash.zone_str == zone_str and edit_hash.id_str == id_str) then
        state_hash.edit_hash = nil;
    end
    Save();
end

-- Deletes a whole recorded path: its start note (with the dots) and all its marks.
-- Returns how many notes were removed.
function pos_hash.DeletePath(zone_str, id_str)
    local notes_hash = state_hash.zones[zone_str];
    if (notes_hash == nil or notes_hash[id_str] == nil) then return 0; end
    local group_str = notes_hash[id_str].group;
    local ids_arr = { };
    for other_id_str, note_hash in pairs(notes_hash) do
        if (other_id_str == id_str or (group_str ~= nil and note_hash.group == group_str)) then table.insert(ids_arr, other_id_str); end
    end
    local name_str = nil;
    for _, other_id_str in ipairs(ids_arr) do
        local note_hash = notes_hash[other_id_str];
        if (type(note_hash.path) == 'table' or name_str == nil) then name_str = ((note_hash.text or ''):match('^[^\n]*') or ''); end
        notes_hash[other_id_str] = nil;
        local edit_hash = state_hash.edit_hash;
        if (edit_hash ~= nil and edit_hash.zone_str == zone_str and edit_hash.id_str == other_id_str) then state_hash.edit_hash = nil; end
        local t = state_hash.target_hash;
        if (t ~= nil and t.zone_str == zone_str and t.id_str == other_id_str) then SetTarget(nil); end
    end
    Save();
    Log(('Deleted the recorded path "%s" (%d note%s, with its dots).'):fmt(name_str or '?', #ids_arr, #ids_arr == 1 and '' or 's'));
    return #ids_arr;
end

-- Shows or hides the text of every note in a zone (the pins always show).
-- Recorded paths are left out: they have their own toggle (pos_hash.DrawPathsToggle).
local function SetZoneShown(zone_str, shown_bool)
    if (zone_str == nil) then return; end
    local notes_hash = GetNotes(zone_str);
    for _, note_hash in pairs(notes_hash) do
        if (pos_hash.NoteKind(note_hash) ~= 'paths') then note_hash.shown = shown_bool; end
    end
    -- Hiding every note also drops the line to one of them (not to a recorded path).
    local target_hash = state_hash.target_hash;
    if (not shown_bool and target_hash ~= nil and target_hash.zone_str == zone_str) then
        local target_note = notes_hash[target_hash.id_str or ''];
        if (target_note == nil or pos_hash.NoteKind(target_note) ~= 'paths') then SetTarget(nil); end
    end
    Save();
end

-- Has this zone any notes saved with Record path?
function pos_hash.ZoneHasPaths(zone_str)
    for _, note_hash in pairs(GetNotes(zone_str)) do
        if (pos_hash.NoteKind(note_hash) == 'paths') then return true; end
    end
    return false;
end

-- A checkbox, apart from Show all / Hide all, that shows or hides this zone's recorded paths'
-- notes (start pins and marks) on the full map. Their dots are the 'trails' kind. Draws nothing in zones without paths.
function pos_hash.DrawPathsToggle(zone_str, id_str)
    if (zone_str == nil or not pos_hash.ZoneHasPaths(zone_str)) then return; end
    local old_ctx = pos_hash.ctx;
    pos_hash.ctx = 'full';
    local paths_arr = { pos_hash.KindShown('paths', zone_str) };
    if (imgui.Checkbox('Path notes##mapnotes_paths_' .. id_str, paths_arr)) then
        pos_hash.SetKindShown('paths', zone_str, paths_arr[1]);
        Save();
    end
    pos_hash.ctx = old_ctx;
    if (imgui.IsItemHovered()) then
        imgui.SetTooltip('Show or hide the notes of the paths you saved with Record path in this zone\n(their start pins and marks). The dots are under Recorded paths.\nShow all / Hide all notes leave them alone.');
    end
end

local function SetFontSize(size_int)
    config_hash.font_size = Clamp(math.floor(size_int), min_size_int, max_size_int);
    Save();
end

---------------------------------------------------------------------------
-- Wiki note sets (EXP camps, coffer spots) from guides.lua
---------------------------------------------------------------------------
local guides_data_hash = nil;

-- Turns the wiki's own position code, {{Location|Zone|H-6|pos 2=H-7|map=Map 3}}, into plain
-- words: Zone H-6/H-7, Map 3.
function state_hash.share.PlainWiki(text_str)
    return (text_str:gsub('{{%s*[Ll]ocation([^{}]*)}}', function(args_str)
        local named_hash, plain_arr, pos_arr = { }, { }, { };
        for part_str in args_str:gmatch('|([^|]*)') do
            local key_str, value_str = part_str:match('^%s*([%a][%w ]-)%s*=%s*(.-)%s*$');
            if (key_str ~= nil) then
                named_hash[key_str:lower()] = value_str;
            else
                plain_arr[#plain_arr + 1] = part_str:match('^%s*(.-)%s*$');
            end
        end
        if ((named_hash.text or '') ~= '') then return named_hash.text; end
        local zone_str = named_hash.area or table.remove(plain_arr, 1) or '';
        for _, pos_str in ipairs(plain_arr) do pos_arr[#pos_arr + 1] = pos_str; end
        if (named_hash.pos ~= nil) then pos_arr[#pos_arr + 1] = named_hash.pos; end
        for i = 2, 9 do pos_arr[#pos_arr + 1] = named_hash['pos ' .. i]; end
        local out_str = zone_str;
        if (#pos_arr > 0) then out_str = (out_str ~= '' and out_str .. ' ' or '') .. table.concat(pos_arr, '/'); end
        if ((named_hash.map or '') ~= '') then out_str = out_str .. ', ' .. named_hash.map; end
        return out_str;
    end));
end

local function GetGuides()
    if (guides_data_hash == nil) then
        local ok_bool, result = pcall(dofile, addon.path .. 'guides.lua');
        guides_data_hash = (ok_bool and type(result) == 'table') and result or { };
        for _, guide_hash in pairs(guides_data_hash) do
            for _, item_hash in ipairs(type(guide_hash) == 'table' and guide_hash.notes or { }) do
                if (type(item_hash.text) == 'string') then item_hash.text = state_hash.share.PlainWiki(item_hash.text); end
            end
        end
    end
    return guides_data_hash;
end

local function GetGuideName(key_str)
    local guide_hash = GetGuides()[key_str];
    return guide_hash ~= nil and guide_hash.name or key_str;
end

local function CountGuideNotes(key_str)
    local count_int = 0;
    for _, notes_hash in pairs(state_hash.zones) do
        for _, note_hash in pairs(notes_hash) do
            if (note_hash.guide == key_str) then count_int = count_int + 1; end
        end
    end
    return count_int;
end

-- Removes every note from one set. Your own notes are never touched.
local function RemoveGuide(key_str)
    local count_int = 0;
    for _, notes_hash in pairs(state_hash.zones) do
        for id_str, note_hash in pairs(notes_hash) do
            if (note_hash.guide == key_str) then
                notes_hash[id_str] = nil;
                count_int = count_int + 1;
            end
        end
    end
    state_hash.share.data.guides_added[key_str] = false;      -- don't add it back on its own
    state_hash.edit_hash = nil;
    Save();
    return count_int;
end

-- Adds one set as new notes next to yours (any earlier copy of the set is replaced).
local function AddGuide(key_str)
    local guide_hash = GetGuides()[key_str];
    if (guide_hash == nil or guide_hash.notes == nil) then return 0; end
    RemoveGuide(key_str);
    local count_int = 0;
    for _, item_hash in ipairs(guide_hash.notes) do
        local zone_str = tostring(item_hash.zone);
        state_hash.zones[zone_str] = state_hash.zones[zone_str] or T{ };
        local note_hash = T{
            text  = item_hash.text or '',
            mx    = item_hash.mx or 0.5,
            my    = item_hash.my or 0.5,
            floor = item_hash.floor or 1,
            shown = false,
            size  = 0,
            guide = key_str,
        };
        if (item_hash.wx ~= nil) then
            -- A game position: placed on its map picture when it can be worked out.
            note_hash.wx, note_hash.wy, note_hash.wz = item_hash.wx, item_hash.wy, item_hash.wz;
            note_hash.pending = true;
        end
        note_hash.npc = item_hash.npc;      -- game NPC id, for spots that can be followed live
        state_hash.zones[zone_str][tostring(state_hash.share.data.next_id)] = note_hash;
        state_hash.share.data.next_id = state_hash.share.data.next_id + 1;
        count_int = count_int + 1;
    end
    state_hash.share.data.guides_added[key_str] = true;
    state_hash.share.data.guides_version[key_str] = guide_hash.version or 1;
    Save();
    return count_int;
end

-- Adds any set that was never added (or removed) before.
local function AddNewGuides()
    -- Wiki notes added before v2.79 still have the wiki's position code in their text.
    local cleaned_bool = false;
    for _, notes_hash in pairs(state_hash.zones) do
        for _, note_hash in pairs(notes_hash) do
            if (note_hash.guide ~= nil and type(note_hash.text) == 'string') then
                local text_str = state_hash.share.PlainWiki(note_hash.text);
                if (text_str ~= note_hash.text) then
                    note_hash.text = text_str;
                    cleaned_bool = true;
                end
            end
        end
    end
    if (cleaned_bool) then Save(); end
    for _, key_str in ipairs(guide_order_arr) do
        local guide_hash = GetGuides()[key_str];
        if (guide_hash ~= nil) then
            if (state_hash.share.data.guides_added[key_str] == nil) then
                local count_int = AddGuide(key_str);
                Log(('Added %d %s notes from the wiki. Remove them in the notes manager (/mn).'):fmt(count_int, GetGuideName(key_str)));
            elseif (state_hash.share.data.guides_added[key_str] == true and (state_hash.share.data.guides_version[key_str] or 1) < (guide_hash.version or 1)) then
                local count_int = AddGuide(key_str);
                Log(('Updated the %d %s notes from the wiki.'):fmt(count_int, GetGuideName(key_str)));
            end
        end
    end
end

-- Notes still waiting for a spot; with guesses_bool, also those shown on a best-guess floor.
local function CountPending(zone_str, guesses_bool)
    local count_int = 0;
    for _, note_hash in pairs(GetNotes(zone_str)) do
        if (note_hash.pending and (guesses_bool or not note_hash.guess)) then count_int = count_int + 1; end
    end
    return count_int;
end

-- Wiki notes tied to a game NPC (clamming points) follow that NPC when it's loaded near
-- you: if it has moved, the note takes its new spot and is placed again.
local track_last_num = 0;
local function TrackNpcNotes(zone_str)
    if (zone_str == nil or state_hash.zones[zone_str] == nil) then return; end
    local now_num = os.clock();
    if (now_num - track_last_num < 2) then return; end
    track_last_num = now_num;
    pcall(function ()
        local entity = AshitaCore:GetMemoryManager():GetEntity();
        for _, note_hash in pairs(state_hash.zones[zone_str]) do
            if (note_hash.npc ~= nil) then
                local index_int = note_hash.npc % 4096;
                if (entity:GetServerId(index_int) == note_hash.npc and bit.band(entity:GetRenderFlags0(index_int) or 0, 0x200) ~= 0) then
                    local x_num, y_num = entity:GetLocalPositionX(index_int), entity:GetLocalPositionY(index_int);
                    if ((x_num ~= 0 or y_num ~= 0) and (note_hash.wx == nil or math.abs(x_num - note_hash.wx) > 2 or math.abs(y_num - note_hash.wy) > 2)) then
                        note_hash.wx, note_hash.wy, note_hash.wz = x_num, y_num, entity:GetLocalPositionZ(index_int);
                        note_hash.pending, note_hash.guess = true, nil;
                        note_hash.moved = os.date('%Y-%m-%d %H:%M');
                        state_hash.dirty_bool = true;
                    end
                    note_hash.seen = os.date('%Y-%m-%d %H:%M');
                end
            end
        end
    end);
end

-- Puts notes saved as game positions onto their map picture and floor.
-- Single-picture zones work from anywhere; for zones with floors the game is asked
-- which floor a spot is on, which only works while you're in that zone.
local function PlacePendingNotes(zone_str)
    if (zone_str == nil or state_hash.zones[zone_str] == nil) then return; end
    local now_num = os.clock();
    state_hash.placed_at_hash = state_hash.placed_at_hash or { };
    if (now_num - (state_hash.placed_at_hash[zone_str] or -10) < 1) then return; end
    state_hash.placed_at_hash[zone_str] = now_num;

    local files_int = #FindMapFiles(zone_str);
    if (files_int == 0 or CountPending(zone_str, true) == 0) then return; end
    local calib_hash = GetCalibration(zone_str);
    local here_bool  = (GetZone() == zone_str);
    local all_known_bool = true;
    for n = 1, files_int do
        if (calib_hash.pics[n] == nil) then all_known_bool = false; end
    end

    for _, note_hash in pairs(state_hash.zones[zone_str]) do
        if (note_hash.pending and note_hash.wx ~= nil) then
            local pic_int = nil;
            if (files_int == 1) then
                pic_int = 1;
            elseif (here_bool) then
                local floor_int = GetGameFloor(note_hash.wx, note_hash.wy, note_hash.wz);
                if (floor_int ~= nil) then pic_int = calib_hash.floor_pic[floor_int]; end
            end
            -- Otherwise: if exactly one floor's map covers the spot, it's that one.
            if (pic_int == nil and files_int > 1 and all_known_bool) then
                local hits_arr = { };
                for n = 1, files_int do
                    local mx_num, my_num = WorldToMap(calib_hash.pics[n], note_hash.wx, note_hash.wy);
                    if (mx_num ~= nil and mx_num >= 0 and mx_num <= 1 and my_num >= 0 and my_num <= 1) then
                        table.insert(hits_arr, n);
                    end
                end
                if (#hits_arr == 1) then pic_int = hits_arr[1]; end
            end
            -- Still unsure which floor: pick the map that has rooms drawn at that spot.
            -- It's checked again with the game (and moved if needed) when you're in the zone.
            if (pic_int == nil and files_int > 1) then
                local best_int, best_ink_int = nil, -1;
                for n = 1, files_int do
                    local mx_num, my_num = WorldToMap(calib_hash.pics[n], note_hash.wx, note_hash.wy);
                    if (mx_num ~= nil and mx_num >= 0 and mx_num <= 1 and my_num >= 0 and my_num <= 1) then
                        local ink_int = InkAt(zone_str, n, mx_num, my_num);
                        if (ink_int > best_ink_int) then best_int, best_ink_int = n, ink_int; end
                    end
                end
                if (best_int ~= nil) then
                    local mx_num, my_num = WorldToMap(calib_hash.pics[best_int], note_hash.wx, note_hash.wy);
                    if (note_hash.floor ~= best_int or not note_hash.guess or math.abs(note_hash.mx - mx_num) > 0.001) then
                        note_hash.mx, note_hash.my, note_hash.floor = mx_num, my_num, best_int;
                        note_hash.guess = true;
                        state_hash.dirty_bool = true;
                    end
                end
            end
            if (pic_int ~= nil) then
                local mx_num, my_num = WorldToMap(calib_hash.pics[pic_int], note_hash.wx, note_hash.wy);
                if (mx_num ~= nil) then
                    note_hash.mx, note_hash.my = Clamp(mx_num, 0, 1), Clamp(my_num, 0, 1);
                    note_hash.floor   = pic_int;
                    note_hash.pending = nil;
                    note_hash.guess   = nil;
                    state_hash.dirty_bool = true;
                end
            end
        end
    end
end

-- Your own notes (not the wiki ones): saved to a backup file in the addon folder, then removed.
local function BackupAndClearMine()
    local lines_arr = { '-- mapnotes backup of your own notes, ' .. os.date('%Y-%m-%d %H:%M:%S'),
                        '-- Bring them back with /mn restoremine', 'return {' };
    local count_int = 0;
    for zone_str, notes_hash in pairs(state_hash.zones) do
        for _, note_hash in pairs(notes_hash) do
            if (note_hash.guide == nil) then
                -- The whole note: recorded paths, pin colors and "only this character" too.
                local item_hash = { zone = zone_str };
                for k, v in pairs(note_hash) do item_hash[k] = v; end
                local out_arr = { };
                state_hash.share.Ser(item_hash, out_arr);
                table.insert(lines_arr, '    ' .. table.concat(out_arr) .. ',');
                count_int = count_int + 1;
            end
        end
    end
    if (count_int == 0) then return 0; end
    table.insert(lines_arr, '};');

    local name_str = 'character';
    pcall(function ()
        local n = AshitaCore:GetMemoryManager():GetParty():GetMemberName(0);
        if (n ~= nil and n ~= '') then name_str = n; end
    end);
    local path_str = ('%smynotes_backup_%s_%s.lua'):fmt(addon.path, name_str, os.date('%Y%m%d_%H%M%S'));
    local file = io.open(path_str, 'w');
    if (file == nil) then
        Log('Could not write a backup, so your notes were not removed: ' .. path_str);
        return nil;
    end
    file:write(table.concat(lines_arr, '\n') .. '\n');
    file:close();

    for _, notes_hash in pairs(state_hash.zones) do
        for id_str, note_hash in pairs(notes_hash) do
            if (note_hash.guide == nil) then notes_hash[id_str] = nil; end
        end
    end
    config_hash.last_backup = path_str;
    state_hash.edit_hash = nil;
    Save();
    Log(('Removed %d of your own notes. Backup: %s'):fmt(count_int, path_str));
    return count_int;
end

-- Puts back the notes from the last backup (as new notes).
local function RestoreMine()
    local path_str = config_hash.last_backup;
    if (path_str == nil) then Log('No backup to restore.'); return; end
    local ok_bool, list_arr = pcall(dofile, path_str);
    if (not ok_bool or type(list_arr) ~= 'table') then Log('Could not read ' .. path_str); return; end
    for _, item_hash in ipairs(list_arr) do
        local note_hash = T{ };
        for k, v in pairs(item_hash) do if (k ~= 'zone') then note_hash[k] = v; end end
        state_hash.zones[item_hash.zone] = state_hash.zones[item_hash.zone] or T{ };
        state_hash.zones[item_hash.zone][tostring(state_hash.share.data.next_id)] = note_hash;
        state_hash.share.data.next_id = state_hash.share.data.next_id + 1;
    end
    Save();
    Log(('Restored %d notes from %s'):fmt(#list_arr, path_str));
end

-- Opens a zone's map, optionally jumping to one note's floor and flashing it.
local function ShowZoneMap(zone_str, id_str)
    if (zone_str == nil) then return; end
    local note_hash = id_str ~= nil and GetNotes(zone_str)[id_str] or nil;
    if (note_hash ~= nil) then
        state_hash.highlight_hash = { zone_str = zone_str, id_str = id_str, until_num = os.time() + highlight_secs };
        SetTarget(zone_str, id_str);
        OpenViewer(zone_str, note_hash.floor or 1);
        -- Scroll to it, for when the map is bigger than the window.
        if (not note_hash.pending or note_hash.guess) then
            state_hash.center_spot_hash = { zone_str = zone_str, pic = note_hash.floor or 1, mx = note_hash.mx, my = note_hash.my };
        end
    else
        OpenViewer(zone_str);
    end
end

---------------------------------------------------------------------------
-- Windows
---------------------------------------------------------------------------
-- A row of color swatches. Returns true when one is clicked; the pick is in
-- state_hash.picked_color_str (nil for "Default" when allow_default_bool).
local function DrawColorPicker(id_str, current_str, allow_default_bool)
    local clicked_bool = false;
    if (allow_default_bool) then
        if (imgui.RadioButton('Default##' .. id_str, current_str == nil or dot_color_hash[current_str] == nil)) then
            state_hash.picked_color_str = nil;
            clicked_bool = true;
        end
        imgui.SameLine();
    end
    for i, item in ipairs(dot_colors_arr) do
        if (i > 1) then imgui.SameLine(0, 3); end
        local picked_bool = (current_str == item.key);
        imgui.PushStyleColor(ImGuiCol_Button, item.color);
        imgui.PushStyleColor(ImGuiCol_ButtonHovered, item.color);
        imgui.PushStyleColor(ImGuiCol_ButtonActive, item.color);
        imgui.PushStyleColor(ImGuiCol_Border, picked_bool and { 1, 1, 1, 1 } or { 0.3, 0.3, 0.3, 1 });
        imgui.PushStyleVar(ImGuiStyleVar_FrameBorderSize, picked_bool and 3 or 1);
        if (imgui.Button('##' .. id_str .. '_' .. item.key, { 18, 18 })) then
            state_hash.picked_color_str = item.key;
            clicked_bool = true;
        end
        imgui.PopStyleVar(1);
        imgui.PopStyleColor(4);
        if (imgui.IsItemHovered()) then imgui.SetTooltip(item.key); end
    end
    return clicked_bool;
end

---------------------------------------------------------------------------
-- Note recorder: records the path you walk as a trail of dots (one every
-- 2 seconds while you move, none while you stand still), plus marks for the
-- NPCs, doors and other things to interact with along the way. Saved as one
-- note (its pin at the start of the path) with the trail, and a pin per mark.
---------------------------------------------------------------------------
local rec_cfg = {
    every_secs   = 2,       -- a dot every 2 seconds while you move
    min_move_num = 1.5,     -- yalms you must have moved since the last dot
    max_dots_int = 3000,
    mark_color   = 'yellow',
};

function rec_cfg.NewRecording(zone_str, from_hash)
    return {
        zone_str    = zone_str,
        name_arr    = { from_hash and from_hash.name_arr[1] or '' },
        details_arr = { from_hash and from_hash.details_arr[1] or '' },
        color_str   = from_hash and from_hash.color_str or 'red',
        dots_arr    = { },          -- { mx, my, floor, x, y }
        marks_arr   = { },          -- { mx, my, floor, label_arr }
        paused_bool = false,
        last_at     = 0,
        part_int    = from_hash and (from_hash.part_int + 1) or 1,
        open_arr    = { true },
    };
end

local function RecStart(zone_str)
    if (state_hash.rec_hash ~= nil) then
        state_hash.rec_hash.open_arr[1] = true;
        return;
    end
    zone_str = zone_str or GetZone();
    if (zone_str == nil or zone_str ~= GetZone()) then
        Log('Recording follows where you walk, so it starts in the zone you are in.');
        zone_str = GetZone();
        if (zone_str == nil) then return; end
    end
    state_hash.rec_hash = rec_cfg.NewRecording(zone_str);
    Log('Recording your path in ' .. GetZoneName(zone_str) .. '. A dot drops every 2 seconds while you move. Mark NPCs or doors with Mark (/mn rec mark), then Save (/mn rec save).');
end

local function RecCancel()
    if (state_hash.rec_hash == nil) then return; end
    state_hash.rec_hash = nil;
    Log('Recording cancelled.');
end

function rec_cfg.Round4(value_num)
    return math.floor(value_num * 10000 + 0.5) / 10000;
end

-- Saves the recording as notes. keep_bool: keep recording afterwards (used when you change zones).
local function RecSave(keep_bool)
    local rec_hash = state_hash.rec_hash;
    if (rec_hash == nil) then return; end
    if (#rec_hash.dots_arr == 0 and #rec_hash.marks_arr == 0) then
        if (not keep_bool) then Log('Nothing recorded yet. Walk a bit or Mark something, then save.'); end
        return;
    end
    local zone_str    = rec_hash.zone_str;
    local name_str    = (rec_hash.name_arr[1]:gsub('^%s+', ''):gsub('%s+$', ''));
    local details_str = (rec_hash.details_arr[1]:gsub('^%s+', ''):gsub('%s+$', ''));
    if (name_str == '') then name_str = 'Recorded path'; end
    if (rec_hash.part_int > 1) then name_str = ('%s (part %d)'):fmt(name_str, rec_hash.part_int); end
    local group_str = 'r' .. tostring(state_hash.share.data.next_id);
    state_hash.zones[zone_str] = state_hash.zones[zone_str] or T{ };

    local function NewId()
        local id_str = tostring(state_hash.share.data.next_id);
        state_hash.share.data.next_id = state_hash.share.data.next_id + 1;
        return id_str;
    end

    -- The note itself: its pin at the start of the path, the trail stored with it.
    local start_hash = rec_hash.dots_arr[1] or rec_hash.marks_arr[1];
    local path_arr = T{ };
    for _, dot in ipairs(rec_hash.dots_arr) do
        table.insert(path_arr, T{ rec_cfg.Round4(dot.mx), rec_cfg.Round4(dot.my), dot.floor });
    end
    local main_id_str = NewId();
    local text_str = name_str .. (details_str ~= '' and ('\n' .. details_str) or '');
    state_hash.zones[zone_str][main_id_str] = T{
        text  = text_str:sub(1, max_text_int),
        mx    = start_hash.mx, my = start_hash.my, floor = start_hash.floor,
        shown = false, size = 0,
        color = rec_hash.color_str,
        group = group_str,
        path  = (#path_arr > 1) and path_arr or nil,
        char  = config_hash.new_char or nil,
    };
    -- One pin per mark: what to talk to or use.
    for i, mark in ipairs(rec_hash.marks_arr) do
        local label_str = (mark.label_arr[1]:gsub('^%s+', ''):gsub('%s+$', ''));
        if (label_str == '') then label_str = 'Interact here'; end
        state_hash.zones[zone_str][NewId()] = T{
            text  = ('%d. %s\n(%s)'):fmt(i, label_str, name_str):sub(1, max_text_int),
            mx    = mark.mx, my = mark.my, floor = mark.floor,
            shown = true, size = 0,
            color = rec_cfg.mark_color,
            group = group_str,
            mark  = true,
            char  = config_hash.new_char or nil,
        };
    end
    Save();
    Log(('Saved "%s": %d path dots, %d mark%s in %s.'):fmt(name_str, #rec_hash.dots_arr, #rec_hash.marks_arr,
        #rec_hash.marks_arr == 1 and '' or 's', GetZoneName(zone_str)));
    if (keep_bool) then
        state_hash.rec_hash = rec_cfg.NewRecording(GetZone() or zone_str, rec_hash);
        state_hash.rec_hash.open_arr[1] = rec_hash.open_arr[1];
    else
        state_hash.rec_hash = nil;
        -- Show it, without picking it (that would draw a line to it).
        OpenViewer(zone_str, start_hash.floor);
        state_hash.center_spot_hash = { zone_str = zone_str, pic = start_hash.floor, mx = start_hash.mx, my = start_hash.my };
    end
end

-- Marks what you are targeting (an NPC, door, ???), or your own spot when nothing is targeted.
local function RecMark(label_str)
    local rec_hash = state_hash.rec_hash;
    if (rec_hash == nil) then return; end
    local zone_str = GetZone();
    if (zone_str == nil or zone_str ~= rec_hash.zone_str) then
        Log('Nothing marked: the recording is in ' .. GetZoneName(rec_hash.zone_str) .. '. Resume it to go on in this zone.');
        return;
    end
    local name_str, x_num, y_num, z_num = nil, nil, nil, nil;
    pcall(function ()
        local index_int = AshitaCore:GetMemoryManager():GetTarget():GetTargetIndex(0);
        if (index_int ~= nil and index_int > 0) then
            local entity = AshitaCore:GetMemoryManager():GetEntity();
            local tx, ty = entity:GetLocalPositionX(index_int), entity:GetLocalPositionY(index_int);
            if (tx ~= 0 or ty ~= 0) then
                name_str = entity:GetName(index_int);
                x_num, y_num, z_num = tx, ty, entity:GetLocalPositionZ(index_int);
            end
        end
    end);
    local pic_int, mx_num, my_num = nil, nil, nil;
    if (x_num ~= nil) then pic_int, mx_num, my_num = GetSpotFor('rec_mark', zone_str, x_num, y_num, z_num); end
    if (pic_int == nil) then
        name_str = nil;
        pic_int, mx_num, my_num = GetMySpot(zone_str);
    end
    if (pic_int == nil) then
        Log('Your spot on this zone\'s map is unknown, so nothing was marked.');
        return;
    end
    if (label_str == nil or label_str == '') then
        label_str = (name_str ~= nil and name_str ~= '') and ('Talk to / use ' .. name_str) or '';
    end
    table.insert(rec_hash.marks_arr, { mx = mx_num, my = my_num, floor = pic_int, label_arr = { label_str } });
    Log(('Mark %d: %s'):fmt(#rec_hash.marks_arr, label_str ~= '' and label_str or 'your spot (type what to do there in the Record window)'));
end

-- Every frame: drop a dot every 2 seconds if you moved. Changing zones saves this
-- zone's part and keeps recording in the new zone.
local function RecTick()
    local rec_hash = state_hash.rec_hash;
    if (rec_hash == nil or rec_hash.paused_bool) then return; end
    local now_num = os.clock();
    if (now_num - rec_hash.last_at < rec_cfg.every_secs) then return; end
    rec_hash.last_at = now_num;
    local zone_str = GetZone();
    if (zone_str == nil) then return; end      -- zoning
    if (zone_str ~= rec_hash.zone_str) then
        if (#rec_hash.dots_arr > 0 or #rec_hash.marks_arr > 0) then
            RecSave(true);
        else
            rec_hash.zone_str = zone_str;
        end
        rec_hash = state_hash.rec_hash;
        if (rec_hash == nil) then return; end
        rec_hash.zone_str = zone_str;
    end
    if (#rec_hash.dots_arr >= rec_cfg.max_dots_int) then return; end
    local me_hash = GetPeople(zone_str, true)[1];
    if (me_hash == nil or me_hash.kind ~= 'me') then return; end
    local last_hash = rec_hash.dots_arr[#rec_hash.dots_arr];
    if (last_hash ~= nil) then
        local dx, dy = me_hash.x - last_hash.x, me_hash.y - last_hash.y;
        if (dx * dx + dy * dy < rec_cfg.min_move_num * rec_cfg.min_move_num) then return; end   -- standing still
    end
    local pic_int, mx_num, my_num = GetMySpot(zone_str);
    if (pic_int == nil) then return; end
    table.insert(rec_hash.dots_arr, { mx = mx_num, my = my_num, floor = pic_int, x = me_hash.x, y = me_hash.y });
end

-- A trail of dots joined by thin lines; pieces on another floor are left out.
function rec_cfg.DrawTrail(draw_list, pts_arr, floor_int, files_int, origin_x, origin_y, side_num, color_arr)
    local color_int = ToColor(color_arr);
    local edge_int  = ToColor({ 0, 0, 0, 0.8 });
    local prev_x, prev_y = nil, nil;
    for _, pt in ipairs(pts_arr) do
        local mx_num, my_num, pic_int = pt.mx or pt[1], pt.my or pt[2], pt.floor or pt[3] or 1;
        if (files_int <= 1 or pic_int == floor_int) then
            local cx, cy = origin_x + mx_num * side_num, origin_y + my_num * side_num;
            if (prev_x ~= nil) then draw_list:AddLine({ prev_x, prev_y }, { cx, cy }, color_int, 1.5); end
            draw_list:AddCircleFilled({ cx, cy }, 3, edge_int, 8);
            draw_list:AddCircleFilled({ cx, cy }, 2, color_int, 8);
            prev_x, prev_y = cx, cy;
        else
            prev_x, prev_y = nil, nil;
        end
    end
end

-- Saved paths, and the recording in progress (its marks numbered, with a pulsing ring).
local function DrawPaths(zone_str, floor_int, files_int, origin_x, origin_y, side_num)
    local draw_list = imgui.GetWindowDrawList();
    if (draw_list == nil) then return; end
    for _, note_hash in pairs(GetNotes(zone_str)) do
        if (type(note_hash.path) == 'table' and pos_hash.KindShown('trails', zone_str) and not (note_hash.pending and not note_hash.guess)) then
            rec_cfg.DrawTrail(draw_list, note_hash.path, floor_int, files_int, origin_x, origin_y, side_num, dot_color_hash[note_hash.color or ''] or pin_color_arr);
        end
    end
    local rec_hash = state_hash.rec_hash;
    if (rec_hash == nil or rec_hash.zone_str ~= zone_str) then return; end
    rec_cfg.DrawTrail(draw_list, rec_hash.dots_arr, floor_int, files_int, origin_x, origin_y, side_num, dot_color_hash[rec_hash.color_str] or pin_color_arr);
    local edge_int  = ToColor({ 0, 0, 0, 1 });
    local white_int = ToColor({ 1, 1, 1, 1 });
    local mark_int  = ToColor(dot_color_hash[rec_cfg.mark_color]);
    local pulse_num = 0.5 + 0.5 * math.sin(os.clock() * 5);
    for i, mark in ipairs(rec_hash.marks_arr) do
        if (files_int <= 1 or mark.floor == floor_int) then
            local cx, cy = origin_x + mark.mx * side_num, origin_y + mark.my * side_num;
            draw_list:AddCircleFilled({ cx, cy }, 6, mark_int, 16);
            draw_list:AddCircle({ cx, cy }, 6, edge_int, 16, 2);
            draw_list:AddCircle({ cx, cy }, 9 + pulse_num * 2, white_int, 16, 1.5);
            draw_list:AddText({ cx + 11, cy - 7 }, edge_int, tostring(i));
            draw_list:AddText({ cx + 10, cy - 8 }, white_int, tostring(i));
        end
    end
end

function rec_cfg.DrawRecorderBody(rec_hash, actions_hash)
    if (rec_hash.paused_bool) then
        imgui.TextColored({ 0.9, 0.8, 0.3, 1.0 }, 'PAUSED');
    else
        imgui.TextColored({ 1.0, 0.35, 0.35, 1.0 }, 'REC');
    end
    imgui.SameLine();
    imgui.TextUnformatted(('%s   %d dots, %d marks%s'):fmt(GetZoneName(rec_hash.zone_str), #rec_hash.dots_arr, #rec_hash.marks_arr,
        rec_hash.part_int > 1 and ('   (part ' .. rec_hash.part_int .. ')') or ''));
    imgui.TextDisabled('A dot drops every 2 seconds while you walk; none while you stand still.');

    if (imgui.Button(rec_hash.paused_bool and 'Resume##mapnotes_rec_pause' or 'Pause##mapnotes_rec_pause')) then
        rec_hash.paused_bool = not rec_hash.paused_bool;
    end
    imgui.SameLine();
    if (imgui.Button('Mark target##mapnotes_rec_mark')) then actions_hash.mark = true; end
    if (imgui.IsItemHovered()) then
        imgui.SetTooltip('Target the NPC, door or ??? to interact with, then press this.\nIt drops a yellow numbered pin on it. With nothing targeted it marks your spot.\n(/mn rec mark [what to do])');
    end
    imgui.SameLine();
    if (imgui.Button('Show map##mapnotes_rec_map')) then OpenViewer(rec_hash.zone_str); end

    imgui.TextUnformatted('Path color:');
    imgui.SameLine();
    if (DrawColorPicker('mapnotes_rec_color', rec_hash.color_str, false)) then
        rec_hash.color_str = state_hash.picked_color_str or rec_hash.color_str;
    end
    imgui.TextUnformatted('Name:');
    imgui.SameLine();
    imgui.PushItemWidth(300);
    imgui.InputText('##mapnotes_rec_name', rec_hash.name_arr, 128);
    imgui.PopItemWidth();
    imgui.TextUnformatted('Details:');
    imgui.InputTextMultiline('##mapnotes_rec_details', rec_hash.details_arr, max_text_int, { 380, 60 });

    imgui.Separator();
    if (#rec_hash.marks_arr == 0) then
        imgui.TextDisabled('No marks yet. Target an NPC or door and press Mark target.');
    else
        imgui.TextUnformatted('Marks (edit what to do at each):');
        for i, mark in ipairs(rec_hash.marks_arr) do
            local id_str = 'mapnotes_rec_mark' .. i;
            imgui.TextColored(dot_color_hash[rec_cfg.mark_color], ('%d.'):fmt(i));
            imgui.SameLine();
            imgui.PushItemWidth(260);
            imgui.InputText('##' .. id_str .. '_label', mark.label_arr, 96);
            imgui.PopItemWidth();
            imgui.SameLine();
            if (imgui.SmallButton('Remove##' .. id_str)) then actions_hash.remove_mark = i; end
        end
    end

    imgui.Separator();
    if (imgui.Button('Save note##mapnotes_rec_save')) then actions_hash.save = true; end
    if (imgui.IsItemHovered()) then imgui.SetTooltip('Done: saves the path and marks as a note on the map\nand stops recording (/mn rec save).'); end
    imgui.SameLine();
    if (imgui.Button('Undo last mark##mapnotes_rec_undo')) then actions_hash.remove_mark = #rec_hash.marks_arr; end
    imgui.SameLine();
    if (imgui.Button('Cancel##mapnotes_rec_cancel')) then actions_hash.cancel = true; end
    if (imgui.IsItemHovered()) then imgui.SetTooltip('Stop recording and throw it away.'); end
end

local function DrawRecorder()
    local rec_hash = state_hash.rec_hash;
    if (rec_hash == nil or not rec_hash.open_arr[1]) then return; end
    local actions_hash = { };

    KeepOnTop();
    BeforeWindow('rec');
    if (imgui.Begin('Record Path##mapnotes_rec', rec_hash.open_arr, panel_flags_int)) then
        KeepOnScreen('rec');
        -- An error here must not skip imgui.End(), which would take the game down.
        local ok_bool, err_str = pcall(rec_cfg.DrawRecorderBody, rec_hash, actions_hash);
        if (not ok_bool and not state_hash.rec_err_bool) then
            state_hash.rec_err_bool = true;
            Log('Record window error: ' .. tostring(err_str));
        end
    end
    imgui.End();

    if (not rec_hash.open_arr[1]) then
        Log('Still recording. /mn rec opens the window again, /mn rec save saves, /mn rec cancel stops.');
    end
    if (actions_hash.remove_mark ~= nil and actions_hash.remove_mark > 0) then table.remove(rec_hash.marks_arr, actions_hash.remove_mark); end
    if (actions_hash.mark) then RecMark(); end
    if (actions_hash.save) then RecSave(); elseif (actions_hash.cancel) then RecCancel(); end
end

local function DrawEditor()
    local edit_hash = state_hash.edit_hash;
    if (edit_hash == nil) then return; end
    local note_hash = GetNotes(edit_hash.zone_str)[edit_hash.id_str];
    if (note_hash == nil) then
        state_hash.edit_hash = nil;
        return;
    end

    local open_bool   = { true };
    local done_bool   = false;
    local delete_bool = false;
    local delete_path_bool = false;
    local show_bool   = false;

    KeepOnTop();
    BeforeWindow('edit');
    if (imgui.Begin('Edit Note##mapnotes_edit', open_bool, panel_flags_int)) then
        KeepOnScreen('edit');
        imgui.TextUnformatted(GetZoneName(edit_hash.zone_str));

        if (imgui.InputTextMultiline('##text', edit_hash.buffer, max_text_int, { 320, 100 })) then
            note_hash.text = edit_hash.buffer[1];
            state_hash.dirty_bool = true;
        end

        local shown_arr = { note_hash.shown == true };
        if (imgui.Checkbox('Show this note on the map', shown_arr)) then
            note_hash.shown = shown_arr[1];
            state_hash.dirty_bool = true;
        end

        -- Shared with all your characters, or kept for this one only.
        local char_arr = { note_hash.char == true };
        if (imgui.Checkbox('Only this character', char_arr)) then
            state_hash.share.SetCharOnly(edit_hash.zone_str, edit_hash.id_str, char_arr[1]);
            state_hash.dirty_bool = true;
        end
        if (imgui.IsItemHovered()) then
            imgui.SetTooltip('Off: every character you play sees this note.\nOn: only the character you are on now sees it.'
                .. (note_hash.group ~= nil and '\nApplies to the whole recorded path.' or ''));
        end

        -- Zones with several maps: pick which one the pin is on.
        local floors_int = #FindMapFiles(edit_hash.zone_str);
        if (floors_int > 1) then
            local floor_arr = { Clamp(note_hash.floor or 1, 1, floors_int) };
            if (imgui.SliderInt('Map', floor_arr, 1, floors_int)) then
                note_hash.floor = floor_arr[1];
                state_hash.dirty_bool = true;
            end
        end

        -- Your own notes: pick a pin color (Default = red when hidden, blue when shown).
        if (note_hash.guide == nil) then
            imgui.TextUnformatted('Pin color:');
            imgui.SameLine();
            if (DrawColorPicker('mapnotes_edit_color', note_hash.color, true)) then
                note_hash.color = state_hash.picked_color_str;
                state_hash.dirty_bool = true;
            end
        end

        local own_size_bool = { note_hash.size > 0 };
        if (imgui.Checkbox('Custom size for this note', own_size_bool)) then
            note_hash.size = own_size_bool[1] and config_hash.font_size or 0;
            state_hash.dirty_bool = true;
        end
        if (note_hash.size > 0) then
            local size_arr = { note_hash.size };
            if (imgui.SliderInt('Size', size_arr, min_size_int, max_size_int)) then
                note_hash.size = Clamp(size_arr[1], min_size_int, max_size_int);
                state_hash.dirty_bool = true;
            end
        end

        done_bool = imgui.Button('Done');
        imgui.SameLine();
        show_bool = imgui.Button('Find on map');
        imgui.SameLine();
        delete_bool = imgui.Button('Delete note');
        -- A recorded path: delete it all (start pin, dots and marks), after a second click.
        if (pos_hash.NoteKind(note_hash) == 'paths') then
            imgui.SameLine();
            if (edit_hash.path_confirm_bool) then
                if (imgui.Button('Sure? Delete path##mapnotes_edit_delpath')) then delete_path_bool = true; end
                if (imgui.IsItemHovered()) then imgui.SetTooltip('Click again to delete this whole recorded path.'); end
            elseif (imgui.Button('Delete whole path##mapnotes_edit_delpath')) then
                edit_hash.path_confirm_bool = true;
            end
            if (not edit_hash.path_confirm_bool and imgui.IsItemHovered()) then
                imgui.SetTooltip('Delete this recorded path: its start pin, its dots and all its marks.');
            end
        end
    end
    imgui.End();

    if (show_bool) then ShowZoneMap(edit_hash.zone_str, edit_hash.id_str); end
    if (delete_path_bool) then
        pos_hash.DeletePath(edit_hash.zone_str, edit_hash.id_str);
    elseif (delete_bool) then
        DeleteNote(edit_hash.zone_str, edit_hash.id_str);
    elseif (done_bool or not open_bool[1]) then
        state_hash.edit_hash = nil;
        Save();
    end
end

-- A round pin. Returns true when it is clicked (released over it).
local function DrawPin(id_str, note_hash, x_num, y_num, lit_bool)
    local half_num = pin_size_int / 2;
    -- Your notes: red or blue. EXP camps: green. Coffer spots: orange.
    -- Wiki pins keep their color; a white ring means the note is open.
    -- Your notes can have a color of their own (picked in the recorder or the editor).
    local guide_color_arr = guide_color_hash[note_hash.guide or ''] or dot_color_hash[note_hash.color or ''];
    local color_arr;
    if (lit_bool) then
        color_arr = pin_lit_arr;
    elseif (guide_color_arr ~= nil) then
        color_arr = guide_color_arr;
    else
        color_arr = note_hash.shown and pin_shown_arr or pin_color_arr;
    end
    local ring_bool = guide_color_arr ~= nil and note_hash.shown;

    imgui.SetCursorScreenPos({ x_num - half_num, y_num - half_num });
    imgui.PushStyleColor(ImGuiCol_Button, color_arr);
    imgui.PushStyleColor(ImGuiCol_ButtonHovered, pin_lit_arr);
    imgui.PushStyleColor(ImGuiCol_ButtonActive, pin_lit_arr);
    imgui.PushStyleColor(ImGuiCol_Border, { 1, 1, 1, 1 });
    imgui.PushStyleVar(ImGuiStyleVar_FrameRounding, half_num);
    imgui.PushStyleVar(ImGuiStyleVar_FrameBorderSize, ring_bool and 2 or 0);
    local clicked_bool = imgui.Button('##mapnotes_pin_' .. id_str, { pin_size_int, pin_size_int });
    imgui.PopStyleVar(2);
    imgui.PopStyleColor(4);
    return clicked_bool;
end

-- The note's text next to its pin. Returns true when clicked.
local function DrawBubble(id_str, note_hash, x_num, y_num, lit_bool)
    local text_str = note_hash.text ~= '' and note_hash.text or '(empty)';
    imgui.SetCursorScreenPos({ x_num + pin_size_int / 2 + 3, y_num - pin_size_int / 2 });
    imgui.PushStyleColor(ImGuiCol_Button, lit_bool and { 0.55, 0.42, 0.05, 0.95 } or bubble_bg_arr);
    imgui.PushStyleColor(ImGuiCol_ButtonHovered, { 0.25, 0.25, 0.25, 0.95 });
    imgui.PushStyleColor(ImGuiCol_ButtonActive, { 0.25, 0.25, 0.25, 0.95 });
    local pushed_bool  = PushTextSize(note_hash.size > 0 and note_hash.size or config_hash.font_size);
    local clicked_bool = imgui.Button(text_str .. '##mapnotes_bubble_' .. id_str);
    PopTextSize(pushed_bool);
    imgui.PopStyleColor(3);
    if (imgui.IsItemHovered()) then imgui.SetTooltip('Click to edit'); end
    return clicked_bool;
end

-- Zone dropdown in the map window: every zone with a map or notes, with a search box.
-- Returns the zone picked this frame, or nil.
local function DrawViewerZonePicker(zone_str)
    local picked_str = nil;
    imgui.PushItemWidth(230);
    if (ComboOpened(imgui.BeginCombo('##mapnotes_viewer_zone', GetZoneName(zone_str)))) then
        imgui.InputText('Search##mapnotes_zone_filter', state_hash.zone_filter_arr, 64);
        local filter_str = (state_hash.zone_filter_arr[1] or ''):lower();

        -- Zones with a map picture, plus any zone that has notes, plus where you are.
        local current_str = GetZone();
        local seen_hash, list_arr = { }, { };
        local function Offer(z_str)
            if (z_str == nil or seen_hash[z_str]) then return; end
            seen_hash[z_str] = true;
            table.insert(list_arr, { zone_str = z_str, name_str = GetZoneName(z_str) });
        end
        Offer(current_str);
        for _, z_str in ipairs(GetMapZones()) do Offer(z_str); end
        for z_str, notes_hash in pairs(state_hash.zones) do
            if (next(notes_hash) ~= nil) then Offer(z_str); end
        end
        table.sort(list_arr, function (a, b)
            if (a.zone_str == current_str) then return b.zone_str ~= current_str; end
            if (b.zone_str == current_str) then return false; end
            if (a.name_str == b.name_str) then return tonumber(a.zone_str) < tonumber(b.zone_str); end
            return a.name_str < b.name_str;
        end);

        for _, item_hash in ipairs(list_arr) do
            if (filter_str == '' or item_hash.name_str:lower():find(filter_str, 1, true) ~= nil) then
                local count_int = #GetSortedIds(GetNotes(item_hash.zone_str));
                local label_str = item_hash.name_str;
                if (count_int > 0) then label_str = ('%s (%d)'):fmt(label_str, count_int); end
                if (item_hash.zone_str == current_str) then label_str = label_str .. ' - you are here'; end
                if (imgui.Selectable(label_str .. '##mapnotes_vz_' .. item_hash.zone_str, item_hash.zone_str == zone_str)) then
                    picked_str = item_hash.zone_str;
                end
            end
        end
        imgui.EndCombo();
    end
    imgui.PopItemWidth();
    return picked_str;
end

-- Notes dropdown in the map window. Returns the note picked this frame, or nil.
local function DrawViewerNotePicker(zone_str, floors_int)
    local notes_hash = GetNotes(zone_str);
    local ids_arr = GetSortedIds(notes_hash);
    if (#ids_arr == 0) then return nil; end

    local picked_str = nil;
    imgui.PushItemWidth(230);
    if (ComboOpened(imgui.BeginCombo('##mapnotes_viewer_notes', ('Notes (%d)'):fmt(#ids_arr)))) then
        for _, id_str in ipairs(ids_arr) do
            local note_hash = notes_hash[id_str];
            local text_str = (note_hash.text:gsub('%s+', ' '):sub(1, 40));
            if (text_str == '') then text_str = '(empty)'; end
            if (pos_hash.NoteHidden(note_hash, zone_str)) then
                goto continue;
            end
            if (floors_int > 1) then text_str = ('%s  [map %d]'):fmt(text_str, note_hash.floor or 1); end
            if (imgui.Selectable(text_str .. '##mapnotes_vn_' .. id_str, IsHighlighted(zone_str, id_str))) then
                picked_str = id_str;
            end
            ::continue::
        end
        imgui.EndCombo();
    end
    imgui.PopItemWidth();
    return picked_str;
end

---------------------------------------------------------------------------
-- NM timers: time of death (ToD) for notorious monsters and their placeholders (PH)
---------------------------------------------------------------------------
-- nmdata.lua lists the NMs (HorizonXI wiki + LandSandBoat ids). Kills are seen two ways:
-- the defeat message (packet 0x029) and NMs/PHs near you going from alive to dead.
-- Times are kept for every character in config\addons\mapnotes\nm_times.lua.
local nm_defeat_msgs = { [6] = true, [20] = true, [97] = true, [113] = true, [406] = true, [605] = true, [646] = true };
local nm_hash = {
    data_arr  = nil,    -- entries from nmdata.lua
    by_id     = { },    -- server id -> { entry, role = 'nm' | 'ph' }
    by_name   = { },    -- zone_int .. ':' .. lower name -> { entry, role }
    by_zone   = { },    -- zone_int -> { entry, ... }
    times     = nil,    -- name -> { tod, src, zone, up, ph = { [id] = time }, phup = { [id] = time }, watch, alerted }
    changed   = { },    -- name -> true: changed here since the times were last written
    ph_alerted = { },   -- 'name:id' -> the PH's time of death its repop alert was printed for
    seen      = { },    -- server id -> { alive, at } for entities near you
    last_scan = 0,
    last_tick = 0,
    recent    = { },    -- server id -> os.time() of the last death recorded (no double counting)
    open_bool = { false },
    filter_arr = { '' },
    show_str  = 'zone', -- zone | tracked | all
    tod_edit  = nil,    -- { name, minutes = { n } } for the Set ToD popup
};

local function NmTimesPath()
    return AshitaCore:GetInstallPath() .. '\\config\\addons\\mapnotes\\nm_times.lua';
end

local function NmLoadData()
    if (nm_hash.data_arr ~= nil) then return nm_hash.data_arr; end
    nm_hash.data_arr = { };
    local ok_bool, result = pcall(dofile, addon.path .. 'nmdata.lua');
    if (not ok_bool or type(result) ~= 'table') then
        Log('nmdata.lua is missing or broken, so NM timers have no NM list.');
        return nm_hash.data_arr;
    end
    nm_hash.data_arr = result;
    for _, entry in ipairs(result) do
        for _, id_int in ipairs(entry.ids or { }) do nm_hash.by_id[id_int] = { entry = entry, role = 'nm' }; end
        for _, id_int in ipairs(entry.ph or { }) do nm_hash.by_id[id_int] = nm_hash.by_id[id_int] or { entry = entry, role = 'ph' }; end
        for _, zone_int in ipairs(entry.zones or { }) do
            nm_hash.by_zone[zone_int] = nm_hash.by_zone[zone_int] or { };
            table.insert(nm_hash.by_zone[zone_int], entry);
            nm_hash.by_name[zone_int .. ':' .. entry.name:lower()] = { entry = entry, role = 'nm' };
            -- A PH known only by its name (no ids) is matched by name in that zone.
            if (entry.phname ~= nil and (entry.ph == nil or #entry.ph == 0) and entry.phbyname) then
                nm_hash.by_name[zone_int .. ':' .. entry.phname:lower()] = nm_hash.by_name[zone_int .. ':' .. entry.phname:lower()] or { entry = entry, role = 'ph' };
            end
        end
    end
    return result;
end

local function NmLoadTimes()
    if (nm_hash.times ~= nil) then return nm_hash.times; end
    nm_hash.times = { };
    local ok_bool, result = pcall(dofile, NmTimesPath());
    if (ok_bool and type(result) == 'table') then nm_hash.times = result; end
    return nm_hash.times;
end

-- Another game window (another character) may have written newer times: take them, except for
-- the NMs that changed here.
function nm_hash.MergeTimes()
    local times = NmLoadTimes();
    local ok_bool, disk_hash = pcall(dofile, NmTimesPath());
    if (not ok_bool or type(disk_hash) ~= 'table') then return; end
    for name_str in pairs(times) do
        if (disk_hash[name_str] == nil and not nm_hash.changed[name_str]) then times[name_str] = nil; end
    end
    for name_str, rec in pairs(disk_hash) do
        if (not nm_hash.changed[name_str]) then times[name_str] = rec; end
    end
end

local function NmSaveTimes()
    nm_hash.MergeTimes();
    local times = NmLoadTimes();
    local lines_arr = { '-- mapnotes NM timers (times are seconds since 1970, your PC clock)', 'return {' };
    local names_arr = { };
    for name_str in pairs(times) do table.insert(names_arr, name_str); end
    table.sort(names_arr);
    for _, name_str in ipairs(names_arr) do
        local rec = times[name_str];
        local parts_arr = { };
        for _, key_str in ipairs({ 'tod', 'zone', 'up', 'alerted' }) do
            if (type(rec[key_str]) == 'number') then table.insert(parts_arr, ('%s = %d'):fmt(key_str, rec[key_str])); end
        end
        if (rec.src ~= nil) then table.insert(parts_arr, ('src = %q'):fmt(tostring(rec.src))); end
        if (rec.watch) then table.insert(parts_arr, 'watch = true'); end
        for _, key_str in ipairs({ 'ph', 'phup' }) do
            if (type(rec[key_str]) == 'table' and next(rec[key_str]) ~= nil) then
                local ph_arr = { };
                for id_int, at_int in pairs(rec[key_str]) do table.insert(ph_arr, ('[%d] = %d'):fmt(id_int, at_int)); end
                table.sort(ph_arr);
                table.insert(parts_arr, key_str .. ' = { ' .. table.concat(ph_arr, ', ') .. ' }');
            end
        end
        table.insert(lines_arr, ('    [%q] = { %s },'):fmt(name_str, table.concat(parts_arr, ', ')));
    end
    table.insert(lines_arr, '};');
    pcall(function ()
        local file = io.open(NmTimesPath(), 'w');
        if (file == nil) then
            pcall(ashita.fs.create_directory, AshitaCore:GetInstallPath() .. '\\config\\addons\\mapnotes');
            file = io.open(NmTimesPath(), 'w');
        end
        if (file ~= nil) then
            file:write(table.concat(lines_arr, '\n'), '\n');
            file:close();
            nm_hash.changed = { };
        end
    end);
end

local function NmRecord(name_str)
    local times = NmLoadTimes();
    times[name_str] = times[name_str] or { };
    nm_hash.changed[name_str] = true;
    return times[name_str];
end

-- ph[0] is a repop whose placeholder isn't known (the NM died, or the ToD was set by hand).
-- Once it's due, seeing a placeholder pop or die settles it; it would stay "due" forever otherwise.
function nm_hash.SettlePh(entry, rec)
    local at_int = rec.ph ~= nil and rec.ph[0] or nil;
    if (at_int ~= nil and (entry.phr == nil or os.time() >= at_int + entry.phr - 30)) then rec.ph[0] = nil; end
end

-- "1h05m", "12m30s", "45s"
local function NmDuration(secs_num)
    secs_num = math.max(0, math.floor(secs_num + 0.5));
    if (secs_num >= 86400) then return ('%dd%02dh'):fmt(math.floor(secs_num / 86400), math.floor(secs_num % 86400 / 3600)); end
    if (secs_num >= 3600) then return ('%dh%02dm'):fmt(math.floor(secs_num / 3600), math.floor(secs_num % 3600 / 60)); end
    if (secs_num >= 60) then return ('%dm%02ds'):fmt(math.floor(secs_num / 60), secs_num % 60); end
    return ('%ds'):fmt(secs_num);
end

local function NmWindowText(entry)
    if (entry.min == nil) then return 'unknown'; end
    if (entry.kind == 'lottery') then return ('can pop again %s after death'):fmt(NmDuration(entry.min)); end
    if (entry.max == nil or entry.max == entry.min) then return ('%s after death'):fmt(NmDuration(entry.min)); end
    return ('%s to %s after death'):fmt(NmDuration(entry.min), NmDuration(entry.max));
end

-- A kill. role 'nm' sets the NM's ToD, 'ph' the placeholder's.
local function NmDied(entry, role_str, id_int, zone_int, src_str)
    local now_int = os.time();
    if (id_int ~= nil) then
        if (now_int - (nm_hash.recent[id_int] or 0) < 30) then return; end
        nm_hash.recent[id_int] = now_int;
    end
    local rec = NmRecord(entry.name);
    if (role_str == 'nm') then
        rec.tod, rec.src, rec.zone, rec.up, rec.alerted, rec.ph, rec.phup = now_int, src_str or 'kill', zone_int, nil, nil, { }, { };
        -- A lottery NM takes its placeholder's spot, so the next PH is due one PH respawn after it dies.
        if (entry.kind == 'lottery' and entry.phr ~= nil) then rec.ph[0] = now_int; end
        local next_str = '';
        if (entry.min ~= nil) then
            next_str = (entry.kind == 'lottery') and ('  Can pop again from %s (%s).'):fmt(os.date('%H:%M:%S', now_int + entry.min), NmDuration(entry.min))
                or ('  Window opens %s%s.'):fmt(os.date('%H:%M:%S', now_int + entry.min),
                    (entry.max ~= nil and entry.max ~= entry.min) and (', ends ' .. os.date('%H:%M:%S', now_int + entry.max)) or '');
        end
        if (config_hash.nm_alerts) then Log(('%s ToD %s.%s'):fmt(entry.name, os.date('%H:%M:%S', now_int), next_str)); end
    else
        rec.ph = rec.ph or { };
        rec.phup = rec.phup or { };
        local key_int = id_int or 0;
        nm_hash.SettlePh(entry, rec);
        rec.ph[key_int] = now_int;
        rec.phup[key_int] = nil;
        if (config_hash.nm_alerts and rec.watch and entry.phr ~= nil) then
            Log(('%s placeholder killed. Next pop chance at %s (%s).'):fmt(entry.name, os.date('%H:%M:%S', now_int + entry.phr), NmDuration(entry.phr)));
        end
    end
    NmSaveTimes();
end

local function NmLookup(id_int, name_str, zone_int)
    NmLoadData();
    local hit = id_int and nm_hash.by_id[id_int] or nil;
    if (hit ~= nil) then return hit; end
    if (name_str == nil or zone_int == nil) then return nil; end
    -- Not a known id: try the name, unless normal mobs share the NM's name.
    -- (An NM whose server id is not the one we know, e.g. ids shifted, is still found by name.)
    hit = nm_hash.by_name[zone_int .. ':' .. name_str:lower()];
    if (hit ~= nil and not hit.entry.samename) then return hit; end
    return nil;
end

-- Defeat message: 0x04 actor id, 0x08 target id, 0x16 target index, 0x18 message id.
local function NmOnPacket(e)
    if (e.size < 0x1A) then return; end
    local ptr = ffi.cast('const uint8_t*', e.data);
    local msg_int = ffi.cast('const uint16_t*', ptr + 0x18)[0];
    if (not nm_defeat_msgs[msg_int]) then return; end
    local id_int = tonumber(ffi.cast('const uint32_t*', ptr + 0x08)[0]);
    local zone_str = GetZone();
    if (zone_str == nil) then return; end
    local zone_int = tonumber(zone_str);
    local name_str = nil;
    pcall(function ()
        local index_int = ffi.cast('const uint16_t*', ptr + 0x16)[0];
        name_str = AshitaCore:GetMemoryManager():GetEntity():GetName(index_int);
    end);
    local hit = NmLookup(id_int, name_str, zone_int);
    if (hit ~= nil) then NmDied(hit.entry, hit.role, id_int, zone_int, 'kill'); end
end

-- Every second: NMs and PHs loaded near you. Alive -> dead is a kill; dead/absent -> alive is a pop.
local function NmScan()
    local now_num = os.clock();
    if (now_num - nm_hash.last_scan < 1) then return; end
    nm_hash.last_scan = now_num;
    if (now_num - (nm_hash.last_merge or 0) >= 5) then
        nm_hash.last_merge = now_num;
        nm_hash.MergeTimes();
    end
    local zone_str = GetZone();
    if (zone_str == nil) then nm_hash.seen = { }; return; end
    local zone_int = tonumber(zone_str);
    if (nm_hash.seen_zone ~= zone_int) then nm_hash.seen = { }; nm_hash.name_idx = { }; nm_hash.seen_zone = zone_int; end
    NmLoadData();
    local entries_arr = nm_hash.by_zone[zone_int];
    if (entries_arr == nil) then return; end

    local ok_bool, err = pcall(function ()
        local entity = AshitaCore:GetMemoryManager():GetEntity();
        local function Check(index_int, hit, id_int)
            local loaded_bool = bit.band(entity:GetRenderFlags0(index_int) or 0, 0x200) ~= 0;
            local hpp_int = entity:GetHPPercent(index_int) or 0;
            local status_int = entity:GetStatus(index_int) or 0;
            local alive_bool = loaded_bool and hpp_int > 0 and status_int ~= 2 and status_int ~= 3;
            local dead_bool = loaded_bool and (hpp_int == 0 or status_int == 2 or status_int == 3);
            local was = nm_hash.seen[id_int];
            if (alive_bool and (was == nil or not was.alive)) then
                local rec = NmRecord(hit.entry.name);
                if (hit.role == 'nm') then
                    local first_bool = (rec.up == nil or rec.up < (rec.tod or 0));
                    rec.up = os.time();
                    if (first_bool and config_hash.nm_alerts) then Log(('%s is up! (%s)'):fmt(hit.entry.name, GetZoneName(zone_str))); end
                else
                    rec.phup = rec.phup or { };
                    rec.phup[id_int] = os.time();
                    nm_hash.SettlePh(hit.entry, rec);
                end
                NmSaveTimes();
            elseif (dead_bool and was ~= nil and was.alive) then
                NmDied(hit.entry, hit.role, id_int, zone_int, 'kill');
            end
            if (loaded_bool) then nm_hash.seen[id_int] = { alive = alive_bool, at = now_num }; end
        end

        for _, entry in ipairs(entries_arr) do
            for _, role_str in ipairs({ 'nm', 'ph' }) do
                for _, id_int in ipairs((role_str == 'nm' and entry.ids or entry.ph) or { }) do
                    if (bit.band(bit.rshift(id_int, 12), 0xFFF) == zone_int) then
                        local index_int = bit.band(id_int, 0xFFF);
                        if (entity:GetServerId(index_int) == id_int) then
                            Check(index_int, { entry = entry, role = role_str }, id_int);
                        end
                    end
                end
            end
        end
        -- Anything with an unknown id (NMs with no ids in nmdata.lua, or ids that differ on
        -- this server, and PHs known only by name) is matched by name, every 3 seconds.
        if (now_num - (nm_hash.last_name_scan or 0) >= 3) then
            nm_hash.last_name_scan = now_num;
            nm_hash.name_idx = { };
            for index_int = 1, 1023 do
                local name_str = entity:GetName(index_int);
                if (name_str ~= nil and name_str ~= '') then
                    local hit = nm_hash.by_name[zone_int .. ':' .. name_str:lower()];
                    local id_int = entity:GetServerId(index_int);
                    if (hit ~= nil and not hit.entry.samename and nm_hash.by_id[id_int] == nil) then
                        nm_hash.name_idx[index_int] = { hit = hit, id = id_int };
                    end
                end
            end
        end
        -- Those found are then checked every second like the others.
        for index_int, found in pairs(nm_hash.name_idx or { }) do
            if (entity:GetServerId(index_int) == found.id) then Check(index_int, found.hit, found.id); end
        end
    end);
    if (not ok_bool and not nm_hash.scan_err) then nm_hash.scan_err = true; Log('NM timers scan error: ' .. tostring(err)); end
end

-- Status of one NM: text, color, seconds until the next thing (or nil), and the PH line.
local nm_green_arr  = { 0.35, 0.95, 0.35, 1.0 };
local nm_orange_arr = { 1.00, 0.70, 0.20, 1.0 };
local nm_yellow_arr = { 1.00, 0.95, 0.30, 1.0 };
local nm_grey_arr   = { 0.65, 0.65, 0.65, 1.0 };
local nm_red_arr    = { 1.00, 0.35, 0.35, 1.0 };

local function NmStatus(entry, now_int)
    local rec = NmLoadTimes()[entry.name] or { };
    local status_str, color_arr, due_num = 'no ToD yet', nm_grey_arr, nil;
    if (rec.up ~= nil and rec.up >= (rec.tod or 0) and now_int - rec.up < 4 * 3600) then
        status_str, color_arr = ('UP  (seen %s)'):fmt(os.date('%H:%M', rec.up)), nm_red_arr;
    elseif (rec.tod ~= nil) then
        local since_num = now_int - rec.tod;
        if (entry.min == nil) then
            status_str, color_arr = ('killed %s ago, window unknown'):fmt(NmDuration(since_num)), nm_grey_arr;
        elseif (since_num < entry.min) then
            due_num = entry.min - since_num;
            status_str = (entry.kind == 'lottery') and ('can pop in %s'):fmt(NmDuration(due_num)) or ('window in %s'):fmt(NmDuration(due_num));
            color_arr = nm_orange_arr;
        elseif (entry.kind == 'lottery') then
            status_str, color_arr = 'can pop now (lottery)', nm_green_arr;
        elseif (entry.max ~= nil and entry.max > entry.min and since_num < entry.max) then
            due_num = entry.max - since_num;
            status_str, color_arr = ('WINDOW OPEN, %s left'):fmt(NmDuration(due_num)), nm_green_arr;
        else
            status_str, color_arr = ('due (window %s %s ago)'):fmt((entry.max or entry.min) > entry.min and 'ended' or 'opened',
                NmDuration(since_num - (entry.max or entry.min))), nm_yellow_arr;
        end
    end

    -- Placeholders: the soonest repop.
    local ph_str, ph_due = nil, nil;
    if (entry.kind == 'lottery') then
        for id_int, at_int in pairs(rec.ph or { }) do
            if ((rec.phup or { })[id_int] == nil or rec.phup[id_int] < at_int) then
                if (entry.phr ~= nil) then
                    local left_num = at_int + entry.phr - now_int;
                    if (ph_due == nil or left_num < ph_due) then ph_due = left_num; end
                end
            end
        end
        local up_bool = false;
        for id_int, at_int in pairs(rec.phup or { }) do
            if (at_int >= ((rec.ph or { })[id_int] or 0)) then up_bool = true; end
        end
        if (ph_due ~= nil) then
            ph_str = (ph_due > 0) and ('PH repops in %s'):fmt(NmDuration(ph_due)) or ('PH due %s ago'):fmt(NmDuration(-ph_due));
        elseif (up_bool) then
            ph_str = 'PH up';
        elseif (entry.phr ~= nil) then
            ph_str = ('PH respawn %s'):fmt(NmDuration(entry.phr));
        end
    end
    return status_str, color_arr, due_num, ph_str, ph_due, rec;
end

-- Messages when a window opens, or a watched NM's PH is about to repop.
local function NmTick()
    if (not config_hash.nm_alerts) then return; end
    local now_num = os.clock();
    if (now_num - nm_hash.last_tick < 1) then return; end
    nm_hash.last_tick = now_num;
    local now_int = os.time();
    local changed_bool = false;
    for name_str, rec in pairs(NmLoadTimes()) do
        local entry = nil;
        for _, e in ipairs(NmLoadData()) do if (e.name == name_str) then entry = e; break; end end
        if (entry ~= nil and rec.tod ~= nil and entry.min ~= nil and rec.alerted == nil and now_int >= rec.tod + entry.min
            and now_int - (rec.tod + entry.min) < 600 and not (rec.up ~= nil and rec.up >= rec.tod)) then
            rec.alerted = now_int;
            nm_hash.changed[name_str] = true;
            changed_bool = true;
            Log(('%s (%s): %s'):fmt(name_str, GetZoneName(tostring(rec.zone or entry.zones[1])),
                entry.kind == 'lottery' and 'it can pop again from its placeholder now.' or 'its spawn window is open now!'));
        end
        if (entry ~= nil and rec.watch and entry.phr ~= nil and rec.ph ~= nil) then
            for id_int, at_int in pairs(rec.ph) do
                local left_num = at_int + entry.phr - now_int;
                local key_str  = name_str .. ':' .. id_int;
                -- Once per kill, and not for one that's already back up.
                if (left_num <= 30 and left_num > -5 and nm_hash.ph_alerted[key_str] ~= at_int
                    and ((rec.phup or { })[id_int] or 0) < at_int) then
                    nm_hash.ph_alerted[key_str] = at_int;
                    Log(('%s: placeholder repops in about %ds.'):fmt(name_str, math.max(0, left_num)));
                end
            end
        end
    end
    if (changed_bool) then NmSaveTimes(); end
end

-- Active timers for a zone, soonest first, for the line in the map window.
local function NmZoneSummary(zone_str)
    NmLoadData();
    local list_arr = { };
    local now_int = os.time();
    for _, entry in ipairs(nm_hash.by_zone[tonumber(zone_str or '') or -1] or { }) do
        local status_str, _, due_num, ph_str, ph_due, rec = NmStatus(entry, now_int);
        if (rec.tod ~= nil or rec.watch or ph_due ~= nil or (rec.up ~= nil and status_str:find('UP', 1, true))) then
            local soon_num = math.min(due_num or 1e9, (ph_due ~= nil and ph_due > 0) and ph_due or 1e9);
            table.insert(list_arr, { text = entry.name .. ': ' .. status_str .. (ph_str and (', ' .. ph_str) or ''), soon = soon_num });
        end
    end
    table.sort(list_arr, function (a, b) return a.soon < b.soon; end);
    return list_arr;
end

local function NmTooltip(entry, rec)
    local lines_arr = { entry.name .. ('  (%s spawn)'):fmt(entry.kind) };
    local zones_arr = { };
    for _, zone_int in ipairs(entry.zones or { }) do table.insert(zones_arr, GetZoneName(tostring(zone_int))); end
    table.insert(lines_arr, 'Zone: ' .. table.concat(zones_arr, ', '));
    table.insert(lines_arr, 'Respawn: ' .. NmWindowText(entry));
    if (entry.kind == 'lottery') then
        table.insert(lines_arr, ('Placeholder: %s%s'):fmt(entry.phname or '?', entry.phr and ('  (respawn ' .. NmDuration(entry.phr) .. ')') or ''));
        if (entry.ph ~= nil and #entry.ph > 0) then
            local ids_arr = { };
            for _, id_int in ipairs(entry.ph) do table.insert(ids_arr, ('%d (%03X)'):fmt(id_int, bit.band(id_int, 0xFFF))); end
            table.insert(lines_arr, 'PH ids: ' .. table.concat(ids_arr, ', '));
        end
    end
    if (entry.note ~= nil) then table.insert(lines_arr, entry.note); end
    if (rec ~= nil and rec.tod ~= nil) then
        table.insert(lines_arr, ('Last ToD: %s (%s)'):fmt(os.date('%Y-%m-%d %H:%M:%S', rec.tod), rec.src == 'manual' and 'set by you' or 'seen'));
    end
    if (entry.info ~= nil and #entry.info > 0) then
        table.insert(lines_arr, '');
        table.insert(lines_arr, 'Wiki:');
        for _, line_str in ipairs(entry.info) do table.insert(lines_arr, '  ' .. line_str); end
    end
    pos_hash.Tip(table.concat(lines_arr, '\n'));
end

local function DrawNmWindow()
    if (not nm_hash.open_bool[1]) then return; end
    NmLoadData();
    local now_int = os.time();
    local here_str = GetZone();

    imgui.SetNextWindowSize({ 760, 420 }, ImGuiCond_FirstUseEver);
    KeepOnTop();
    BeforeWindow('nm');
    if (imgui.Begin('NM Timers##mapnotes_nm', nm_hash.open_bool, ImGuiWindowFlags_NoSavedSettings)) then
        KeepOnScreen('nm');
        for _, opt in ipairs({ { 'zone', 'This zone' }, { 'tracked', 'Tracked' }, { 'all', 'All NMs' } }) do
            if (imgui.RadioButton(opt[2] .. '##mapnotes_nm_' .. opt[1], nm_hash.show_str == opt[1])) then nm_hash.show_str = opt[1]; end
            imgui.SameLine();
        end
        imgui.PushItemWidth(200);
        imgui.InputText('Search##mapnotes_nm_search', nm_hash.filter_arr, 64);
        imgui.PopItemWidth();
        if (imgui.IsItemHovered()) then imgui.SetTooltip('NM, placeholder or zone name.'); end
        imgui.SameLine();
        local alerts_arr = { config_hash.nm_alerts == true };
        if (imgui.Checkbox('Chat alerts##mapnotes_nm_alerts', alerts_arr)) then
            config_hash.nm_alerts = alerts_arr[1];
            state_hash.dirty_bool = true;
        end
        if (imgui.IsItemHovered()) then imgui.SetTooltip('Print a line in your chat log (only you see it) when an NM dies or pops,\nwhen its window opens, and 30s before a watched NM\'s placeholder repops.'); end

        local query_str = (nm_hash.filter_arr[1] or ''):lower();
        local rows_arr = { };
        for _, entry in ipairs(nm_hash.data_arr) do
            local rec = NmLoadTimes()[entry.name] or { };
            local in_zone_bool = false;
            local zone_names_arr = { };
            for _, zone_int in ipairs(entry.zones or { }) do
                if (tostring(zone_int) == here_str) then in_zone_bool = true; end
                table.insert(zone_names_arr, GetZoneName(tostring(zone_int)));
            end
            local zone_names_str = table.concat(zone_names_arr, ', ');
            local want_bool = (nm_hash.show_str == 'all')
                or (nm_hash.show_str == 'zone' and in_zone_bool)
                or (nm_hash.show_str == 'tracked' and (rec.tod ~= nil or rec.watch or next(rec.ph or { }) ~= nil));
            if (want_bool and query_str ~= '') then
                want_bool = entry.name:lower():find(query_str, 1, true) ~= nil or zone_names_str:lower():find(query_str, 1, true) ~= nil
                    or (entry.phname or ''):lower():find(query_str, 1, true) ~= nil;
            end
            if (want_bool) then
                local status_str, color_arr, due_num, ph_str = NmStatus(entry, now_int);
                table.insert(rows_arr, { entry = entry, rec = rec, zone_str = zone_names_str, status = status_str, color = color_arr,
                    ph = ph_str, sort = (rec.watch and 0 or 1) * 1e10 + (due_num or (rec.tod and 1e8 or 1e9)) });
            end
        end
        table.sort(rows_arr, function (a, b)
            if (a.sort ~= b.sort) then return a.sort < b.sort; end
            return a.entry.name < b.entry.name;
        end);

        imgui.Separator();
        if (#rows_arr == 0) then
            imgui.TextDisabled(nm_hash.show_str == 'zone' and 'No NMs with timers in this zone.' or
                (nm_hash.show_str == 'tracked' and 'Nothing tracked yet. Kill an NM or its placeholder, or press ToD.' or 'No NMs match.'));
        end
        local col_zone, col_status, col_ph, col_btn = 200, 340, 560, 690;
        if (#rows_arr > 0) then
            imgui.TextDisabled('Watch / NM'); imgui.SameLine(col_zone); imgui.TextDisabled('Zone');
            imgui.SameLine(col_status); imgui.TextDisabled('Status'); imgui.SameLine(col_ph); imgui.TextDisabled('Placeholder');
        end
        local clear_str, edit_name_str = nil, nil;
        for _, row in ipairs(rows_arr) do
            local entry, rec = row.entry, row.rec;
            local id_str = entry.name;
            local watch_arr = { rec.watch == true };
            if (imgui.Checkbox('##mapnotes_nmw_' .. id_str, watch_arr)) then
                NmRecord(entry.name).watch = watch_arr[1] or nil;
                NmSaveTimes();
            end
            if (imgui.IsItemHovered()) then imgui.SetTooltip('Watch: keep at the top, and get a chat alert 30s before its placeholder repops.'); end
            imgui.SameLine();
            imgui.TextUnformatted(entry.name);
            if (imgui.IsItemHovered()) then NmTooltip(entry, rec); end
            imgui.SameLine(col_zone);
            imgui.TextDisabled(#row.zone_str > 22 and (row.zone_str:sub(1, 20) .. '..') or row.zone_str);
            if (imgui.IsItemHovered()) then imgui.SetTooltip(row.zone_str); end
            imgui.SameLine(col_status);
            imgui.TextColored(row.color, row.status);
            if (imgui.IsItemHovered()) then NmTooltip(entry, rec); end
            imgui.SameLine(col_ph);
            if (row.ph ~= nil) then imgui.TextUnformatted(row.ph); else imgui.TextDisabled('-'); end
            imgui.SameLine(col_btn);
            if (imgui.SmallButton('ToD##mapnotes_nmt_' .. id_str)) then edit_name_str = entry.name; end
            if (imgui.IsItemHovered()) then imgui.SetTooltip('Set the time of death by hand (killed now, or some minutes ago).'); end
            if (rec.tod ~= nil or next(rec.ph or { }) ~= nil or rec.up ~= nil) then
                imgui.SameLine();
                if (imgui.SmallButton('X##mapnotes_nmx_' .. id_str)) then clear_str = entry.name; end
                if (imgui.IsItemHovered()) then imgui.SetTooltip('Clear this NM\'s times.'); end
            end
        end

        if (edit_name_str ~= nil) then
            nm_hash.tod_edit = { name = edit_name_str, minutes = { 0 } };
            imgui.OpenPopup('Set ToD##mapnotes_nm_tod');
        end
        if (ComboOpened(imgui.BeginPopup('Set ToD##mapnotes_nm_tod'))) then
            local edit = nm_hash.tod_edit;
            if (edit ~= nil) then
                local entry = nil;
                for _, e in ipairs(nm_hash.data_arr) do if (e.name == edit.name) then entry = e; break; end end
                imgui.TextUnformatted(edit.name);
                imgui.PushItemWidth(100);
                imgui.InputInt('minutes ago##mapnotes_nm_ago', edit.minutes);
                imgui.PopItemWidth();
                edit.minutes[1] = math.max(0, edit.minutes[1] or 0);
                local at_int = os.time() - edit.minutes[1] * 60;
                imgui.TextDisabled('ToD ' .. os.date('%H:%M', at_int));
                if (imgui.Button('NM killed##mapnotes_nm_set')) then
                    local rec = NmRecord(edit.name);
                    rec.tod, rec.src, rec.up, rec.alerted, rec.ph, rec.phup = at_int, 'manual', nil, nil, { }, { };
                    if (entry ~= nil and entry.kind == 'lottery' and entry.phr ~= nil) then rec.ph[0] = at_int; end
                    rec.zone = rec.zone or (entry and entry.zones[1]);
                    NmSaveTimes();
                    imgui.CloseCurrentPopup();
                end
                if (entry ~= nil and entry.kind == 'lottery') then
                    imgui.SameLine();
                    if (imgui.Button('Placeholder killed##mapnotes_nm_setph')) then
                        local rec = NmRecord(edit.name);
                        rec.ph = rec.ph or { };
                        rec.phup = rec.phup or { };
                        rec.ph[0] = at_int;
                        rec.phup[0] = nil;
                        NmSaveTimes();
                        imgui.CloseCurrentPopup();
                    end
                end
                imgui.SameLine();
                if (imgui.Button('Cancel##mapnotes_nm_cancel')) then imgui.CloseCurrentPopup(); end
            end
            imgui.EndPopup();
        end
        if (clear_str ~= nil) then
            local rec = NmLoadTimes()[clear_str];
            local watch_bool = rec and rec.watch;
            NmLoadTimes()[clear_str] = watch_bool and { watch = true } or nil;
            nm_hash.changed[clear_str] = true;
            NmSaveTimes();
        end

        imgui.Separator();
        imgui.TextDisabled('Kills and pops are seen near you (and from defeat messages). Hover a name for respawn details from the wiki.');
    end
    imgui.End();
end

-- The map window: any zone's map picture with a pin per note.
local function DrawViewer()
    if (not state_hash.viewer_open_bool[1]) then return; end
    local zone_str = state_hash.viewer_zone_str;
    if (zone_str == nil) then
        state_hash.viewer_open_bool[1] = false;
        return;
    end

    local edit_str      = nil;     -- note to open in the editor after drawing
    local menu_str      = nil;     -- note whose right-click menu opens this frame
    local remove_str    = nil;     -- note to remove after drawing
    local remove_path_str = nil;   -- recorded path to delete after drawing (any of its notes)
    local new_zone_str  = nil;     -- zone picked from the dropdown
    local picked_id_str = nil;     -- note picked from the dropdown
    local add_hash  = nil;     -- { mx, my } for a note added by double-click
    local to_mini_bool = false;  -- Mini button: close this and show the minimap
    local to_game_bool = false;  -- Game map button: close this and open the game's map

    -- Resizable: drag any edge or corner. The size is saved for next time.
    imgui.SetNextWindowSize({ config_hash.viewer_w or viewer_width_int, config_hash.viewer_h or (viewer_width_int + 70) }, ImGuiCond_Appearing);
    -- Fit to the map: the size worked out last frame is applied here.
    if (config_hash.hug_map and state_hash.hug_next_arr ~= nil) then
        imgui.SetNextWindowSize(state_hash.hug_next_arr, ImGuiCond_Always);
        state_hash.hug_set_arr = state_hash.hug_next_arr;
    end
    state_hash.hug_next_arr = nil;
    if (imgui.SetNextWindowSizeConstraints ~= nil) then
        imgui.SetNextWindowSizeConstraints({ 220, 240 }, { 4096, 4096 });
    end

    KeepOnTop();
    BeforeWindow('viewer');
    if (imgui.Begin('Zone Map##mapnotes_viewer', state_hash.viewer_open_bool, viewer_flags_int)) then
        KeepOnScreen('viewer');
        local win_w, win_h = GetPair(imgui.GetWindowSize());
        if (win_w ~= nil and (win_w ~= config_hash.viewer_w or win_h ~= config_hash.viewer_h)) then
            config_hash.viewer_w, config_hash.viewer_h = win_w, win_h;
            state_hash.dirty_bool = true;
        end

        local files_arr = FindMapFiles(zone_str);

        -- Back to the small map that stays open.
        if (imgui.Button('Mini##mapnotes_to_mini')) then to_mini_bool = true; end
        if (imgui.IsItemHovered()) then imgui.SetTooltip('Shrink to the minimap. It stays open and follows you;\nits Full button brings this map back.'); end
        imgui.SameLine();
        if (pos_hash.IsBst()) then
            if (imgui.Button('Game map##mapnotes_to_game')) then to_game_bool = true; end
            if (imgui.IsItemHovered()) then imgui.SetTooltip('Open the game\'s own map (Widescan is under Markers there).\nThe minimap shows when you close it.'); end
            imgui.SameLine();
        end
        -- Switch zones, or jump to one of this zone's notes.
        new_zone_str = DrawViewerZonePicker(zone_str);
        imgui.SameLine();
        picked_id_str = DrawViewerNotePicker(zone_str, #files_arr);
        imgui.SameLine();
        imgui.TextDisabled('(?)');
        if (imgui.IsItemHovered()) then
            imgui.SetTooltip('Click a pin to show or hide its note.\nDrag a pin to move it.\nRight-click a pin for its menu.\nClick a note\'s text to edit it.\nDouble-click the map to add a note there.');
        end
        imgui.SameLine();
        DrawOnTopOption('viewer', true);

        -- You, your party and alliance. Only on the map of the zone you're in.
        local here_bool = (GetZone() == zone_str);
        local my_pic_int, my_mx, my_my = nil, nil, nil;
        if (here_bool) then my_pic_int, my_mx, my_my = GetMySpot(zone_str); end
        if (imgui.Button('Find me')) then
            if (my_pic_int ~= nil) then
                state_hash.viewer_floor_int = my_pic_int;
                state_hash.center_me_bool = true;
                pos_hash.pad.hold = false;
            else
                Log(here_bool and 'Your spot on this map is unknown.' or 'You are not in this zone.');
            end
        end
        if (imgui.IsItemHovered()) then imgui.SetTooltip('Show your floor and scroll the map to you.'); end
        imgui.SameLine();
        local follow_arr = { config_hash.follow_me };
        if (imgui.Checkbox('Follow me##mapnotes_follow', follow_arr)) then
            config_hash.follow_me = follow_arr[1];
            pos_hash.pad.hold = false;
            state_hash.dirty_bool = true;
        end
        if (imgui.IsItemHovered()) then imgui.SetTooltip('Keep the map on your floor and centered on you as you move.\nFlip to another map and it stays there until you change floors or press Find me.'); end
        imgui.SameLine();
        local pad_arr = { config_hash.pad_map == true };
        if (imgui.Checkbox('Controller##mapnotes_pad', pad_arr)) then
            config_hash.pad_map = pad_arr[1];
            state_hash.dirty_bool = true;
        end
        if (imgui.IsItemHovered()) then
            imgui.SetTooltip('Use an Xbox controller on this map while it is open:\n'
                .. 'LT / RT: previous / next map of the zone (in zones with more than one map)\n'
                .. 'The sticks and other buttons stay with the game (B closes the map; turn that off in the manager).');
        end
        imgui.SameLine();
        if (imgui.Button('Party locations')) then
            state_hash.party_open_bool[1] = not state_hash.party_open_bool[1];
        end
        if (imgui.IsItemHovered()) then imgui.SetTooltip('List where your party and alliance members are.'); end
        imgui.SameLine();
        if (imgui.Button('NM timers')) then nm_hash.open_bool[1] = not nm_hash.open_bool[1]; end
        if (imgui.IsItemHovered()) then imgui.SetTooltip('NM kill times, spawn windows and placeholder repops (/mn nm).'); end

        -- Your coordinates, live.
        if (here_bool) then
            local me_hash = GetPeople(zone_str, true)[1];
            if (me_hash ~= nil) then
                imgui.TextUnformatted(('You: %s   X %.1f   Y %.1f   Z %.1f%s'):fmt(
                    my_mx ~= nil and ('(' .. GridName(my_mx, my_my) .. ')') or '(?)',
                    me_hash.x, me_hash.y, me_hash.z,
                    (my_pic_int ~= nil and #files_arr > 1) and ('   map ' .. my_pic_int) or ''));
            end
        end
        -- NM timers running in this zone (soonest first).
        local nm_list_arr = NmZoneSummary(zone_str);
        if (#nm_list_arr > 0) then
            local texts_arr = { };
            for i = 1, math.min(2, #nm_list_arr) do table.insert(texts_arr, nm_list_arr[i].text); end
            imgui.TextColored(nm_orange_arr, 'NM  ' .. table.concat(texts_arr, '   |   ') .. (#nm_list_arr > 2 and ('   (+%d)'):fmt(#nm_list_arr - 2) or ''));
            if (imgui.IsItemHovered()) then
                local all_arr = { };
                for _, item in ipairs(nm_list_arr) do table.insert(all_arr, item.text); end
                imgui.SetTooltip(table.concat(all_arr, '\n') .. '\n\nOpen NM timers (/mn nm) for more.');
            end
        end
        -- The selected note, how far it is and which map it's on.
        local target_info = GetTargetInfo(zone_str);
        if (target_info ~= nil) then
            local name_str = ((target_info.note.text or ''):match('^[^\n]*') or ''):sub(1, 40);
            local where_str = target_info.dist and ('%.0f yalms'):fmt(target_info.dist) or '';
            if (config_hash.walk_route and route_hash ~= nil and route_hash.zone_str == zone_str and route_hash.points ~= nil and route_hash.length ~= nil
                and state_hash.target_hash ~= nil and route_hash.id_str == state_hash.target_hash.id_str) then
                where_str = ('%.0f yalms walking (%.0f straight)'):fmt(route_hash.length, target_info.dist or 0);
            end
            if (#files_arr > 1 and target_info.pic ~= nil and target_info.pic ~= my_pic_int) then
                where_str = where_str .. ('   on map %d (you: map %s)'):fmt(target_info.pic, tostring(my_pic_int or '?'));
            end
            pos_hash.PlainColored(target_color_arr, ('Line to: %s   %s'):fmt(name_str, where_str));
            imgui.SameLine();
            if (imgui.SmallButton('Clear line##mapnotes_clear_target')) then SetTarget(nil); end
        end

        -- Controller: LT / RT flip maps.
        local pad = pos_hash.pad;
        if (pad.floor_step ~= nil and pad.floor_step ~= 0) then
            if (#files_arr > 1) then
                state_hash.viewer_floor_int = ((state_hash.viewer_floor_int - 1 + pad.floor_step) % #files_arr) + 1;
                pad.hold, pad.hold_pic = true, my_pic_int;     -- stay on the map you flipped to
            end
            pad.floor_step = 0;
        end

        -- Follow me. Waits while you look at another map you flipped to (arrows or controller),
        -- until you change floors, flip back to your own map or press Find me.
        if (pad.hold and my_pic_int ~= nil) then
            pad.hold_pic = pad.hold_pic or my_pic_int;
            if (pad.hold_pic ~= my_pic_int or state_hash.viewer_floor_int == my_pic_int) then pad.hold = false; end
        end
        local follow_bool = config_hash.follow_me and my_pic_int ~= nil and not pad.hold;
        if (follow_bool) then
            state_hash.viewer_floor_int = my_pic_int;
            state_hash.center_me_bool = true;
        end

        local floor_int = Clamp(state_hash.viewer_floor_int, 1, math.max(#files_arr, 1));
        state_hash.viewer_floor_int = floor_int;

        if (imgui.Button('Add note')) then AddNote(nil, zone_str, floor_int); end
        imgui.SameLine();
        if (imgui.Button(state_hash.rec_hash ~= nil and 'Recording...##mapnotes_rec_btn' or 'Record path##mapnotes_rec_btn')) then RecStart(zone_str); end
        if (imgui.IsItemHovered()) then imgui.SetTooltip('Record where you walk (a dot every 2 seconds) and mark NPCs or doors to use, then save it as a note (/mn rec).'); end
        imgui.SameLine();
        if (imgui.Button('Search##mapnotes_viewer_search')) then state_hash.search_open_bool[1] = not state_hash.search_open_bool[1]; end
        if (imgui.IsItemHovered()) then imgui.SetTooltip('Find notes, EXP camps or coffer spots by type and text.'); end
        imgui.SameLine();
        if (imgui.Button('Manager##mapnotes_viewer_mgr')) then state_hash.manager_open_bool[1] = not state_hash.manager_open_bool[1]; end
        if (imgui.IsItemHovered()) then imgui.SetTooltip('Open or close the notes manager (the same as typing /mapnotes or /mn).'); end
        imgui.SameLine();
        if (imgui.Button('Show all notes')) then SetZoneShown(zone_str, true); end
        imgui.SameLine();
        if (imgui.Button('Hide all notes')) then SetZoneShown(zone_str, false); end
        if (pos_hash.ZoneHasPaths(zone_str)) then
            imgui.SameLine();
            pos_hash.DrawPathsToggle(zone_str, 'viewer');
        end

        -- Recording a path: a reminder with quick buttons.
        local rec_hash = state_hash.rec_hash;
        if (rec_hash ~= nil) then
            imgui.TextColored({ 1.0, 0.35, 0.35, 1.0 }, ('%s: %d dots, %d marks'):fmt(rec_hash.paused_bool and 'PAUSED' or 'REC', #rec_hash.dots_arr, #rec_hash.marks_arr));
            imgui.SameLine();
            if (imgui.SmallButton('Mark target##mapnotes_vrec_mark')) then RecMark(); end
            imgui.SameLine();
            if (imgui.SmallButton('Save##mapnotes_vrec_save')) then RecSave(); end
        end

        -- Zones with several maps (floors) get arrows to flip between them.
        if (#files_arr > 1) then
            if (imgui.ArrowButton('##mapnotes_floor_prev', ImGuiDir_Left)) then
                state_hash.viewer_floor_int = floor_int > 1 and floor_int - 1 or #files_arr;
                pad.hold, pad.hold_pic = true, my_pic_int;
            end
            imgui.SameLine();
            imgui.TextUnformatted(('Map %d of %d'):fmt(floor_int, #files_arr));
            imgui.SameLine();
            if (imgui.ArrowButton('##mapnotes_floor_next', ImGuiDir_Right)) then
                state_hash.viewer_floor_int = floor_int < #files_arr and floor_int + 1 or 1;
                pad.hold, pad.hold_pic = true, my_pic_int;
            end
        end

        local tex_hash = files_arr[floor_int] ~= nil and LoadTexture(files_arr[floor_int]) or nil;
        -- Which pin or dot is which; untick one to hide it (pins: on this zone's map only).
        pos_hash.DrawDotToggles('viewer', true, zone_str);

        local pending_int = CountPending(zone_str);
        if (pending_int > 0 and #files_arr > 0) then
            imgui.TextDisabled(('%d wiki notes here get placed on the map once you visit this zone.'):fmt(pending_int));
        end
        if (#files_arr == 0) then
            imgui.TextDisabled(('No map picture. Put one at maps\\%s.jpg in the addon folder.'):fmt(zone_str));
        end

        -- Map size: the slider, the mouse wheel over the map, or (when the window fits the map)
        -- dragging the window's edge. A map bigger than the screen scrolls.
        local zoom_arr = { Clamp(config_hash.map_zoom or 100, map_zoom_min, map_zoom_max) };
        imgui.PushItemWidth(200);
        if (imgui.SliderInt('Map size##mapnotes_zoom', zoom_arr, map_zoom_min, map_zoom_max, '%d%%')) then
            config_hash.map_zoom = zoom_arr[1];
            state_hash.dirty_bool = true;
        end
        imgui.PopItemWidth();
        imgui.SameLine();
        local fit_bool = imgui.Button(config_hash.hug_map and 'Fit to screen' or 'Fit to window');
        imgui.SameLine();
        if (imgui.Button('100%')) then
            config_hash.map_zoom = 100;
            state_hash.dirty_bool = true;
        end
        imgui.SameLine();
        local hug_arr = { config_hash.hug_map == true };
        if (imgui.Checkbox('Window fits map##mapnotes_hug', hug_arr)) then
            config_hash.hug_map = hug_arr[1];
            state_hash.dirty_bool = true;
        end
        if (imgui.IsItemHovered()) then
            imgui.SetTooltip('The window wraps snugly around the map and grows or shrinks with it.\nDrag the window edge to make the map bigger or smaller.\nThe mouse wheel over the map also changes its size.');
        end

        -- "Fit to window" sizes the map once to the space it has; it doesn't follow later resizes.
        local avail_w, avail_h = GetPair(imgui.GetContentRegionAvail());
        -- Space around the map: the window's controls and edges, and the map area's border.
        local chrome_w = (win_w or 0) - (avail_w or 0) + (state_hash.canvas_pad_w or 18);
        local chrome_h = (win_h or 0) - (avail_h or 0) + (state_hash.canvas_pad_h or 18);
        local screen_w, screen_h = nil, nil;
        pcall(function () screen_w, screen_h = GetPair(imgui.GetIO().DisplaySize); end);
        if (type(screen_w) ~= 'number' or screen_w <= 0) then screen_w = 1920; end
        if (type(screen_h) ~= 'number' or screen_h <= 0) then screen_h = 1080; end
        if (fit_bool) then
            local fit_num;
            if (config_hash.hug_map) then
                fit_num = math.min(screen_w - chrome_w, screen_h - chrome_h) - 4;
            else
                fit_num = math.min(avail_w or viewer_width_int, avail_h or viewer_width_int) - 4;
            end
            config_hash.map_zoom = Clamp(math.floor(fit_num / map_size_default * 100), map_zoom_min, map_zoom_max);
            state_hash.dirty_bool = true;
        end
        if (config_hash.hug_map and win_w ~= nil) then
            -- Did you drag the window's edge? (Its size changed, and not because we set it.)
            local last_arr, set_arr = state_hash.hug_last_arr, state_hash.hug_set_arr;
            local changed_bool = last_arr ~= nil and (math.abs(win_w - last_arr[1]) > 1 or math.abs(win_h - last_arr[2]) > 1);
            local ours_bool = set_arr ~= nil and math.abs(win_w - set_arr[1]) <= 1 and math.abs(win_h - set_arr[2]) <= 1;
            if (changed_bool and not ours_bool and imgui.IsMouseDown(0)) then state_hash.hug_resizing_bool = true; end
            if (not imgui.IsMouseDown(0)) then state_hash.hug_resizing_bool = false; end
            state_hash.hug_set_arr = nil;
            if (state_hash.hug_resizing_bool) then
                -- The map follows the edge you're dragging; the window snaps to it when you let go.
                local side_fit = math.min(win_w - chrome_w, win_h - chrome_h);
                config_hash.map_zoom = Clamp(math.floor(side_fit / map_size_default * 100 + 0.5), map_zoom_min, map_zoom_max);
                state_hash.dirty_bool = true;
            end
        end
        local side_num = math.floor(map_size_default * (config_hash.map_zoom or 100) / 100);
        if (config_hash.hug_map and win_w ~= nil) then
            state_hash.hug_last_arr = { win_w, win_h };
            if (not state_hash.hug_resizing_bool) then
                local want_w = math.min(math.max(side_num + chrome_w, 360), screen_w);
                local want_h = math.min(side_num + chrome_h, screen_h);
                if (math.abs(want_w - win_w) > 1 or math.abs(want_h - win_h) > 1) then
                    state_hash.hug_next_arr = { want_w, want_h };
                end
            end
        end

        -- Newer ImGui takes child flags here; older builds take a border bool.
        local border_arg = ImGuiChildFlags_Borders or ImGuiChildFlags_Border or true;
        if (imgui.BeginChild('##mapnotes_canvas', { 0, 0 }, border_arg, canvas_flags_int)) then
            local origin_x, origin_y = GetPair(imgui.GetCursorScreenPos());
            -- How much room the map area's border and padding take (for fitting the window).
            local inner_w, inner_h = GetPair(imgui.GetContentRegionAvail());
            local scroll_x = imgui.GetScrollX ~= nil and imgui.GetScrollX() or 0;
            local scroll_y = imgui.GetScrollY ~= nil and imgui.GetScrollY() or 0;
            if (inner_w ~= nil and avail_w ~= nil) then
                state_hash.canvas_pad_w = math.max(0, avail_w - inner_w) + 4;
                state_hash.canvas_pad_h = math.max(0, avail_h - inner_h) + 4;
            end

            -- Mouse wheel over the map: bigger or smaller, keeping the spot under the mouse in place.
            local wheel_num = 0;
            pcall(function () wheel_num = tonumber(imgui.GetIO().MouseWheel) or 0; end);
            if (wheel_num ~= 0 and imgui.IsWindowHovered()) then
                local old_side = side_num;
                local zoom_num = (config_hash.map_zoom or 100) * (wheel_num > 0 and 1.1 or 1 / 1.1);
                config_hash.map_zoom = Clamp(math.floor(zoom_num + 0.5), map_zoom_min, map_zoom_max);
                if (config_hash.map_zoom == (zoom_arr[1])) then
                    config_hash.map_zoom = Clamp(zoom_arr[1] + (wheel_num > 0 and 1 or -1), map_zoom_min, map_zoom_max);
                end
                state_hash.dirty_bool = true;
                side_num = math.floor(map_size_default * config_hash.map_zoom / 100);
                local mouse_x, mouse_y = GetPair(imgui.GetMousePos());
                if (mouse_x ~= nil and imgui.SetScrollX ~= nil and old_side > 0) then
                    local ratio = side_num / old_side;
                    local in_x, in_y = mouse_x - origin_x, mouse_y - origin_y;   -- spot on the map, scroll included
                    local view_x, view_y = in_x - scroll_x, in_y - scroll_y;     -- where it sits in the view
                    imgui.SetScrollX(math.max(0, in_x * ratio - view_x));
                    imgui.SetScrollY(math.max(0, in_y * ratio - view_y));
                end
            end

            -- Reserve the map's full size so the area can scroll to all of it.
            imgui.Dummy({ side_num, side_num });

            if (tex_hash ~= nil) then
                imgui.SetCursorScreenPos({ origin_x, origin_y });
                imgui.Image(tex_hash.id, { side_num, side_num });
            end

            -- Scroll so you're in the middle of the map area.
            local cx_num, cy_num = nil, nil;
            if (state_hash.center_me_bool and my_pic_int == floor_int and my_mx ~= nil) then
                cx_num, cy_num = my_mx, my_my;
            end
            local spot_hash = state_hash.center_spot_hash;
            if (spot_hash ~= nil and spot_hash.zone_str == zone_str and spot_hash.pic == floor_int) then
                cx_num, cy_num = spot_hash.mx, spot_hash.my;
            end
            if (cx_num ~= nil) then
                local view_w, view_h = GetPair(imgui.GetWindowSize());
                if (view_w ~= nil and imgui.SetScrollX ~= nil) then
                    local want_x = math.max(0, cx_num * side_num - view_w / 2);
                    local want_y = math.max(0, cy_num * side_num - view_h / 2);
                    -- Following you: glide toward you instead of jumping, unless you're far off screen.
                    local now_num = os.clock();
                    local glide_bool = follow_bool and spot_hash == nil and state_hash.glide_at ~= nil and now_num - state_hash.glide_at < 0.5
                                       and math.abs(want_x - scroll_x) < view_w and math.abs(want_y - scroll_y) < view_h;
                    if (glide_bool) then
                        local a_num = 1 - math.exp(-(now_num - state_hash.glide_at) * 10);
                        want_x = scroll_x + (want_x - scroll_x) * a_num;
                        want_y = scroll_y + (want_y - scroll_y) * a_num;
                    end
                    state_hash.glide_at = follow_bool and now_num or nil;
                    imgui.SetScrollX(want_x);
                    imgui.SetScrollY(want_y);
                end
            else
                state_hash.glide_at = nil;
            end
            state_hash.center_me_bool = false;
            state_hash.center_spot_hash = nil;

            -- Only the notes on the map being shown.
            local notes_hash = GetNotes(zone_str);
            local ids_arr = { };
            for _, id_str in ipairs(GetSortedIds(notes_hash)) do
                local note_floor_int = notes_hash[id_str].floor or 1;
                local note_hash = notes_hash[id_str];
                local hidden_bool = pos_hash.NoteHidden(note_hash, zone_str);
                if (not hidden_bool and (#files_arr <= 1 or note_floor_int == floor_int)) then table.insert(ids_arr, id_str); end
            end

            -- Note text first, pins after so pins stay on top.
            for _, id_str in ipairs(ids_arr) do
                local note_hash = notes_hash[id_str];
                local lit_bool  = IsHighlighted(zone_str, id_str);
                if (note_hash.shown or lit_bool) then
                    local x_num = origin_x + note_hash.mx * side_num;
                    local y_num = origin_y + note_hash.my * side_num;
                    if (DrawBubble(id_str, note_hash, x_num, y_num, lit_bool)) then edit_str = id_str; end
                end
            end

            for _, id_str in ipairs(ids_arr) do
                local note_hash = notes_hash[id_str];
                local key_str   = zone_str .. ':' .. id_str;
                local x_num = origin_x + note_hash.mx * side_num;
                local y_num = origin_y + note_hash.my * side_num;
                local clicked_bool = DrawPin(id_str, note_hash, x_num, y_num, IsHighlighted(zone_str, id_str));

                -- Dragging a pin moves the note. Wiki pins stay where the wiki puts them.
                if (note_hash.guide == nil and imgui.IsItemActive() and imgui.IsMouseDragging(0, 3)) then
                    state_hash.drag_key_str = key_str;
                    local mouse_x, mouse_y = GetPair(imgui.GetMousePos());
                    note_hash.mx = Clamp((mouse_x - origin_x) / side_num, 0, 1);
                    note_hash.my = Clamp((mouse_y - origin_y) / side_num, 0, 1);
                    state_hash.dirty_bool = true;
                end

                if (clicked_bool) then
                    if (state_hash.drag_key_str == key_str) then
                        state_hash.drag_key_str = nil;      -- end of a drag, not a click
                    else
                        note_hash.shown = not note_hash.shown;
                        state_hash.dirty_bool = true;
                        -- Opening a note selects it; closing the selected one clears the line.
                        if (note_hash.shown) then
                            SetTarget(zone_str, id_str);
                        elseif (state_hash.target_hash ~= nil and state_hash.target_hash.zone_str == zone_str and state_hash.target_hash.id_str == id_str) then
                            SetTarget(nil);
                        end
                    end
                end

                if (imgui.IsItemHovered()) then
                    if (imgui.IsMouseClicked(1)) then menu_str = id_str; end
                    if (state_hash.drag_key_str == nil and not note_hash.shown) then
                        local tip_str = note_hash.text ~= '' and note_hash.text or '(empty)';
                        if (note_hash.seen ~= nil) then tip_str = tip_str .. '\nLast seen here: ' .. note_hash.seen; end
                        if (note_hash.moved ~= nil) then tip_str = tip_str .. '\nMoved: ' .. note_hash.moved; end
                        pos_hash.Tip(tip_str);
                    end
                end
            end

            -- Right-click menu on a pin: edit, show or hide, or remove the note.
            if (menu_str ~= nil) then
                state_hash.menu_id_str = menu_str;
                imgui.OpenPopup('##mapnotes_pin_menu');
            end
            if (ComboOpened(imgui.BeginPopup('##mapnotes_pin_menu'))) then
                local menu_note_hash = notes_hash[state_hash.menu_id_str or ''];
                if (menu_note_hash == nil) then
                    imgui.CloseCurrentPopup();
                else
                    pos_hash.PlainColored({ 0.5, 0.5, 0.5, 1.0 }, ((menu_note_hash.text or ''):gsub('%s+', ' '):sub(1, 40)));
                    imgui.Separator();
                    if (imgui.Selectable('Edit note##mapnotes_menu_edit')) then edit_str = state_hash.menu_id_str; end
                    if (imgui.Selectable((menu_note_hash.shown and 'Hide text' or 'Show text') .. '##mapnotes_menu_show')) then
                        menu_note_hash.shown = not menu_note_hash.shown;
                        state_hash.dirty_bool = true;
                        -- Closing the selected note clears its line, like clicking its pin does.
                        local sel = state_hash.target_hash;
                        if (not menu_note_hash.shown and sel ~= nil and sel.zone_str == zone_str and sel.id_str == state_hash.menu_id_str) then SetTarget(nil); end
                    end
                    local t = state_hash.target_hash;
                    if (t ~= nil and t.zone_str == zone_str and t.id_str == state_hash.menu_id_str) then
                        if (imgui.Selectable('Clear line##mapnotes_menu_line')) then SetTarget(nil); end
                    elseif (imgui.Selectable('Draw line to here##mapnotes_menu_line')) then
                        SetTarget(zone_str, state_hash.menu_id_str);
                    end
                    if (imgui.Selectable('Remove note##mapnotes_menu_remove')) then remove_str = state_hash.menu_id_str; end
                    -- A recorded path: delete all of it. The first click asks to be sure.
                    if (pos_hash.NoteKind(menu_note_hash) == 'paths') then
                        local stay_int = ImGuiSelectableFlags_DontClosePopups or 0;
                        if (state_hash.menu_path_confirm_str == state_hash.menu_id_str) then
                            if (imgui.Selectable('Sure? Delete the whole path##mapnotes_menu_delpath')) then
                                remove_path_str = state_hash.menu_id_str;
                                state_hash.menu_path_confirm_str = nil;
                            end
                        elseif (imgui.Selectable('Delete whole path##mapnotes_menu_delpath', false, stay_int)) then
                            state_hash.menu_path_confirm_str = state_hash.menu_id_str;
                        end
                        if (imgui.IsItemHovered()) then imgui.SetTooltip('Delete this recorded path: its start pin, its dots and all its marks.'); end
                    end
                end
                imgui.EndPopup();
            end

            -- Recorded paths, and the one being recorded.
            pcall(DrawPaths, zone_str, floor_int, #files_arr, origin_x, origin_y, side_num);

            -- You, your party and what's around you, over the map but under nothing clickable.
            pcall(DrawTargetLine, zone_str, floor_int, origin_x, origin_y, side_num);
            pcall(pos_hash.DrawTargetRoute, zone_str, floor_int, origin_x, origin_y, side_num);
            local ok_bool, err_str = pcall(DrawPeople, zone_str, floor_int, origin_x, origin_y, side_num);
            if (not ok_bool and not pos_hash.marker_err) then
                pos_hash.marker_err = true;
                Log('Could not draw player markers: ' .. tostring(err_str));
            end

            -- Grid letters and numbers kept in view along the top and left edges.
            pcall(pos_hash.DrawRulers, origin_x, origin_y, side_num, scroll_x, scroll_y);

            -- Double-click empty map to drop a new note there.
            local any_hovered_bool = imgui.IsAnyItemHovered ~= nil and imgui.IsAnyItemHovered() or false;
            if (imgui.IsWindowHovered() and not any_hovered_bool and imgui.IsMouseDoubleClicked(0)) then
                local mouse_x, mouse_y = GetPair(imgui.GetMousePos());
                add_hash = {
                    mx = Clamp((mouse_x - origin_x) / side_num, 0, 1),
                    my = Clamp((mouse_y - origin_y) / side_num, 0, 1),
                };
            end
        end
        imgui.EndChild();
    end
    imgui.End();

    if (not imgui.IsMouseDown(0)) then state_hash.drag_key_str = nil; end
    if (to_game_bool) then pos_hash.OpenGameMap(); return; end
    if (to_mini_bool) then
        state_hash.viewer_open_bool[1] = false;
        state_hash.viewer_auto_bool = false;
        config_hash.minimap_on = true;
        state_hash.dirty_bool = true;
        return;
    end
    if (new_zone_str ~= nil) then OpenViewer(new_zone_str); end
    if (picked_id_str ~= nil) then
        local note_hash = GetNotes(zone_str)[picked_id_str];
        if (note_hash ~= nil) then
            note_hash.shown = true;     -- picked notes stay open; click the pin to hide again
            state_hash.dirty_bool = true;
            ShowZoneMap(zone_str, picked_id_str);
        end
    end
    if (edit_str ~= nil) then OpenEditor(zone_str, edit_str); end
    if (remove_str ~= nil) then DeleteNote(zone_str, remove_str); end
    if (remove_path_str ~= nil) then pos_hash.DeletePath(zone_str, remove_path_str); end
    if (add_hash ~= nil) then AddNote(nil, zone_str, state_hash.viewer_floor_int, add_hash.mx, add_hash.my); end
end

-- The minimap: a small window that stays open, shows the zone you're in around you, and
-- switches to the full map with its Full button (the full map's Mini button switches back).
-- It hides while the full map is open. Shift + drag moves it; unlocked, drag an edge to resize;
-- the mouse wheel or - / + change how far in it looks. Double-click the map for the full map.
local function DrawMinimap()
    if (not config_hash.minimap_on or state_hash.viewer_open_bool[1] or pos_hash.gmap ~= nil) then return; end
    local zone_str = GetZone();
    if (zone_str == nil) then return; end
    -- No map here (Mog House, cloisters, other small rooms): no minimap either.
    if (pos_hash.in_mog_bool or #FindMapFiles(zone_str) == 0) then return; end

    local full_bool, close_bool, open_id_str = false, false, nil;
    local game_bool = false;    -- Game map button
    local zoom_num = Clamp(config_hash.minimap_zoom or 150, minimap_zoom_min, minimap_zoom_max);

    -- Locked (the default): the size you set is kept every frame and the edges can't be dragged.
    local lock_bool = config_hash.minimap_lock ~= false;
    -- Each character keeps its own minimap spot (it's in that character's settings). After a
    -- character change the minimap jumps to the new character's spot instead of keeping the old one.
    local char_moved_bool = pos_hash.mini_char_changed == true;
    pos_hash.mini_char_changed = false;
    imgui.SetNextWindowSize({ config_hash.minimap_w or 230, config_hash.minimap_h or 250 }, (lock_bool or char_moved_bool) and ImGuiCond_Always or ImGuiCond_Appearing);
    -- Moving it works like infoexporter's Bags window: hold Shift and drag it anywhere (a drag
    -- started with Shift keeps going if you let go of Shift). Without Shift it is pinned to its
    -- saved spot every frame, so a plain drag or anything else can't move it.
    local was_moving_bool = pos_hash.mini_moving == true;
    pos_hash.mini_moving = pos_hash.ShiftDown() or (was_moving_bool and imgui.IsMouseDown(0));
    if (char_moved_bool) then pos_hash.mini_moving = false; end
    if (config_hash.minimap_x ~= nil and config_hash.minimap_y ~= nil and not pos_hash.mini_moving) then
        local px, py = config_hash.minimap_x, config_hash.minimap_y;
        -- Only if it would be completely off screen (the game window got smaller), bring it back.
        local sw, sh = GetPair(imgui.GetIO().DisplaySize);
        if (type(sw) == 'number' and sw > 0) then
            local w, h = config_hash.minimap_w or 230, config_hash.minimap_h or 250;
            if (px > sw - 20 or py > sh - 20 or px + w < 20 or py + h < 20) then
                px, py = math.max(0, math.min(px, sw - w)), math.max(0, math.min(py, sh - h));
            end
        end
        imgui.SetNextWindowPos({ px, py }, ImGuiCond_Always);
    end
    if (imgui.SetNextWindowSizeConstraints ~= nil) then
        imgui.SetNextWindowSizeConstraints({ 140, 150 }, { 900, 900 });
    end
    -- While you drag it, it snaps to other windows' edges and the screen edges (winsnap).
    local snap_ok, snap_mod = pcall(require, 'winsnap');
    if (snap_ok and type(snap_mod) == 'table' and pos_hash.mini_moving) then pcall(snap_mod.Before, 'mapnotes:minimap'); end
    state_hash.minimap_open_arr[1] = true;
    pos_hash.mini_drawn_at = pos_hash.Now();
    -- A thin frame: little padding and no border around the map.
    local styles_int = 0;
    if (ImGuiStyleVar_WindowPadding ~= nil) then imgui.PushStyleVar(ImGuiStyleVar_WindowPadding, { 3, 3 }); styles_int = styles_int + 1; end
    if (ImGuiStyleVar_WindowBorderSize ~= nil) then imgui.PushStyleVar(ImGuiStyleVar_WindowBorderSize, 0); styles_int = styles_int + 1; end
    if (ImGuiStyleVar_ItemSpacing ~= nil) then imgui.PushStyleVar(ImGuiStyleVar_ItemSpacing, { 3, 2 }); styles_int = styles_int + 1; end
    -- NoMove unless Shift is held (or a Shift drag is still going).
    local mini_flags_int = minimap_flags_int;
    if (not pos_hash.mini_moving) then mini_flags_int = bit.bor(mini_flags_int, ImGuiWindowFlags_NoMove or 4); end
    if (lock_bool and ImGuiWindowFlags_NoResize ~= nil) then mini_flags_int = bit.bor(mini_flags_int, ImGuiWindowFlags_NoResize); end
    if (imgui.Begin('Minimap##mapnotes_minimap', state_hash.minimap_open_arr, mini_flags_int)) then
        if (snap_ok and type(snap_mod) == 'table') then pcall(snap_mod.After, 'mapnotes:minimap'); end
        -- Remember where it is and how big, for next time. Only a Shift drag changes the saved
        -- spot, and it's saved when you let go of the mouse.
        local win_x, win_y = GetPair(imgui.GetWindowPos());
        local win_w, win_h = GetPair(imgui.GetWindowSize());
        if (win_x ~= nil and not char_moved_bool and (config_hash.minimap_x == nil
            or (pos_hash.mini_moving and (math.abs(win_x - config_hash.minimap_x) > 0.5 or math.abs(win_y - config_hash.minimap_y) > 0.5)))) then
            config_hash.minimap_x, config_hash.minimap_y = win_x, win_y;
            pos_hash.mini_pos_dirty = true;
        end
        if (pos_hash.mini_pos_dirty and not imgui.IsMouseDown(0)) then
            pos_hash.mini_pos_dirty = false;
            state_hash.dirty_bool = true;
        end
        if (not lock_bool and win_w ~= nil and (win_w ~= config_hash.minimap_w or win_h ~= config_hash.minimap_h)) then
            config_hash.minimap_w, config_hash.minimap_h = win_w, win_h;
            -- Dragging the left or top edge moves the corner too; keep it, or the pinned spot
            -- would pull the window back every frame while it keeps growing.
            if (win_x ~= nil and imgui.IsMouseDown(0)) then config_hash.minimap_x, config_hash.minimap_y = win_x, win_y; end
            state_hash.dirty_bool = true;
        end

        local files_arr = FindMapFiles(zone_str);
        local my_pic_int, my_mx, my_my = GetMySpot(zone_str);
        if (state_hash.mini_zone_str ~= zone_str) then
            state_hash.mini_zone_str, state_hash.mini_floor_int = zone_str, 1;
        end
        local floor_int = Clamp(my_pic_int or state_hash.mini_floor_int or 1, 1, math.max(#files_arr, 1));
        state_hash.mini_floor_int = floor_int;

        -- Top row: switch to the full map, look closer or farther, turn the minimap off.
        if (imgui.SmallButton('Full##mapnotes_mini_full')) then full_bool = true; end
        if (imgui.IsItemHovered()) then imgui.SetTooltip('Switch to the full map. Its Mini button brings this back.'); end
        imgui.SameLine(0, 3);
        if (imgui.SmallButton('-##mapnotes_mini_out')) then zoom_num = zoom_num / 1.15; end
        if (imgui.IsItemHovered()) then imgui.SetTooltip('See more of the map (mouse wheel works too).'); end
        imgui.SameLine(0, 3);
        if (imgui.SmallButton('+##mapnotes_mini_in')) then zoom_num = zoom_num * 1.15; end
        if (imgui.IsItemHovered()) then imgui.SetTooltip('Look closer (mouse wheel works too).'); end
        imgui.SameLine(0, 3);
        if (imgui.SmallButton('Ping##mapnotes_mini_ping')) then
            pos_hash.Ping('mini');
        end
        if (imgui.IsItemHovered()) then imgui.SetTooltip('Flash where your party and alliance are for a few seconds\n(only those whose dots are turned on in Dots).'); end
        imgui.SameLine(0, 3);
        if (imgui.SmallButton('Dots##mapnotes_mini_dots')) then imgui.OpenPopup('##mapnotes_mini_dots_menu'); end
        if (imgui.IsItemHovered()) then imgui.SetTooltip('Choose what shows: enemies, NPCs, players, party, recorded paths,\nyour grid square above your arrow...'); end
        if (ComboOpened(imgui.BeginPopup('##mapnotes_mini_dots_menu'))) then
            pos_hash.DrawDotToggles('mini', false, zone_str);
            imgui.Separator();
            if (imgui.SmallButton('Notes manager##mapnotes_mini_mgr')) then
                state_hash.manager_open_bool[1] = not state_hash.manager_open_bool[1];
                imgui.CloseCurrentPopup();
            end
            if (imgui.IsItemHovered()) then imgui.SetTooltip('Open or close the notes manager (/mapnotes or /mn).'); end
            imgui.EndPopup();
        end
        imgui.SameLine(0, 3);
        -- Lock: the minimap keeps its size. Unlocked, its edges can be dragged to resize it.
        if (pos_hash.LockButton('mapnotes_mini_lock', lock_bool)) then
            config_hash.minimap_lock = not lock_bool;
            state_hash.dirty_bool = true;
        end
        if (imgui.IsItemHovered()) then
            imgui.SetTooltip(lock_bool and 'Size locked: the minimap keeps its size. Click to unlock and resize it.'
                or 'Size unlocked: drag an edge or corner to resize the minimap, then click to lock it again.');
        end
        imgui.SameLine(0, 3);
        if (imgui.SmallButton('x##mapnotes_mini_close')) then close_bool = true; end
        if (imgui.IsItemHovered()) then imgui.SetTooltip('Turn the minimap off. /mn mini turns it back on.'); end

        if (pos_hash.IsBst()) then
            if (imgui.SmallButton('Game map##mapnotes_mini_game')) then game_bool = true; end
            if (imgui.IsItemHovered()) then imgui.SetTooltip('Open the game\'s own map (Widescan is under Markers there).\nThe minimap comes back when you close it.'); end
            imgui.SameLine(0, 5);
        end
        -- Zone name and grid square on their own line, shrunk to always fit the width.
        local grid_str = my_mx ~= nil and GridName(my_mx, my_my) or '?';
        if (#files_arr > 1) then grid_str = grid_str .. ' map ' .. floor_int; end
        local name_str = GetZoneName(zone_str);
        local full_str = ('%s (%s)'):fmt(name_str, grid_str);
        local line_w = GetPair(imgui.GetContentRegionAvail()) or 200;
        local text_w = GetPair(imgui.CalcTextSize(full_str)) or 0;
        local scale_num = (text_w > line_w and text_w > 0) and math.max(0.6, line_w / text_w) or 1;
        local scaled_bool = scale_num < 1 and imgui.SetWindowFontScale ~= nil;
        if (scaled_bool) then imgui.SetWindowFontScale(scale_num); end
        if (text_w * (scaled_bool and scale_num or 1) > line_w + 1) then
            -- Still too wide at the smallest size: shorten the name, keep the grid square whole.
            local keep_int = #name_str;
            while (keep_int > 3 and (GetPair(imgui.CalcTextSize(('%s.. (%s)'):fmt(name_str:sub(1, keep_int), grid_str))) or 0) > line_w) do
                keep_int = keep_int - 1;
            end
            full_str = ('%s.. (%s)'):fmt(name_str:sub(1, keep_int), grid_str);
        end
        imgui.TextUnformatted(full_str);
        if (scaled_bool) then imgui.SetWindowFontScale(1); end
        if (imgui.IsItemHovered()) then imgui.SetTooltip(('%s (%s)'):fmt(name_str, grid_str)); end

        -- No border around the map itself (older builds take a bool, newer ones flags).
        local border_arg = (ImGuiChildFlags_Borders ~= nil or ImGuiChildFlags_Border ~= nil) and 0 or false;
        if (imgui.BeginChild('##mapnotes_minicanvas', { 0, 0 }, border_arg, minicanvas_flags_int)) then
            local view_x, view_y = GetPair(imgui.GetCursorScreenPos());
            local view_w, view_h = GetPair(imgui.GetContentRegionAvail());
            local tex_hash = files_arr[floor_int] ~= nil and LoadTexture(files_arr[floor_int]) or nil;
            if (tex_hash == nil or view_x == nil or view_w == nil) then
                imgui.TextDisabled(#files_arr == 0 and 'No map picture for this zone.' or 'Map picture could not be loaded.');
            else
                -- Mouse wheel over the map: closer or farther.
                local wheel_num = 0;
                pcall(function () wheel_num = tonumber(imgui.GetIO().MouseWheel) or 0; end);
                if (wheel_num ~= 0 and imgui.IsWindowHovered()) then
                    zoom_num = zoom_num * (wheel_num > 0 and 1.1 or 1 / 1.1);
                end

                local side_num = math.floor(map_size_default * Clamp(zoom_num, minimap_zoom_min, minimap_zoom_max) / 100);
                -- You stay in the middle; near an edge the map stops at the edge instead of showing blank space.
                local function Place(start_num, size_num, center_num)
                    if (side_num <= size_num) then return start_num + (size_num - side_num) / 2; end
                    local o = start_num + size_num / 2 - center_num * side_num;
                    return math.min(start_num, math.max(start_num + size_num - side_num, o));
                end
                -- Not rounded to whole pixels, so the map glides as you walk.
                local origin_x = Place(view_x, view_w, my_mx or 0.5);
                local origin_y = Place(view_y, view_h, my_my or 0.5);

                imgui.SetCursorScreenPos({ origin_x, origin_y });
                imgui.Image(tex_hash.id, { side_num, side_num });

                -- Pins on this map (only those inside the view). Hover shows the note; click opens it on the full map.
                local notes_hash = GetNotes(zone_str);
                for _, id_str in ipairs(GetSortedIds(notes_hash)) do
                    local note_hash = notes_hash[id_str];
                    local hidden_bool = pos_hash.NoteHidden(note_hash, zone_str);
                    if (not hidden_bool and (#files_arr <= 1 or (note_hash.floor or 1) == floor_int)) then
                        local x_num = origin_x + note_hash.mx * side_num;
                        local y_num = origin_y + note_hash.my * side_num;
                        if (x_num >= view_x - pin_size_int and x_num <= view_x + view_w + pin_size_int
                            and y_num >= view_y - pin_size_int and y_num <= view_y + view_h + pin_size_int) then
                            if (DrawPin('mini_' .. id_str, note_hash, x_num, y_num, IsHighlighted(zone_str, id_str))) then
                                open_id_str = id_str;
                            end
                            if (imgui.IsItemHovered()) then
                                pos_hash.Tip((note_hash.text ~= '' and note_hash.text or '(empty)') .. '\n(click to open it on the full map)');
                            end
                        end
                    end
                end

                pcall(DrawTargetLine, zone_str, floor_int, origin_x, origin_y, side_num);
                pcall(pos_hash.DrawTargetRoute, zone_str, floor_int, origin_x, origin_y, side_num);
                pcall(DrawPaths, zone_str, floor_int, #files_arr, origin_x, origin_y, side_num);
                pcall(DrawPeople, zone_str, floor_int, origin_x, origin_y, side_num);

                -- Double-click the map: full map.
                local any_hovered_bool = imgui.IsAnyItemHovered ~= nil and imgui.IsAnyItemHovered() or false;
                if (imgui.IsWindowHovered() and not any_hovered_bool and imgui.IsMouseDoubleClicked(0)) then full_bool = true; end
                -- End on an item inside the view so the map area never scrolls.
                imgui.SetCursorScreenPos({ view_x, view_y });
                imgui.Dummy({ 1, 1 });
            end
        end
        imgui.EndChild();
    end
    imgui.End();
    if (styles_int > 0) then imgui.PopStyleVar(styles_int); end

    zoom_num = Clamp(math.floor(zoom_num + 0.5), minimap_zoom_min, minimap_zoom_max);
    if (zoom_num ~= config_hash.minimap_zoom) then
        config_hash.minimap_zoom = zoom_num;
        state_hash.dirty_bool = true;
    end
    if (game_bool) then
        pos_hash.OpenGameMap();
    elseif (close_bool) then
        config_hash.minimap_on = false;
        state_hash.dirty_bool = true;
        Log('Minimap off. /mn mini turns it back on.');
    elseif (open_id_str ~= nil) then
        ShowZoneMap(zone_str, open_id_str);
    elseif (full_bool) then
        OpenViewer(zone_str);
    end
end

-- Search window: every note, filtered by kind (yours or one of the wiki sets) and text.
local search_kinds_arr = {
    { key = 'all',      label = 'Everything' },
    { key = 'mine',     label = 'My notes' },
};
for _, key_str in ipairs(guide_order_arr) do
    table.insert(search_kinds_arr, { key = key_str, label = guide_label_hash[key_str] });
end
local search_max_int = 300;

local function DrawSearchWindow()
    if (not state_hash.search_open_bool[1]) then return; end
    local open_hash   = nil;    -- { zone_str, id_str } to show after drawing
    local edit_hash   = nil;    -- result to open in the editor after drawing
    local remove_hash = nil;    -- result to remove after drawing
    local add_zone_str = nil;   -- zone to add a new note to after drawing

    imgui.SetNextWindowSize({ 560, 420 }, ImGuiCond_FirstUseEver);
    KeepOnTop();
    BeforeWindow('search');
    if (imgui.Begin('Search Notes##mapnotes_search', state_hash.search_open_bool, ImGuiWindowFlags_NoSavedSettings)) then
        KeepOnScreen('search');
        -- Kind of marker.
        for i, kind_hash in ipairs(search_kinds_arr) do
            if (i > 1 and i ~= 5) then imgui.SameLine(); end     -- two rows
            if (imgui.RadioButton(kind_hash.label .. '##mapnotes_sk_' .. kind_hash.key, state_hash.search_kind_str == kind_hash.key)) then
                state_hash.search_kind_str = kind_hash.key;
            end
        end
        imgui.PushItemWidth(260);
        imgui.InputText('Search##mapnotes_search_text', state_hash.search_text_arr, 128);
        imgui.PopItemWidth();
        if (imgui.IsItemHovered()) then imgui.SetTooltip('Matches note text and zone names, e.g. "crab", "Garlaige" or "30-".'); end
        imgui.SameLine();
        local here_zone_str = state_hash.viewer_open_bool[1] and state_hash.viewer_zone_str or GetZone();
        imgui.Checkbox(('Only %s##mapnotes_search_here'):fmt(here_zone_str and GetZoneName(here_zone_str) or 'this zone'), state_hash.search_here_bool);
        if (here_zone_str ~= nil) then
            imgui.SameLine();
            if (imgui.Button('Add note##mapnotes_search_add')) then add_zone_str = here_zone_str; end
            if (imgui.IsItemHovered()) then imgui.SetTooltip(('Add a note in %s and open it in the editor'):fmt(GetZoneName(here_zone_str))); end
        end

        local query_str = (state_hash.search_text_arr[1] or ''):lower();
        local kind_str  = state_hash.search_kind_str;
        local results_arr = { };
        for zone_str, notes_hash in pairs(state_hash.zones) do
            if (not state_hash.search_here_bool[1] or zone_str == here_zone_str) then
                local zone_name_str = GetZoneName(zone_str);
                for id_str, note_hash in pairs(notes_hash) do
                    local kind_ok_bool = (kind_str == 'all')
                        or (kind_str == 'mine' and note_hash.guide == nil)
                        or (note_hash.guide == kind_str);
                    if (kind_ok_bool and (query_str == ''
                            or (note_hash.text or ''):lower():find(query_str, 1, true) ~= nil
                            or zone_name_str:lower():find(query_str, 1, true) ~= nil)) then
                        table.insert(results_arr, { zone_str = zone_str, id_str = id_str, note = note_hash, zone_name = zone_name_str });
                    end
                end
            end
        end
        table.sort(results_arr, function (a, b)
            if (a.zone_name ~= b.zone_name) then return a.zone_name < b.zone_name; end
            return tonumber(a.id_str) < tonumber(b.id_str);
        end);

        imgui.TextDisabled(('%d found%s. Click one to see it on its map, or Edit / Remove it.'):fmt(#results_arr,
            #results_arr > search_max_int and (', showing the first ' .. search_max_int) or ''));
        imgui.Separator();
        local border_arg = ImGuiChildFlags_Borders or ImGuiChildFlags_Border or false;
        if (imgui.BeginChild('##mapnotes_search_list', { 0, 0 }, border_arg)) then
            for i, item_hash in ipairs(results_arr) do
                if (i > search_max_int) then break; end
                local note_hash = item_hash.note;
                local key_str   = item_hash.zone_str .. ':' .. item_hash.id_str;
                local color_arr = guide_color_hash[note_hash.guide or ''] or dot_color_hash[note_hash.color or ''] or pin_color_arr;
                if (imgui.SmallButton('Edit##mapnotes_se_' .. key_str)) then edit_hash = item_hash; end
                imgui.SameLine();
                -- Remove asks once more so a stray click doesn't lose a note.
                if (state_hash.search_confirm_str == key_str) then
                    if (imgui.SmallButton('Sure?##mapnotes_sx_' .. key_str)) then remove_hash = item_hash; end
                    if (imgui.IsItemHovered()) then imgui.SetTooltip('Click again to remove this note'); end
                elseif (imgui.SmallButton('Remove##mapnotes_sr_' .. key_str)) then
                    state_hash.search_confirm_str = key_str;
                end
                imgui.SameLine();
                imgui.TextColored(color_arr, 'o');
                imgui.SameLine();
                local text_str = (note_hash.text or ''):gsub('%s+', ' '):sub(1, 70);
                if (note_hash.pending and not note_hash.guess) then text_str = text_str .. '  (placed when you visit)'; end
                if (imgui.Selectable(('%s  -  %s##mapnotes_sr_%s_%s'):fmt(item_hash.zone_name, text_str, item_hash.zone_str, item_hash.id_str), false)) then
                    open_hash = item_hash;
                end
                if (imgui.IsItemHovered()) then pos_hash.Tip(note_hash.text ~= '' and note_hash.text or '(empty)'); end
            end
        end
        imgui.EndChild();
    end
    imgui.End();

    if (add_zone_str ~= nil) then AddNote(nil, add_zone_str); end
    if (edit_hash ~= nil) then
        ShowZoneMap(edit_hash.zone_str, edit_hash.id_str);
        OpenEditor(edit_hash.zone_str, edit_hash.id_str);
    end
    if (remove_hash ~= nil) then
        DeleteNote(remove_hash.zone_str, remove_hash.id_str);
        state_hash.search_confirm_str = nil;
        Log(('Removed a note in %s.'):fmt(remove_hash.zone_name));
    end
    if (open_hash ~= nil) then
        local note_hash = open_hash.note;
        -- Make sure its set is visible and open the note so it's easy to spot.
        if (not pos_hash.KindShown(pos_hash.NoteKind(note_hash), open_hash.zone_str)) then
            pos_hash.SetKindShown(pos_hash.NoteKind(note_hash), open_hash.zone_str, true);
        end
        local placed_bool = not note_hash.pending or note_hash.guess;
        if (placed_bool) then note_hash.shown = true; end
        state_hash.dirty_bool = true;
        ShowZoneMap(open_hash.zone_str, open_hash.id_str);
    end
end

-- Window listing where everyone in your party and alliance is.
local function DrawPartyWindow()
    if (not state_hash.party_open_bool[1]) then return; end
    local show_hash = nil;      -- { zone_str, pic, mx, my } to show on the map after drawing

    KeepOnTop();
    BeforeWindow('party');
    if (imgui.Begin('Party Locations##mapnotes_party', state_hash.party_open_bool, panel_flags_int)) then
        KeepOnScreen('party');
        local members_arr = GetMembers();
        local me_hash = nil;
        for _, member_hash in ipairs(members_arr) do
            if (member_hash.kind == 'me') then me_hash = member_hash; end
        end

        if (#members_arr <= 1) then
            imgui.TextDisabled('You are not in a party.');
        end

        local last_kind_str = nil;
        for _, member_hash in ipairs(members_arr) do
            if (member_hash.kind ~= last_kind_str) then
                if (member_hash.kind == 'alliance') then imgui.Separator(); imgui.TextDisabled('Alliance'); end
                last_kind_str = member_hash.kind;
            end

            local pic_int, mx_num, my_num = nil, nil, nil;
            if (member_hash.x ~= nil) then
                pic_int, mx_num, my_num = GetSpotFor(member_hash.kind == 'me' and 'me' or ('p' .. member_hash.name),
                    member_hash.zone_str, member_hash.x, member_hash.y, member_hash.z);
            end

            local where_str;
            if (member_hash.x == nil and me_hash ~= nil and member_hash.zone_str ~= me_hash.zone_str) then
                where_str = 'in another zone';
            elseif (member_hash.x == nil) then
                where_str = config_hash.far_party and 'position not known yet' or 'too far away to see';
            else
                where_str = ('(%s)  X %.1f  Y %.1f  Z %.1f'):fmt(GridName(mx_num, my_num), member_hash.x, member_hash.y, member_hash.z);
                if (pic_int ~= nil and #FindMapFiles(member_hash.zone_str) > 1) then where_str = where_str .. '  map ' .. pic_int; end
                if (member_hash.far) then where_str = where_str .. '  (far)'; end
                if (me_hash ~= nil and me_hash.x ~= nil and member_hash.kind ~= 'me') then
                    local dx, dy = member_hash.x - me_hash.x, member_hash.y - me_hash.y;
                    where_str = where_str .. ('  %.1f yalms'):fmt(math.sqrt(dx * dx + dy * dy));
                end
            end

            local label_str = ('%s  -  %s  -  %s##mapnotes_pshow_%d'):fmt(member_hash.name or '?', GetZoneName(member_hash.zone_str), where_str, member_hash.slot);
            if (imgui.Selectable(label_str, false)) then
                show_hash = { zone_str = member_hash.zone_str, pic = pic_int, mx = mx_num, my = my_num };
                state_hash.flash_hash = { name = member_hash.name, until_num = os.clock() + flash_secs };
            end
            if (imgui.IsItemHovered()) then imgui.SetTooltip('Click to open the map at their spot and flash their marker.'); end
        end

        imgui.Separator();
        imgui.TextDisabled(config_hash.far_party
            and 'Members in your zone show anywhere in it; far ones update every few seconds. Others show their zone.'
            or 'Members far away show only their zone. Positions update as they move. (/mn far to show them)');
    end
    imgui.End();

    if (show_hash ~= nil) then
        OpenViewer(show_hash.zone_str, show_hash.pic);
        if (show_hash.mx ~= nil) then state_hash.center_spot_hash = show_hash; end
    end
end

-- Dropdown of zones with notes. Returns the zone to list, or nil if there is none.
local function DrawZonePicker()
    local current_str = GetZone();

    -- Fall back to the current zone once the picked zone has no notes left.
    if (state_hash.view_zone_str ~= nil and next(GetNotes(state_hash.view_zone_str)) == nil) then
        state_hash.view_zone_str = nil;
    end

    local zone_str    = state_hash.view_zone_str or current_str;
    local preview_str = zone_str ~= nil and GetZoneName(zone_str) or 'Select a zone';

    if (ComboOpened(imgui.BeginCombo('Zone##mapnotes_zone', preview_str))) then
        -- The current zone is always offered first, even with no notes.
        if (current_str ~= nil) then
            local label_str = ('%s (current)##zone_current'):fmt(GetZoneName(current_str));
            if (imgui.Selectable(label_str, zone_str == current_str)) then
                state_hash.view_zone_str = nil;
            end
        end

        for _, zone_hash in ipairs(GetNotedZones()) do
            if (zone_hash.zone_str ~= current_str) then
                local label_str = ('%s (%d)##zone_%s'):fmt(zone_hash.name_str, zone_hash.count_int, zone_hash.zone_str);
                if (imgui.Selectable(label_str, zone_str == zone_hash.zone_str)) then
                    state_hash.view_zone_str = zone_hash.zone_str;
                end
            end
        end
        imgui.EndCombo();
    end

    return state_hash.view_zone_str or current_str;
end

local function DrawManager()
    if (not state_hash.manager_open_bool[1]) then return; end

    -- Always in front of the map windows, even with Always on top off.
    if (config_hash.on_top) then KeepOnTop();
    elseif (not (imgui.IsMouseDown(0) or imgui.IsMouseDown(1)) and not (imgui.IsAnyItemActive ~= nil and imgui.IsAnyItemActive())
            and not state_hash.combo_was_open_bool) then
        imgui.SetNextWindowFocus();
    end
    BeforeWindow('manager');
    if (imgui.Begin('Map Notes##mapnotes_manager', state_hash.manager_open_bool, panel_flags_int)) then
        KeepOnScreen('manager');
        if (imgui.Button('Add note')) then AddNote(); end
        imgui.SameLine();
        if (imgui.Button('Record path##mapnotes_mgr_rec')) then RecStart(); end
        if (imgui.IsItemHovered()) then imgui.SetTooltip('Record where you walk (a dot every 2 seconds) and mark NPCs or doors to use, then save it as a note (/mn rec).'); end
        imgui.SameLine();
        if (imgui.Button('Open map')) then ShowZoneMap(GetZone()); end
        imgui.SameLine();
        if (imgui.Button('Search notes')) then state_hash.search_open_bool[1] = not state_hash.search_open_bool[1]; end

        DrawOnTopOption('manager', false);

        local pad_arr = { config_hash.pad_close == true };
        if (imgui.Checkbox('Xbox controller: B closes the full map', pad_arr)) then
            config_hash.pad_close = pad_arr[1];
            Save();
        end
        if (imgui.IsItemHovered()) then imgui.SetTooltip('While the full map is open, B closes the note editor first, then the map.\nWith the full map closed, B goes to the game as usual.'); end

        local me_arr = { config_hash.show_me };
        if (imgui.Checkbox('Show where I am on the map', me_arr)) then
            config_hash.show_me = me_arr[1];
            Save();
        end
        imgui.Indent(20);
        imgui.PushItemWidth(150);
        pos_hash.DrawFadeSlider('mgr');
        imgui.PopItemWidth();
        imgui.Unindent(20);

        local auto_arr = { config_hash.auto_open };
        if (imgui.Checkbox('Use this map instead of the game map', auto_arr)) then
            config_hash.auto_open = auto_arr[1];
            Save();
        end
        if (config_hash.auto_open) then
            imgui.Indent(20);
            local rep_arr = { config_hash.replace_map ~= false };
            if (imgui.Checkbox('Close the game\'s map when it opens', rep_arr)) then
                config_hash.replace_map = rep_arr[1];
                Save();
            end
            if (imgui.IsItemHovered()) then imgui.SetTooltip('Picking Map from the game menu opens this map and closes the game\'s map\n(mapnotes presses cancel for you). Off: both stay open side by side.'); end
            -- Only there while your main job is Beastmaster.
            if (pos_hash.IsBst()) then
                local bst_arr = { config_hash.bst_game_map ~= false };
                if (imgui.Checkbox('Beastmaster: keep the game\'s map for Widescan', bst_arr)) then
                    config_hash.bst_game_map = bst_arr[1];
                    Save();
                end
                if (imgui.IsItemHovered()) then imgui.SetTooltip('Picking Map from the game menu opens only the game\'s own map, so you can use\nits Widescan. /map and /mn map still open this map.\nOnly for Beastmaster as your main job.'); end
            end
            imgui.Unindent(20);
        end

        local newchar_arr = { config_hash.new_char == true };
        if (imgui.Checkbox('New notes are for this character only', newchar_arr)) then
            config_hash.new_char = newchar_arr[1];
            Save();
        end
        if (imgui.IsItemHovered()) then
            imgui.SetTooltip('Off (normal): new notes are shared by all your characters.\nOn: new notes and recorded paths stay with this character.\nChange any note later with "Only this character" in its editor (/mn charonly).');
        end

        local size_arr = { config_hash.font_size };
        if (imgui.SliderInt('Text size', size_arr, min_size_int, max_size_int)) then
            config_hash.font_size = Clamp(size_arr[1], min_size_int, max_size_int);
            state_hash.dirty_bool = true;
        end

        -- Wiki note sets: show or hide their pins, add or remove them.
        imgui.Separator();
        imgui.TextUnformatted('Notes from the wiki:');
        for _, key_str in ipairs(guide_order_arr) do
            if (GetGuides()[key_str] ~= nil) then
                local count_int = CountGuideNotes(key_str);
                local pins_arr  = { not config_hash.guides_hidden[key_str] };
                if (imgui.Checkbox(('%s (%d)##mapnotes_guide_%s'):fmt(GetGuideName(key_str), count_int, key_str), pins_arr)) then
                    pos_hash.SetKindAll(key_str, pins_arr[1]);
                    Save();
                end
                if (imgui.IsItemHovered()) then imgui.SetTooltip('Show these pins on every map (the checkboxes on a map set just that map)'); end
                imgui.SameLine();
                if (count_int > 0) then
                    if (imgui.SmallButton('Remove##mapnotes_guide_rm_' .. key_str)) then
                        Log(('Removed %d %s notes.'):fmt(RemoveGuide(key_str), GetGuideName(key_str)));
                    end
                    if (imgui.IsItemHovered()) then imgui.SetTooltip('Delete all of these notes (your own notes stay)'); end
                else
                    if (imgui.SmallButton('Add##mapnotes_guide_add_' .. key_str)) then
                        Log(('Added %d %s notes.'):fmt(AddGuide(key_str), GetGuideName(key_str)));
                    end
                end
            end
        end
        local paths_arr = { config_hash.show_paths ~= false };
        if (imgui.Checkbox('Path notes##mapnotes_mgr_paths', paths_arr)) then
            pos_hash.SetKindAll('paths', paths_arr[1]);
            Save();
        end
        if (imgui.IsItemHovered()) then imgui.SetTooltip('Show the notes (start pins and marks) of paths you saved with Record path, on every map'); end
        imgui.SameLine();
        local trails_arr = { config_hash.show_trails ~= false };
        if (imgui.Checkbox('Recorded paths##mapnotes_mgr_trails', trails_arr)) then
            pos_hash.SetKindAll('trails', trails_arr[1]);
            Save();
        end
        if (imgui.IsItemHovered()) then imgui.SetTooltip('Show the dots of paths you saved with Record path, on every map'); end
        imgui.SameLine();
        local mine_arr = { config_hash.show_mine ~= false };
        if (imgui.Checkbox('Your notes##mapnotes_mgr_mine', mine_arr)) then
            pos_hash.SetKindAll('mine', mine_arr[1]);
            Save();
        end
        if (imgui.IsItemHovered()) then imgui.SetTooltip('Show your own notes on every map'); end

        imgui.Separator();
        local zone_str = DrawZonePicker();
        if (zone_str ~= nil) then
            imgui.SameLine();
            if (imgui.Button('View##mapnotes_view_zone')) then ShowZoneMap(zone_str); end

            local notes_hash = GetNotes(zone_str);
            local ids_arr    = GetSortedIds(notes_hash);
            if (#ids_arr == 0) then
                imgui.TextUnformatted('No notes in this zone yet.');
            else
                if (imgui.Button('Show all##mapnotes_show_all')) then SetZoneShown(zone_str, true); end
                imgui.SameLine();
                if (imgui.Button('Hide all##mapnotes_hide_all')) then SetZoneShown(zone_str, false); end
                if (pos_hash.ZoneHasPaths(zone_str)) then
                    imgui.SameLine();
                    pos_hash.DrawPathsToggle(zone_str, 'mgr');
                end
                imgui.SameLine();
                imgui.TextDisabled('(tick a note to show it on the map)');
            end

            -- A long list goes in a scrolling area (about 12 rows tall) so the window stays a sane size.
            local list_rows_int = 12;
            local scroll_bool = #ids_arr > list_rows_int;
            if (scroll_bool) then
                local row_h = (imgui.GetFrameHeightWithSpacing ~= nil and imgui.GetFrameHeightWithSpacing()) or 23;
                -- The manager sizes itself to what's in it, so give the area a real width:
                -- wide enough for the longest row (checkbox, Edit, Delete, text) and a scrollbar.
                local text_w = 0;
                for _, id_str in ipairs(ids_arr) do
                    local t = (notes_hash[id_str].text or ''):gsub('%s+', ' '):sub(1, 40);
                    text_w = math.max(text_w, GetPair(imgui.CalcTextSize(t .. '  (placed when you visit)  (this character)')) or 0);
                end
                local list_w = Clamp(text_w + (pos_hash.ZoneHasPaths(zone_str) and 255 or 170), 320, 900);
                imgui.BeginChild('##mapnotes_mgr_list', { list_w, row_h * list_rows_int + 4 }, ImGuiChildFlags_Borders or ImGuiChildFlags_Border or true);
            end
            for _, id_str in ipairs(ids_arr) do
                local note_hash = notes_hash[id_str];
                local shown_arr = { note_hash.shown == true };
                if (imgui.Checkbox('##mapnotes_shown_' .. id_str, shown_arr)) then
                    note_hash.shown = shown_arr[1];
                    state_hash.dirty_bool = true;
                end
                if (imgui.IsItemHovered()) then imgui.SetTooltip('Show this note on the map'); end
                imgui.SameLine();
                local edit_bool = imgui.Button('Edit##' .. id_str);
                imgui.SameLine();
                local delete_bool = imgui.Button('Delete##' .. id_str);
                imgui.SameLine();
                -- Recorded paths: delete the whole path (start pin, dots and marks), after a second click.
                local delete_path_bool = false;
                if (pos_hash.NoteKind(note_hash) == 'paths') then
                    local key_str = zone_str .. ':' .. id_str;
                    if (state_hash.mgr_path_confirm_str == key_str) then
                        delete_path_bool = imgui.Button('Sure?##mapnotes_mgr_delpath_' .. id_str);
                        if (imgui.IsItemHovered()) then imgui.SetTooltip('Click again to delete this whole recorded path.'); end
                    else
                        if (imgui.Button('Delete path##mapnotes_mgr_delpath_' .. id_str)) then state_hash.mgr_path_confirm_str = key_str; end
                        if (imgui.IsItemHovered()) then imgui.SetTooltip('Delete this recorded path: its start pin, its dots and all its marks.'); end
                    end
                    imgui.SameLine();
                end
                local text_str = (note_hash.text:gsub('%s+', ' '):sub(1, 40));
                if (text_str == '') then text_str = '(empty)'; end
                if (note_hash.pending and not note_hash.guess) then text_str = text_str .. '  (placed when you visit)'; end
                if (note_hash.char) then text_str = text_str .. '  (this character)'; end
                local view_bool = imgui.Selectable(text_str .. '##mapnotes_goto_' .. id_str, IsHighlighted(zone_str, id_str));
                if (imgui.IsItemHovered()) then imgui.SetTooltip('Click to find this note on its map'); end

                if (view_bool) then ShowZoneMap(zone_str, id_str); end
                if (edit_bool) then OpenEditor(zone_str, id_str); end
                if (delete_bool) then DeleteNote(zone_str, id_str); end
                if (delete_path_bool) then
                    state_hash.mgr_path_confirm_str = nil;
                    pos_hash.DeletePath(zone_str, id_str);
                    break;      -- the list changed under us; it redraws next frame
                end
            end
            if (scroll_bool) then imgui.EndChild(); end
        end
    end
    imgui.End();
end

-- Beastmaster as the main job with the option on: the game's own
-- map is left alone when it opens, so its Widescan can be used. mapnotes does no scanning.
function pos_hash.KeepGameMap()
    return config_hash.bst_game_map ~= false and pos_hash.IsBst();
end

-- Opens the map window for the current zone when the game's map opens,
-- and closes it again when the game's map closes (if it opened that way).
local function FollowGameMap()
    if (menu_ptr_int == 0) then return; end
    local open_bool = IsMapOpen();
    if (config_hash.auto_open and open_bool and not state_hash.map_was_open_bool
        and pos_hash.gmap == nil and not pos_hash.KeepGameMap()) then
        if (not state_hash.viewer_open_bool[1]) then
            local zone_str = GetZone();
            if (zone_str ~= nil) then
                OpenViewer(zone_str);
                state_hash.viewer_auto_bool = true;
            end
        end
        -- Instead of it, not next to it: close the game's map right away (see pos_hash.ShutGameMap).
        if (config_hash.replace_map ~= false and state_hash.viewer_open_bool[1]) then
            state_hash.viewer_auto_bool = false;     -- ours stays open when the game's closes
            pos_hash.shut_at, pos_hash.shut_stage, pos_hash.shut_seen = pos_hash.Now(), 'map', nil;
            -- The menu the map was opened from (the main menu): closed too once it comes back.
            pos_hash.shut_from = pos_hash.last_menu;
        end
    elseif (not open_bool and state_hash.map_was_open_bool and state_hash.viewer_auto_bool) then
        state_hash.viewer_open_bool[1] = false;
        state_hash.viewer_auto_bool = false;
    end
    state_hash.map_was_open_bool = open_bool;
    if (not open_bool and pos_hash.shut_at == nil) then pos_hash.last_menu = GetMenuName(); end
    pcall(pos_hash.ShutGameMap, 'tick');       -- moves the stages along even between input polls
end

local function ShowHelp()
    Log('/mn                - open or close the notes manager');
    Log('/mn map            - open or close the map for this zone (the game\'s /map does too)');
    Log('/mn mini           - turn the minimap on or off (it stays open; Full / Mini switch between them)');
    Log('/mn charonly       - new notes: shared by all your characters (normal) or this character only');
    Log('/mn add [text]     - add a note in this zone');
    Log('/mn rec            - record your path as a note (also the Record path button); a dot every 2 s while you move');
    Log('   /mn rec mark [what to do] - mark your target (NPC, door, ???) or your spot   /mn rec undo - remove the last mark');
    Log('   /mn rec name <text> | details <text> | color <color> | pause | resume | save | cancel');
    Log('/mn show|hide      - show or hide every note in this zone (recorded paths keep their own toggle)');
    Log('/mn size <8-48>    - set the note text size');
    Log('/mn autoopen       - toggle using this map instead of the game map');
    Log('/mn me|party|alliance - toggle the markers for you, your party or your alliance');
    Log('/mn mobs|npcs|pcs  - toggle the dots for enemies, NPCs or other players');
    Log('/mn paths          - toggle showing recorded paths (their dots and their notes)');
    Log('/mn grid           - toggle your grid square (like J-6) above your arrow');
    Log('/mn rulers         - toggle keeping the grid letters and numbers in view at the full map\'s edges');
    Log('/mn fade <0-100>   - how visible your marker stays while you target something (100 = no fade)');
    Log('/mn pad            - toggle LT / RT on an Xbox controller flipping the full map');
    Log('/mn clearmine      - back up and remove all your own notes (wiki notes stay)');
    Log('/mn restoremine    - bring back the notes from the last backup');
    Log('/mn search [text]  - find notes, EXP camps and coffer spots');
    Log('/mn wiki add|remove expcamps|cureburn|bstburn|bstsolo|coffers|clamming - add or remove the wiki notes');
    Log('/mn partylist      - open or close the party locations list (also /mn pl)');
    Log('/mn nm [name]      - open or close the NM timers (kill times, windows, placeholder repops)');
    Log('/mn nmalerts       - toggle chat alerts for NM kills, pops and open windows');
    Log('/mn follow         - toggle keeping the map centered on you');
    Log('/mn far            - toggle asking the server where far-away party members are');
    Log('/mn route          - toggle the line to a note following walkable paths');
    Log('/mn tline          - toggle the walking line to what you target');
    Log('/mn ping           - toggle the party ping when the full map opens');
    Log('/mn typing         - toggle hiding Map Notes windows while you type in chat');
    Log('/mn where          - print your floor and map spot (troubleshooting)');
    Log('/mn menu           - print the open menu name (troubleshooting)');
end

---------------------------------------------------------------------------
-- Entry Point
---------------------------------------------------------------------------
do
    local ok_bool, err = pcall(state_hash.share.LoadAll);
    if (not ok_bool) then Log('Could not load the shared notes: ' .. tostring(err)); end
end
MigrateNotes();
AddNewGuides();

settings.register('settings', 'settings_update', function (new_hash)
    if (new_hash ~= nil) then
        -- The last character's shared notes are written before switching.
        pcall(state_hash.share.Write);
        config_hash = new_hash;
        pos_hash.mini_char_changed = true;      -- the minimap moves to this character's spot
        state_hash.view_zone_str = nil;
        state_hash.edit_hash = nil;
        state_hash.dirty_bool = false;
        local ok_bool, err = pcall(state_hash.share.LoadAll);
        if (not ok_bool) then Log('Could not load the shared notes: ' .. tostring(err)); end
        MigrateNotes();
        AddNewGuides();
    end
end);

ashita.events.register('command', 'mapnotes_command_cb', function (e)
    local args_arr = e.command:args();

    -- The game's /map command opens this map instead (turn off with /mn autoopen).
    -- While the Game map button is at work, /map is the game's.
    if (config_hash.auto_open and pos_hash.gmap == nil and #args_arr == 1 and args_arr[1]:lower() == '/map') then
        e.blocked = true;
        local zone_str = GetZone();
        if (state_hash.viewer_open_bool[1] and state_hash.viewer_zone_str == zone_str) then
            state_hash.viewer_open_bool[1] = false;
        else
            ShowZoneMap(zone_str);
        end
        return;
    end

    if (#args_arr == 0 or not args_arr[1]:any('/mapnotes', '/mn')) then return; end
    e.blocked = true;

    local action_str = (args_arr[2] or ''):lower();

    if (action_str == '') then
        state_hash.manager_open_bool[1] = not state_hash.manager_open_bool[1];
        state_hash.view_zone_str = nil;     -- always open on the current zone
    elseif (action_str == 'map' or action_str == 'view') then
        if (state_hash.viewer_open_bool[1] and state_hash.viewer_zone_str == GetZone()) then
            state_hash.viewer_open_bool[1] = false;
        else
            ShowZoneMap(GetZone());
        end
    elseif (action_str == 'charonly' or action_str == 'char') then
        config_hash.new_char = not config_hash.new_char;
        Save();
        Log(config_hash.new_char and 'New notes are for this character only. Each note can be changed in its editor.'
            or 'New notes are shared by all your characters.');
    elseif (action_str == 'mini' or action_str == 'minimap') then
        config_hash.minimap_on = not config_hash.minimap_on;
        Save();
        Log('Minimap: ' .. (config_hash.minimap_on and 'on' or 'off'));
    elseif (action_str == 'add') then
        local text_str = #args_arr > 2 and table.concat(args_arr, ' ', 3) or nil;
        AddNote(text_str);
    elseif (action_str == 'rec' or action_str == 'record') then
        local sub_str  = (args_arr[3] or ''):lower();
        local rest_str = #args_arr > 3 and table.concat(args_arr, ' ', 4) or '';
        local color_str = dot_color_hash[(args_arr[4] or ''):lower()] ~= nil and (args_arr[4] or ''):lower() or nil;
        if (sub_str == 'cancel' or sub_str == 'stop') then
            RecCancel();
            return;
        end
        if (sub_str == '' or sub_str == 'start') then
            RecStart();
            return;
        end
        -- Marking or naming starts a recording; the rest needs one that's going.
        local starts_bool = sub_str == 'mark' or sub_str == 'npc' or sub_str == 'door' or sub_str == 'color' or sub_str == 'colour'
            or sub_str == 'name' or sub_str == 'title' or sub_str == 'details' or sub_str == 'detail' or sub_str == 'text';
        if (state_hash.rec_hash == nil) then
            if (starts_bool) then RecStart();
            elseif (sub_str == 'pause' or sub_str == 'resume' or sub_str == 'undo' or sub_str == 'save' or sub_str == 'done') then
                Log('Nothing is being recorded. /mn rec starts a recording.');
                return;
            else ShowHelp(); return; end
        end
        local rec_hash = state_hash.rec_hash;
        if (rec_hash == nil) then return; end
        if (sub_str == 'mark' or sub_str == 'npc' or sub_str == 'door') then
            RecMark(rest_str);
        elseif (sub_str == 'pause' or sub_str == 'resume') then
            rec_hash.paused_bool = (sub_str == 'pause');
            Log('Recording ' .. (rec_hash.paused_bool and 'paused' or 'resumed'));
        elseif (sub_str == 'color' or sub_str == 'colour') then
            if (color_str == nil) then
                Log('Colors: red blue green yellow orange purple pink cyan white black.');
            else
                rec_hash.color_str = color_str;
                Log('Path color: ' .. color_str);
            end
        elseif (sub_str == 'name' or sub_str == 'title') then
            rec_hash.name_arr[1] = rest_str;
            Log('Note name: ' .. rest_str);
        elseif (sub_str == 'details' or sub_str == 'detail' or sub_str == 'text') then
            rec_hash.details_arr[1] = rest_str;
            Log('Note details: ' .. rest_str);
        elseif (sub_str == 'undo') then
            if (#rec_hash.marks_arr > 0) then
                table.remove(rec_hash.marks_arr);
                Log(('Removed the last mark (%d left).'):fmt(#rec_hash.marks_arr));
            end
        elseif (sub_str == 'save' or sub_str == 'done') then
            RecSave();
        else
            ShowHelp();
        end
    elseif (action_str == 'show' or action_str == 'on') then
        SetZoneShown(GetZone(), true);
    elseif (action_str == 'hide' or action_str == 'off') then
        SetZoneShown(GetZone(), false);
    elseif (action_str == 'size' and tonumber(args_arr[3]) ~= nil) then
        SetFontSize(tonumber(args_arr[3]));
    elseif (action_str == 'rulers') then
        config_hash.grid_rulers = config_hash.grid_rulers == false;
        Save();
        Log('Grid letters and numbers kept at the map edges: ' .. tostring(config_hash.grid_rulers));
    elseif (action_str == 'fade') then
        local n = tonumber(args_arr[3]);
        if (n ~= nil) then config_hash.me_fade = Clamp(math.floor(n + 0.5), 0, 100); Save(); end
        Log(('Your marker while targeting: %d%% visible (100 = no fade).'):fmt(Clamp(config_hash.me_fade or 35, 0, 100)));
    elseif (action_str == 'autoopen') then
        config_hash.auto_open = not config_hash.auto_open;
        Save();
        Log('Use this map instead of the game map: ' .. tostring(config_hash.auto_open));
    elseif (action_str == 'me' or action_str == 'party' or action_str == 'alliance' or action_str == 'follow' or action_str == 'far' or action_str == 'route' or action_str == 'typing'
            or action_str == 'mobs' or action_str == 'npcs' or action_str == 'pcs' or action_str == 'paths' or action_str == 'grid' or action_str == 'pad' or action_str == 'ping' or action_str == 'tline') then
        local key_str = (action_str == 'follow' and 'follow_me') or (action_str == 'far' and 'far_party') or (action_str == 'route' and 'walk_route') or (action_str == 'typing' and 'hide_typing')
                     or (action_str == 'grid' and 'grid_on_me') or (action_str == 'pad' and 'pad_map') or (action_str == 'ping' and 'ping_on_open') or (action_str == 'tline' and 'target_line') or ('show_' .. action_str);
        config_hash[key_str] = not config_hash[key_str];
        if (key_str == 'show_paths') then       -- the paths' notes and their dots
            pos_hash.SetKindAll('paths', config_hash.show_paths);
            pos_hash.SetKindAll('trails', config_hash.show_paths);
        end
        if (config_hash['mini_' .. key_str] ~= nil) then config_hash['mini_' .. key_str] = config_hash[key_str]; end   -- both maps
        Save();
        Log(('%s: %s'):fmt(key_str, tostring(config_hash[key_str])));
    elseif (action_str == 'wiki' and ((args_arr[3] or ''):lower() == 'add' or (args_arr[3] or ''):lower() == 'remove') and GetGuides()[(args_arr[4] or ''):lower()] ~= nil) then
        local key_str = args_arr[4]:lower();
        if (args_arr[3]:lower() == 'add') then
            Log(('Added %d %s notes.'):fmt(AddGuide(key_str), GetGuideName(key_str)));
        else
            Log(('Removed %d %s notes.'):fmt(RemoveGuide(key_str), GetGuideName(key_str)));
        end
    elseif (action_str == 'clearmine') then
        if (BackupAndClearMine() == 0) then Log('You have no notes of your own to remove.'); end
    elseif (action_str == 'restoremine') then
        RestoreMine();
    elseif (action_str == 'search' or action_str == 'find') then
        state_hash.search_open_bool[1] = true;
        if (#args_arr > 2) then state_hash.search_text_arr[1] = table.concat(args_arr, ' ', 3); end
    elseif (action_str == 'partylist' or action_str == 'pl') then
        state_hash.party_open_bool[1] = not state_hash.party_open_bool[1];
    elseif (action_str == 'nm' or action_str == 'nms' or action_str == 'timers' or action_str == 'tod') then
        if (#args_arr > 2) then
            nm_hash.open_bool[1] = true;
            nm_hash.filter_arr[1] = table.concat(args_arr, ' ', 3);
            nm_hash.show_str = 'all';
        else
            nm_hash.open_bool[1] = not nm_hash.open_bool[1];
        end
    elseif (action_str == 'nmalerts') then
        config_hash.nm_alerts = not config_hash.nm_alerts;
        Save();
        Log('NM chat alerts: ' .. tostring(config_hash.nm_alerts));
    elseif (action_str == 'where') then
        local zone_str = GetZone();
        if (zone_str == nil) then return; end
        local people_arr = GetPeople(zone_str, true);
        local me_hash = people_arr[1];
        local pic_int, mx_num, my_num = GetMySpot(zone_str);
        Log(('Zone %s, game maps found: %d, position: %s, game floor: %s, map picture: %s, spot: %s'):fmt(
            zone_str, #GetGameZoneMaps(tonumber(zone_str)),
            me_hash and ('%.1f, %.1f, %.1f'):fmt(me_hash.x, me_hash.y, me_hash.z) or '?',
            me_hash and tostring(GetGameFloor(me_hash.x, me_hash.y, me_hash.z)) or '?',
            tostring(pic_int), mx_num and ('%.3f, %.3f'):fmt(mx_num, my_num) or '?'));
    elseif (action_str == 'menu') then
        Log(('Open menu: "%s"'):fmt(GetMenuName()));
    else
        ShowHelp();
    end
end);

-- Escape on the keyboard (or B on a controller, full map only) closes the note editor and
-- then the map window, like the game's own windows. Returns true if the press
-- should be kept from the game.
local function CloseTopWindow()
    if (state_hash.edit_hash ~= nil) then
        state_hash.edit_hash = nil;
        Save();
        return true;
    end
    if (state_hash.viewer_open_bool[1]) then
        state_hash.viewer_open_bool[1] = false;
        state_hash.viewer_auto_bool = false;
        -- If the game's map is open too, let the press reach the game so it closes as well.
        return not (menu_ptr_int ~= 0 and IsMapOpen());
    end
    if (state_hash.search_open_bool[1]) then
        state_hash.search_open_bool[1] = false;
        return true;
    end
    if (state_hash.party_open_bool[1]) then
        state_hash.party_open_bool[1] = false;
        return true;
    end
    if (nm_hash.open_bool[1]) then
        nm_hash.open_bool[1] = false;
        return true;
    end
    return false;
end

local function AnyWindowOpen()
    return state_hash.edit_hash ~= nil or state_hash.viewer_open_bool[1] or state_hash.party_open_bool[1] or state_hash.search_open_bool[1] or nm_hash.open_bool[1];
end

local vk_escape_int  = 0x1B;
ashita.events.register('key', 'mapnotes_key_cb', function (e)
    if (e.wparam ~= vk_escape_int) then return; end
    if (state_hash.typing_bool or ChatInputOpen()) then return; end     -- Escape belongs to the chat line
    if (bit.band(e.lparam, 0x80000000) ~= 0) then return; end     -- key up
    if (bit.band(e.lparam, 0x40000000) ~= 0) then                 -- held key repeating
        if (AnyWindowOpen()) then e.blocked = true; end
        return;
    end
    if (os.clock() - (state_hash.esc_at or -1) < 0.3) then
        if (AnyWindowOpen()) then e.blocked = true; end
        return;     -- this press was already handled below
    end
    state_hash.esc_at = os.clock();
    if (CloseTopWindow()) then e.blocked = true; end
end);

-- The game reads Escape through DirectInput, and with a Map Notes window in front the
-- window message above may never arrive, so Escape is also caught here (one close per press).
local dik_escape_int = 0x01;
ashita.events.register('key_data', 'mapnotes_key_data_cb', function (e)
    if (e.key ~= dik_escape_int) then return; end
    if (pos_hash.Now() - (pos_hash.shut_pressed_at or -9) < 0.4) then return; end   -- our own press closing the game's map
    if (not e.down) then return; end
    if (state_hash.typing_bool or ChatInputOpen()) then return; end
    if (os.clock() - (state_hash.esc_at or -1) < 0.3) then
        if (AnyWindowOpen()) then e.blocked = true; end
        return;
    end
    state_hash.esc_at = os.clock();
    if (CloseTopWindow()) then e.blocked = true; end
end);

-- B on an Xbox controller (XInput button 13, same numbering tCrossBar uses) closes the full
-- map: the note editor first if it's open, then the map. Only while the full map is open;
-- otherwise B goes to the game as usual. Turn it off in the manager (pad_close).
ashita.events.register('xinput_button', 'mapnotes_xinput_cb', function (e)
    if (e.button ~= 13 or not config_hash.pad_close) then return; end
    if (pos_hash.Now() - (pos_hash.shut_pressed_at or -9) < 0.4) then return; end   -- our own press closing the game's map
    if (e.state ~= 1) then
        -- Swallow the release too if we swallowed the press.
        if (state_hash.b_blocked_bool) then e.blocked = true; state_hash.b_blocked_bool = false; end
        return;
    end
    if (ChatInputOpen() or not state_hash.viewer_open_bool[1]) then return; end
    if (CloseTopWindow()) then
        e.blocked = true;
        state_hash.b_blocked_bool = true;
    end
end);

-- The whole controller state, every poll: LT / RT on the full map.
-- Closing the game's own map when it opens (Map from the main menu), so ours shows instead.
-- An addon can't stop that map from opening, so mapnotes presses cancel for you: Escape on
-- the keyboard state the game reads, and if the map is still open a moment later, B on the
-- controller. Each is held for about 0.1 s, then let go, and it gives up after 0.8 s.
-- Once the map is closed, the game brings back the menu it was opened from (the main menu)
-- a second or two later. mapnotes waits up to 4 s for that same menu to show again and
-- closes it the same way. Nothing is pressed for any other menu, or once both are closed.
-- Stages: 'map' (closing the map), 'wait' (for the menu to come back), 'menu' (closing it).
function pos_hash.ShutDone()
    pos_hash.shut_at, pos_hash.shut_stage, pos_hash.shut_seen = nil, nil, nil;
end
function pos_hash.ShutGameMap(kind_str)
    local at = pos_hash.shut_at;
    if (at == nil) then return false; end
    local now_num = pos_hash.Now();
    local t = now_num - at;
    local stage_str = pos_hash.shut_stage or 'map';
    local from_str = pos_hash.shut_from or '';
    if (stage_str == 'map') then
        if (not IsMapOpen()) then
            if (t < 0.15) then return false; end            -- let our press finish first
            if (from_str == '' or from_str:find('map', 1, true)) then pos_hash.ShutDone(); return false; end
            pos_hash.shut_stage, pos_hash.shut_at, pos_hash.shut_seen = 'wait', now_num, nil;
            return false;
        end
    elseif (stage_str == 'wait') then
        if (t > 4) then pos_hash.ShutDone(); return false; end
        if (GetMenuName() == from_str) then
            -- Shown steadily for a moment (not mid-animation): close it.
            pos_hash.shut_seen = pos_hash.shut_seen or now_num;
            if (now_num - pos_hash.shut_seen >= 0.2) then
                pos_hash.shut_stage, pos_hash.shut_at = 'menu', now_num;
            end
        else
            pos_hash.shut_seen = nil;
        end
        return false;
    else
        if (GetMenuName() ~= from_str) then
            if (t > 0.15) then pos_hash.ShutDone(); end
            return false;
        end
    end
    if (t > 0.8) then pos_hash.ShutDone(); return false; end
    local press_bool;
    if (kind_str == 'key') then press_bool = t >= 0.05 and t < 0.15;
    elseif (kind_str == 'pad') then press_bool = t >= 0.35 and t < 0.45;   -- the controller only if Escape didn't do it
    else return false; end
    if (press_bool) then pos_hash.shut_pressed_at = now_num; end
    return press_bool;
end

ashita.events.register('key_state', 'mapnotes_key_state_cb', function (e)
    if (not pos_hash.ShutGameMap('key')) then return; end
    pcall(function ()
        local ptr = e.data_modified_raw or e.data_raw or e.data_modified or e.data;
        if (type(ptr) == 'number' or type(ptr) == 'cdata' or type(ptr) == 'userdata') then
            ffi.cast('uint8_t*', ptr)[dik_escape_int] = 0x80;
        end
    end);
end);

ashita.events.register('xinput_state', 'mapnotes_xinput_state_cb', function (e)
    if (pos_hash.ShutGameMap('pad') and e.state_modified ~= nil) then
        pcall(function ()
            local g = ffi.cast('mapnotes_xstate_t*', e.state_modified).Gamepad;
            g.wButtons = bit.bor(g.wButtons, 0x2000);
        end);
    end
    local ok_bool, err_str = pcall(pos_hash.PadState, e);
    if (not ok_bool and not pos_hash.pad_err) then
        pos_hash.pad_err = true;
        Log('Controller on the map: ' .. tostring(err_str));
    end
end);

ashita.events.register('d3d_present', 'mapnotes_present_cb', function ()
    state_hash.combo_was_open_bool = state_hash.combo_open_bool;
    state_hash.combo_open_bool = false;
    FollowGameMap();
    pos_hash.GameMapTick();
    -- While you type in the game's chat line, Map Notes windows step aside so the chat shows.
    local typing_bool = config_hash.hide_typing and ChatInputOpen();
    state_hash.typing_bool = typing_bool;
    TrackNpcNotes(GetZone());
    PlacePendingNotes(GetZone());
    if (state_hash.viewer_open_bool[1]) then PlacePendingNotes(state_hash.viewer_zone_str); end
    RequestFarSpots();
    NmScan();
    NmTick();
    pcall(RecTick);
    pcall(state_hash.share.Tick);
    -- The minimap stays up while you type (it doesn't cover the chat line).
    pos_hash.ctx = 'mini';
    DrawMinimap();
    pos_hash.ctx = 'full';
    if (not typing_bool) then
        DrawViewer();
        DrawPartyWindow();
        DrawSearchWindow();
        DrawNmWindow();
        DrawRecorder();
        -- The manager after the map windows so it stays in front of them (the note editor,
        -- often opened from the manager, goes in front of it).
        DrawManager();
        DrawEditor();
    end
    UpdateHudHiding();

    -- Write to disk once the mouse is released, not on every frame of a drag.
    -- While a text box is in use, at most every 2 seconds: a save writes every shared note.
    if (state_hash.dirty_bool and not imgui.IsMouseDown(0)) then
        local typing_note_bool = imgui.IsAnyItemActive ~= nil and imgui.IsAnyItemActive();
        if (not typing_note_bool or pos_hash.Now() - (state_hash.saved_at or 0) >= 2) then
            state_hash.saved_at = pos_hash.Now();
            Save();
        end
    end
end);

-- Where far-away party and alliance members are (answer to the map's request).
-- 0x04 server id (uint32), 0x08 zone (int16), 0x0C x, 0x10 height, 0x14 y (floats).
ashita.events.register('packet_in', 'mapnotes_packet_in_cb', function (e)
    if (e.id == 0x029) then pcall(NmOnPacket, e); return; end
    if (e.id == 0x00A) then pcall(pos_hash.OnZoneIn, e); return; end
    if (e.id ~= 0xA0 or e.size < 0x18) then return; end
    pcall(function ()
        local ptr = ffi.cast('const uint8_t*', e.data);
        local id_int   = ffi.cast('const uint32_t*', ptr + 0x04)[0];
        local zone_int = ffi.cast('const int16_t*', ptr + 0x08)[0];
        local x_num    = ffi.cast('const float*', ptr + 0x0C)[0];
        local h_num    = ffi.cast('const float*', ptr + 0x10)[0];
        local y_num    = ffi.cast('const float*', ptr + 0x14)[0];
        far_hash[tonumber(id_int)] = { zone_str = tostring(zone_int), x = x_num, y = y_num, z = h_num, at = pos_hash.Now() };
    end);
end);

ashita.events.register('unload', 'mapnotes_unload_cb', function ()
    if (state_hash.hid_fonts_bool) then SetFontsVisible(true); end
    ReleaseTextures();
    Save();
end);
