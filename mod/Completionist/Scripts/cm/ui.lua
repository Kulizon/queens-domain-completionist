-- Building UMG widgets at runtime in the game's own style.
--
-- Laid out in the game's 1920x1080 "HUD units" (its HUD is a fixed layout
-- scaled to fit the screen and centred), converted to Slate units of a
-- full-viewport canvas, so it scales like the game's own UI.
--
-- Reused from the game (read from the .pak):
--   text     CommonTextBlock with the game's text styles (DefaultTextStyle 20,
--            BigTextStyle 26, ExtraLargeTextStyle 42, HeavyTextStyle,
--            UpgradedTextStyle) - exactly what its menus use.
--   panel    PauseMenu: GoldBoxChisel 9-slice frame over a dark blue fill.
--   settings UIArea (the Settings menu's panel widget), Toggle_Handle knob,
--            green / grey toggle colours, blue hover highlight.
--   lines    GoldSpacerChisel / SpacerChisel_Vertical_MI.
--   focus    the menus' translucent green focus bar.
--   scroll   ScrollBox with ScrollThumbBar (TeleporterUI / Challenges_Menu).
-- Decorations are HitTestInvisible so only buttons take the mouse.
local U = require("cm.util")

local UI = {}

UI.HUD_W, UI.HUD_H = 1920, 1080

local STYLE = "/Game/UI/UI_Style/"
local FONTS = STYLE .. "FontStyles/"
UI.Assets = {
    font = FONTS .. "Rockwell.Rockwell",
    menuBg = STYLE .. "UIBG_MI.UIBG_MI",
    goldBox = STYLE .. "GoldBoxChisel.GoldBoxChisel",
    goldSpacer = STYLE .. "GoldSpacerChisel.GoldSpacerChisel",
    vSpacer = STYLE .. "SpacerChisel_Vertical_MI.SpacerChisel_Vertical_MI",
    scrollThumb = STYLE .. "ButtonStyles/ScrollThumbBar.ScrollThumbBar",
    uiArea = STYLE .. "UIArea.UIArea_C",
    toggleHandle = "/Game/UI/UI_Elements/Toggle_Handle.Toggle_Handle",
    dot = STYLE .. "EquippedDot.EquippedDot",
    white = "/Game/UI/Menus/StatusMenu/IconMasks/WhiteMask.WhiteMask", -- plain white, for flat colours
    done = "/Game/UI/Menus/Challenges/Challenge_ico_Complete.Challenge_ico_Complete",
    notDone = "/Game/UI/Menus/Challenges/Challenge_ico_Incomplete.Challenge_ico_Incomplete",
}

-- text style classes and their font size (for layout)
UI.TextStyles = {
    default = { FONTS .. "DefaultTextStyle.DefaultTextStyle_C", 20 },
    big = { FONTS .. "BigTextStyle.BigTextStyle_C", 26 },
    xl = { FONTS .. "ExtraLargeTextStyle.ExtraLargeTextStyle_C", 42 },
    heavy = { FONTS .. "HeavyTextStyle.HeavyTextStyle_C", 20 },
    upgraded = { FONTS .. "UpgradedTextStyle.UpgradedTextStyle_C", 20 },
}

UI.Colors = {
    white = { R = 1, G = 1, B = 1, A = 1 },
    clear = { R = 1, G = 1, B = 1, A = 0 },
    shade = { R = 0, G = 0, B = 0, A = 0.5 },                         -- PauseMenu bg_1
    panel = { R = 0.023702, G = 0.031334, B = 0.098958, A = 0.85 },    -- PauseMenu MenuBorder
    focus = { R = 0.122632, G = 0.545139, B = 0.16667, A = 0.5 },     -- focused button bar
    focusDim = { R = 0.122632, G = 0.545139, B = 0.16667, A = 0.2 },
    hover = { R = 0.122632, G = 0.545139, B = 0.16667, A = 0.25 },
    settingsHover = { R = 0.05, G = 0.05, B = 1, A = 0.2 },           -- options "Highlight"
    toggleOn = { R = 0.464557, G = 0.611111, B = 0.297068, A = 1 },    -- ToggleControl SelectedBGColor
    toggleOff = { R = 0.362847, G = 0.362847, B = 0.362847, A = 1 },   -- UnSelectedBGColor
    frame = { R = 1, G = 1, B = 1, A = 0.85 },
    thumb = { R = 5, G = 5, B = 5, A = 1 },
    thumbHover = { R = 0.637066, G = 1, B = 0.411458, A = 1 },
    thumbDrag = { R = 0.490991, G = 0.980903, B = 0.263958, A = 1 },
    gold = { R = 1, G = 0.82, B = 0.35, A = 1 },
}

local VIS_VISIBLE, VIS_COLLAPSED, VIS_HIT_INVISIBLE = 0, 1, 3
local DRAW_BOX, DRAW_IMAGE = 1, 3
local TILE_BOTH = 3
local CLIP_TO_BOUNDS = 1

local counter = 0
local function N(base)
    counter = counter + 1
    return FName(string.format("CM_%s_%d", base, counter))
end

local function New(cls, outer, base)
    local c = cls:find("/") and StaticFindObject(cls) or StaticFindObject("/Script/UMG." .. cls)
    return StaticConstructObject(c, outer, N(base or cls:match("([%w_]+)$")))
end
UI.New = New

-- Viewport size, DPI scale and the HUD rectangle. nil if not available yet.
function UI.Layout()
    local pc = U.Controller()
    if not pc then return nil end
    local ok, res = pcall(function()
        local size = U.WLL():GetViewportSize(pc)
        local W, H = size.X, size.Y
        if W < 1 or H < 1 then return nil end
        local dpi = U.WLL():GetViewportScale(pc)
        if not dpi or dpi <= 0 then dpi = H / 1080 end
        local s = math.min(W / UI.HUD_W, H / UI.HUD_H)
        return {
            W = W, H = H, dpi = dpi, s = s,
            left = (W - UI.HUD_W * s) / 2, top = (H - UI.HUD_H * s) / 2,
            key = string.format("%d:%d:%.4f", W, H, dpi),
        }
    end)
    if not ok then
        U.LogOnce("viewport size unavailable: " .. tostring(res))
        return nil
    end
    return res
end

function UI.X(L, x) return (L.left + x * L.s) / L.dpi end
function UI.Y(L, y) return (L.top + y * L.s) / L.dpi end
function UI.Len(L, v) return v * L.s / L.dpi end
function UI.FromPixels(L, px) return px / L.dpi end

local cache = {}
-- A loaded asset by object path ("/Game/X/Y.Y"), or by package path for textures ("/Game/X/Y").
function UI.Get(path)
    if not path or path == "" then return nil end
    local o = cache[path]
    if o == false then return nil end
    if U.Valid(o) then return o end
    local full = path:find("%.") and path or (path .. "." .. path:match("([^/]+)$"))
    o = U.Asset(full)
    cache[path] = o or false
    if not o then U.LogOnce("asset not available: " .. full) end
    return o
end
UI.Texture = UI.Get

function UI.NewRoot(name)
    local gi = U.GameInstance()
    if not gi then error("no GameInstance yet") end
    local w = StaticConstructObject(StaticFindObject("/Script/UMG.UserWidget"), gi, N(name))
    w.WidgetTree = StaticConstructObject(StaticFindObject("/Script/UMG.WidgetTree"), w, N(name .. "Tree"))
    local canvas = New("CanvasPanel", w.WidgetTree, name .. "Canvas")
    w.WidgetTree.RootWidget = canvas
    return w, w.WidgetTree, canvas
end

local function place(canvas, child, x, y, w, h, ax, ay)
    local slot = canvas:AddChildToCanvas(child)
    if w and h then
        slot:SetAutoSize(false)
        slot:SetSize({ X = w, Y = h })
    else
        slot:SetAutoSize(true)
    end
    slot:SetAlignment({ X = ax or 0, Y = ay or 0 })
    slot:SetPosition({ X = x, Y = y })
    return slot
end
UI.Place = place

local function decor(w) pcall(function() w.Visibility = VIS_HIT_INVISIBLE end) end

function UI.FontSize(opts)
    local st = UI.TextStyles[(opts and opts.style) or "default"] or UI.TextStyles.default
    return st[2]
end

-- A text in one of the game's text styles (CommonTextBlock), not yet placed.
-- opts: style ("default" | "big" | "xl" | "heavy" | "upgraded"), dim, justify (0 left, 1 centre, 2 right), clip
function UI.NewText(L, outer, str, opts)
    opts = opts or {}
    local st = UI.TextStyles[opts.style or "default"] or UI.TextStyles.default
    local styleClass = UI.Get(st[1])
    local common = StaticFindObject("/Script/CommonUI.CommonTextBlock")
    local t
    if styleClass and U.Valid(common) then
        t = StaticConstructObject(common, outer, N("Text"))
        pcall(function() t.Style = styleClass end)
        pcall(function() t:SetStyle(styleClass) end)
    else
        -- fallback: plain TextBlock with the DefaultTextStyle font settings
        U.LogOnce("text styles not available, using a plain TextBlock")
        t = New("TextBlock", outer, "Text")
        pcall(function()
            local f = t.Font
            f.FontObject = UI.Get(UI.Assets.font)
            f.TypefaceFontName = FName("Regular")
            f.Size = st[2]
            local c = t.ColorAndOpacity.SpecifiedColor
            c.R, c.G, c.B, c.A = 0.8, 0.8, 0.8, 1
            t.ShadowOffset.X, t.ShadowOffset.Y = 2, 2
            t.ShadowColorAndOpacity.A = 1
        end)
    end
    -- the styles are sized for 1080p; follow the HUD scale on other resolutions
    local k = L.s / L.dpi
    if math.abs(k - 1) > 0.02 then
        pcall(function()
            t.RenderTransform.Scale.X, t.RenderTransform.Scale.Y = k, k
            t.RenderTransformPivot.X = (opts.justify == 2 and 1) or (opts.justify == 1 and 0.5) or 0
            t.RenderTransformPivot.Y = 0
        end)
    end
    if opts.justify then pcall(function() t.Justification = opts.justify end) end
    if opts.clip then pcall(function() t.Clipping = CLIP_TO_BOUNDS end) end
    if opts.dim then pcall(function() t.RenderOpacity = 0.6 end) end
    decor(t)
    t:SetText(FText(str or ""))
    return t
end

-- Text placed on a canvas. With opts.width the text gets a fixed box and is clipped to it.
function UI.Text(L, tree, canvas, x, y, str, opts)
    opts = opts or {}
    if opts.width then opts.clip = true end
    local t = UI.NewText(L, tree, str, opts)
    local ax = (opts.justify == 1 and 0.5) or (opts.justify == 2 and 1) or 0
    local slot
    if opts.width then
        slot = place(canvas, t, x, y, opts.width, UI.Len(L, UI.FontSize(opts) * 1.6), opts.alignX or ax, opts.alignY or 0)
    else
        slot = place(canvas, t, x, y, nil, nil, opts.alignX or ax, opts.alignY or 0)
    end
    return t, slot
end

function UI.WriteBrush(br, b)
    if b.resource then br.ResourceObject = b.resource end
    br.DrawAs = (b.drawAs == "box") and DRAW_BOX or DRAW_IMAGE
    if b.margin then
        br.Margin.Left, br.Margin.Top, br.Margin.Right, br.Margin.Bottom = b.margin, b.margin, b.margin, b.margin
    end
    if b.size then br.ImageSize.X, br.ImageSize.Y = b.size[1], b.size[2] end
    if b.tile then br.Tiling = TILE_BOTH end
    local c = b.tint or UI.Colors.white
    br.TintColor.SpecifiedColor.R, br.TintColor.SpecifiedColor.G = c.R, c.G
    br.TintColor.SpecifiedColor.B, br.TintColor.SpecifiedColor.A = c.B, c.A
end

function UI.Image(tree, canvas, x, y, w, h, b, ax, ay)
    local img = New("Image", tree, "Image")
    U.Try("brush", function() UI.WriteBrush(img.Brush, b or {}) end)
    decor(img)
    local slot = canvas and place(canvas, img, x, y, w, h, ax, ay) or nil
    return img, slot
end

function UI.Rect(tree, canvas, x, y, w, h, color)
    return UI.Image(tree, canvas, x, y, w, h, { tint = color })
end

function UI.Icon(tree, canvas, x, y, size, path, ax, ay)
    return UI.Image(tree, canvas, x, y, size, size, { resource = UI.Get(path) }, ax, ay)
end

-- An invisible clickable area: hover shows `hover` (green focus tint by default).
-- Every state is a flat colour on the game's white mask - never the engine's
-- default button texture, which has a dark edge.
function UI.HitButton(tree, canvas, x, y, w, h, hover, content)
    local btn = New("Button", tree, "Button")
    U.Try("button style", function()
        local st = btn.WidgetStyle
        local white = UI.Get(UI.Assets.white)
        UI.WriteBrush(st.Normal, { resource = white, tint = UI.Colors.clear })
        UI.WriteBrush(st.Hovered, { resource = white, tint = hover or UI.Colors.hover })
        UI.WriteBrush(st.Pressed, { resource = white, tint = hover or UI.Colors.focus })
        UI.WriteBrush(st.Disabled, { resource = white, tint = UI.Colors.clear })
        st.NormalPadding.Left, st.NormalPadding.Top, st.NormalPadding.Right, st.NormalPadding.Bottom = 0, 0, 0, 0
        st.PressedPadding.Left, st.PressedPadding.Top, st.PressedPadding.Right, st.PressedPadding.Bottom = 0, 0, 0, 0
    end)
    pcall(function() btn.IsFocusable = false end)
    if content then
        local s = btn:AddChild(content)
        pcall(function()
            s:SetPadding({ Left = 0, Top = 0, Right = 0, Bottom = 0 })
            s:SetHorizontalAlignment(0)
            s:SetVerticalAlignment(0)
        end)
    end
    local slot = canvas and place(canvas, btn, x, y, w, h) or nil
    return btn, slot
end

-- The Settings menu's panel widget (UIArea_C), optionally tinted.
function UI.Area(tree, canvas, x, y, w, h, tint)
    local cls = UI.Get(UI.Assets.uiArea)
    local area
    if cls then area = U.Try("UIArea", function() return U.WBL():Create(U.Controller(), cls, U.Controller()) end) end
    if not U.Valid(area) then
        -- fallback: the gold chiselled frame
        return UI.Image(tree, canvas, x, y, w, h, { resource = UI.Get(UI.Assets.goldBox), drawAs = "box", margin = 0.4, size = { 30, 30 }, tint = tint })
    end
    if tint then pcall(function() area:SetColorAndOpacity(tint) end) end
    decor(area)
    local slot = place(canvas, area, x, y, w, h)
    return area, slot
end

-- A menu button like the pause menu's and the Settings menu's: a centred
-- label, and the green focus bar over the whole button when hovered.
function UI.MenuButton(L, tree, canvas, x, y, w, h, label)
    local b = {}
    b.text = UI.Text(L, tree, canvas, x + w / 2, y + (h - UI.Len(L, 20 * 1.3)) / 2, label, { justify = 1 })
    b.btn = UI.HitButton(tree, canvas, x, y, w, h, UI.Colors.focus)
    return b
end

-- A Settings-menu style on/off switch (OptionsMenu_ToggleControl): a label,
-- then a UIArea with "Off" / "On" and the stone Toggle_Handle behind the
-- active one. Like the game's, the area is grey (UnSelectedBGColor) and turns
-- green (SelectedBGColor) only while the switch is selected - here: while the
-- mouse is over it (call :SetHover from a tick). On / Off is the knob's position.
function UI.SettingsToggle(L, tree, canvas, x, y, label, labelW, w, h)
    local t = { x = x + labelW, y = y, w = w, h = h, L = L }
    UI.Text(L, tree, canvas, x, y + (h - UI.Len(L, 26)) / 2, label)
    t.area = UI.Area(tree, canvas, t.x, y, w, h, UI.Colors.toggleOff)
    local hw, hh = w / 2 - UI.Len(L, 8), h - UI.Len(L, 12)
    t.handle, t.handleSlot = UI.Image(tree, canvas, t.x + UI.Len(L, 4), y + UI.Len(L, 6), hw, hh,
        { resource = UI.Get(UI.Assets.toggleHandle) })
    local ty = y + (h - UI.Len(L, 26)) / 2
    t.offText = UI.Text(L, tree, canvas, t.x + w / 4, ty, "Off", { justify = 1 })
    t.onText = UI.Text(L, tree, canvas, t.x + w * 3 / 4, ty, "On", { justify = 1 })
    t.btn = UI.HitButton(tree, canvas, x - UI.Len(L, 10), y, labelW + w + UI.Len(L, 10), h, UI.Colors.clear)
    t.hover = false
    function t:Set(on)
        self.on = on
        UI.Move(self.handleSlot, self.x + (on and (self.w / 2 + UI.Len(self.L, 4)) or UI.Len(self.L, 4)), self.y + UI.Len(self.L, 6))
        UI.SetOpacity(self.onText, on and 1 or 0.5)
        UI.SetOpacity(self.offText, on and 0.5 or 1)
    end
    function t:SetHover(hover)
        if self.hover == hover then return end
        self.hover = hover
        if self.area then
            pcall(function() self.area:SetColorAndOpacity(hover and UI.Colors.toggleOn or UI.Colors.toggleOff) end)
        end
    end
    return t
end

function UI.ScrollBox(L, tree, canvas, x, y, w, h)
    local sb = New("ScrollBox", tree, "ScrollBox")
    U.Try("scroll style", function()
        local ws = sb.WidgetStyle
        ws.TopShadowBrush.TintColor.SpecifiedColor.A = 0
        ws.BottomShadowBrush.TintColor.SpecifiedColor.A = 0
        local bar = sb.WidgetBarStyle
        local thumb = UI.Get(UI.Assets.scrollThumb)
        UI.WriteBrush(bar.NormalThumbImage, { resource = thumb, drawAs = "box", margin = 0.5, tint = UI.Colors.thumb })
        UI.WriteBrush(bar.HoveredThumbImage, { resource = thumb, drawAs = "box", margin = 0.5, tint = UI.Colors.thumbHover })
        UI.WriteBrush(bar.DraggedThumbImage, { resource = thumb, drawAs = "box", margin = 0.5, tint = UI.Colors.thumbDrag })
        sb.ScrollbarThickness.X, sb.ScrollbarThickness.Y = 10, 9
        sb.ScrollbarPadding.Left, sb.ScrollbarPadding.Top, sb.ScrollbarPadding.Right, sb.ScrollbarPadding.Bottom = 6, 8, 0, 8
        sb.AlwaysShowScrollbar = true
        sb.AllowOverscroll = false
        sb.bAllowRightClickDragScrolling = false
    end)
    local slot = place(canvas, sb, x, y, w, h)
    return sb, slot
end

function UI.Panel(L, tree, canvas, x, y, w, h)
    local pad = 19
    UI.Rect(tree, canvas, UI.X(L, x + pad), UI.Y(L, y + pad), UI.Len(L, w - 2 * pad), UI.Len(L, h - 2 * pad), UI.Colors.panel)
    local frame = UI.Get(UI.Assets.goldBox)
    if frame then
        UI.Image(tree, canvas, UI.X(L, x), UI.Y(L, y), UI.Len(L, w), UI.Len(L, h),
            { resource = frame, drawAs = "box", margin = 0.4, size = { 64, 64 }, tint = UI.Colors.frame })
    end
end

function UI.HLine(L, tree, canvas, x, y, w)
    local m = UI.Get(UI.Assets.goldSpacer)
    if not m then return UI.Rect(tree, canvas, UI.X(L, x), UI.Y(L, y + 7), UI.Len(L, w), UI.Len(L, 2), UI.Colors.frame) end
    return UI.Image(tree, canvas, UI.X(L, x), UI.Y(L, y), UI.Len(L, w), UI.Len(L, 16),
        { resource = m, drawAs = "box", margin = 0.5, size = { 16, 16 }, tint = UI.Colors.frame })
end

function UI.VLine(L, tree, canvas, x, y, h)
    local m = UI.Get(UI.Assets.vSpacer)
    if not m then return UI.Rect(tree, canvas, UI.X(L, x + 5), UI.Y(L, y), UI.Len(L, 2), UI.Len(L, h), UI.Colors.frame) end
    return UI.Image(tree, canvas, UI.X(L, x), UI.Y(L, y), UI.Len(L, 12), UI.Len(L, h),
        { resource = m, drawAs = "box", margin = 0.5, size = { 12, 12 }, tint = UI.Colors.frame })
end

function UI.Backdrop(L, tree, canvas)
    local W, H = L.W / L.dpi, L.H / L.dpi
    local bg = UI.Get(UI.Assets.menuBg)
    if bg then UI.Image(tree, canvas, 0, 0, W, H, { resource = bg }) end
    UI.Rect(tree, canvas, 0, 0, W, H, UI.Colors.shade)
end

function UI.SetText(t, str)
    if t then pcall(function() t:SetText(FText(str)) end) end
end

function UI.SetIcon(img, path)
    local tex = UI.Get(path)
    if img and tex then pcall(function() img:SetBrushFromTexture(tex, false) end) end
end

function UI.SetTint(img, c)
    if img then pcall(function() img:SetColorAndOpacity(c) end) end
end

function UI.SetOpacity(w, a)
    if w then pcall(function() w:SetRenderOpacity(a) end) end
end

function UI.Show(widget, visible, hitTest)
    if not U.Valid(widget) then return end
    pcall(function() widget:SetVisibility(visible and (hitTest and VIS_VISIBLE or VIS_HIT_INVISIBLE) or VIS_COLLAPSED) end)
end

function UI.Move(slot, x, y)
    if slot then pcall(function() slot:SetPosition({ X = x, Y = y }) end) end
end

return UI
