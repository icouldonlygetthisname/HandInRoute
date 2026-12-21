local _, ns = ...

-- Hand-In Route: every completed quest in the log, the NPC or object it is handed in to (from QuestieDB), ordered
-- into the quickest round by Shortest Path Forever's travel-time estimates, then followed as one Shortest Path route.

local OWNER = "Hand-In Route"
local PREFIX = "|cff66ccffHand-In Route:|r "
local QUESTIE_CONTRACT = 2
local MERGE_YARDS = 30 -- finishers closer than this become one stop
local RUN_SPEED = 7 -- yards a second on foot, for a leg Shortest Path cannot estimate
local OTHER_CONTINENT = 900 -- seconds charged for a leg to another continent with no estimate
local FRAME_BUDGET = 5 -- milliseconds of estimates per frame
local MAX_WAIT = 60 -- seconds to wait for Shortest Path before estimating legs by distance
local MAX_STOPS = 64 -- the most stops Shortest Path takes in one route
local PLAYER = "player"

local function Say(message)
    print(PREFIX .. message)
end

-- A plain number: not a secret value, which can't be compared or added.
local function Number(value)
    if issecretvalue and issecretvalue(value) then
        return false
    end
    return type(value) == "number"
end

---------------------------------------------------------------------------------------------------------------------
-- QuestieDB: who each quest is handed in to, and where they stand

-- QuestieDB keeps its zone tables as Lua source; read one as a table, or nil.
local function SourceTable(source)
    if type(source) == "table" then
        return source
    end
    local chunk = type(source) == "string" and loadstring(source)
    if not chunk then
        return nil
    end
    setfenv(chunk, {})
    local ok, value = pcall(chunk)
    return ok and type(value) == "table" and value or nil
end

local zoneMap

-- QuestieDB's public API, or nil and why not. Its spawns are keyed by area, so the area-to-map tables are read
-- once, the same way Shortest Path Forever reads them for its Nearby services.
local function QuestieDB()
    local lib = rawget(_G, "LibQuestieDB")
    if type(lib) ~= "table" or type(lib.RequireContract) ~= "function" then
        return nil, "QuestieDB isn't loaded, so hand-in locations are unknown."
    end
    local ok, fits = pcall(lib.RequireContract, QUESTIE_CONTRACT)
    if not (ok and fits) then
        return nil, "this version of QuestieDB isn't supported."
    end
    if not zoneMap then
        local support = lib.Support
        local got, zoneDB = false, nil
        if type(support) == "table" and type(support.Get) == "function" then
            got, zoneDB = pcall(support.Get, "ZoneDB")
        end
        ---@type table<string, any>?
        local private = got and type(zoneDB) == "table" and type(zoneDB.private) == "table" and zoneDB.private or nil
        if not private then
            return nil, "QuestieDB's zone tables couldn't be read."
        end
        local area = SourceTable(private.areaIdToUiMapId)
        local parent = SourceTable(private.subZoneToParentZone)
        if not (area and parent) then
            return nil, "QuestieDB's zone tables couldn't be read."
        end
        local areaOverride = SourceTable(private.areaIdToUiMapIdOverride) or {}
        local parentOverride = SourceTable(private.subZoneToParentZoneOverride) or {}
        zoneMap = function(id)
            local map = areaOverride[id] or area[id]
            if map then
                return map
            end
            local up = parentOverride[id] or parent[id]
            return up and (areaOverride[up] or area[up]) or nil
        end
    end
    return lib
end

local function Read(fn, id)
    if type(fn) ~= "function" then
        return nil
    end
    local ok, value = pcall(fn, id)
    return ok and value or nil
end

