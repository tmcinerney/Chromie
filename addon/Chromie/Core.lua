local ADDON_NAME, ns = ...
ns.name = ADDON_NAME
ns.modules = {}

-- Output tab. Created on demand; never steals player chat / loot / etc.
function ns.GetChromieChatFrame(createIfMissing)
    for i = 1, NUM_CHAT_WINDOWS or 10 do
        local name = GetChatWindowInfo and GetChatWindowInfo(i)
        if name and string.lower(name) == "chromie" then
            local frame = _G["ChatFrame" .. i]
            if frame then return frame end
        end
    end
    if createIfMissing and FCF_OpenNewWindow and not InCombatLockdown() then
        local frame = FCF_OpenNewWindow("Chromie", true)
        if frame then
            if frame.RemoveAllMessageGroups then
                pcall(frame.RemoveAllMessageGroups, frame)
            elseif ChatFrame_RemoveAllMessageGroups then
                pcall(ChatFrame_RemoveAllMessageGroups, frame)
            end
            if frame.RemoveAllChannels then
                pcall(frame.RemoveAllChannels, frame)
            elseif ChatFrame_RemoveAllChannels then
                pcall(ChatFrame_RemoveAllChannels, frame)
            end
            return frame
        end
    end
    return DEFAULT_CHAT_FRAME
end

function ns.Print(msg)
    local target = ns.GetChromieChatFrame()
    target:AddMessage("|cff66ccff[Chromie]|r " .. tostring(msg))
end

local function InitDB()
    if type(ChromieDB) ~= "table" then
        ChromieDB = {}
    end
end

-- /chromie: quick health check for the app <-> addon bridge.
SLASH_CHROMIE1 = "/chromie"
SlashCmdList["CHROMIE"] = function(msg)
    local cmd = string.lower(string.trim(msg or ""))
    if cmd == "test" then
        SlashCmdList["CHROMIEASK"]("Bridge test: reply with OK and the current zone.")
        return
    end
    local tab = ns.GetChromieChatFrame(false)
    local tabName = tab and "Chromie" or "missing (will create on next question)"
    if tab == DEFAULT_CHAT_FRAME then tabName = "missing (falling back to default frame)" end
    ns.Print("Addon v0.1.37 | tab: " .. tabName)
    ns.Print("SavedVariables: WTF/Account/<account>/SavedVariables/Chromie.lua")
    ns.Print("Live questions: enable Screen Recording for Chromie on macOS.")
    local ask = ChromieDB and ChromieDB.lastAsk
    if ask and ask.time then
        ns.Print("Last ask: " .. ask.time .. " — " .. tostring(ask.question):sub(1, 60))
    else
        ns.Print("Last ask: none yet")
    end
    ns.Print("Type in the Chromie tab (plain text) or use /ask and configured custom commands.")
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_LOGIN")
frame:SetScript("OnEvent", function(_, event, arg1)
    if event == "ADDON_LOADED" and arg1 == ADDON_NAME then
        InitDB()
        for _, mod in ipairs(ns.modules) do
            if mod.OnLoad then mod.OnLoad() end
        end
    elseif event == "PLAYER_LOGIN" then
        for _, mod in ipairs(ns.modules) do
            if mod.OnLogin then mod.OnLogin() end
        end
    end
end)
