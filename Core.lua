-- GearRack: gear sets in ClassicAPI's set store, sets that put themselves on,
-- and two bars of the gear you wear. Doc headings are ClassicAPI's docs/api;
-- "FrameXML" is the client's own code.
if not CLASSIC_API_VERSION then error("GearRack needs ClassicAPI.", 0) end

local _, GR = ...
GearRack = {}
GearRackDB = GearRackDB or {} -- restored first: LoadSavedVariablesFirst
local db = GearRackDB

-- The bars and the switches start before the page registers, so their
-- defaults are written here; `when` and `target` are the pages' (Auto.lua).
GR.DEFAULTS = { gearBar = "ACROSS", trinketBar = "DOWN", readyAlert = true, auto = false, byTarget = false, minimap = true }
for key, value in pairs(GR.DEFAULTS) do
    if db[key] == nil then db[key] = value end
end
db.when, db.target, db.slots = db.when or {}, db.target or {}, db.slots or { 16, 17, 18 }
db.ammo, db.trinkets, db.angles, db.hidden = db.ammo or {}, db.trinkets or {}, db.angles or {}, db.hidden or {}
db.queue = db.queue or {}
for slot = 13, 14 do db.queue[slot] = db.queue[slot] or { on = false, list = {} } end
-- KP-64: one sweep clears every saved key nothing owns.
local OWNED = { gearBar = 1, trinketBar = 1, readyAlert = 1, auto = 1, byTarget = 1, minimap = 1, when = 1, target = 1, slots = 1,
    before = 1, ammo = 1, trinkets = 1, angles = 1, queue = 1, hidden = 1, current = 1 }
for key in pairs(db) do
    if not OWNED[key] then db[key] = nil end
end

GR.WEAPON = { [16] = true, [17] = true, [18] = true } -- what changes in combat
GR.OTHER = { [11] = 12, [12] = 11, [13] = 14, [14] = 13 } -- right-click: the other ring or trinket

GR.MEDIA = "Interface\\AddOns\\GearRack\\media\\" -- GearRack-Icon: the purple gear of 1.x; GearRack-Trinkets: .dev/make_trinkets_icon.py

function GR.Print(text) DEFAULT_CHAT_FRAME:AddMessage("|cffff9e38GearRack|r: " .. text) end

