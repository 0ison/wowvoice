local WV = _G.WowVoice
if not WV then return end

local DEFAULT_POINT = { "CENTER", "CENTER", 0, -180 }

local button = CreateFrame("Button", "WowVoiceStopButton", UIParent,
                           "UIPanelButtonTemplate")
button:SetWidth(150)
button:SetHeight(24)
button:SetClampedToScreen(true)
button:SetFrameStrata("HIGH")
button:Hide()

button:SetMovable(true)
button:EnableMouse(true)
button:RegisterForDrag("LeftButton")

button:SetScript("OnDragStart", function(self) self:StartMoving() end)
button:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    local point, _, relPoint, x, y = self:GetPoint()
    WowVoiceDB.buttonPos = { point, relPoint, x, y }
end)

button:SetScript("OnClick", function()
    if WV.paused then WV:Resume() else WV:Pause() end
end)

local function control(name, label, anchor, action)
    local b = CreateFrame("Button", name, button, "UIPanelButtonTemplate")
    b:SetWidth(76)
    b:SetHeight(24)
    b:SetPoint("LEFT", anchor, "RIGHT", 2, 0)
    b:SetText(label)
    b:SetScript("OnClick", action)
    return b
end

local skip = control("WowVoiceNext", "Дальше", button, function() WV:Next() end)
control("WowVoiceClear", "Стоп", skip, function() WV:Silence() end)

button:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine("WowVoice")
    for i = 1, math.min(8, #WV.queue) do
        local item = WV.queue[i]
        GameTooltip:AddLine(i .. ". " .. (item.title or item.key), 1, 1, 1)
    end
    GameTooltip:AddLine("Дальше — пропустить, Стоп — очистить очередь", 1, 1, 1)
    GameTooltip:AddLine("Перетаскивание — перенести кнопку", 0.7, 0.7, 0.7)
    GameTooltip:Show()
end)
button:SetScript("OnLeave", function() GameTooltip:Hide() end)

function WV:RestoreButton()
    local p = WowVoiceDB and WowVoiceDB.buttonPos
    -- битая или неполная позиция не должна утащить кнопку за пределы экрана
    if not (p and p[1] and p[2] and p[3] and p[4]) then p = DEFAULT_POINT end
    button:ClearAllPoints()
    button:SetPoint(p[1], UIParent, p[2], p[3], p[4])
    self.OnPlaybackChanged(false)
end

function WV:ResetButton()
    WowVoiceDB.buttonPos = nil
    self:RestoreButton()
end

--[[ Вызывается из Playback при старте и остановке реплики.
     В режиме always кнопка висит всегда, в off — не показывается вовсе. ]]
function WV.OnPlaybackChanged(playing)
    local mode = (WowVoiceDB and WowVoiceDB.button) or "auto"
    local count = #WV.queue
    local label = WV.paused and "Продолжить" or "Пауза"
    button:SetText(count > 0 and (label .. " (" .. count .. ")") or "Нет реплик")
    if mode == "off" then
        button:Hide()
    elseif mode == "always" then
        button:Show()
    elseif playing or count > 0 then
        button:Show()
    else
        button:Hide()
    end
end

function WV:ButtonMode(mode)
    WowVoiceDB.button = mode
    self.OnPlaybackChanged(false)
end
