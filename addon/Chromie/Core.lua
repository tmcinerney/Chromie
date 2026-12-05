local ADDON_NAME, ns = ...
ns.name = ADDON_NAME
ns.modules = {}

ns.DEFAULTS = {
    chatLog = true,
}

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
        local frame = FCF_OpenNewWindow("Chromie")
        if frame then
            if ChatFrame_RemoveAllMessageGroups then
                pcall(ChatFrame_RemoveAllMessageGroups, frame)
            end
            if ChatFrame_RemoveAllChannels then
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
    for k, v in pairs(ns.DEFAULTS) do
        if ChromieDB[k] == nil then
            ChromieDB[k] = v
        end
    end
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