-- The GUID of the item worn in a slot (### C_Item.GetItemGUID).
local worn = {}
function GR.Worn(slot)
    worn.equipmentSlotIndex = slot
    return C_Item.GetItemGUID(worn)
end

-- A set's icon as the store keeps it (a basename) or a full path.
function GR.Icon(icon)
    if icon and not string.find(icon, "\\", 1, true) then return "Interface\\Icons\\" .. icon end
    return icon
end

-- The sets by name, read again after EQUIPMENT_SETS_CHANGED.
local sorted, names, stale = {}, {}, true
local function ByName(a, b) return names[a] < names[b] end
function GR.SetsStale() stale = true end -- after our own change, before its event
function GR.Sets()
    if stale then
        stale = false
        table.wipe(sorted)
        table.wipe(names)
        for _, id in ipairs(C_EquipmentSet.GetEquipmentSetIDs()) do
            names[id] = C_EquipmentSet.GetEquipmentSetInfo(id)
            sorted[#sorted + 1] = id
        end
        table.sort(sorted, ByName)
    end
    return sorted, names
end

-- What waits: one item per slot (K8), and the set that goes on as far as it can
-- now and the rest when what stops it is over (K2).
local want, tries = {}, {}
GR.want = want
local pending, single, phase, goes, told -- the set, a target's?, the stage, its goes, the combat line said

-- What ends a wait is heard only while something waits: at rest, combat's end
-- and a swap's end wake nothing.
local events = CreateFrame("Frame")
local WAITING = { "ITEM_LOCK_CHANGED", "PLAYER_ALIVE", "PLAYER_UNGHOST", "BAG_UPDATE_DELAYED", "PLAYER_REGEN_ENABLED",
    "EQUIPMENT_SWAP_FINISHED", "PLAYER_EQUIPMENT_CHANGED" }
local CAST_END = { "UNIT_SPELLCAST_STOP", "UNIT_SPELLCAST_CHANNEL_STOP" } -- ### UNIT_SPELLCAST_* events
local listening
local function Listen()
    local on = (pending or next(want)) and true or false
    if on == listening then return end
    listening = on
    for _, e in ipairs(WAITING) do
        if on then events:RegisterEvent(e) else events:UnregisterEvent(e) end
    end
    for _, e in ipairs(CAST_END) do
        if on then events:RegisterUnitEvent(e, "player") else events:UnregisterEvent(e) end
    end
end

-- A cast or a channel of yours (### C_Spell.UnitCastingInfo, ChannelInfo). GearRack
-- 1.x measured in play that one (mounting, gathering herbs) does not stop a weapon
-- swap; the armor waited for its end, as here (that part not measured).
local function Busy() return C_Spell.CastingInfo() or C_Spell.ChannelInfo() end

-- A location code (### C_EquipmentSet.GetItemLocations: bits 0-7 the slot, 8-15
-- the bag, the BAGS bit for a bag) as an item location for C_Item; nil for 1
-- ignored, 0 saved empty, -1 missing, and the bank.
local inBag, inSlot = {}, {}
function GR.Location(at)
    if at < 2 or math.floor(at / ITEM_INVENTORY_LOCATION_BANK) % 2 == 1 then return end
    if math.floor(at / ITEM_INVENTORY_LOCATION_BAGS) % 2 == 1 then
        inBag.bagID, inBag.slotIndex = math.floor(at / 256) % 256, at % 256
        return inBag
    end
    inSlot.equipmentSlotIndex = at % 256
    return inSlot
end

-- Whether a slot of the set is not in place yet; `part` "weapons" or "armor"
-- looks at those only (### C_EquipmentSet.GetItemLocations: 0 saved empty,
-- 1 ignored, -1 missing, also an item in the closed bank).
function GR.OutOfPlace(id, part)
    for slot, at in pairs(C_EquipmentSet.GetItemLocations(id)) do
        local mine = not part or (part == "weapons") == (GR.WEAPON[slot] or false)
        if mine and at ~= 1 and at ~= -1 then
            if at == 0 then
                if GetInventoryItemLink("player", slot) then return true end
            elseif at ~= ITEM_INVENTORY_LOCATION_PLAYER + slot then
                return true
            end
        end
    end
end

-- ClassicAPI's lock events fire inside its calls (Mail, 2026-11-17): a lock
-- our own call makes is no reason to try again.
local calling

-- K22: the set's ammo, which ClassicAPI's sets do not hold (slots 1-19), by item ID.
-- EquipItemByName without dstSlot equips ammo: the client's routine asks the server to
-- set the ammo when the item is a projectile (WoW.exe 1.12.1, 0x5E1480).
-- The worn ammo's ID: ### C_Item.GetItemInfoInstant reads it from the link
-- (### GetInventoryItemID names slots from 1).
function GR.AmmoID()
    local link = GetInventoryItemLink("player", 0)
    return link and (C_Item.GetItemInfoInstant(link))
end
local function Ammo(id)
    local ammo = db.ammo[C_EquipmentSet.GetEquipmentSetInfo(id)]
    if ammo and ammo > 0 and GR.AmmoID() ~= ammo and C_Item.GetItemCount(ammo) > 0 then C_Item.EquipItemByName(ammo) end
end
-- The sets our own call starts, until their EQUIPMENT_SWAP_PENDING: set
-- before the call, so it holds whether the event comes inside it or after.
local ours = {}
local function Wear(id)
    calling = true
    ours[id] = true
    if not C_EquipmentSet.UseEquipmentSet(id) then ours[id] = nil end
    Ammo(id)
    calling = nil
end

-- During a cast or channel: the set's weapons that wait in the bags, one by one
-- (C_Item.EquipItemByName, the call 1.x measured through casts). A weapon in
-- another worn slot waits with the armor: the set's own swap puts all of it right
-- at the end. Without `send`, only whether one would go.
local function Weapons(id, send)
    local any
    for slot, at in pairs(C_EquipmentSet.GetItemLocations(id)) do
        local where = GR.WEAPON[slot] and GR.Location(at)
        if where and where.bagID then
            any = true
            if send then
                calling = true
                C_Item.EquipItemByName(C_Item.GetItemGUID(where), slot)
                calling = nil
            end
        end
    end
    return any
end

-- K2: a set goes on as far as it can now, and what cannot waits for what stops
-- it: death, a swap running, a locked item or an item on the cursor (all of it);
-- combat (the armor; ClassicAPI moves the weapons only); a cast or channel (the
-- armor, and a weapon from another worn slot). Up to three goes at each stage: one
-- weapon can stay behind in a swap (the MC play, 2026-11-22). A set for a target
-- (`single`) is what can go on now: nothing after combat or death, no combat line.
local function Go()
    local id = pending
    local name = id and C_EquipmentSet.GetEquipmentSetInfo(id)
    if not name then pending = nil; return end
    if UnitIsDeadOrGhost("player") then
        if single then pending = nil end
        return
    end
    if not C_EquipmentSet.CanUseEquipmentSets() or C_EquipmentSet.EquipmentSetContainsLockedItems(id)
        or CursorHasItem() then return end
    local now = UnitAffectingCombat("player") and "fight" or Busy() and "cast" or "free"
    if now ~= phase then phase, goes = now, 0 end
    if now == "free" then
        if not GR.OutOfPlace(id) then pending = nil; return end -- all of it is on
    elseif now == "fight" then
        if not GR.OutOfPlace(id, "weapons") then
            if single then pending = nil end
            return
        end
    elseif not Weapons(id) then
        return -- the rest at the cast's end
    end
    if goes == 3 then
        if now == "cast" or (now == "fight" and not single) then return end -- the rest after it
        pending = nil
        GR.Print("Could not put on all of " .. name .. ".")
        return
    end
    goes = goes + 1
    if now == "cast" then Weapons(id, true) else Wear(id) end
    if now == "fight" and not single and not told and GR.OutOfPlace(id, "armor") then
        told = true
        GR.Print("The rest of the set follows when combat ends.")
    end
end

-- A set worn by hand (not `once`, not a `situation`) is the one the Sets button
-- names (`current`, as 1.x's CurrentSet), and it stops the queues of the trinket
-- slots it holds, as TrinketMenu's manual choices do. The latest set wins.
local function ByHand(id)
    db.current = C_EquipmentSet.GetEquipmentSetInfo(id)
    GR.QueueSet(id)
    GR.SetsChanged()
end
function GR.UseSet(id, once, situation)
    if not once and not situation then ByHand(id) end
    pending, single, phase, told = id, once, nil, nil
    Go()
    Listen()
end

-- GAP: ClassicAPI's set button (### WEAR_EQUIPMENT_SET; Util/EquipmentManager.lua)
-- refuses while you cast or an item of the set is locked: "You can't do that right
-- now". GearRack 1.x's set macros swapped through casts, so the button is a GearRack
-- choice that waits for what stops it. A DLL should let a set button wait instead.
function EquipmentManager_EquipSet(setID) GR.UseSet(setID) end

-- A set that another hand started: an /equipset macro line, another addon. It is
-- a set worn by hand: its ammo, and what that swap could not do is finished by Go.
local function Others(id)
    ByHand(id)
    calling = true
    Ammo(id)
    calling = nil
    pending, single, phase, told = id, nil, nil, nil
    if UnitAffectingCombat("player") and GR.OutOfPlace(id, "armor") then
        told = true
        GR.Print("The rest of the set follows when combat ends.")
    end
    Listen()
end

-- K8: a choice is tried now, or when what stops it is over: combat and a cast for
-- armor, death, a lock, a set swap. Done when the slot shows the item.
local function Try(slot)
    local guid = want[slot]
    if GR.Worn(slot) == guid then want[slot] = nil; return end
    if UnitIsDeadOrGhost("player") or (not GR.WEAPON[slot] and (UnitAffectingCombat("player") or Busy()))
        or not C_EquipmentSet.CanUseEquipmentSets() or C_Item.IsLocked(guid) then return end
    if tries[slot] == 3 then
        want[slot] = nil
        GR.Print("Could not put on " .. (C_Item.GetItemLink(guid) or "the item") .. ".")
        return
    end
    tries[slot] = tries[slot] + 1
    calling = true
    C_Item.EquipItemByName(guid, slot)
    calling = nil
end

local function TryAll()
    for slot in pairs(want) do
        Try(slot)
        if not want[slot] then GR.Redraw(slot) end
    end
    Listen()
end
local function Wake()
    Go()
    TryAll()
end
-- Made once: passed again it makes nothing (### C_FunctionContainers.CreateCallback).
local wakeLater = C_FunctionContainers.CreateCallback(Wake)

-- A choice by hand (`auto` nil) while a situation holds is kept for its end (K14).
-- The same choice again, while it waits, cancels it.
-- A trinket chosen by hand stops that slot's queue (K20).
function GR.Choose(slot, guid, auto)
    if not auto and db.before then db.before[slot] = guid end
    if not auto and db.queue[slot] then GR.QueueOff(slot) end
    if want[slot] == guid and not auto then
        want[slot] = nil
    else
        want[slot], tries[slot] = guid, 0
        Try(slot)
    end
    GR.Redraw(slot)
    Listen()
end

events:RegisterEvent("EQUIPMENT_SWAP_PENDING") -- a set another hand started
events:RegisterEvent("EQUIPMENT_SETS_CHANGED")
events:SetScript("OnEvent", function(_, event, arg) -- arg: the slot, or the set
    if event == "PLAYER_EQUIPMENT_CHANGED" then
        if want[arg] and GR.Worn(arg) == want[arg] then want[arg] = nil; Listen() end
    elseif event == "EQUIPMENT_SETS_CHANGED" then
        stale = true
    elseif event == "EQUIPMENT_SWAP_PENDING" then
        if ours[arg] then ours[arg] = nil else Others(arg) end
    elseif event == "BAG_UPDATE_DELAYED" then
        for slot, guid in pairs(want) do
            if not C_Item.IsItemGUIDInInventory(guid) then want[slot] = nil; GR.Redraw(slot) end
        end
        Listen()
    elseif event == "UNIT_SPELLCAST_STOP" or event == "UNIT_SPELLCAST_CHANNEL_STOP" then
        C_Timer.After(0, wakeLater) -- a frame on: the docs do not say CastingInfo is clear during the event
    elseif not calling then -- combat or death over, a lock changed, a set swap ended
        Wake()
    end
end)

-- The public function: the three /gr equip macros and other addons.
function GearRack.EquipSet(name)
    local id = C_EquipmentSet.GetEquipmentSetID(name)
    if id then GR.UseSet(id) else GR.Print('No set is named "' .. name .. '".') end
end

BINDING_HEADER_GEARRACK = "GearRack"
BINDING_NAME_GEARRACK_USE_TOP_TRINKET_ITEM = "Use Trinket 1 (Upper slot)"
BINDING_NAME_GEARRACK_USE_BOTTOM_TRINKET_ITEM = "Use Trinket 2 (Lower slot)"
BINDING_NAME_GEARRACK_TOGGLE_EVENTS = "Events on or off"

SLASH_GEARRACK1 = "/gr"
SlashCmdList.GEARRACK = function(msg)
    msg = msg or ""
    local name = string.match(msg, "^%s*equip%s+(.-)%s*$")
    if name then GearRack.EquipSet(name)
    elseif string.find(msg, "^%s*sets%s*$") then GR.ToggleWindow()
    elseif string.find(msg, "^%s*trinkets%s*$") then GR.ToggleTrinkets(13)
    elseif string.find(msg, "^%s*events%s*$") then GearRack.ToggleEvents()
    else GR.OpenPage() end
end
