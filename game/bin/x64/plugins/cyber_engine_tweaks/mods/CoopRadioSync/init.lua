local MOD_ID = "coop-radio.sync"
local STATION = "90.1 Coop Radio"
local CHANNEL = 1
local PEER_HOST = 0
local PEER_ALL = -2
local MESSAGE = 2
local FLAGS = 1 + 256 -- NeededByAll + UsesChannels
local INTERVAL = 0.25
local HEARTBEAT = 2
local TIMEOUT = 7

local registered = false
local lastRegistration = -5
local now = 0
local nextTick = 0
local nextHeartbeat = 0
local lastBroadcast = nil
local followUntil = 0
local savedRadio = nil
local retryAt = 0

local function register()
    local ok, version = pcall(function() return NightCoopSdk.Version() end)
    if ok and version > 0 then
        registered = NightCoopSdk.RegisterMod(MOD_ID, "Coop Radio Sync", "0.1.0", 1, FLAGS)
    end
    lastRegistration = now
end

local function getRadioContext()
    local radioExt = GetMod("radioExt")
    if not radioExt or not radioExt.radioManager or not radioExt.runtimeData.inGame or radioExt.runtimeData.inMenu then
        return nil
    end
    local player = GetPlayer()
    if not player then return nil end

    local vehicle = GetMountedVehicle(player)
    local manager = radioExt.radioManager
    return {
        manager = manager,
        vehicle = vehicle,
        pocket = player:GetPocketRadio(),
        quickSlots = player:GetQuickSlotsManager(),
        id = vehicle and tostring(vehicle:GetEntityID().hash) or "pocket",
        active = manager.managerV:getActiveStationData(),
    }
end

local function rememberRadio(context)
    if context.active then
        return { id = context.id, index = context.active.index, playing = true }
    end
    if context.vehicle then
        return {
            id = context.id,
            index = context.vehicle:GetCurrentRadioIndex(),
            playing = context.vehicle:WasRadioReceiverPlaying(),
        }
    end
    return {
        id = context.id,
        index = context.pocket.station,
        playing = context.pocket.isOn,
    }
end

local function tune(context, index, customStation)
    if customStation then
        context.manager.managerV:switchToRadio(customStation)
    end
    context.quickSlots:SendRadioEvent(true, true, index)
end

local function stopSharedRadio(context)
    if not context.active or context.active.station ~= STATION then return end
    context.manager.managerV:disableCustomRadio()
    if context.vehicle then
        context.vehicle:ToggleRadioReceiver(false)
        local state = GetAllBlackboardDefs().Vehicle.VehRadioState
        context.vehicle:GetBlackboard():SetBool(state, false)
    else
        context.pocket:TurnOff(true)
    end
end

local function releaseRadio(context)
    if not savedRadio or not context then return end
    local previous = savedRadio
    savedRadio = nil
    retryAt = 0

    if not context.active or context.active.station ~= STATION then return end
    if previous.index ~= nil and previous.index >= 0 and previous.playing and previous.id == context.id then
        if previous.index == context.active.index then return end
        context.manager.managerV:disableCustomRadio()
        tune(context, previous.index, context.manager:getRadioByIndex(previous.index))
    else
        stopSharedRadio(context)
    end
end

local function followRadio(context)
    if not context or not context.pocket or not context.quickSlots then return end
    if not context.vehicle and (context.pocket:IsRestricted() or context.pocket:ShouldIgnoreEvents()) then
        return
    end
    if not savedRadio then savedRadio = rememberRadio(context) end
    if context.active and context.active.station == STATION then return end
    if now < retryAt then return end

    local station = context.manager:getRadioByName(STATION)
    if station then tune(context, station.index, station) end
    retryAt = now + 1
end

local function pollMessages(acceptHost)
    for _ = 1, 32 do
        local line = NightCoopSdk.PollEventText(MOD_ID)
        if not line or line == "" then return end
        if acceptHost then
            -- Fields are tab-separated. Channel payload bytes are reported as hex.
            local kind, peer, channel, payload = line:match(
                "^([^\t]+)\t([^\t]+)\t([^\t]+)\t[^\t]*\t[^\t]*\t[^\t]*\t[^\t]*\t([^\t\r\n]*)"
            )
            if tonumber(kind) == MESSAGE and tonumber(peer) == PEER_HOST and tonumber(channel) == CHANNEL then
                if payload == "31" then followUntil = now + TIMEOUT end -- ASCII "1"
                if payload == "30" then followUntil = 0 end             -- ASCII "0"
            end
        end
    end
end

local function broadcast(context)
    local playing = lastBroadcast
    if context then
        playing = context.active ~= nil and context.active.station == STATION
    end
    if playing == nil then return end
    if playing == lastBroadcast and now < nextHeartbeat then return end

    NightCoopSdk.Send(MOD_ID, PEER_ALL, CHANNEL, playing and "1" or "0", true)
    lastBroadcast = playing
    nextHeartbeat = now + HEARTBEAT
end

registerForEvent("onInit", register)

registerForEvent("onUpdate", function(delta)
    now = now + delta
    if now < nextTick then return end
    nextTick = now + INTERVAL

    if not registered and now - lastRegistration >= 5 then register() end
    if not registered then return end

    local context = getRadioContext()
    local inSession = NightCoopSdk.InSession()
    local isHost = inSession and NightCoopSdk.IsHost()
    pollMessages(inSession and not isHost)

    if isHost then
        followUntil = 0
        releaseRadio(context)
        broadcast(context)
        return
    end

    lastBroadcast = nil
    nextHeartbeat = 0
    if not inSession then followUntil = 0 end
    if inSession and NightCoopSdk.InHostWorld() and now < followUntil then
        followRadio(context)
    else
        releaseRadio(context)
    end
end)

registerForEvent("onShutdown", function()
    pcall(function() releaseRadio(getRadioContext()) end)
    if registered then
        NightCoopSdk.UnregisterMod(MOD_ID)
    end
end)
