--[[ WowVoice — озвучка текстов квестов заранее сгенерированными голосами.

Как это работает:
  1. Ловим события окна квеста (выдача / в процессе / сдача).
  2. Берём название квеста и имя (или entry id) NPC.
  3. По индексу WowVoiceIndex находим quest_id — название не уникально,
     поэтому кандидаты доразводятся по NPC и по длине текста на экране.
  4. Играем Interface\AddOns\WowVoiceSounds\<quest_id><секция>.mp3

Совместимость: 3.3.5a и современные Classic-клиенты. Различия API спрятаны
в Playback — на старом клиенте PlaySoundFile нельзя остановить, поэтому
по умолчанию играем через PlayMusic/StopMusic.
]]

local ADDON = "WowVoice"
local SOUND_ADDON = "WowVoiceSounds"

-- секции текста: a = выдача, p = в процессе, c = сдача
local SECTION = { accept = "a", progress = "p", complete = "c" }

local defaults = {
    enabled  = true,
    channel  = "auto",   -- auto | sound | music
    ext      = "ogg",    -- формат пака: ogg | mp3
    stopmode = "silence",-- чем глушить музыку: silence | cvar | stopmusic
    button   = "auto",   -- кнопка остановки: auto | always | off
    volume   = 1.0,      -- громкость реплики (музыкальный канал), 0..1
    tail     = 0.05,     -- сдвиг момента остановки, сек. Таймер отсчитывает
                         -- длительность от ВЫЗОВА PlayMusic, а звук стартует чуть
                         -- позже (буферизация) — на эту величину и сдвигаем стоп,
                         -- чтобы не обрывать конец. Подобрано на слух: 0.05 —
                         -- стоп ровно на конце. Файлы ogg без хвостовой тишины,
                         -- поэтому это чистый сдвиг, не тишина. Больше — PlayMusic
                         -- успевает зациклиться и в конце слышен короткий повтор
                         -- начала. Тонкая настройка: /wv tail 0.1 (если рубит
                         -- конец) / 0 (если слышен повтор).
    debug    = false,

    autoAccept   = true, -- что озвучивать само: выдачу,
    autoProgress = true, -- реплику «ну что, принёс?»
    autoComplete = true, -- и сдачу
    interrupt    = false,-- true: новая реплика сразу сменяет текущую, без очереди
    skipHeard    = true, -- дослушанное до конца не повторять само (до выхода из игры)
    dropDeclined = true, -- нажал «Отказаться» — реплика убирается
    lockPanel    = false,
    minimap      = true,
    minimapAngle = 200,
}

local WV = {}
_G.WowVoice = WV

--------------------------------------------------------------------- утилиты

local function msg(fmt, ...)
    local text = select("#", ...) > 0 and format(fmt, ...) or fmt
    DEFAULT_CHAT_FRAME:AddMessage("|cff66ccff" .. ADDON .. "|r: " .. text)
end

local function dbg(fmt, ...)
    if WowVoiceDB and WowVoiceDB.debug then msg(fmt, ...) end
end

-- Длина строки в байтах: тексты в индексе меряны так же (UTF-8),
-- поэтому сравнение корректно и без разбора символов.
local function blen(s)
    return s and #s or 0
end

--[[ entry id NPC из GUID.
     Современный клиент: "Creature-0-3777-0-128-1234-000078EF2C" -> поле 6.
     3.3.5a: "0xF130007C4A000123" -> F130 | entry(6 hex) | счётчик(6 hex).
     На 3.3.5a разбор стоит перепроверить на живом клиенте: у некоторых
     сборок раскладка отличается, поэтому имя NPC остаётся основным ключом. ]]
local function npcIdFromGUID(guid)
    if not guid then return nil end
    if strfind(guid, "-") then
        local kind, _, _, _, _, id = strsplit("-", guid)
        if kind == "Creature" or kind == "Vehicle" or kind == "GameObject" then
            return tonumber(id)
        end
        return nil
    end
    local hex = gsub(guid, "^0[xX]", "")
    if #hex == 16 then
        return tonumber(strsub(hex, 5, 10), 16)
    end
    return nil
end

local function currentNPC()
    local name = UnitName("npc") or UnitName("questnpc") or UnitName("target")
    local guid = UnitGUID("npc") or UnitGUID("questnpc") or UnitGUID("target")
    return name, npcIdFromGUID(guid)
end

----------------------------------------------------------------- воспроизведение