-- Every place an NPC or object stands, as map fractions on maps the zone tables place.
local function Spots(entity, id)
    local spots = {}
    local list = type(entity) == "table" and Read(entity.spawns, id)
    for area, points in pairs(type(list) == "table" and list or {}) do
        local map = type(area) == "number" and zoneMap(area)
        for _, point in ipairs(map and type(points) == "table" and points or {}) do
            local x, y = point[1], point[2]
            if type(x) == "number" and type(y) == "number" and x >= 0 and x <= 100 and y >= 0 and y <= 100 then
                spots[#spots + 1] = { map = map, x = x / 100, y = y / 100 }
            end
        end
    end
    return spots
end

---------------------------------------------------------------------------------------------------------------------
-- Positions

-- The continent and world position of a map spot, or nil.
local function WorldPos(map, x, y)
    if not (C_Map.GetWorldPosFromMapPos and CreateVector2D) then
        return nil
    end
    local ok, continent, position = pcall(C_Map.GetWorldPosFromMapPos, map, CreateVector2D(x, y))
    if not ok or not Number(continent) or type(position) ~= "table" then
        return nil
    end
    local wx, wy = position:GetXY()
    if not (Number(wx) and Number(wy)) then
        return nil
    end
    return continent, wx, wy
end

-- Where the player stands, as a place, or nil inside an instance or wherever the game won't say.
local function PlayerPlace()
    local map = C_Map.GetBestMapForUnit("player")
    if not Number(map) then
        return nil
    end
    ---@cast map number
    local position = C_Map.GetPlayerMapPosition(map, "player")
    if not position then
        return nil
    end
    local x, y = position:GetXY()
    if not (Number(x) and Number(y)) then
        return nil
    end
    local continent, wx, wy = WorldPos(map, x, y)
    if not continent then
        return nil
    end
    return { map = map, x = x, y = y, continent = continent, wx = wx, wy = wy }
end

local function Yards(a, b)
    local dx, dy = a.wx - b.wx, a.wy - b.wy
    return math.sqrt(dx * dx + dy * dy)
end

-- A leg's time by straight-line distance, for when Shortest Path has no estimate.
local function StraightSeconds(from, to)
    if not (from.continent and to.continent) then
        return OTHER_CONTINENT * 2
    end
    if from.continent ~= to.continent then
        return OTHER_CONTINENT
    end
    return Yards(from, to) / RUN_SPEED
end

---------------------------------------------------------------------------------------------------------------------
-- The stops

local function MapName(map)
    local info = C_Map.GetMapInfo(map)
    return info and info.name or ("map " .. map)
end

-- The completed quests in the log, and how full the log is.
local function CompletedQuests()
    local done, total = {}, 0
    for index = 1, C_QuestLog.GetNumQuestLogEntries() do
        local info = C_QuestLog.GetInfo(index)
        if info and not info.isHeader and not info.isHidden and Number(info.questID) and info.questID > 0 then
            total = total + 1
            if C_QuestLog.IsComplete(info.questID) then
                done[#done + 1] = { id = info.questID, title = info.title or ("quest " .. info.questID) }
            end
        end
    end
    return done, total
end

-- The finisher spot to go to: the one nearest the player on their continent, else the first one found.
local function BestSpot(lib, finishedBy, here)
    local best, bestScore
    local function Consider(entity, id, isNpc)
        local name = Read(entity and entity.name, id)
        for _, spot in ipairs(Spots(entity, id)) do
            local continent, wx, wy = WorldPos(spot.map, spot.x, spot.y)
            spot.continent, spot.wx, spot.wy = continent, wx, wy
            local score = 1e12
            if continent and here and continent == here.continent then
                score = Yards(spot, here)
            elseif continent then
                score = 1e9
            end
            if not bestScore or score < bestScore then
                spot.name = type(name) == "string" and name or "Unknown"
                spot.npc = isNpc and id or nil
                best, bestScore = spot, score
            end
        end
    end
    for _, id in ipairs(type(finishedBy[1]) == "table" and finishedBy[1] or {}) do
        Consider(lib.Npc, id, true)
    end
    for _, id in ipairs(type(finishedBy[2]) == "table" and finishedBy[2] or {}) do
        Consider(lib.Object, id, false)
    end
    return best
end

-- One stop per finisher; finishers standing together share a stop.
local function BuildStops(lib, quests, here)
    local stops, missing = {}, {}
    for _, quest in ipairs(quests) do
        local finishedBy = Read(lib.Quest and lib.Quest.finishedBy, quest.id)
        local spot = type(finishedBy) == "table" and BestSpot(lib, finishedBy, here)
        if not spot then
            missing[#missing + 1] = quest
        else
            local stop
            for _, other in ipairs(stops) do
                if other.name == spot.name and other.map == spot.map then
                    stop = other
                elseif spot.continent and other.continent == spot.continent and Yards(other, spot) < MERGE_YARDS then
                    stop = other
                    if not other.names[spot.name] then
                        other.names[spot.name] = true
                        other.name = other.name .. " & " .. spot.name
                    end
                end
                if stop then
                    break
                end
            end
            if not stop then
                stop = spot
                stop.names = { [spot.name] = true }
                stop.quests = {}
                stops[#stops + 1] = stop
            end
            stop.quests[#stop.quests + 1] = quest
        end
    end
    return stops, missing
end

---------------------------------------------------------------------------------------------------------------------
-- Ordering

local function SPF()
    local spf = rawget(_G, "ShortestPathForever")
    return type(spf) == "table" and type(spf.API) == "table" and spf.API or nil
end

-- A leg's time from Shortest Path, waiting a frame at a time while it loads or the player fights, or by distance.
local function Seconds(api, from, to)
    local started = GetTime()
    while api and type(api.Estimate) == "function" do
        local ok, seconds, reason
        if from.player then
            ok, seconds, reason = pcall(api.Estimate, PLAYER, nil, nil, to.map, to.x, to.y)
        else
            ok, seconds, reason = pcall(api.Estimate, from.map, from.x, from.y, to.map, to.x, to.y)
        end
        if ok and Number(seconds) then
            return seconds, true
        end
        if not (ok and (reason == "loading" or reason == "combat") and GetTime() - started < MAX_WAIT) then
            break
        end
        coroutine.yield(true)
    end
    return StraightSeconds(from, to), false
end

local function PathCost(cost, order)
    local total, previous = 0, 0
    for _, stop in ipairs(order) do
        total = total + cost[previous][stop]
        previous = stop
    end
    return total
end

local function Reverse(order, first, last)
    while first < last do
        order[first], order[last] = order[last], order[first]
        first, last = first + 1, last - 1
    end
end

-- Nearest stop first, then improved by reversing stretches and moving single stops while either helps. The first
-- stop stays the nearest one, so the route always starts with the closest hand-in. The legs are not symmetric (a
-- boat one way can be quicker than the other), so every change is judged on the whole path.
local function Order(cost, count)
    local order, used, at = {}, {}, 0
    for _ = 1, count do
        local best
        for stop = 1, count do
            if not used[stop] and (not best or cost[at][stop] < cost[at][best]) then
                best = stop
            end
        end
        used[best] = true
        order[#order + 1] = best
        at = best
    end

    local current = PathCost(cost, order)
    for _ = 1, 50 do
        local improved = false
        for first = 2, count - 1 do
            for last = first + 1, count do
                Reverse(order, first, last)
                local total = PathCost(cost, order)
                if total < current - 0.5 then
                    current, improved = total, true
                else
                    Reverse(order, first, last)
                end
            end
        end
        for from = 2, count do
            for to = 2, count do
                if to ~= from then
                    local stop = table.remove(order, from)
                    table.insert(order, to, stop)
                    local total = PathCost(cost, order)
                    if total < current - 0.5 then
                        current, improved = total, true
                    else
                        table.remove(order, to)
                        table.insert(order, from, stop)
                    end
                end
            end
        end
        if not improved then
            break
        end
    end
    return order, current
end

---------------------------------------------------------------------------------------------------------------------
-- Planning and the route

local planning
local pendingRoute -- the route waits for combat to end
local active -- the stops of the running route, each with the quests still to hand in there
local handins = {} -- [questID] = true for every planned quest not handed in yet, handed in for the player at the NPC

local function Minutes(seconds)
    local minutes = math.floor(seconds / 60 + 0.5)
    return minutes < 1 and "under a minute" or (minutes == 1 and "about 1 minute" or ("about " .. minutes .. " minutes"))
end

-- A Shortest Path stop for what is still to hand in at a place. Held: Shortest Path keeps it current when the
-- player arrives, and the route moves on only when the quests there are handed in (HandedIn below).
local function RouteStop(entry)
    local lines, handins = {}, {}
    for _, quest in ipairs(entry.quests) do
        lines[#lines + 1] = "Hand in: " .. quest.title
        handins[#handins + 1] = quest.id
    end
    return {
        map = entry.map,
        x = entry.x,
        y = entry.y,
        title = entry.name,
        tooltip = table.concat(lines, "\n"),
        kind = "turnin",
        npc = entry.npc,
        handins = handins,
        hold = true,
    }
end

-- Sends the stops still to visit to Shortest Path, or holds them until combat ends.
local function Navigate()
    local api = SPF()
    if not api then
        Say("Shortest Path Forever isn't loaded, so there's no arrow. Follow the list above.")
        active = nil
        return
    end
    if InCombatLockdown() then
        pendingRoute = true
        return
    end
    local stops = {}
    for _, entry in ipairs(active) do
        stops[#stops + 1] = RouteStop(entry)
    end
    local ok, accepted = pcall(api.NavigateRoute, OWNER, stops)
    if not (ok and accepted) then
        active, handins = nil, {}
        Say("Shortest Path couldn't start the route. Check that journeys are on in /path, and try again after landing or leaving an instance.")
    end
end

-- Forgets a route the player ended in /path, or whose arrow another guide took.
local function DropLostRoute()
    local api = SPF()
    if active and not pendingRoute and api then
        local current, why = api.CurrentStop(OWNER)
        if not current and why ~= "loading" then
            active, handins = nil, {}
        end
    end
end

-- A quest handed in or dropped: it leaves its stop, a stop with nothing left leaves the route, and the arrow moves
-- on. Quests handed in out of order leave their stops too.
local function HandedIn(questID)
    handins[questID] = nil
    DropLostRoute()
    if not active then
        return
    end
    local api = SPF()
    local changed = false
    for index = #active, 1, -1 do
        local quests = active[index].quests
        for position = #quests, 1, -1 do
            if quests[position].id == questID then
                table.remove(quests, position)
                changed = true
            end
        end
        if #quests == 0 then
            table.remove(active, index)
        end
    end
    if not changed then
        return
    end
    if #active == 0 then
        active, pendingRoute = nil, nil
        if api then
            api.Cancel(OWNER)
        end
        Say("all hand-ins done.")
        return
    end
    Navigate()
end

local function Finish(stops, order, total, estimated, missing, done, inLog)
    active, handins = {}, {}
    Say(("%d of %d quests in your log are complete. Route: %d %s, %s."):format(
        #done, inLog, #order, #order == 1 and "stop" or "stops", Minutes(total)))
    for position, index in ipairs(order) do
        local stop = stops[index]
        local titles = {}
        for _, quest in ipairs(stop.quests) do
            titles[#titles + 1] = quest.title
            handins[quest.id] = true
        end
        Say(("%d. %s (%s): %s"):format(position, stop.name, MapName(stop.map), table.concat(titles, ", ")))
        if position <= MAX_STOPS then
            active[#active + 1] = stop
        end
    end
    if #order > MAX_STOPS then
        Say(("the arrow covers the first %d stops. Use /handins again after them."):format(MAX_STOPS))
    end
    if not estimated then
        Say("some legs are guessed from straight-line distance, so the order may not be the quickest.")
    end
    for _, quest in ipairs(missing) do
        Say("No hand-in location known for " .. quest.title .. ".")
    end
    if InCombatLockdown() then
        Say("the route starts when combat ends.")
    end
    Navigate()
end

local function Plan()
    local lib, problem = QuestieDB()
    if not lib then
        Say(problem)
        return
    end
    local here = PlayerPlace()
    if not here then
        Say("your position isn't available here. Try again outside, off a flight.")
        return
    end
    here.player = true

    local done, inLog = CompletedQuests()
    if #done == 0 then
        Say(("none of the %d quests in your log are complete yet."):format(inLog))
        return
    end
    local stops, missing = BuildStops(lib, done, here)
    if #stops == 0 then
        Say("no hand-in locations were found for your completed quests.")
        for _, quest in ipairs(missing) do
            Say("No hand-in location known for " .. quest.title .. ".")
        end
        return
    end

    Say(("planning a route for %d completed quests…"):format(#done))
    local api = SPF()
    local places = { [0] = here }
    for index, stop in ipairs(stops) do
        places[index] = stop
    end
    local cost, estimated = {}, true
    for from = 0, #stops do
        cost[from] = {}
        for to = 1, #stops do
            if from == to then
                cost[from][to] = 0
            else
                local seconds, known = Seconds(api, places[from], places[to])
                cost[from][to] = seconds
                estimated = estimated and known
                coroutine.yield(false)
            end
        end
    end
    local order, total = Order(cost, #stops)
    Finish(stops, order, total, estimated, missing, done, inLog)
end

-- Runs the plan a few milliseconds a frame, so estimating many legs never freezes the game.
local pump = CreateFrame("Frame")
pump:Hide()
pump:SetScript("OnUpdate", function(self)
    local stopAt = debugprofilestop() + FRAME_BUDGET
    repeat
        local ok, wait = coroutine.resume(planning)
        if not ok then
            planning = nil
            self:Hide()
            Say("planning failed. The error is in BugSack.")
            geterrorhandler()(wait)
            return
        end
        if coroutine.status(planning) == "dead" then
            planning = nil
            self:Hide()
            return
        end
    until wait or debugprofilestop() >= stopAt
end)

local function Start()
    if planning then
        Say("still planning the last route.")
        return
    end
    planning = coroutine.create(Plan)
    pump:Show()
end

---------------------------------------------------------------------------------------------------------------------
-- Handing in at the NPC

local function Planned(questID)
    return Number(questID) and handins[questID] == true
end

-- The most reward choices the quest window or the quest log knows of. The window's count can still be 0 just after
-- it opens, and handing in on that count would skip the choice.
local function RewardChoices(questID)
    local choices = GetNumQuestChoices() or 0
    local ok, logged = pcall(GetNumQuestLogChoices, questID, true)
    return math.max(choices, ok and Number(logged) and logged or 0)
end

-- Each quest window opens the next, up to the reward: picks a planned quest, continues, and takes the reward unless
-- there is one to choose or money to pay.
local windows = {
    GOSSIP_SHOW = function()
        for _, quest in ipairs(C_GossipInfo.GetActiveQuests()) do
            if quest.isComplete and Planned(quest.questID) then
                C_GossipInfo.SelectActiveQuest(quest.questID)
                return
            end
        end
    end,
    QUEST_GREETING = function()
        for index = 1, GetNumActiveQuests() do
            local _, complete = GetActiveTitle(index)
            if complete and Planned(GetActiveQuestID(index)) then
                ---@diagnostic disable-next-line: redundant-parameter
                SelectActiveQuest(index) -- takes the greeting index, as Blizzard's QuestFrame does
                return
            end
        end
    end,
    QUEST_PROGRESS = function()
        if Planned(GetQuestID()) and IsQuestCompletable() then
            CompleteQuest()
        end
    end,
    QUEST_COMPLETE = function()
        local questID = GetQuestID()
        if not Planned(questID) then
            return
        end
        local choices = RewardChoices(questID)
        if choices > 1 then
            Say("choose your reward for " .. GetTitleText() .. ".")
        elseif (GetQuestMoneyToGet() or 0) == 0 then
            GetQuestReward(choices) -- 0: nothing to choose, 1: the only item
        end
    end,
}

local events = CreateFrame("Frame")
for event in pairs(windows) do
    events:RegisterEvent(event)
end
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:RegisterEvent("QUEST_TURNED_IN")
events:RegisterEvent("QUEST_REMOVED")
events:SetScript("OnEvent", function(_, event, questID)
    if event == "PLAYER_REGEN_ENABLED" then
        if pendingRoute and active then
            pendingRoute = nil
            Navigate()
        end
    elseif windows[event] then
        DropLostRoute()
        windows[event]()
    elseif Number(questID) then
        HandedIn(questID)
    end
end)

SLASH_HANDINROUTE1 = "/handins"
SLASH_HANDINROUTE2 = "/hir"
SlashCmdList.HANDINROUTE = function(input)
    local command = strtrim(input or ""):lower()
    if command == "stop" then
        local running = next(handins) ~= nil
        pendingRoute, active, handins = nil, nil, {}
        local api = SPF()
        if (api and api.Cancel(OWNER)) or running then
            Say("route stopped.")
        else
            Say("no hand-in route is running.")
        end
    elseif command == "" then
        Start()
    else
        Say("/handins plans and starts the route, /handins stop ends it.")
    end
end

-- For tests.
ns.Order = Order
ns.BuildStops = BuildStops
ns.HandedIn = HandedIn
ns.Finish = Finish
