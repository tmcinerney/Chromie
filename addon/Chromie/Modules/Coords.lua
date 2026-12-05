local _, ns = ...
local Coords = {}

local minimapCoordText
local worldMapCoordText
local activeWaypoint

function ns.GetPlayerCoords()
    if not (C_Map and C_Map.GetBestMapForUnit and C_Map.GetPlayerMapPosition) then
        return nil, nil
    end
    local mapID = C_Map.GetBestMapForUnit("player")
    if not mapID then return nil, nil end
    local pos = C_Map.GetPlayerMapPosition(mapID, "player")
    if not pos then return nil, nil end
    return pos.x * 100, pos.y * 100
end

local zoneMapCache
local function ResolveZoneMapID(query)
    if not (C_Map and C_Map.GetMapChildrenInfo and query) then return nil, nil end
    local q = string.lower(string.trim(query))
    if q == "" then return nil, nil end

    if not zoneMapCache then
        zoneMapCache = {}
        local roots = { 947, 946 } -- Azeroth, Cosmic
        for _, rootID in ipairs(roots) do
            local ok, children = pcall(C_Map.GetMapChildrenInfo, rootID, nil, true)
            if ok and type(children) == "table" then
                for _, info in ipairs(children) do
                    if info.mapID and info.name and (info.mapType == Enum.UIMapType.Zone or info.mapType == Enum.UIMapType.City or info.mapType == Enum.UIMapType.Micro or not info.mapType) then
                        local key = string.lower(info.name)
                        if not zoneMapCache[key] then
                            zoneMapCache[key] = { mapID = info.mapID, name = info.name }
                        end
                    end
                end
            end
        end
    end

    if zoneMapCache[q] then
        return zoneMapCache[q].mapID, zoneMapCache[q].name
    end
    for key, entry in pairs(zoneMapCache) do
        if string.find(key, q, 1, true) then
            return entry.mapID, entry.name
        end
    end
    return nil, nil
end

local function SetWaypoint(x, y, note, targetMapID, targetZoneName)
    local mapID = targetMapID
        or (WorldMapFrame and WorldMapFrame:IsShown() and WorldMapFrame.GetMapID and WorldMapFrame:GetMapID())
        or (C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player"))
    local zoneLabel = targetZoneName
    if not zoneLabel and mapID and C_Map and C_Map.GetMapInfo then
        local ok, info = pcall(C_Map.GetMapInfo, mapID)
        if ok and info and info.name then zoneLabel = info.name end
    end

    if C_Map and C_Map.SetUserWaypoint and UiMapPoint and mapID then
        local ok = pcall(function()
            local point = UiMapPoint.CreateFromCoordinates(mapID, x / 100, y / 100)
            C_Map.SetUserWaypoint(point)
            if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then
                C_SuperTrack.SetSuperTrackedUserWaypoint(true)
            end
        end)
        if ok then
            activeWaypoint = { x = x, y = y, note = note, mapID = mapID, zoneName = zoneLabel }
            local where = zoneLabel and (" in " .. zoneLabel) or ""
            ns.Print(string.format("Waypoint set%s: |cff00ff00%.1f, %.1f|r%s", where, x, y, note and (" (" .. note .. ")") or ""))
            return
        end
    end

    activeWaypoint = { x = x, y = y, note = note, mapID = mapID, zoneName = zoneLabel }
    local where = zoneLabel and (" in " .. zoneLabel) or ""
    ns.Print(string.format("Waypoint tracked%s: |cff00ff00%.1f, %.1f|r%s", where, x, y, note and (" (" .. note .. ")") or ""))
end

local function ClearWaypoint()
    activeWaypoint = nil
    if C_Map and C_Map.ClearUserWaypoint then
        pcall(C_Map.ClearUserWaypoint)
    end
    ns.Print("Waypoint cleared.")
end

SLASH_CHROMIEWAY1 = "/way"
SlashCmdList["CHROMIEWAY"] = function(msg)
    local text = string.trim(msg or "")
    if text == "" or string.lower(text) == "clear" then
        ClearWaypoint()
        return
    end
    local zoneQuery, xStr, yStr, note = string.match(text, "^(.-)%s+([%d%.]+)[%s,]+([%d%.]+)%s*(.*)$")
    local targetMapID, targetZoneName
    if zoneQuery and zoneQuery ~= "" and not tonumber(zoneQuery) then
        targetMapID, targetZoneName = ResolveZoneMapID(zoneQuery)
        if not targetMapID then
            ns.Print("Unknown zone '" .. zoneQuery .. "'. Usage: /way [Zone] <x> <y> [note]")
            return
        end
    else
        xStr, yStr, note = string.match(text, "^([%d%.]+)[%s,]+([%d%.]+)%s*(.*)$")
    end

    local x, y = tonumber(xStr), tonumber(yStr)
    if not x or not y or x < 0 or x > 100 or y < 0 or y > 100 then
        ns.Print("Usage: /way [Zone] <x> <y> [note]  or  /way clear")
        return
    end
    SetWaypoint(x, y, note ~= "" and note or nil, targetMapID, targetZoneName)
end

function Coords.OnLoad()
    if Minimap then
        minimapCoordText = Minimap:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        minimapCoordText:SetPoint("BOTTOM", Minimap, "BOTTOM", 0, 4)
        minimapCoordText:SetTextColor(1, 0.82, 0, 1)
    end

    if WorldMapFrame then
        local parent = WorldMapFrame.BorderFrame or WorldMapFrame
        worldMapCoordText = parent:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        worldMapCoordText:SetPoint("BOTTOM", parent, "BOTTOM", 0, 8)
        worldMapCoordText:SetTextColor(1, 0.82, 0, 1)
    end

    if C_Timer and C_Timer.NewTicker then
        C_Timer.NewTicker(0.2, function()
            local enabled = ChromieDB and ChromieDB.mapCoords
            local x, y = ns.GetPlayerCoords()
            local playerStr = (x and y) and string.format("%.1f, %.1f", x, y) or "--, --"

            if minimapCoordText then
                if enabled then
                    if activeWaypoint and x and y then
                        local playerMapID = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
                        if not activeWaypoint.mapID or playerMapID == activeWaypoint.mapID then
                            local dx = activeWaypoint.x - x
                            local dy = activeWaypoint.y - y
                            local dist = math.sqrt(dx * dx + dy * dy)
                            minimapCoordText:SetText(string.format("%s  |cff66ccff-> %.1f,%.1f (%.1f)|r", playerStr, activeWaypoint.x, activeWaypoint.y, dist))
                        else
                            local z = activeWaypoint.zoneName or "Map"
                            minimapCoordText:SetText(string.format("%s  |cff66ccff-> %s %.1f,%.1f|r", playerStr, z, activeWaypoint.x, activeWaypoint.y))
                        end
                    else
                        minimapCoordText:SetText(playerStr)
                    end
                    minimapCoordText:Show()
                else
                    minimapCoordText:Hide()
                end
            end

            if worldMapCoordText and WorldMapFrame and WorldMapFrame:IsShown() then
                if enabled then
                    local wpStr = activeWaypoint and string.format("   |   Pin: %.1f, %.1f", activeWaypoint.x, activeWaypoint.y) or ""
                    worldMapCoordText:SetText("Player: " .. playerStr .. wpStr)
                    worldMapCoordText:Show()
                else
                    worldMapCoordText:Hide()
                end
            end
        end)
    end
end

table.insert(ns.modules, Coords)
