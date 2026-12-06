-- Adds a "Completionist" button to the game's pause menu.
--
-- The pause menu's buttons (read from PauseMenu.uasset):
--   VerticalBox_4
--     ChallengesBox  SizeBox, height 50
--       Challenges   FS_Button_C (CommonUI), Style HighlightButton_C, SpecialSounds
--         [named slot "Subcontent"] Border_11  centred, green focus tint, BrushColor alpha 0
--           ChallengesLabel  CommonTextBlock, Style DefaultTextStyle_C
-- We build the same structure (SizeBox -> FS_Button -> Border -> CommonTextBlock),
-- copy those settings from the Challenges button and insert it right after
-- ChallengesBox. Clicks are caught by hooking FS_Button's BP_OnClicked (fires
-- for every FS_Button; we check it's ours), with Enter-while-focused and
-- click-while-hovered as fallbacks. One attempt per pause menu instance.
local U = require("cm.util")
local Config = require("config")

local PM = { onClick = nil }

local PAUSE_CLASS_SHORT = "PauseMenu_C"
local CLICK_FNS = {
    "/Game/UI/UI_Style/FS_Button.FS_Button_C:BP_OnClicked",
    "/Script/CommonUI.CommonButtonBase:BP_OnClicked",
}
local SLOT = "Subcontent"
local ANCHORS = { "Challenges", "Guides", "Statusbutton", "OptionsButton", "ContinueButton" }

local menu = nil        -- pause menu we added the button to
local button = nil      -- our FS_Button
local buttonName = nil
local wrapperName = nil
local hooked = false
local attempted = {}    -- pause menu full name -> true (one attempt each)
local lastClick = 0

local function Fire()
    local now = os.time()
    if now == lastClick then return end -- hook and fallback may both see one click
    lastClick = now
    if PM.onClick then U.After(30, function() PM.onClick(menu) end) end
end

local function IsOurs(obj)
    return U.Valid(button) and U.Valid(obj) and U.Name(obj) == buttonName
end

local function HookClicks()
    if hooked then return end
    for _, fn in ipairs(CLICK_FNS) do
        local ok, err = pcall(function()
            RegisterHook(fn, function(self)
                local ok2, obj = pcall(function() return self:get() end)
                if ok2 and IsOurs(obj) then Fire() end
            end)
        end)
        if ok then
            hooked = true
            U.Log("pause menu: click hook on " .. fn)
            return
        end
        U.LogOnce("pause menu: can't hook " .. fn .. ": " .. tostring(err))
    end
end

-- Content of a UserWidget's named slot: GetContentForSlot, else the NamedSlotBindings array.
local function SlotContent(widget, name)
    local ok, c = pcall(function() return widget:GetContentForSlot(FName(name)) end)
    if ok and U.Valid(c) then return c end
    local found = nil
    pcall(function()
        widget.NamedSlotBindings:ForEach(function(_, e)
            local b = e:get()
            if b.Name:ToString() == name and U.Valid(b.Content) then found = b.Content end
        end)
    end)
    return found
end

-- A widget by name inside a UserWidget's tree (depth-first through panels).
local function FindWidget(widget, name, depth)
    depth = depth or 0
    if not U.Valid(widget) or depth > 12 then return nil end
    if U.Name(widget) == name then return widget end
    local ok, n = pcall(function() return widget:GetChildrenCount() end)
    if ok and n then
        for i = 0, n - 1 do
            local okC, c = pcall(function() return widget:GetChildAt(i) end)
            local f = okC and FindWidget(c, name, depth + 1)
            if f then return f end
        end
    end
    return nil
end

