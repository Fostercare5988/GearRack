-- GearRack on the character window: a slot's menu on hover (K7), Alt+click
-- to put a slot on the gear bar (K9). No button of ours on the window: it hid
-- the arcane resistance (second play); Gear sets opens from the bar and minimap.
local _, GR = ...

-- Menus open to the right, the weapons' downward, as GearRack 1.x opened them
-- (PaperDollFrame.xml: the weapons sit below the model).
local WAY = {}
for slot = 1, 19 do WAY[slot] = slot >= 16 and slot <= 18 and "DOWN" or "RIGHT" end

local sheet = {} -- the window's slot buttons, by slot
for slot, name in ipairs(GR.SLOT_NAMES) do
    local b = _G["Character" .. name]
    sheet[slot] = b
    -- The menu when the pointer comes onto the slot. A hook on the script, not on
    -- PaperDollItemSlotButton_OnEnter: the slot's OnUpdate calls that each frame
    -- while it owns the tooltip (PaperDollFrame.lua:750), and a slot with nothing
    -- to offer read the bags each frame. Their scripts are inline XML.
    b:HookScript("OnEnter", function() GR.OpenMenu(b, slot, WAY[slot]) end)
    b:HookScript("OnLeave", GR.MenuLeave)
    -- K9: Alt+click puts the slot at the end of the gear bar or takes it off;
    -- any other click is the slot's own (PaperDollItemSlotButton_OnClick). A
    -- wrapper, not HookScript: the stock click must not run with Alt.
    local stock = b:GetScript("OnClick")
    b:SetScript("OnClick", function(...)
        if not IsAltKeyDown() then return stock(...) end
        local on = GR.ToggleSlot(slot)
        GR.Print(GR.SLOT_LABELS[slot] .. (on and " is on the gear bar." or " is off the gear bar."))
    end)
end

-- The character window for a waiting enchant (Bars.lua GR.Fit, GR.FitsWorn): a slot
-- it fits gets the gold edge, one it does not a dark cover. Textures of their own,
-- since the game rewrites these icons' colours (PaperDollFrame.lua:672); made on
-- first need, drawn while the window shows and when it opens.
local function Look(b, fits)
    if fits ~= nil and not b.grLit then
        b.grLit = b:CreateTexture(nil, "OVERLAY")
        b.grLit:SetTexture("Interface\\Buttons\\CheckButtonHilight")
        b.grLit:SetBlendMode("ADD")
        b.grLit:SetAllPoints(b)
        b.grDim = b:CreateTexture(nil, "OVERLAY")
        b.grDim:SetTexture("Interface\\Buttons\\WHITE8X8")
        b.grDim:SetVertexColor(0, 0, 0, 0.65)
        b.grDim:SetAllPoints(b)
    end
    if b.grLit then b.grLit:SetShown(fits == true); b.grDim:SetShown(fits == false) end
end
function GR.FitSheet()
    if not PaperDollFrame:IsVisible() then return end
    for slot, b in ipairs(sheet) do Look(b, GR.FitsWorn(slot)) end
end
PaperDollFrame:HookScript("OnShow", GR.FitSheet)
