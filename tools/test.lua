-- Lua 5.1, from repository root
local now, title, npc = 0
local function noop() end
format, strlower = string.format, string.lower
Minimap, UISpecialFrames, tinsert = {}, {}, table.insert
strtrim = function(s) return s end
strsplit = function(_,s) return s:match("^(%S+) *(.*)$") end
StaticPopupDialogs, SlashCmdList, DEFAULT_CHAT_FRAME = {}, {}, {AddMessage=noop}
function CreateFrame(_, name)
    local f = setmetatable({
        SetScript=function(self,k,v) self[k]=v end,
        SetText=function(self,v) self.label=v end,
        Show=function(self) self.visible=true end,
        Hide=function(self) self.visible=false end,
        CreateTexture=function() return CreateFrame() end,
        CreateFontString=function() return CreateFrame() end,
    },{__index=function() return noop end})
    if name then _G[name]=f end
    return f
end
GetTime = function() return now end
UnitName = function() return npc end
UnitGUID = noop
GetTitleText = function() return title end
GetQuestText, GetProgressText, GetRewardText = noop, noop, noop
local cv = {Sound_EnableMusic="0",Sound_MusicVolume="0.3"}
GetCVar = function(k) return cv[k] end
SetCVar = function(k,v) cv[k]=v end
local audio={}
PlayMusic = function(path)
    local file = assert(io.open(path:gsub("^Interface\\AddOns\\",""):gsub("\\","/"), "rb"))
    assert(file:read(4)=="OggS")
    file:close()
    audio[#audio+1]=path:match("[^\\]+$")
end
StopMusic = noop
for line in io.lines("WowVoice/WowVoice.toc") do
    if line:match("%.lua$") then dofile("WowVoice/"..line) end
end
local event = function(e) WowVoiceFrame:OnEvent(e,"WowVoice") end
event("ADDON_LOADED")
local q=WowVoice.queue
title="Нежелательное присутствие"
event("QUEST_DETAIL")
now=7
title="Главный планировщик"
event("QUEST_DETAIL")
event("QUEST_DETAIL")
assert(#q==2 and #audio==1 and audio[1]=="10000a.ogg")
WowVoiceStopButton:OnClick()
now=120
title,npc="Посредник Огнекрылых","Телория Плащ Теней"
event("QUEST_DETAIL")
WowVoiceTicker:OnUpdate()
assert(#q==3 and #audio==2 and audio[2]=="Silence.ogg" and WowVoicePanel.visible)
assert(cv.Sound_EnableMusic=="0" and cv.Sound_MusicVolume=="0.3")
WowVoiceStopButton:OnClick()
assert(audio[3]=="10000a_3.ogg")
now=141
WowVoiceTicker:OnUpdate()
assert(#audio==3)
now=144
WowVoiceTicker:OnUpdate()
assert(audio[4]=="10001a.ogg")
SlashCmdList.WOWVOICE("pause")
WowVoiceNext:OnClick()
assert(#q==1 and WowVoice.paused)
SlashCmdList.WOWVOICE("resume")
assert(audio[#audio]=="10002a.ogg")
event("QUEST_PROGRESS")
assert(#q==1)
event("QUEST_COMPLETE")
assert(#q==2)
WowVoiceNext:OnClick()
assert(audio[#audio]=="10002c.ogg")
now=200
WowVoiceTicker:OnUpdate()
assert(#q==0 and not WowVoicePanel.visible)
event("QUEST_DETAIL")
WowVoiceClear:OnClick()
assert(#q==0 and not WowVoice.paused)
print("Queue OK")