-- Puts a widget into a UserWidget's named slot. SetContentForSlot isn't
-- callable from Lua in this game build, so we fall back to the named slot
-- widget itself (FS_Button's "Subcontent" NamedSlot), then the bindings array.
local function SetSlotContent(widget, name, content)
    if pcall(function() widget:SetContentForSlot(FName(name), content) end) then return "SetContentForSlot" end
    local slotWidget = nil
    pcall(function()
        local p = widget[name]
        if U.Valid(p) then slotWidget = p end
    end)
    if not slotWidget then
        pcall(function() slotWidget = FindWidget(widget.WidgetTree.RootWidget, name) end)
    end
    if slotWidget and pcall(function() slotWidget:SetContent(content) end) then return "named slot widget" end
    local ok = pcall(function()
        local arr = widget.NamedSlotBindings
        arr[arr:GetArrayNum() + 1] = { Name = FName(name), Content = content }
    end)
    if ok then return "NamedSlotBindings" end
    return nil
end
PM.SetSlotContent = SetSlotContent

local function ChildOf(content)
    local ok, c = pcall(function() return content:GetContent() end)
    if ok and U.Valid(c) then return c end
    ok, c = pcall(function() return content:GetChildAt(0) end)
    if ok and U.Valid(c) then return c end
    return nil
end

local function Margin(m) return { Left = m.Left, Top = m.Top, Right = m.Right, Bottom = m.Bottom } end
local function Color(c) return { R = c.R, G = c.G, B = c.B, A = c.A } end

-- Layout values of a widget's slot in its parent (VerticalBox / Border / ... slot).
local function SlotProps(widget)
    local s = widget.Slot
    if not U.Valid(s) then return nil end
    local p = {}
    pcall(function() p.padding = Margin(s.Padding) end)
    pcall(function() p.h = s.HorizontalAlignment end)
    pcall(function() p.v = s.VerticalAlignment end)
    pcall(function() p.size = { SizeRule = s.Size.SizeRule, Value = s.Size.Value } end)
    return p
end

local function ApplySlot(slot, p)
    if not p or not U.Valid(slot) then return end
    if p.padding then pcall(function() slot:SetPadding(p.padding) end) end
    if p.h then pcall(function() slot:SetHorizontalAlignment(p.h) end) end
    if p.v then pcall(function() slot:SetVerticalAlignment(p.v) end) end
    if p.size then pcall(function() slot:SetSize(p.size) end) end
end

local function New(cls, outer, name)
    return StaticConstructObject(cls, outer, FName(name))
end

-- The label: a copy of the anchor's Border + CommonTextBlock with our text.
local function BuildLabel(anchor, tree)
    local srcBorder = SlotContent(anchor, SLOT)
    if not srcBorder then return nil, "no '" .. SLOT .. "' content on " .. U.Name(anchor) end
    local srcText = ChildOf(srcBorder)
    local border = New(srcBorder:GetClass(), tree, "CM_CompletionistBorder")
    pcall(function() border:SetPadding(Margin(srcBorder.Padding)) end)
    pcall(function() border:SetHorizontalAlignment(srcBorder.HorizontalAlignment) end)
    pcall(function() border:SetVerticalAlignment(srcBorder.VerticalAlignment) end)
    pcall(function() border:SetBrushColor(Color(srcBorder.BrushColor)) end)
    pcall(function()
        local a, b = border.Background.TintColor.SpecifiedColor, srcBorder.Background.TintColor.SpecifiedColor
        a.R, a.G, a.B, a.A = b.R, b.G, b.B, b.A
    end)
    pcall(function() border:SetVisibility(srcBorder:GetVisibility()) end)
    local text
    if srcText then
        text = New(srcText:GetClass(), tree, "CM_CompletionistLabel")
        pcall(function() text:SetStyle(srcText.Style) end)
        pcall(function() text.ScrollStyle = srcText.ScrollStyle end)
    else
        text = New(StaticFindObject("/Script/UMG.TextBlock"), tree, "CM_CompletionistLabel")
    end
    text:SetText(FText(Config.ButtonLabel))
    local slot = border:SetContent(text)
    if srcText then ApplySlot(slot, SlotProps(srcText)) end
    return border
end

local function Inject(pm)
    local anchor
    for _, n in ipairs(ANCHORS) do
        local ok, b = pcall(function() return pm[n] end)
        if ok and U.Valid(b) then anchor = b break end
    end
    if not anchor then error("no known button in the pause menu") end

    -- The list is the first ancestor that holds several children; the unit we
    -- copy is the anchor's wrapper inside it (ChallengesBox), or the anchor itself.
    local unit, list = anchor, anchor:GetParent()
    for _ = 1, 4 do
        if not U.Valid(list) then break end
        local ok, n = pcall(function() return list:GetChildrenCount() end)
        if ok and n > 1 then break end
        unit, list = list, list:GetParent()
    end
    if not U.Valid(list) then error("could not find the button list") end
    for i = 0, list:GetChildrenCount() - 1 do
        if U.Name(list:GetChildAt(i)) == "CM_CompletionistBox" then
            error("button already there")
        end
    end

    local tree = pm.WidgetTree
    local btn = U.WBL():Create(pm, anchor:GetClass(), U.Controller())
    if not U.Valid(btn) then error("could not create " .. U.FullName(anchor:GetClass())) end
    pcall(function() btn:SetStyle(anchor.Style) end)
    pcall(function() btn.SpecialSounds = anchor.SpecialSounds end)
    local label, why = BuildLabel(anchor, tree)
    if label then
        local how = SetSlotContent(btn, SLOT, label)
        if how then
            U.Log("pause menu: label set via " .. how)
        else
            U.Log("pause menu: could not set the button label")
        end
    else
        U.Log("pause menu: button without label: " .. tostring(why))
    end

    local item = btn
    if unit ~= anchor then
        -- same wrapper as the other buttons (SizeBox, height 50)
        local box = New(unit:GetClass(), tree, "CM_CompletionistBox")
        pcall(function() if unit.bOverride_WidthOverride then box:SetWidthOverride(unit.WidthOverride) end end)
        pcall(function() if unit.bOverride_HeightOverride then box:SetHeightOverride(unit.HeightOverride) end end)
        local ok = pcall(function() box:SetContent(btn) end)
        if not ok then box:AddChild(btn) end
        item = box
    end
    wrapperName = U.Name(item)

    -- insert after the anchor's unit: take the later children out, add ours, put them back
    local idx = list:GetChildIndex(unit)
    local after = {}
    if Config.PauseMenuButtonAfterChallenges and idx >= 0 then
        for i = list:GetChildrenCount() - 1, idx + 1, -1 do
            local child = list:GetChildAt(i)
            table.insert(after, 1, { w = child, p = SlotProps(child) })
            list:RemoveChildAt(i)
        end
    end
    local unitProps = SlotProps(unit)
    local slot = list:AddChild(item)
    if not U.Valid(slot) then
        for _, e in ipairs(after) do ApplySlot(list:AddChild(e.w), e.p) end
        error(U.FullName(list:GetClass()) .. " refused the new button")
    end
    ApplySlot(slot, unitProps)
    for _, e in ipairs(after) do ApplySlot(list:AddChild(e.w), e.p) end

    button, buttonName, menu = btn, U.Name(btn), pm
    U.Log(string.format("pause menu: added '%s' after %s in %s (position %d of %d)", Config.ButtonLabel, U.Name(unit),
        U.Name(list), list:GetChildIndex(item) + 1, list:GetChildrenCount()))
end

function PM.HasButton()
    if not U.Valid(button) then return false end
    local ok, p = pcall(function() return button:GetParent() end)
    return ok and U.Valid(p)
end

local function TryInject(pm)
    if not U.Valid(pm) then return end
    local key = U.FullName(pm)
    if attempted[key] then return end
    attempted[key] = true
    local okI, err = pcall(Inject, pm)
    if okI then
        HookClicks()
    else
        U.Log("pause menu: could not add the button: " .. tostring(err))
    end
end

-- The button goes in while the pause menu is being built - its Construct
-- event runs after its widgets exist and before it is first drawn - so it is
-- there from the first frame. Registered once the class is loaded.
local CONSTRUCT_FN = "/Game/UI/Menus/PauseMenu.PauseMenu_C:Construct"
local constructHooked = false
function PM.HookConstruct()
    if constructHooked or not Config.PauseMenuButton then return constructHooked end
    local ok, err = pcall(function()
        RegisterHook(CONSTRUCT_FN, function(self)
            local okS, pm = pcall(function() return self:get() end)
            if okS then TryInject(pm) end
        end)
    end)
    if ok then
        constructHooked = true
        U.Log("pause menu: hooked " .. CONSTRUCT_FN)
    else
        U.LogOnce("pause menu: can't hook Construct yet: " .. tostring(err))
    end
    return constructHooked
end

-- Fallback, a few times a second while the game is paused.
function PM.Poll()
    if not Config.PauseMenuButton or not U.IsPaused() then return end
    -- the pause menu that is on screen (old instances can linger until garbage collection)
    local pm = nil
    for _, m in ipairs(FindAllOf(PAUSE_CLASS_SHORT) or {}) do
        local ok, inVp = pcall(function() return m:IsInViewport() end)
        if ok and inVp then pm = m break end
    end
    if pm then TryInject(pm) end
end

-- Fallbacks when the click hook doesn't fire.
function PM.OnKey(k)
    if not U.Valid(button) then return end
    if k == "RETURN" then
        local ok, f = pcall(function() return button:HasAnyUserFocus() or button:HasKeyboardFocus() end)
        if ok and f then Fire() end
    elseif k == "LEFT_MOUSE_BUTTON" then
        local ok, h = pcall(function() return button:IsHovered() end)
        if ok and h then Fire() end
    end
end

function PM.HideMenu(pm)
    if not U.Valid(pm) then return nil end
    local ok, vis = pcall(function() return pm:GetVisibility() end)
    pcall(function() pm:SetVisibility(1) end)
    return ok and vis or 4
end

function PM.RestoreMenu(pm, vis)
    if not U.Valid(pm) then return end
    pcall(function() pm:SetVisibility(vis or 4) end)
    if U.Valid(button) then pcall(function() button:SetFocus() end) end
end

function PM.Button() return button end
function PM.Menu() return menu end

return PM