local Playback = {}
do
    -- современные клиенты возвращают handle из PlaySoundFile и умеют StopSound
    local canStopSound = (type(StopSound) == "function")
    local handle, playing = nil, false

    --[[ PlayMusic зацикливает файл, поэтому реплику гасим сами, как только
         истекла её длительность (берётся из Durations.lua). Если длительность
         неизвестна, работает страховочный предел — зациклиться навсегда нельзя.
         C_Timer на 3.3.5a нет, поэтому считаем время в OnUpdate. ]]
    local FALLBACK_LIMIT = 180      -- сек, если длительность неизвестна
    local stopAt = nil
    local restoreAt, musicWasOn = nil, nil
    local savedVol, savedEnable = nil, nil

    local SILENCE = "Interface\\AddOns\\WowVoice\\Silence.ogg"

    --[[ Реплика идёт через музыкальный канал, поэтому её слышимость зависит от
         Sound_MusicVolume и Sound_EnableMusic. Если музыка тихая или выключена
         (а после смены персонажа это состояние слетает), звука нет или он еле
         слышен. Поэтому перед КАЖДЫМ воспроизведением принудительно включаем
         музыку и поднимаем громкость, а на остановке возвращаем как было. ]]
    local function forceAudio()
        if savedVol == nil then                      -- запомнить оригинал один раз
            savedVol = GetCVar("Sound_MusicVolume")
            savedEnable = GetCVar("Sound_EnableMusic")
        end
        SetCVar("Sound_EnableMusic", "1")
        local v = (WowVoiceDB and WowVoiceDB.volume) or 1.0
        SetCVar("Sound_MusicVolume", tostring(v))
    end

    local function restoreAudio()
        if savedVol ~= nil then
            SetCVar("Sound_MusicVolume", savedVol)
            SetCVar("Sound_EnableMusic", savedEnable or "1")
            savedVol, savedEnable = nil, nil
        end
    end

    --[[ Реплика НЕ обрывается при закрытии окна квеста — так задумано:
         игрок закрывает окно и слушает дальше. Оборвать можно кнопкой.
         Таймер нужен лишь чтобы погасить зацикливание PlayMusic. ]]
    local ticker = CreateFrame("Frame", "WowVoiceTicker")
    ticker:Hide()

    --[[ На 3.3.5a StopMusic() не обрывает файл, запущенный PlayMusic, — проверено
         на живом клиенте. Отсюда несколько способов заглушить, переключаются
         через /wv stopmode, проверяются через /wv stoptest:
           silence   — подменить поток коротким молчанием (PlayMusic заменяет текущее)
           cvar      — на мгновение выключить музыкальный канал
           stopmusic — только StopMusic() (штатный путь, на Sirus не работает) ]]
    local function killMusic()
        local how = (WowVoiceDB and WowVoiceDB.stopmode) or "silence"
        if how == "stopmusic" then
            StopMusic()
        elseif how == "cvar" then
            StopMusic()
            musicWasOn = GetCVar("Sound_EnableMusic")
            SetCVar("Sound_EnableMusic", "0")
            restoreAt = GetTime() + 0.25
            ticker:Show()
        else
            PlayMusic(SILENCE)
            StopMusic()
        end
        dbg("глушу музыку способом «%s»", how)
    end

    ticker:SetScript("OnUpdate", function()
        local now = GetTime()
        if restoreAt and now >= restoreAt then
            SetCVar("Sound_EnableMusic", musicWasOn or "1")
            restoreAt = nil
            if not stopAt then ticker:Hide() end
        end
        if not stopAt then return end
        if now >= stopAt then
            dbg("стоп: реплика доиграла")
            WV:Next(true)
        end
    end)

    --[[ Канал воспроизведения. Звуковой выбирается только там, где его можно
         остановить: на 3.3.5a StopSound отсутствует, и реплику было бы нечем
         оборвать — поэтому там всегда музыкальный, даже если выбран sound. ]]
    function Playback:mode()
        local pick = (WowVoiceDB and WowVoiceDB.channel) or "auto"
        if pick == "sound" and not canStopSound then return "music" end
        if pick ~= "auto" then return pick end
        return canStopSound and "sound" or "music"
    end

    function Playback:Stop()
        stopAt = nil
        if not restoreAt then ticker:Hide() end
        if not playing then return end
        playing = false
        if handle and canStopSound then
            StopSound(handle)
            handle = nil
        elseif self.usedMusic then
            killMusic()
            restoreAudio()
            self.usedMusic = false
        end
        if WV.OnPlaybackChanged then WV.OnPlaybackChanged(false) end
    end

    -- duration — длительность реплики (nil, если неизвестна)
    function Playback:Play(path, duration)
        local mode = self:mode()
        if mode == "music" then
            -- новый файл сам вытесняет текущий поток, глушить перед ним не нужно
            stopAt = nil
            restoreAt = nil
            forceAudio()                 -- музыка вкл + нужная громкость
            PlayMusic(path)
            self.usedMusic, playing = true, true
            local tail = (WowVoiceDB and WowVoiceDB.tail) or 0.05
            stopAt = GetTime() + (duration or FALLBACK_LIMIT) + tail
            ticker:Show()
            if WV.OnPlaybackChanged then WV.OnPlaybackChanged(true) end
            return true
        end
        self:Stop()
        if not canStopSound then
            -- 3.3.5a: у PlaySoundFile один аргумент и нет возвращаемых значений,
            -- поэтому узнать, проигрался ли файл, изнутри Lua невозможно
            PlaySoundFile(path)
            playing = true
            return true
        end
        local ok, h = PlaySoundFile(path, "Dialog")
        if ok then
            handle, playing = h, true
            -- Кнопка остановки в режиме «auto»: показать и запланировать
            -- авто-скрытие по длительности. PlaySoundFile не зацикливается,
            -- поэтому таймер здесь лишь прячет кнопку в конце реплики (StopSound
            -- на уже доигравший поток безвреден). В музыкальной ветке это делает
            -- тот же ticker/stopAt — тут повторяем для звукового канала.
            local tail = (WowVoiceDB and WowVoiceDB.tail) or 0.05
            stopAt = GetTime() + (duration or FALLBACK_LIMIT) + tail
            ticker:Show()
            if WV.OnPlaybackChanged then WV.OnPlaybackChanged(true) end
            return true
        end
        return false
    end

    function Playback:canStop() return canStopSound end

    -- Громкость меняется сразу и у звучащей реплики, а не со следующей.
    function Playback:ApplyVolume()
        if playing and self.usedMusic then forceAudio() end
    end
