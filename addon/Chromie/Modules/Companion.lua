local _, ns = ...
local Companion = {}
local GetActiveQuestsSummary

local function SaveCharacterSnapshot()
    if not ChromieDB then return end
    local className, classFile = UnitClass("player")
    ChromieDB.character = {
        name = UnitName("player") or "Adventurer",
        realm = GetRealmName() or "",
        level = UnitLevel("player") or 1,
        class = className or "Unknown",
        classFile = classFile or "WARRIOR",
        race = select(1, UnitRace("player")) or "",
        faction = select(1, UnitFactionGroup("player")) or "",
        zone = GetRealZoneText() or GetZoneText() or "",
        sex = UnitSex("player") or 1,
        quests = GetActiveQuestsSummary and GetActiveQuestsSummary(400) or "",
    }
end

GetActiveQuestsSummary = function(maxLen)
    local quests = {}
    if GetNumQuestLogEntries and GetQuestLogTitle then
        local numEntries = GetNumQuestLogEntries()
        for i = 1, numEntries do
            local title, level, _, isHeader, _, isComplete = GetQuestLogTitle(i)
            if title and not isHeader then
                local tag = isComplete and "*" or ""
                table.insert(quests, string.format("[%d]%s%s", level or 0, title, tag))
            end
        end
    elseif C_QuestLog and C_QuestLog.GetNumQuestLogEntries and C_QuestLog.GetInfo then
        local numEntries = C_QuestLog.GetNumQuestLogEntries()
        for i = 1, numEntries do
            local info = C_QuestLog.GetInfo(i)
            if info and not info.isHeader and info.title then
                local tag = info.isComplete and "*" or ""
                table.insert(quests, string.format("[%d]%s%s", info.level or 0, info.title, tag))
            end
        end
    end

    local joined = table.concat(quests, ", ")
    if #joined > maxLen then
        joined = string.sub(joined, 1, maxLen - 3) .. "..."
    end
    return joined ~= "" and joined or "None"
end

local function CleanLinks(text)
    -- Convert WoW item/spell hyperlinks |cff...|H...|h[Name]|h|r into plain [Name]
    text = string.gsub(text, "|c%x%x%x%x%x%x%x%x", "")
    text = string.gsub(text, "|H[^|]+|h(.-)|h", "%1")
    text = string.gsub(text, "|r", "")
    return text
end

-- ============================================================================
-- Pixel-Bridge: Pure binary (0 or 1) per channel — immune to gamma/P3 shifts
-- Encodes 1 byte per 4 blocks (each block = 6x6px, R=bit1, G=bit0, B=1 sync)
-- Header: 0xBE, 0x5B, seq, len, ...bytes..., xor_checksum
-- ============================================================================
local pixelFrame
local pixelBlocks = {}
local pixelSeq = 0
local pixelHideTimer
local BLOCK_SIZE = 3
local MAX_COLS = 250 -- ~750px wide, 3 rows tall

local function SetBlock2Bits(bIdx, rBit, gBit)
    if not pixelBlocks[bIdx] then
        local tex = pixelFrame:CreateTexture(nil, "OVERLAY")
        local zeroIdx = bIdx - 1
        local col = zeroIdx % MAX_COLS
        local row = math.floor(zeroIdx / MAX_COLS)
        tex:SetSize(BLOCK_SIZE, BLOCK_SIZE)
        tex:SetPoint("TOPLEFT", pixelFrame, "TOPLEFT", col * BLOCK_SIZE, -row * BLOCK_SIZE)
        pixelBlocks[bIdx] = tex
    end
    local tex = pixelBlocks[bIdx]
    tex:SetColorTexture(rBit, gBit, 1, 1)
    tex:Show()
end

local function SetByteBlocks(byteIdx, byteVal)
    -- 4 blocks per byte, MSB first (bits 7..6, 5..4, 3..2, 1..0)
    local base = (byteIdx - 1) * 4
    for k = 0, 3 do
        local shift = (3 - k) * 2
        local twoBits = math.floor(byteVal / (2 ^ shift)) % 4
        local rBit = math.floor(twoBits / 2)
        local gBit = twoBits % 2
        SetBlock2Bits(base + k + 1, rBit, gBit)
    end
end

