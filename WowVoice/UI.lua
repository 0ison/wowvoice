local WV = _G.WowVoice
if not WV then return end

local ICONS = "Interface\\AddOns\\WowVoice\\Icons\\"
local DEFAULT_POINT = { "CENTER", "CENTER", 0, -180 }
local STAGE = { a = "Выдача", p = "В процессе", c = "Сдача" }

BINDING_HEADER_WOWVOICE = "WowVoice"
BINDING_NAME_WOWVOICE_PAUSE = "Пауза / продолжить / повторить"
BINDING_NAME_WOWVOICE_NEXT = "Следующая реплика"
BINDING_NAME_WOWVOICE_REPLAY = "Повторить последнюю реплику"
BINDING_NAME_WOWVOICE_STOP = "Остановить и очистить очередь"

--------------------------------------------------------------------- заготовки

local function tooltip(frame, fill)
    frame:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        if type(fill) == "function" then fill(GameTooltip) else GameTooltip:AddLine(fill) end
        GameTooltip:Show()
    end)
    frame:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

local function iconButton(name, parent, icon, size, tip, action)
    local b = CreateFrame("Button", name, parent)
    b:SetWidth(size)
    b:SetHeight(size)
    local t = b:CreateTexture(nil, "ARTWORK")
    t:SetAllPoints(b)
    t:SetTexture(ICONS .. icon)
    t:SetVertexColor(1, 0.82, 0)
    b.icon = t
    b:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
    b:SetScript("OnClick", action)
    tooltip(b, tip)
    return b
end

local BACKDROP = {
    bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    tile = true, tileSize = 16, edgeSize = 12,
    insets = { left = 3, right = 3, top = 3, bottom = 3 },
}

------------------------------------------------------------------------ панель

local panel = CreateFrame("Frame", "WowVoicePanel", UIParent)
panel:SetWidth(290)
panel:SetHeight(46)
panel:SetFrameStrata("HIGH")
panel:SetClampedToScreen(true)
panel:SetBackdrop(BACKDROP)
panel:SetBackdropColor(0, 0, 0, 0.8)
panel:SetBackdropBorderColor(0.6, 0.6, 0.6)
panel:SetMovable(true)
panel:EnableMouse(true)
panel:RegisterForDrag("LeftButton")
panel:Hide()

panel:SetScript("OnDragStart", function(self)
    if not WowVoiceDB.lockPanel then self:StartMoving() end
end)
panel:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    local point, _, relPoint, x, y = self:GetPoint()
    WowVoiceDB.panelPos = { point, relPoint, x, y }
end)

local title = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
title:SetPoint("TOPLEFT", panel, "TOPLEFT", 9, -8)
title:SetWidth(178)
title:SetHeight(12)
title:SetJustifyH("LEFT")

local status = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
status:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -2)
status:SetWidth(178)
status:SetHeight(12)
status:SetJustifyH("LEFT")

local bar = CreateFrame("StatusBar", nil, panel)
bar:SetPoint("BOTTOMLEFT", panel, "BOTTOMLEFT", 9, 6)
bar:SetWidth(178)
bar:SetHeight(3)
bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
bar:SetStatusBarColor(0.4, 0.8, 1)

local gear = iconButton("WowVoiceGear", panel, "Gear", 18, "Настройки",
    function() WV:ToggleSettings() end)
gear:SetPoint("RIGHT", panel, "RIGHT", -8, 0)
local stop = iconButton("WowVoiceClear", panel, "Stop", 18, "Остановить и очистить очередь",
    function() WV:Silence() end)
stop:SetPoint("RIGHT", gear, "LEFT", -5, 0)
local skip = iconButton("WowVoiceNext", panel, "Next", 18, "Следующая реплика",
    function() WV:Next() end)
