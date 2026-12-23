-- Lua 5.1, from repository root. Needs no sound pack: data is stubbed.
-- Widgets reject methods that are not on the list, so typos fail here.
local now, title, npc, guid = 0, nil, "Маршал", nil
local allowed = {}
for m in ([[SetPoint ClearAllPoints SetAllPoints SetFrameStrata SetFrameLevel SetClampedToScreen
    SetBackdrop SetBackdropColor SetBackdropBorderColor SetMovable EnableMouse RegisterForDrag
    RegisterForClicks RegisterEvent StartMoving StopMovingOrSizing SetHighlightTexture SetVertexColor
    SetJustifyH SetStatusBarTexture SetStatusBarColor SetMinMaxValues SetValueStep SetOwner AddLine]]):gmatch("%S+") do
    allowed[m] = function() end
end
local W = setmetatable({}, { __index = allowed })
function W:SetScript(k, v) self.s[k] = v end
function W:HookScript(k, v) local old = assert(self.s[k]); self.s[k] = function(...) old(...) v(...) end end
function W:SetText(v) self.text = v end
function W:SetTexture(v) self.texture = v end
function W:Show() local was = self.shown; self.shown = true
    if not was and self.s.OnShow then self.s.OnShow(self) end end
function W:Hide() self.shown = false end
function W:IsShown() return self.shown end
function W:SetWidth(v) self.w = v end
function W:SetHeight(v) self.h = v end
function W:SetChecked(v) self.checked = v end
function W:GetChecked() return self.checked and 1 or nil end
function W:GetValue() return self.value end
function W:SetValue(v) if v ~= self.value then self.value = v
    if self.s.OnValueChanged then self.s.OnValueChanged(self, v) end end end
function W:GetPoint() return "CENTER", nil, "CENTER", 5, 6 end
function W:GetFrameLevel() return 1 end
function W:GetEffectiveScale() return 1 end
function W:GetCenter() return 100, 100 end
function CreateFrame(_, name, _, template)
    local f = setmetatable({ s = {}, shown = true }, { __index = W })
    if name then _G[name] = f end
    if template == "OptionsSliderTemplate" then
        for _, k in ipairs{"Low","High","Text"} do CreateFrame(nil, name .. k) end
    end
    return f
end
function W:CreateTexture() return CreateFrame() end
function W:CreateFontString() return CreateFrame() end
for _, n in ipairs{"UIParent","Minimap","GameTooltip","QuestFrame","QuestLogFrame",
                   "QuestLogDetailScrollFrame","QuestFrameDeclineButton"} do CreateFrame(nil, n) end
