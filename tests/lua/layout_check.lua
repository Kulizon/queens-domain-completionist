-- Finds overlapping texts / icons on a mock canvas.
-- Fixed-size slots use their size; auto-sized text is estimated from the font
-- size (the game's Rockwell measured ~0.62-0.78 em per character; 0.72 is used).
local LC = {}

local function visible(w)
    return w.Visibility ~= 1 and w.Visibility ~= 2 and (w.RenderOpacity or 1) > 0
end

function LC.Boxes(canvas)
    local boxes = {}
    for _, child in ipairs(canvas.__children or {}) do
        local slot = child.Slot
        local cls = child.__class and child.__class.__name
        if slot and slot.Position and visible(child) then
            local w, h
            local isText = cls == "TextBlock" or cls == "CommonTextBlock"
            if isText and child.Text ~= "" then
                if slot.AutoSize == false then
                    w, h = slot.Size.X, slot.Size.Y
                else
                    w, h = #child.Text * child.Font.Size * 0.72, child.Font.Size * 1.3
                end
            elseif cls == "Image" and child.Brush.ResourceObject and slot.Size and slot.Size.X < 80 then
                w, h = slot.Size.X, slot.Size.Y
            end
            if w then
                local ax, ay = slot.Alignment and slot.Alignment.X or 0, slot.Alignment and slot.Alignment.Y or 0
                local x, y = slot.Position.X - w * ax, slot.Position.Y - h * ay
                boxes[#boxes + 1] = { what = (isText and ("'" .. child.Text .. "'") or child.__name), image = not isText,
                    x1 = x, y1 = y, x2 = x + w, y2 = y + h }
            end
        end
    end
    return boxes
end

function LC.Overlaps(canvas, tol)
    tol = tol or 1
    local b, out = LC.Boxes(canvas), {}
    for i = 1, #b do
        for j = i + 1, #b do
            local p, q = b[i], b[j]
            -- an image on an image is a badge (e.g. the tracked mark on an icon), fine
            if not (p.image and q.image) and p.x1 < q.x2 - tol and q.x1 < p.x2 - tol and p.y1 < q.y2 - tol and q.y1 < p.y2 - tol then
                out[#out + 1] = p.what .. " overlaps " .. q.what
            end
        end
    end
    return out
end

return LC