skip:SetPoint("RIGHT", stop, "LEFT", -5, 0)
local pause = iconButton("WowVoiceStopButton", panel, "Pause", 18, function(tip)
    tip:AddLine((WV.paused and "Продолжить") or (WV.queue[1] and "Пауза") or "Повторить последнюю")
end, function() WV:TogglePause() end)
pause:SetPoint("RIGHT", skip, "LEFT", -5, 0)

tooltip(panel, function(tip)
    tip:AddLine("WowVoice")
    for i = 1, math.min(8, #WV.queue) do
        local item = WV.queue[i]
        tip:AddLine(i .. ". " .. (item.title or item.key), 1, 1, 1)
    end
    if #WV.queue > 8 then tip:AddLine("и ещё " .. (#WV.queue - 8), 1, 1, 1) end
    if not WowVoiceDB.lockPanel then
        tip:AddLine("Панель можно перетащить мышью", 0.7, 0.7, 0.7)
    end
end)

panel:SetScript("OnUpdate", function()
    local t, total = WV:Progress()
    bar:SetMinMaxValues(0, total)
    bar:SetValue(t)
end)

function WV:RestoreButton()
    local p = WowVoiceDB and WowVoiceDB.panelPos
    -- битая или неполная позиция не должна утащить панель за пределы экрана
    if not (p and p[1] and p[2] and p[3] and p[4]) then p = DEFAULT_POINT end
    panel:ClearAllPoints()
    panel:SetPoint(p[1], UIParent, p[2], p[3], p[4])
    self.OnPlaybackChanged()
    self:UpdateMinimap()
end

function WV:ResetButton()
    WowVoiceDB.panelPos = nil
    self:RestoreButton()
end

--[[ Вызывается из Core при любом изменении очереди. Режимы панели:
     auto — пока есть реплики, always — всегда, off — никогда. ]]
function WV.OnPlaybackChanged()
    local mode = (WowVoiceDB and WowVoiceDB.button) or "auto"
    local item, count = WV.queue[1], #WV.queue
    if item then
        title:SetText(item.title or item.key)
        local text = WV.paused and "Пауза" or STAGE[item.key:sub(-1)] or ""
        if count > 1 then text = text .. ", в очереди ещё " .. (count - 1) end
        status:SetText(text)
    else
        title:SetText("WowVoice")
        status:SetText("Нет реплик")
    end
    pause.icon:SetTexture(ICONS .. ((not item and "Replay") or (WV.paused and "Play") or "Pause"))
    if mode == "always" or (mode == "auto" and item) then panel:Show() else panel:Hide() end
    if WV.OnQuestShown then WV.OnQuestShown() end
end

function WV:ButtonMode(mode)
    WowVoiceDB.button = mode
    self.OnPlaybackChanged()
end

--------------------------------------------------- динамик в окнах заданий

local function playing(item)
    local head = WV.queue[1]
    return item and head and head.key == item.key and not WV.paused
end

if QuestFrame then
    local b = iconButton("WowVoiceQuestButton", QuestFrame, "Speaker", 22, function(tip)
        tip:AddLine(playing(WV.shown) and "Остановить" or "Озвучить этот текст")
    end, function() WV:Toggle(WV.shown) end)
    b:SetPoint("TOPRIGHT", QuestFrame, "TOPRIGHT", -46, -46)
    b:SetFrameLevel((QuestFrame:GetFrameLevel() or 0) + 10)
    b:Hide()

    function WV.OnQuestShown()
        if not WV.shown then return b:Hide() end
        b.icon:SetTexture(ICONS .. (playing(WV.shown) and "Stop" or "Speaker"))
        b:Show()
    end
end

if QuestLogFrame and QuestLogDetailScrollFrame then
    local b = iconButton("WowVoiceLogButton", QuestLogFrame, "Speaker", 22,
        "Озвучить выбранное задание", function() WV:PlayFromLog() end)
    b:SetPoint("TOPRIGHT", QuestLogDetailScrollFrame, "TOPRIGHT", -4, -4)
    b:SetFrameLevel((QuestLogDetailScrollFrame:GetFrameLevel() or 0) + 10)
end

-- Именно кнопка «Отказаться»: закрытие окна крестиком или Esc реплику не
-- прерывает, многие закрывают окно и слушают дальше.
if QuestFrameDeclineButton then
    QuestFrameDeclineButton:HookScript("OnClick", function()
        -- lastShown: к этому моменту окно уже могло закрыться
        local item = WV.lastShown
        if item and WowVoiceDB.dropDeclined then WV:Drop(item.key) end
    end)
end

------------------------------------------------------------- кнопка у миникарты

local mini = CreateFrame("Button", "WowVoiceMinimapButton", Minimap)
mini:SetWidth(31)
mini:SetHeight(31)
mini:SetFrameStrata("MEDIUM")
mini:SetFrameLevel(8)
mini:RegisterForClicks("LeftButtonUp", "RightButtonUp")
mini:RegisterForDrag("LeftButton")
mini:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight", "ADD")
do
    local bg = mini:CreateTexture(nil, "BACKGROUND")
    bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
    bg:SetWidth(20)
    bg:SetHeight(20)
    bg:SetPoint("TOPLEFT", mini, "TOPLEFT", 7, -5)
    local icon = mini:CreateTexture(nil, "ARTWORK")
    icon:SetTexture(ICONS .. "Speaker")
    icon:SetVertexColor(1, 0.82, 0)
    icon:SetWidth(16)
    icon:SetHeight(16)
    icon:SetPoint("TOPLEFT", mini, "TOPLEFT", 8, -7)
    local ring = mini:CreateTexture(nil, "OVERLAY")
    ring:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
    ring:SetWidth(53)
    ring:SetHeight(53)
    ring:SetPoint("TOPLEFT", mini, "TOPLEFT", 0, 0)
end

function WV:UpdateMinimap()
    local a = math.rad(WowVoiceDB.minimapAngle or 200)
    mini:ClearAllPoints()
    mini:SetPoint("CENTER", Minimap, "CENTER", 80 * math.cos(a), 80 * math.sin(a))
    if WowVoiceDB.minimap then mini:Show() else mini:Hide() end
end

local function followCursor()
    local x, y = GetCursorPosition()
    local scale = Minimap:GetEffectiveScale()
    local cx, cy = Minimap:GetCenter()
    WowVoiceDB.minimapAngle = math.deg(math.atan2(y / scale - cy, x / scale - cx))
    WV:UpdateMinimap()
end
mini:SetScript("OnDragStart", function(self) self:SetScript("OnUpdate", followCursor) end)
mini:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
mini:SetScript("OnClick", function(_, which)
    if which == "RightButton" then WV:TogglePause() else WV:ToggleSettings() end
end)
tooltip(mini, function(tip)
    tip:AddLine("WowVoice")
    tip:AddLine("Левая кнопка: настройки", 1, 1, 1)
    tip:AddLine("Правая кнопка: пауза / продолжить / повторить", 1, 1, 1)
end)

--------------------------------------------------------------------- настройки

local settings

local function buildSettings()
    local f = CreateFrame("Frame", "WowVoiceSettings", UIParent)
    f:SetWidth(380)
    f:SetHeight(440)
    f:SetPoint("CENTER", UIParent, "CENTER", 0, 40)
    f:SetFrameStrata("DIALOG")
    f:SetClampedToScreen(true)
    f:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        tile = true, tileSize = 32, edgeSize = 32,
        insets = { left = 11, right = 12, top = 12, bottom = 11 },
    })
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", function(self) self:StartMoving() end)
    f:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)
    f:Hide()
    tinsert(UISpecialFrames, "WowVoiceSettings")     -- закрывается по Esc

    local head = f:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    head:SetPoint("TOP", f, "TOP", 0, -20)
    head:SetText("WowVoice: озвучка заданий")
    CreateFrame("Button", "WowVoiceSettingsClose", f, "UIPanelCloseButton")
        :SetPoint("TOPRIGHT", f, "TOPRIGHT", -6, -6)

    local checks, y = {}, -48
    local function check(key, label, indent, get, set)
        local b = CreateFrame("CheckButton", "WowVoiceCheck_" .. key, f, "UICheckButtonTemplate")
        b:SetWidth(24)
        b:SetHeight(24)
        b:SetPoint("TOPLEFT", f, "TOPLEFT", 22 + indent, y)
        local text = f:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
        text:SetPoint("LEFT", b, "RIGHT", 4, 0)
        text:SetText(label)
        b.get = get or function() return WowVoiceDB[key] end
        b:SetScript("OnClick", function(self)
            local on = self:GetChecked() and true or false
            if set then set(on) else WowVoiceDB[key] = on end
        end)
        checks[#checks + 1] = b
        y = y - 25
    end

    check("enabled", "Озвучивать задания автоматически", 0, nil,
        function(on) WV:SetEnabled(on) end)
    check("autoAccept", "когда задание предлагают", 22)
    check("autoProgress", "когда задание ещё не выполнено", 22)
    check("autoComplete", "когда задание сдаёшь", 22)
    check("interrupt", "Новая реплика прерывает текущую (без очереди)", 0)
    check("skipHeard", "Не повторять то, что уже дослушано", 0)
    check("dropDeclined", "Замолкать, если отказался от задания", 0)
    check("button", "Показывать панель во время озвучки", 0,
        function() return WowVoiceDB.button ~= "off" end,
        function(on) WV:ButtonMode(on and "auto" or "off") end)
    check("lockPanel", "Закрепить панель на месте", 0)
    check("minimap", "Кнопка у миникарты", 0, nil, function(on)
        WowVoiceDB.minimap = on
        WV:UpdateMinimap()
    end)

    local slider = CreateFrame("Slider", "WowVoiceVolume", f, "OptionsSliderTemplate")
    slider:SetPoint("TOPLEFT", f, "TOPLEFT", 30, y - 24)
    slider:SetWidth(320)
    slider:SetMinMaxValues(0, 100)
    slider:SetValueStep(5)
    _G["WowVoiceVolumeLow"]:SetText("0%")
    _G["WowVoiceVolumeHigh"]:SetText("100%")
    local function caption(value)
        _G["WowVoiceVolumeText"]:SetText("Громкость озвучки: " .. value .. "%")
    end
    slider:SetScript("OnValueChanged", function(self, value)
        value = math.floor((value or self:GetValue()) + 0.5)
        caption(value)
        if not f.loading then WV:SetVolume(value / 100) end
    end)

    local function push(name, label, x, action)
        local b = CreateFrame("Button", name, f, "UIPanelButtonTemplate")
        b:SetWidth(108)
        b:SetHeight(22)
        b:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", x, 20)
        b:SetText(label)
        b:SetScript("OnClick", action)
    end
    push("WowVoiceTest", "Проверить звук", 22, function() WV:TestSound() end)
    push("WowVoiceReset", "Вернуть панель", 136, function() WV:ResetButton() end)
    push("WowVoiceSupport", "Автору", 250, function() StaticPopup_Show("WOWVOICE_BOOSTY") end)

    -- значения перечитываем при каждом открытии: их меняют и команды /wv
    f:SetScript("OnShow", function()
        for i = 1, #checks do checks[i]:SetChecked(checks[i].get() and true or false) end
        f.loading = true
        slider:SetValue(WowVoiceDB.volume * 100)
        caption(math.floor(WowVoiceDB.volume * 100 + 0.5))
        f.loading = false
    end)
    return f
end

function WV:ToggleSettings()
    settings = settings or buildSettings()
    if settings:IsShown() then settings:Hide() else settings:Show() end
end