QuestFrameDeclineButton.s.OnClick = function() end
local chat = {}
DEFAULT_CHAT_FRAME = { AddMessage = function(_, m) chat[#chat+1] = m end }
format, strlower, strfind, gsub, strsub, tinsert =
    string.format, string.lower, string.find, string.gsub, string.sub, table.insert
strtrim = function(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
strsplit = function(_, s) local a, b = s:match("^(%S*) *(.*)$"); return a, b end
StaticPopupDialogs, SlashCmdList, UISpecialFrames = {}, {}, {}
GetTime = function() return now end
UnitName = function() return npc end
UnitGUID = function() return guid end
GetTitleText = function() return title end
GetQuestText = function() return "x" end
GetProgressText, GetRewardText = GetQuestText, GetQuestText
GetCursorPosition = function() return 100, 200 end
GetQuestLogSelection = function() return 1 end
GetQuestLogTitle = function() return title, 1, nil, 0, nil end
GetQuestLogQuestText = function() return ("y"):rep(50), "" end
local cv = { Sound_EnableMusic="0", Sound_MusicVolume="0.3", Sound_EnableAllSound="1", Sound_MasterVolume="1" }
GetCVar = function(k) return cv[k] end
SetCVar = function(k, v) cv[k] = v end
IsAddOnLoaded = function() return true end
local audio
PlayMusic = function(p) audio = p:match("[^\\]+$") end
StopMusic = function() end

WowVoiceIndex = {
    ["Один"] = {{ q=1, n="Маршал", a=10 }}, ["Два"] = {{ q=2, n="Маршал", a=10 }},
    ["Три"] = {{ q=3, n="Маршал", a=10 }},
    ["Цепочка"] = {{ q=8, n="Маршал", a=10 }, { q=9, n="Другой", a=50 }},
}
WowVoiceDur = {}
for _, k in ipairs{"1a","1p","1c","2a","2p","2c","3a","8a","9a","179a"} do WowVoiceDur[k] = 10 end
dofile("WowVoice/Core.lua")
dofile("WowVoice/UI.lua")
local WV, q = WowVoice, WowVoice.queue
local function event(e, t) title = t or title; WowVoiceFrame.s.OnEvent(WowVoiceFrame, e, "WowVoice") end
local function click(b, which) b.s.OnClick(b, which) end
local function finish() now = now + 11; WowVoiceTicker.s.OnUpdate(WowVoiceTicker) end
local function reset() WV:Silence(); WV.heard = {} end
event("ADDON_LOADED"); event("PLAYER_LOGIN")
assert(#chat == 2, "short greeting")
assert(not WowVoicePanel.shown and WowVoiceMinimapButton.shown)

-- heard lines stay quiet, the speaker still plays and stops them
event("QUEST_DETAIL", "Один"); assert(audio == "1a.ogg" and WowVoicePanel.shown)
finish(); assert(#q == 0 and cv.Sound_MusicVolume == "0.3" and cv.Sound_EnableMusic == "0")
event("QUEST_DETAIL"); assert(#q == 0)
assert(WowVoiceQuestButton.shown)
click(WowVoiceQuestButton); assert(#q == 1 and audio == "1a.ogg")
click(WowVoiceQuestButton); assert(#q == 0)
click(WowVoiceStopButton); assert(#q == 1, "main button replays when idle")
event("QUEST_FINISHED"); assert(not WowVoiceQuestButton.shown and #q == 1)

-- a turn-in drops the waiting offer and question of the same quest only
reset()
event("QUEST_DETAIL", "Один"); event("QUEST_DETAIL", "Два"); event("QUEST_PROGRESS", "Два"); event("QUEST_DETAIL", "Три")
assert(#q == 4); event("QUEST_COMPLETE", "Два")
assert(#q == 3 and q[1].key == "1a" and q[2].key == "3a" and q[3].key == "2c")
-- question already playing is cut by the turn-in
reset(); event("QUEST_PROGRESS", "Один"); event("QUEST_COMPLETE")
assert(#q == 1 and audio == "1c.ogg")

-- decline, both waiting and playing, with the window already closed
reset(); event("QUEST_DETAIL", "Один"); event("QUEST_DETAIL", "Два"); event("QUEST_FINISHED")
click(QuestFrameDeclineButton); assert(#q == 1 and q[1].key == "1a")
event("QUEST_DETAIL", "Один"); click(QuestFrameDeclineButton); assert(#q == 0)

-- interrupt mode; reopening does not restart the line
reset(); WowVoiceDB.interrupt = true
event("QUEST_DETAIL", "Один"); event("QUEST_DETAIL", "Два"); assert(#q == 1 and audio == "2a.ogg")
now = now + 4; event("QUEST_DETAIL"); assert(WV:Progress() == 4)
WowVoiceDB.interrupt = false

-- the quest log ignores the current target and picks by text length
reset(); title = "Цепочка"; click(WowVoiceLogButton); assert(q[1].key == "9a")

-- settings window
SlashCmdList.WOWVOICE(""); assert(WowVoiceSettings.shown)
assert(WowVoiceVolumeText.text == "Громкость озвучки: 100%" and WowVoiceVolume.value == 100)
WowVoiceVolume:SetValue(40)
assert(WowVoiceDB.volume == 0.4 and cv.Sound_MusicVolume == "0.4", "volume applies at once")
local function toggle(key) local b = _G["WowVoiceCheck_" .. key]; b.checked = not b.checked; click(b) end
toggle("autoProgress"); reset(); event("QUEST_PROGRESS", "Один"); assert(#q == 0)
toggle("button"); event("QUEST_DETAIL"); assert(#q == 1 and not WowVoicePanel.shown); toggle("button")
assert(WowVoicePanel.shown); toggle("minimap"); assert(not WowVoiceMinimapButton.shown)
toggle("enabled"); assert(#q == 0); event("QUEST_DETAIL", "Два"); assert(#q == 0)
click(WowVoiceQuestButton); assert(#q == 1, "speaker works with auto off")
WV:Silence(); assert(cv.Sound_MusicVolume == "0.3")
click(WowVoiceTest); assert(audio == "179a.ogg")
SlashCmdList.WOWVOICE(""); assert(not WowVoiceSettings.shown)

-- tooltips, dragging, every slash command
for _, b in ipairs{WowVoicePanel, WowVoiceStopButton, WowVoiceGear, WowVoiceQuestButton, WowVoiceMinimapButton} do b.s.OnEnter(b) end
WowVoicePanel.s.OnUpdate(); WowVoicePanel.s.OnDragStop(WowVoicePanel); assert(WowVoiceDB.panelPos[3] == 5)
click(WowVoiceReset); assert(not WowVoiceDB.panelPos)
WowVoiceMinimapButton.s.OnDragStart(WowVoiceMinimapButton)
WowVoiceMinimapButton.s.OnUpdate(); assert(math.abs(WowVoiceDB.minimapAngle - 90) < 0.01)
for _, c in ipairs{"on","pause","resume","next","replay","stop","volume 0.5","button auto","button reset","help","test 1","test 999"} do
    SlashCmdList.WOWVOICE(c)
end
event("PLAYER_LOGOUT"); assert(cv.Sound_MusicVolume == "0.3" and cv.Sound_EnableMusic == "0")
print("UI OK")