end

--------------------------------------------------------------------- поиск квеста

--[[ Нормализация названия для поиска: сводит ё→е и Ё→Е. Индекс собран из текста
     с «ё», а клиент 3.3.5a (Sirus/офф, рус. локаль) отдаёт названия через «е»
     без точек. Байты разные (ё=D1 91, е=D0 B5), поэтому точный матч рушится на
     ~430 названиях. Свод обеих сторон к одному виду чинит совпадение независимо
     от того, какая сторона пишет ё. Сами данные индекса остаются на «ё». ]]
local function normTitle(s)
    if not s then return s end
    s = gsub(s, "\209\145", "\208\181")   -- ё -> е
    s = gsub(s, "\208\129", "\208\149")   -- Ё -> Е
    return s
end

-- Возвращает quest_id или nil. Кандидаты берутся по названию, затем
-- фильтруются по NPC и доразводятся по близости длины текста.
function WV:Resolve(title, section, shownText, ignoreNPC)
    local index = _G.WowVoiceIndex
    if not index then return nil, "нет индекса (Index.lua)" end

    local list = index[title]
    if not list then
        -- фолбэк по нормализованному названию (ё/е). Карту строим один раз.
        local norm = WV._indexNorm
        if not norm then
            norm = {}
            for name, l in pairs(index) do
                local nn = normTitle(name)
                if norm[nn] == nil then norm[nn] = l end
            end
            WV._indexNorm = norm
        end
        list = norm[normTitle(title)]
    end
    if not list then return nil, "квест не найден в индексе" end

    local npcName, npcId
    -- в журнале заданий текущая цель к тексту отношения не имеет
    if not ignoreNPC then npcName, npcId = currentNPC() end

    -- Какой NPC произносит реплику: accept — ВЫДАЮЩИЙ (i/n), progress/complete —
    -- ПРИНИМАЮЩИЙ (ei/en, кому сдаёшь). Для цепочек с общим названием, где
    -- сдаёшь одному NPC, но выдают разные (BC 458/459 «Защитница леса»), фильтр
    -- по выдающему для complete брал не тот квест. ei/en в индексе есть только
    -- когда принимающий ОТЛИЧАЕТСЯ от выдающего — иначе откатываемся на i/n.
    local isEnd = (section == "c" or section == "p")

    -- фильтр по NPC, если он вообще известен
    local pool = {}
    if npcName or npcId then
        for i = 1, #list do
            local e = list[i]
            local eid = (isEnd and e.ei) or e.i
            local enm = (isEnd and e.en) or e.n
            if (npcId and eid == npcId) or (npcName and enm == npcName) then
                pool[#pool + 1] = e
            end
        end
    end
    if #pool == 0 then pool = list end
    if #pool == 1 then return pool[1].q end

    -- доразвод по длине показанного текста
    local want = blen(shownText)
    local best, bestDiff
    for i = 1, #pool do
        local e = pool[i]
        local stored = e[section]
        if stored then
            local diff = math.abs(stored - want)
            if not bestDiff or diff < bestDiff then
                best, bestDiff = e, diff
            end
        end
    end
    if best then
        dbg("развод по длине: %d кандидатов, взят quest %d (|%d-%d|=%d)",
            #pool, best.q, want, best[section] or -1, bestDiff or -1)
        return best.q
    end
    return pool[1].q
end

--[[ Путь к файлу озвучки. В боевой установке имена захешированы под лицензию:
     файл на диске = HMAC-SHA256(content_key, «179a»)[:32]..".ogg" — установщик
     переименовал их так же (Hash.lua и Python дают идентичный результат). Без
     лицензии (dev-пак из deploy_addon.py) — канонические имена «179a.ogg». ]]
WV._nameCache = {}
function WV:SoundPath(questId, section)
    local key = tostring(questId) .. section
    local secret = WV.license and WV.license.content_key
    if secret and secret ~= "" and WowVoiceHash then
        local name = WV._nameCache[key]
        if not name then
            name = WowVoiceHash.filename(secret, key)
            WV._nameCache[key] = name
        end
        return "Interface\\AddOns\\" .. SOUND_ADDON .. "\\" .. name
    end
    local ext = (WowVoiceDB and WowVoiceDB.ext) or "ogg"
    return "Interface\\AddOns\\" .. SOUND_ADDON .. "\\" .. key .. "." .. ext
end

------------------------------------------------------------------------ логика



-- Реальный questID показанного окна квеста. На современных клиентах (MoP
-- Classic, Classic Era, Anniversary, retail) GetQuestID() отдаёт точный квест —
-- это надёжнее угадывания по названию/длине текста и лечит «не тот класс» для
-- классовых/фракционных/расовых вариантов с общим названием. На 3.3.5a такого
-- API нет -> nil, тогда откатываемся на WV:Resolve по тексту.
local function shownQuestID()
    if type(GetQuestID) == "function" then
        local ok, id = pcall(GetQuestID)
        if ok and type(id) == "number" and id > 0 then return id end
    end
    return nil
end

-- Keep the resolved NPC/quest choice even after the player changes targets.
local queue, pending = {}, {}
WV.queue = queue
WV.heard = {}                         -- дослушано до конца в этом сеансе

-- Реплика для показанного текста: { key, path, title } или nil, если её нет в паке.
function WV:Find(section, title, text, questId, ignoreNPC)
    if not questId then
        -- старый клиент без API questID: угадываем по названию + тексту + NPC
        if not title or title == "" then return nil end
        local err
        questId, err = self:Resolve(title, section, text, ignoreNPC)
        if not questId then
            dbg("«%s»: %s", title, err or "не разрешён")
            return nil
        end
    end
    local key = questId .. section
    if not (WowVoiceDur and WowVoiceDur[key]) then
        dbg("«%s»: реплики %s нет в паке", title or "?", key)
        return nil
    end
    return { key = key, path = self:SoundPath(questId, section), title = title }
end

local AUTO = { a = "autoAccept", p = "autoProgress", c = "autoComplete" }

function WV:Speak(section, title, text)
    local item = self:Find(section, title, text, shownQuestID())
    self.shown = item                 -- её играет динамик в окне задания
    self.lastShown = item             -- не сбрасывается при закрытии окна
    if self.OnQuestShown then self.OnQuestShown() end
    if not item then return end

    -- Разговор ушёл дальше: прежние реплики этого задания уже не к месту.
    if section == "c" then self:DropOutdated(item.key) end

    if not WowVoiceDB.enabled or not WowVoiceDB[AUTO[section]] then return end
    if WowVoiceDB.skipHeard and self.heard[item.key] then return end
    if WowVoiceDB.interrupt then
        -- повторно открытое окно не должно начинать ту же реплику заново
        if not (queue[1] and queue[1].key == item.key) then self:PlayNow(item) end
    else
        self:Enqueue(item.key, item.path, item.title)
    end
end

local function refresh()
    if WV.OnPlaybackChanged then WV.OnPlaybackChanged(false) end
end

local function playHead()
    local item = queue[1]
    if not item or WV.paused then return refresh() end
    local offset, path = 0, item.path
    local points = WowVoiceResume and WowVoiceResume[item.key]
    if points and path:sub(-4) == ".ogg" and item.elapsed then
        for i = #points, 1, -1 do
            if points[i] <= item.elapsed then
                offset = points[i]
                local folder = format("%05d", tonumber(item.key:sub(1, -2))):sub(1, 2)
                path = "Interface\\AddOns\\WowVoice\\Resume\\" .. folder .. "\\" .. item.key .. "_" .. i .. ".ogg"
                break
            end
        end
    end
    WV.last = item
    item.started = GetTime() - offset
    if not Playback:Play(path, item.duration - offset) then WV:Next() end
end

function WV:Enqueue(key, path, title)
    local duration = WowVoiceDur and WowVoiceDur[key]
    -- Unvoiced sections must not block the rest of the queue.
    if not duration or pending[key] then return end
    pending[key] = true
    queue[#queue+1] = {key=key, path=path, duration=duration, title=title}
    if #queue == 1 then playHead() else refresh() end
end

-- Сыграть сейчас: текущая реплика уступает место, остальная очередь остаётся.
function WV:PlayNow(item)
    local duration = item and WowVoiceDur and WowVoiceDur[item.key]
    if not duration then return false end
    local current = table.remove(queue, 1)
    if current then pending[current.key] = nil end
    if pending[item.key] then
        for i = #queue, 1, -1 do
            if queue[i].key == item.key then table.remove(queue, i) end
        end
    end
    pending[item.key] = true
    table.insert(queue, 1, { key = item.key, path = item.path,
                             duration = duration, title = item.title })
    self.paused = false
    playHead()
    return true
end

function WV:Replay()
    if not self.last then return msg("пока нечего повторять") end
    self:PlayNow(self.last)
end

function WV:TogglePause()
    if self.paused then self:Resume()
    elseif queue[1] then self:Pause()
    else self:Replay() end
end

-- Убрать реплику, где бы она ни была: в ожидании или уже звучит.
function WV:Drop(key)
    if not pending[key] then return end
    if queue[1].key == key then return self:Next() end
    for i = #queue, 2, -1 do
        if queue[i].key == key then table.remove(queue, i) end
    end
    pending[key] = nil
    refresh()
end

--[[ Пришла сдача. Ожидающая выдача и вопрос «принёс?» того же задания уже
     неактуальны. Выдачу, которая звучит прямо сейчас, даём дослушать. ]]
function WV:DropOutdated(completeKey)
    local id = completeKey:sub(1, -2)
    self:Drop(id .. "p")
    if queue[1] and queue[1].key ~= id .. "a" then self:Drop(id .. "a") end
end

-- Сколько секунд прозвучало и сколько всего — для полоски на панели.
function WV:Progress()
    local item = queue[1]
    if not item then return 0, 1 end
    local t = self.paused and (item.elapsed or 0) or (GetTime() - (item.started or GetTime()))
    return math.max(0, math.min(t, item.duration)), item.duration
end

-- Реплика задания, выбранного в журнале.
function WV:PlayFromLog()
    local index = GetQuestLogSelection()
    local title, _, _, _, isHeader
    if index and index > 0 then title, _, _, _, isHeader = GetQuestLogTitle(index) end
    if not title or isHeader then return msg("выбери задание в журнале") end
    local link = type(GetQuestLink) == "function" and GetQuestLink(index)
    local id = link and tonumber(link:match("quest:(%d+)"))
    local item = self:Find("a", title, (GetQuestLogQuestText()), id, true)
    if not item then return msg("для «%s» озвучки нет", title) end
    self:Toggle(item)
end

-- Динамик: первое нажатие играет, повторное останавливает эту же реплику.
function WV:Toggle(item)
    if not item then return msg("для этого текста озвучки нет") end
    if queue[1] and queue[1].key == item.key and not self.paused then
        self:Next()
    else
        self:PlayNow(item)
    end
end

function WV:SetEnabled(on)
    WowVoiceDB.enabled = on and true or false
    if not on then self:Silence() end
end

function WV:SetVolume(v)
    WowVoiceDB.volume = math.max(0, math.min(1, v))
    Playback:ApplyVolume()
end

-- Проверка звука: заодно подсказываем, если он выключен в самой игре.
function WV:TestSound()
    local function cvar(name)
        local ok, v = pcall(GetCVar, name)
        return ok and v or nil
    end
    if cvar("Sound_EnableAllSound") == "0" then
        msg("|cffff8800в игре выключен весь звук|r — включи его в настройках звука")
    elseif tonumber(cvar("Sound_MasterVolume") or 1) == 0 then
        msg("|cffff8800общая громкость игры на нуле|r")
    elseif WowVoiceDB.volume == 0 then
        msg("|cffff8800громкость озвучки на нуле|r")
    end
    self:PlayNow({ key = "179a", path = self:SoundPath(179, "a"), title = "Проверка звука" })
end

function WV:Pause()
    local item = queue[1]
    if not item or self.paused then return end
    self.paused = true
    item.elapsed = math.max(0, GetTime() - item.started - 0.1)
    Playback:Stop()
    refresh()
end

function WV:Resume()
    if not self.paused then return end
    self.paused = false
    playHead()
end

-- finished — реплика дозвучала сама, а не пропущена игроком
function WV:Next(finished)
    local item = table.remove(queue, 1)
    if item then
        pending[item.key] = nil
        if finished then self.heard[item.key] = true end
    end
    if not queue[1] then self.paused = false end
    if queue[1] and not self.paused then
        playHead()
    else
        Playback:Stop()
        refresh()
    end
end

function WV:Silence()
    for i = #queue, 1, -1 do
        pending[queue[i].key] = nil
        queue[i] = nil
    end
    self.paused = false
    Playback:Stop()
    refresh()
end

------------------------------------------------------------------------ события

--[[ Аддон с CurseForge — это только «плеер». Файлы озвучки (WowVoiceSounds)
     большие и лежат на GitHub. Если их не поставили — квесты молчат, а игрок не
     понимает почему. Проверяем на входе и, если звука нет, выводим крупное
     предупреждение со ссылкой. Проверка на PLAYER_LOGIN: к этому моменту все
     аддоны уже загружены, поэтому нет ложных срабатываний из-за порядка загрузки. ]]
local function warnIfNoSounds()
    local isLoaded = (C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded
    if isLoaded and isLoaded(SOUND_ADDON) then return end
    msg("|cffff2020ОЗВУЧКА НЕ УСТАНОВЛЕНА.|r Нужна папка WowVoiceSounds.")
    msg("Скачай архив для своей версии игры и распакуй в Interface\\AddOns:")
    msg("|cff33ff99github.com/HappyDridex/wowvoice/releases|r")
end

local f = CreateFrame("Frame", "WowVoiceFrame")
f:RegisterEvent("ADDON_LOADED")
f:RegisterEvent("PLAYER_LOGIN")
f:RegisterEvent("QUEST_DETAIL")
f:RegisterEvent("QUEST_PROGRESS")
f:RegisterEvent("QUEST_COMPLETE")
f:RegisterEvent("QUEST_GREETING")
f:RegisterEvent("QUEST_FINISHED")
f:RegisterEvent("PLAYER_LOGOUT")

f:SetScript("OnEvent", function(self, event, arg1)
    if event == "ADDON_LOADED" then
        if arg1 ~= ADDON then return end
        WowVoiceDB = WowVoiceDB or {}
        for k, v in pairs(defaults) do
            if WowVoiceDB[k] == nil then WowVoiceDB[k] = v end
        end
        --[[ Миграции tail. Сборки последовательно авто-выставляли 0 (речь
             обрывалась) -> 0.3 (перелетал, слышен повтор ~0.2с) -> 0.1 (ещё чуть
             перелетал) -> 0.05 (подобрано на слух, стоп ровно на конце). Каждая
             коррекция правит ТОЛЬКО прежнее авто-значение; если игрок настроил
             tail сам (/wv tail), не трогаем. Дефолт сейчас = 0.05. ]]
        if not WowVoiceDB.tailMigrated then
            WowVoiceDB.tail = defaults.tail          -- 0 -> дефолт (свежая установка)
            WowVoiceDB.tailMigrated = true
        end
        if not WowVoiceDB.tail2Migrated then         -- авто-0.3 -> дефолт
            if WowVoiceDB.tail and WowVoiceDB.tail > 0.25 and WowVoiceDB.tail < 0.35 then
                WowVoiceDB.tail = defaults.tail
            end
            WowVoiceDB.tail2Migrated = true
        end
        if not WowVoiceDB.tail3Migrated then         -- авто-0.1 (промеж. сборка) -> дефолт
            if WowVoiceDB.tail and WowVoiceDB.tail > 0.08 and WowVoiceDB.tail < 0.12 then
                WowVoiceDB.tail = defaults.tail
            end
            WowVoiceDB.tail3Migrated = true
        end
        WV.license = _G.WowVoiceLicense   -- маркер от установщика (или nil в dev)
        msg("готов. Настройки: /wv или кнопка у миникарты")
        -- Донат-строка автора: один раз, дальше — кнопка в настройках.
        if not (WV.license and WV.license.key) and not WowVoiceDB.boostyShown then
            WowVoiceDB.boostyShown = true
            msg("|cffffd100Понравился WowVoice? Угости разработчика пивом на Boosty|r — набери /wv boosty")
        end

        if WV.RestoreButton then WV:RestoreButton() end

    elseif event == "PLAYER_LOGIN" then
        warnIfNoSounds()

    elseif event == "QUEST_DETAIL" then
        WV:Speak(SECTION.accept, GetTitleText(), GetQuestText())

    elseif event == "QUEST_PROGRESS" then
        WV:Speak(SECTION.progress, GetTitleText(), GetProgressText())

    elseif event == "QUEST_COMPLETE" then
        WV:Speak(SECTION.complete, GetTitleText(), GetRewardText())

    elseif event == "QUEST_GREETING" or event == "QUEST_FINISHED" then
        WV.shown = nil
        if WV.OnQuestShown then WV.OnQuestShown() end

    elseif event == "PLAYER_LOGOUT" then
        WV:Silence()
    end
end)

------------------------------------------------------------------------ команды

--[[ Донат-ссылка. В WoW нельзя открыть URL из чата, поэтому /wv boosty
     показывает окно с выделяемым полем — игрок жмёт Ctrl+C и вставляет в
     браузер. Поле авто-выделяется; правку возвращаем назад, чтобы случайно не
     стереть адрес. Доступ к editBox отличается по клиентам (3.3.5a: глобаль
     «<popup>EditBox»; современные: self.editBox), поэтому берём с запасом. ]]
local BOOSTY_URL = "https://boosty.to/wowvoice"
StaticPopupDialogs["WOWVOICE_BOOSTY"] = {
    text = "Спасибо, что поддерживаешь WowVoice! |cffffd100Ctrl+C|r скопирует ссылку — вставь её в браузер:",
    button1 = "Закрыть",
    hasEditBox = true,
    editBoxWidth = 260,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    preferredIndex = 3,          -- снижает риск taint на современных клиентах
    OnShow = function(self)
        local eb = self.editBox or self.EditBox
                   or _G[(self.GetName and self:GetName() or "") .. "EditBox"]
        if eb then
            eb:SetText(BOOSTY_URL)
            eb:SetCursorPosition(0)
            eb:HighlightText()
            eb:SetFocus()
        end
    end,
    EditBoxOnEnterPressed = function(self) self:GetParent():Hide() end,
    EditBoxOnEscapePressed = function(self) self:GetParent():Hide() end,
    EditBoxOnTextChanged = function(self)     -- не давать стереть адрес
        if self:GetText() ~= BOOSTY_URL then
            self:SetText(BOOSTY_URL)
            self:HighlightText()
        end
    end,
}

SLASH_WOWVOICE1 = "/wv"
SLASH_WOWVOICE2 = "/wowvoice"
SlashCmdList["WOWVOICE"] = function(input)
    local cmd, rest = strsplit(" ", strtrim(input or ""), 2)
    cmd = strlower(cmd or "")

    if cmd == "" and WV.ToggleSettings then
        WV:ToggleSettings()

    elseif cmd == "on" or cmd == "off" then
        WV:SetEnabled(cmd == "on")
        msg("озвучка %s", WowVoiceDB.enabled and "включена" or "выключена")

    elseif cmd == "pause" then
        WV:Pause()
    elseif cmd == "resume" then
        WV:Resume()
    elseif cmd == "next" then
        WV:Next()
    elseif cmd == "replay" then
        WV:Replay()
    elseif cmd == "stop" then
        WV:Silence()
        msg("остановлено")

    elseif cmd == "channel" then
        rest = strlower(rest or "")
        if rest == "auto" or rest == "sound" or rest == "music" then
            WowVoiceDB.channel = rest
            msg("канал: %s (сейчас работает: %s)", rest, Playback:mode())
            if rest == "sound" and not Playback:canStop() then
                msg("|cffff8800на этом клиенте канал sound остановить нечем —|r")
                msg("оставлен музыкальный, иначе реплику было бы не оборвать.")
            end
        else
            msg("канал: %s. Варианты: auto | sound | music", WowVoiceDB.channel)
        end

    elseif cmd == "ext" then
        rest = strlower(rest or "")
        if rest == "mp3" or rest == "ogg" then
            WowVoiceDB.ext = rest
            msg("формат пака: %s", rest)
        else
            msg("формат пака: %s. Варианты: mp3 | ogg", WowVoiceDB.ext)
        end

    elseif cmd == "button" then
        if not WV.ButtonMode then
            msg("UI.lua не загружен — кнопки нет. Новый файл в TOC клиент видит")
            msg("только при запуске: выйди из игры полностью и зайди заново.")
            return
        end
        rest = strlower(rest or "")
        if rest == "auto" or rest == "always" or rest == "off" then
            WV:ButtonMode(rest)
            msg("панель: %s", rest)
        elseif rest == "reset" then
            WV:ResetButton()
            msg("панель возвращена на место")
        else
            msg("панель: %s. Варианты: auto | always | off | reset",
                WowVoiceDB.button)
        end

    elseif cmd == "volume" or cmd == "vol" then
        local v = tonumber(rest)
        if v and v >= 0 and v <= 1 then
            WV:SetVolume(v)
            msg("громкость реплик: %.2f", v)
        else
            msg("громкость: %.2f. Задать: /wv volume 0..1 (напр. 1.0)",
                WowVoiceDB.volume)
        end

    elseif cmd == "tail" then
        local v = tonumber(rest)
        if v ~= nil and v >= -3 and v <= 3 then
            WowVoiceDB.tail = v
            msg("сдвиг остановки: %+.2f с (минус = раньше конца, против лупа)", v)
        else
            msg("сдвиг остановки: %+.2f с. Задать: /wv tail 0.1 (дольше) / 0 (короче, против лупа)",
                WowVoiceDB.tail)
        end

    elseif cmd == "stopmode" then
        rest = strlower(rest or "")
        if rest == "silence" or rest == "cvar" or rest == "stopmusic" then
            WowVoiceDB.stopmode = rest
            msg("способ остановки: %s", rest)
        else
            msg("способ остановки: %s. Варианты: silence | cvar | stopmusic",
                WowVoiceDB.stopmode)
        end

    elseif cmd == "stoptest" then
        --[[ Проигрывает реплику и через 3 секунды пытается её оборвать выбранным
             способом. Если после «глушу» звук продолжается — способ не работает. ]]
        if WV.queue[1] then return msg("Сначала останови очередь: /wv stop") end
        local path = WV:SoundPath(179, "a")
        msg("канал: %s | способ остановки: %s", Playback:mode(), WowVoiceDB.stopmode)
        msg("играю 179a, оборву через 3 с — слушай, замолчит ли")
        Playback:Play(path, 3 - WowVoiceDB.tail)
    elseif cmd == "debug" then
        WowVoiceDB.debug = not WowVoiceDB.debug
        msg("отладка %s", WowVoiceDB.debug and "включена" or "выключена")

    elseif cmd == "diag" then
        local ver, build, _, iface = GetBuildInfo()
        local n = 0
        if _G.WowVoiceIndex then for _ in pairs(_G.WowVoiceIndex) do n = n + 1 end end
        msg("клиент %s (сборка %s, интерфейс %s)", tostring(ver), tostring(build),
            tostring(iface))
        msg("PlaySoundFile: %s | StopSound: %s | PlayMusic: %s",
            type(PlaySoundFile), type(StopSound), type(PlayMusic))
        msg("канал: %s (настройка %s), остановка звука: %s",
            Playback:mode(), WowVoiceDB.channel,
            Playback:canStop() and "поддерживается" or "нет, откат на музыку")
        msg("громкость реплик: %.2f | сдвиг остановки: %+.2f с",
            WowVoiceDB.volume, WowVoiceDB.tail)
        msg("сейчас в клиенте: музыка %s, громкость музыки %s",
            GetCVar("Sound_EnableMusic") == "1" and "вкл" or "ВЫКЛ",
            GetCVar("Sound_MusicVolume"))
        local d = 0
        if _G.WowVoiceDur then for _ in pairs(_G.WowVoiceDur) do d = d + 1 end end
        msg("формат: %s | индекс: %d названий | длительностей: %d",
            WowVoiceDB.ext, n, d)
        if WV.license and WV.license.key then
            local k = WV.license.key
            msg("лицензия: активна (ключ …%s, пак %s)",
                strsub(k, -6), tostring(WV.license.pack or "?"))
        else
            msg("лицензия: |cffff8800не найдена|r (установка через WowVoice.exe)")
        end
        msg("пример пути: %s", WV:SoundPath(179, "a"))
        msg("UI.lua (кнопка): %s",
            WV.ButtonMode and "загружен" or "НЕ ЗАГРУЖЕН — нужен полный перезапуск игры")
        msg("обрыв реплики: только кнопкой (при закрытии окна не прерывается)")

    elseif cmd == "test" then
        local id = tonumber(rest)
        if id then
            local path = WV:SoundPath(id, "a")
            local dur = _G.WowVoiceDur and _G.WowVoiceDur[id .. "a"]
            msg("проверка: %s (%s)", path,
                dur and format("%.1f с", dur) or "длительность неизвестна")
            WV:Enqueue(id .. "a", path, tostring(id))
        else
            msg("использование: /wv test <quest_id>")
        end

    elseif cmd == "boosty" then
        StaticPopup_Show("WOWVOICE_BOOSTY")

    else
        msg("/wv без слов — окно настроек")
        msg("команды: on | off | pause | resume | next | replay | stop | boosty | diag | debug | test <quest_id> | stoptest")
        msg("         volume <0..1> | tail <сек> | button <auto|always|off>")
        msg("         channel <auto|sound|music> | ext <mp3|ogg>")
        msg("         stopmode <silence|cvar|stopmusic>")
        msg("состояние: %s, канал %s (%s), формат %s, стоп %s, индекс %s",
            WowVoiceDB.enabled and "вкл" or "выкл",
            WowVoiceDB.channel, Playback:mode(), WowVoiceDB.ext,
            WowVoiceDB.stopmode,
            _G.WowVoiceIndex and "загружен" or "ОТСУТСТВУЕТ")
    end
end