local function EmitPixelPayload(payload)
    if not pixelFrame then
        pixelFrame = CreateFrame("Frame", "ChromiePixelBridge", UIParent)
        pixelFrame:SetFrameStrata("TOOLTIP")
        pixelFrame:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 0, 0)
        pixelFrame:SetSize(MAX_COLS * BLOCK_SIZE, BLOCK_SIZE * 6)
    end
    local uiScale = UIParent and UIParent.GetEffectiveScale and UIParent:GetEffectiveScale() or 1
    if uiScale > 0 then
        pixelFrame:SetScale(1 / uiScale)
    end

    if #payload > 250 then
        payload = string.sub(payload, 1, 250)
    end

    local function xorByte(a, b)
        if bit and bit.bxor then return bit.bxor(a, b) end
        if bit32 and bit32.bxor then return bit32.bxor(a, b) end
        return (a + b) % 256
    end

    pixelSeq = (pixelSeq % 250) + 1
    local bytes = { 0xBE, 0x5B, pixelSeq, #payload }
    local checksum = xorByte(pixelSeq, #payload)
    for i = 1, #payload do
        local b = string.byte(payload, i)
        table.insert(bytes, b)
        checksum = xorByte(checksum, b)
    end
    table.insert(bytes, checksum % 256)

    for i = 1, #bytes do
        SetByteBlocks(i, bytes[i])
    end
    for i = (#bytes * 4) + 1, #pixelBlocks do
        pixelBlocks[i]:Hide()
    end

    pixelFrame:Show()
    if pixelHideTimer and pixelHideTimer.Cancel then
        pixelHideTimer:Cancel()
    end
    if C_Timer and C_Timer.NewTimer then
        pixelHideTimer = C_Timer.NewTimer(0.85, function()
            if pixelFrame then pixelFrame:Hide() end
        end)
    end
end

local function SendAsk(rawQuestion)
    local question = string.trim(CleanLinks(rawQuestion or ""))
    if question == "" then
        ns.Print("Usage: /ask <your leveling or game question>")
        return
    end

    if LoggingChat and not LoggingChat() then
        LoggingChat(true)
    end

    local name = UnitName("player") or "Player"
    local realm = GetRealmName() or ""
    local level = UnitLevel("player") or 0
    local class, classFile = UnitClass("player")
    local race = select(1, UnitRace("player")) or "Unknown"
    local faction = select(1, UnitFactionGroup("player")) or ""
    local zone = GetRealZoneText() or GetZoneText() or "Unknown"
    local subzone = GetSubZoneText() or ""
    local x, y = ns.GetPlayerCoords()
    local coords = (x and y) and string.format("%.1f,%.1f", x, y) or "?"

    local loc = subzone ~= "" and (zone .. "/" .. subzone) or zone
    local targetInfo = ""
    if UnitExists and UnitExists("target") then
        local tName = UnitName("target") or ""
        if not (issecretvalue and issecretvalue(tName)) and type(tName) == "string" and tName ~= "" then
            local tLvl = UnitLevel("target") or 0
            local tClass = UnitClassification and UnitClassification("target") or ""
            local tTag = (tClass == "elite" or tClass == "rare" or tClass == "rareelite" or tClass == "worldboss") and (" " .. tClass) or ""
            targetInfo = string.format(" :: Target: %s (L%s%s)", tName, tLvl > 0 and tostring(tLvl) or "??", tTag)
        end
    end
    local header = string.format("[ChromieAsk] %s :: L%d %s %s %s (%s) :: %s @ %s%s", name, level, faction, race, class or "Unknown", classFile or "WARRIOR", loc, coords, targetInfo)
    header = header .. " :: Realm: " .. realm
    local qPart = " :: Q: " .. question

    local remaining = 250 - #header - #qPart - 12
    local quests = remaining > 15 and GetActiveQuestsSummary(remaining) or ""
    local payload = header .. (quests ~= "" and (" :: Quests: " .. quests) or "") .. qPart
    payload = string.gsub(payload, "|", "/")
    if #payload > 254 then
        payload = string.sub(payload, 1, 254)
    end

    ChromieDB.lastAsk = {
        question = question,
        context = header,
        quests = GetActiveQuestsSummary(500),
        time = date("%Y-%m-%d %H:%M:%S"),
    }

    pcall(EmitPixelPayload, payload)
    ns.Print("Sent to Chromie.")
end


local function SafeSendAsk(msg)
    local ok, err = pcall(SendAsk, msg)
    if not ok then
        ns.Print("|cffff4444Error:|r " .. tostring(err))
    end
end

SLASH_CHROMIEASK1 = "/ask"
SlashCmdList["CHROMIEASK"] = SafeSendAsk

local lastSyncSignature = ""
local function EmitSyncSnapshot(pendingAppendOut)
    local name = UnitName("player") or "Player"
    local realm = GetRealmName() or ""
    local level = UnitLevel("player") or 0
    local zone = GetRealZoneText() or GetZoneText() or "Unknown"
    local x, y = ns.GetPlayerCoords()
    local coords = (x and y) and string.format("%.1f,%.1f", x, y) or "?"
    local header = string.format("[ChromieSync] %s :: L%d :: Realm: %s :: %s @ %s", name, level, realm, zone, coords)
    header = string.gsub(header, "|", "/")

    local fullQuests = GetActiveQuestsSummary and GetActiveQuestsSummary(420) or ""
    fullQuests = string.gsub(fullQuests, "|", "/")
    local signature = string.format("%s|%s|%d|%s|%s", name, realm, level, zone, fullQuests)
    if signature == lastSyncSignature then
        return
    end
    lastSyncSignature = signature

    local maxChunk1 = 250 - #header - 11
    local chunk1 = ""
    local chunk2 = ""
    if maxChunk1 > 12 and fullQuests ~= "" then
        if #fullQuests <= maxChunk1 then
            chunk1 = fullQuests
        else
            chunk1 = string.sub(fullQuests, 1, maxChunk1)
            chunk2 = string.sub(fullQuests, maxChunk1 + 1, maxChunk1 + 230)
        end
    end
    local payload = header .. (chunk1 ~= "" and (" :: Quests: " .. chunk1) or "")
    if #payload > 250 then
        payload = string.sub(payload, 1, 250)
    end
    EmitPixelPayload(payload)
    if pendingAppendOut and chunk2 ~= "" then
        pendingAppendOut[1] = "[ChromieSync+] " .. chunk2
    end
end

function Companion.OnLoad()
    local f = CreateFrame("Frame")
    local syncDueAt = nil
    local appendDueAt = nil
    local pendingAppend = {}
    f:RegisterEvent("PLAYER_ENTERING_WORLD")
    f:RegisterEvent("PLAYER_LEVEL_UP")
    f:RegisterEvent("ZONE_CHANGED_NEW_AREA")
    f:RegisterEvent("QUEST_LOG_UPDATE")
    pcall(f.RegisterEvent, f, "QUEST_ACCEPTED")
    pcall(f.RegisterEvent, f, "QUEST_REMOVED")
    f:SetScript("OnEvent", function()
        SaveCharacterSnapshot()
        appendDueAt = nil
        pendingAppend[1] = nil
        syncDueAt = (GetTime and GetTime() or 0) + 2.5
    end)
    f:SetScript("OnUpdate", function()
        local now = GetTime and GetTime() or 0
        if syncDueAt and now >= syncDueAt then
            syncDueAt = nil
            pendingAppend[1] = nil
            pcall(EmitSyncSnapshot, pendingAppend)
            if pendingAppend[1] then
                appendDueAt = now + 1.35
            end
        elseif appendDueAt and now >= appendDueAt then
            appendDueAt = nil
            local extra = pendingAppend[1]
            pendingAppend[1] = nil
            if extra then
                pcall(EmitPixelPayload, extra)
            end
        end
    end)
end
local function AddChatMenuEntries()
    if chatMenuAdded then return end
    if not (ChatMenu and UIMenu_AddButton) then return end
    chatMenuAdded = true

    UIMenu_AddButton(ChatMenu, "Chromie: Ask AI", "/ask", function()
        if ChatFrame_OpenChat then
            ChatFrame_OpenChat("/ask ")
        end
    end)
    UIMenu_AddButton(ChatMenu, "Chromie: Next Quest", "/next", function()
        SafeSendAsk("/next")
    end)
    UIMenu_AddButton(ChatMenu, "Chromie: Dungeons", "/dun", function()
        SafeSendAsk("/dun")
    end)
end

-- Type plain text in the Chromie tab instead of /ask. Slash commands pass through.
local function IsSecret(val)
    return val ~= nil and type(issecretvalue) == "function" and issecretvalue(val)
end

local function IsChromieChatSelected(editBox)
    local chromie = ns.GetChromieChatFrame(false)
    if not chromie or chromie == DEFAULT_CHAT_FRAME then return false end
    if not editBox or not editBox.chatFrame then return false end

    -- In "im" chatStyle (default in 1.60.1), each ChatFrame owns its own EditBox.
    if editBox.chatFrame == chromie then
        return true
    end

    -- In "classic" chatStyle, all tabs share DEFAULT_CHAT_FRAME.editBox (ChatFrame1EditBox).
    local style = GetCVar and GetCVar("chatStyle")
    if style == "classic" and editBox.chatFrame == DEFAULT_CHAT_FRAME then
        if chromie.isDocked then
            if FCFDock_GetSelectedWindow and GENERAL_CHAT_DOCK then
                return FCFDock_GetSelectedWindow(GENERAL_CHAT_DOCK) == chromie
            end
            return (GENERAL_CHAT_DOCK and GENERAL_CHAT_DOCK.selected == chromie)
                or _G.SELECTED_DOCK_FRAME == chromie
        end
        return chromie:IsShown() and _G.SELECTED_CHAT_FRAME == chromie
    end

    return false
end

local function IsWoWSlashCommand(text)
    local _, _, cmd = string.find(text, "^%s*(/%S+)")
    if not cmd then return false end
    local lower = string.lower(cmd)
    local upper = string.upper(cmd)
    if _G.hash_SlashCmdList and (_G.hash_SlashCmdList[lower] or _G.hash_SlashCmdList[upper]) then return true end
    if _G.hash_EmoteTokenList and (_G.hash_EmoteTokenList[string.sub(lower, 2)] or _G.hash_EmoteTokenList[string.sub(upper, 2)] or _G.hash_EmoteTokenList[upper]) then return true end
    for k, _ in pairs(_G.SlashCmdList or {}) do
        local i = 1
        while _G["SLASH_" .. k .. i] do
            if string.lower(_G["SLASH_" .. k .. i]) == lower then return true end
            i = i + 1
        end
    end
    return false
end

local function RegisterCustomCommands()
    for i, command in ipairs(ns.customCommands or {}) do
        local commandName = command
        if not IsWoWSlashCommand(command) then
            local key = "CHROMIE_CUSTOM_" .. i
            _G["SLASH_" .. key .. "1"] = command
            SlashCmdList[key] = function(msg)
                local suffix = (msg and msg ~= "") and (" " .. msg) or ""
                SafeSendAsk(commandName .. suffix)
            end
            if _G.hash_SlashCmdList then
                _G.hash_SlashCmdList[string.upper(commandName)] = SlashCmdList[key]
            end
        else
            ns.Print("Skipped " .. command .. ": already registered by WoW or another addon.")
        end
    end
end

local function TryInterceptChromieChat(editBox, fromPreSendEvent)
    local box = editBox or _G.this or _G.ChatFrame1EditBox or _G.ChatFrameEditBox
    if not box or not box.GetText or not box.chatFrame then return false end

    local text = box:GetText()
    if IsSecret(text) or type(text) ~= "string" or not string.find(text, "%S") then
        return false
    end

    local chatType = (box.GetAttribute and box:GetAttribute("chatType")) or box.chatType
    if IsSecret(chatType) then return false end
    if not IsChromieChatSelected(box) then return false end
    if chatType and chatType ~= "SAY" then return false end
    if string.find(text, "^%s*/") and (fromPreSendEvent or IsWoWSlashCommand(text)) then
        return false
    end

    if box.AddHistoryLine then
        pcall(box.AddHistoryLine, box, text)
    end
    box:SetText("")

    if not fromPreSendEvent then
        if ChatEdit_UpdateHeader then pcall(ChatEdit_UpdateHeader, box) end
        if ChatEdit_DeactivateChat then
            pcall(ChatEdit_DeactivateChat, box)
        else
            if box.ClearFocus then box:ClearFocus() end
            if box.Hide and (box == _G.ChatFrameEditBox or box == _G.ChatFrame1EditBox) then box:Hide() end
        end
    end

    SafeSendAsk(text)
    return true
end

local function InstallChatInputHook()
    if ns.chatInputHooked then return end

    -- Retail 12.0+ / WoW Forever 1.60.1: ChatFrameEditBoxMixin:SendText triggers
    -- ChatFrame.OnEditBoxPreSendText inside securecallfunction after ParseText(1)
    -- and before GetText() / C_ChatInfo.SendChatMessage.
    local hasPreSend = type(ChatFrameEditBoxMixin) == "table"
        and type(ChatFrameEditBoxMixin.OnPreSendText) == "function"
        and type(EventRegistry) == "table"
        and type(EventRegistry.RegisterCallback) == "function"

    if hasPreSend then
        ns.chatInputHooked = true
        EventRegistry:RegisterCallback("ChatFrame.OnEditBoxPreSendText", function(_, editBox)
            TryInterceptChromieChat(editBox, true)
        end, Companion)
        return
    end

    -- Legacy fallback for older Classic Era clients
    if type(ChatEdit_ParseText) == "function" then
        ns.chatInputHooked = true
        local origParse = ChatEdit_ParseText
        ChatEdit_ParseText = function(editBox, send, ...)
            if send == 1 and TryInterceptChromieChat(editBox, false) then
                return
            end
            return origParse(editBox, send, ...)
        end
    end
    if type(ChatEdit_SendText) == "function" then
        ns.chatInputHooked = true
        local origSendText = ChatEdit_SendText
        ChatEdit_SendText = function(editBox, ...)
            if TryInterceptChromieChat(editBox, false) then
                return
            end
            return origSendText(editBox, ...)
        end
    end
end

function Companion.OnLogin()
    RegisterCustomCommands()
    SaveCharacterSnapshot()
    pcall(AddChatMenuEntries)
    ns.GetChromieChatFrame(true)
    pcall(InstallChatInputHook)
    if ns.chatInputHooked then
        ns.Print("Chat input ready. Type here to ask, or use /ask.")
    end
end

table.insert(ns.modules, Companion)
