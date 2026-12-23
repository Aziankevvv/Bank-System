-- Casino Bank | Optional first-card dispenser for the player terminal.
-- The local hardware handles items. The bank coordinates one claim per player.
local function safe(fn, ...)
    if not fn then return nil end
    local ok, value = pcall(fn, ...)
    if ok then return value end
end

local function validName(name)
    return type(name)=="string" and #name<=16 and name:match("^[%w_]+$")
end

-- Plethora also sees items, pets and mobs. Older versions omit the entity
-- type, so verify their UUID through the player-only name lookup.
local function sensePlayers(sensor, range)
    local entities = safe(sensor.sense)
    if type(entities)~="table" then return nil, "Check the Entity Sensor" end
    local person
    for _, e in pairs(entities) do
        if type(e)=="table" and validName(e.name) and type(e.id)=="string" and
            type(e.x)=="number" and type(e.y)=="number" and type(e.z)=="number" and
            e.x*e.x + e.y*e.y + e.z*e.z <= range*range then
            local kind = e.key or e.type
            local player = kind=="minecraft:player" or kind=="Player" or kind=="player"
            if not player and (type(kind)~="string" or not kind:find(":",1,true)) then
                local meta = safe(sensor.getMetaByName, e.name)
                player = type(meta)=="table" and (meta.id or meta.uuid)==e.id
            end
            if player then
                if person then return nil, "One player at a time, please" end
                person = {name=e.name, uuid=e.id}
            end
        end
    end
    if person then return person end
    return nil, "Stand near the terminal for a free disk"
end

local function visitor(range)
    local detector = safe(peripheral.find, "playerDetector")
    if not detector then
        for _, name in ipairs(safe(peripheral.getNames) or {}) do
            local sensor = safe(peripheral.wrap,name)
            if sensor and sensor.sense then return sensePlayers(sensor, range) end
        end
        return nil, "Connect a Manipulator + Entity Sensor"
    end
    local names = safe(detector.getPlayersInRange, range)
    if type(names) ~= "table" then return nil, "Check the Player Detector" end
    if #names == 0 then return nil, "Stand near the terminal for a free disk" end
    if #names ~= 1 then return nil, "One player at a time, please" end
    local name = names[1]
    if not validName(name) then
        return nil, "Player name unavailable"
    end
    local info = safe(detector.getPlayerPos or detector.getPlayer, name)
    local id = type(info) == "table" and info.uuid or nil
    return {name=name, uuid=id}
end

local function same(a, b)
    return a and b and a.name == b.name and a.uuid == b.uuid
end

local sides = {left=true,right=true,top=true,bottom=true,front=true,back=true}
local function output(reader, config)
    if config.outputDrive then return config.outputDrive end
    if not sides[reader] then return reader end
    -- A directly attached reader may also have an inventory address on the cable.
    local remote
    for _, name in ipairs(safe(peripheral.getNames) or {}) do
        if not sides[name] and peripheral.getType(name) == "drive" then
            if remote then return nil, "Set outputDrive in startup.lua" end
            remote = name
        end
    end
    return remote or reader
end

local function isFloppy(item)
    return type(item) == "table" and
        (item.name=="computercraft:disk" or item.name=="computercraft:disk_expanded") and
        type(item.count) == "number" and item.count > 0
end

-- CC:Tweaked 1.20.x exposes an opaque NBT fingerprint. These are the
-- factory Color-only tags for the 16 standard dyes (including default blue).
-- A DiskId, label, or any extra tag changes the fingerprint.
local blankColours = {
    ["164a0e69223ea0895327ee480f324764"]=true, -- 111111
    ["8f03cf44cdfdb5237ab0d6d217cefe1c"]=true, -- cc4c4c
    ["7c6f18cd14c7caf1a7d612798e79bc31"]=true, -- 57A64E
    ["88b5691f0152886fd8cdb9a467c91bc6"]=true, -- 7f664c
    ["a173fab385adf67a4a1d4bb333d028e3"]=true, -- 3366cc
    ["6d6d33e7a328c00722fceaf04f12a354"]=true, -- b266e5
    ["ac04d99d3943c93d8f45aaf79b855098"]=true, -- 4c99b2
    ["eb6d00f7b4de2fb69c76d535734deba6"]=true, -- 999999
    ["969c9644f97657f243626eeae1b1ce8e"]=true, -- 4c4c4c
    ["e5406d61b7a0bebe5963c089b034ee21"]=true, -- f2b2cc
    ["0e617ecf6b31f409c79ebde0a7d0654c"]=true, -- 7fcc19
    ["7f2e62b3f2901a1382d89e3f4faf8a01"]=true, -- dede6c
    ["d170a7ec9c996d3533718fe2463e9957"]=true, -- 99b2f2
    ["17816fdc60581e1d177e4f6d22a513e2"]=true, -- e57fd8
    ["3db0d9762838bf56b00f7afe205dae3e"]=true, -- f2b233
    ["9154bed8ac3284522cd8aa595b4cab20"]=true, -- f0f0f0
    -- Plethora on 1.12 uses a lowercase "color" tag on disk_expanded.
    ["3a728686c303740ee71d58c4278364cf"]=true, -- 111111
    ["9cfe9515271fd9a082d86c53aafcd54a"]=true, -- cc4c4c
    ["31ce21194e4275bab486b8c25b088975"]=true, -- 57A64E
    ["ab4e6dedb6a4aca89df9545dbb13253d"]=true, -- 7f664c
    ["27e3120fac06bb35c87b11851d07bd20"]=true, -- 3366cc
    ["905fa30f626c35bc779c2eb857a7135e"]=true, -- b266e5
    ["af6f71409c892b0fba497e1662cfbef2"]=true, -- 4c99b2
    ["4349b4c12ff059b417e511707f167f02"]=true, -- 999999
    ["1412f1bf740c207389a5ffcc7960da71"]=true, -- 4c4c4c
    ["7ff3d9b9e1a6f2286a411c36a2947a75"]=true, -- f2b2cc
    ["bb76360f7c7e8029522b5247dba68670"]=true, -- 7fcc19
    ["af7464bc477da469cfafe8d480d93dd7"]=true, -- dede6c
    ["44c7611159ffaca44703eeedf0ad6d44"]=true, -- 99b2f2
    ["bb1f21b48932863528e1b51d6fff7cac"]=true, -- e57fd8
    ["49e582ef1ad9388a2d7c84414973a854"]=true, -- f2b233
    ["767c6e0ebfc3503c087d1faed866d70b"]=true, -- f0f0f0
}

local function blank(chest, slot, item, config)
    if not isFloppy(item) then return false end
    local inspect = chest.getItemDetail or chest.getItemMeta
    local detail = item
    if inspect then detail = safe(inspect, slot) end
    if not isFloppy(detail) or item.name~=detail.name then return false end
    for _, data in ipairs({item,detail}) do
        local assigned = data.diskID or data.diskId or data.DiskId
        if (assigned~=nil and assigned~=-1) or (data.label and data.label~="") or data.components then return false end
        if data.damage and data.damage~=0 then return false end
        local tag = data.nbt or data.nbtHash
        if tag and not blankColours[tag] and tag ~= config.blankNbt then return false end
    end
    if item.name=="computercraft:disk_expanded" and not
        (item.nbtHash or detail.nbtHash or item.nbt or detail.nbt) then return false end
    return true
end

-- A remote inventory sees the drive's cable address ("drive_7"), while an
-- adjacent inventory may see a computer side ("bottom"). Never mix them.
local function stock(config, reader, drive, hw)
    local wired, adjacent, missing = {}, {}, nil
    for _, name in ipairs(safe(peripheral.getNames) or {}) do
        local kind = safe(peripheral.getType,name)
        if kind and kind~="drive" and (not config.stockChest or name==config.stockChest) then
            local chest = safe(peripheral.wrap,name)
            -- Modded containers can have a generic name. Detect inventory
            -- methods, and never move anything from a drive or a turtle.
            if chest and type(chest.list)=="function" and not chest.getDiskID and kind~="turtle" then
                hw.chest = name
                if not chest.pushItems then
                    missing = "Chest needs item transfer support"
                elseif not sides[name] then
                    if not sides[drive] then wired[#wired+1] = {name=name, device=chest}
                    else missing = "Right-click the drive's wired modem" end
                elseif sides[reader] and (not config.outputDrive or sides[drive]) then
                    adjacent[#adjacent+1] = {name=name, device=chest}
                else
                    missing = "Right-click the chest's wired modem"
                end
            end
        end
    end
    if #wired==0 and #adjacent==0 then
        return nil, missing or (config.stockChest and "Check stockChest in startup.lua"
            or "Right-click the chest's wired modem")
    end
    local choices = #wired>0 and wired or adjacent
    local target = #wired>0 and drive or config.outputDrive or reader
    local result
    hw.drive = target
    for _, source in ipairs(choices) do
        local chest = source.device
        local items = safe(chest.list)
        if type(items)~="table" then return nil, "Check the chest connection" end
        for slot, item in pairs(items) do
            if type(slot)=="number" and blank(chest,slot,item,config) then
                if result then
                    hw.chest="multiple"
                    return nil,"Set stockChest in startup.lua"
                end
                result = {chest=chest, name=source.name, slot=slot, drive=target}
                break
            end
        end
    end
    if not result then return nil, "Out of disks. Load unused blanks." end
    hw.chest=result.name
    return result
end

local function ready(config, reader, s)
    s.hardware = {}
    local drive, err = output(reader, config)
    if not drive then return nil, err end
    if peripheral.getType(drive) ~= "drive" then return nil, "Connect the disk drive" end
    s.hardware.drive=drive
    local supply, problem = stock(config,reader,drive,s.hardware)
    if not supply then return nil, problem end
    if safe(disk.isPresent, supply.drive) ~= false then return nil, "Empty the disk drive first" end
    return supply
end

local function emptyDisk(drive)
    local path = safe(disk.getMountPath,drive)
    if not path then return nil end
    local contents = safe(fs.list,path)
    local ok, label = pcall(disk.getLabel,drive)
    return ok and (label==nil or label=="") and type(contents)=="table" and next(contents)==nil
end

return function(config, send, now, page)
    local service, seq = {}, 0
    local function transmit(person, op, ticket, card, pin)
        seq = seq+1
        local request = "disk-"..tostring(now()).."-"..seq
        local sent = send({action="floppy", op=op, version=2, player=person.name, uuid=person.uuid,
            request=request, ticket=ticket, card=card, pin=pin})
        return sent and request or nil
    end

    function service.cancel(s)
        local p = s.claim
        s.claim = nil
        if p and p.op=="reserve" then transmit(p.person, "release", p.id) end
        -- A moved disk never frees up a second item. A bound disk can resume.
        if s.setup and s.id and safe(disk.getID,s.output)==s.id then
            safe(disk.eject,s.output)
        end
    end

    local function ask(s, op, pin)
        local id = transmit(s.visitor, op, s.ticket, s.id, pin)
        if id then
            s.claim = {id=id, person=s.visitor, op=op, deadline=now()+6000}
            s.diskHint = op=="status" and "Checking eligibility..." or "Preparing your disk..."
        else
            s.diskHint, s.retryAt = "Bank unavailable", now()+5000
            if s.setup then return s.diskHint end
        end
    end

    local function checkSetup(s)
        if not same(s.visitor,visitor(config.radius)) then return "Stand here alone to set your PIN" end
        if safe(disk.getID,s.output)~=s.id or not emptyDisk(s.output) then
            return "Card changed. Ask the Casino Owner."
        end
    end

    function service.resume(s, reader)
        if not s.resume or s.resume~=s.id or not same(s.visitor,visitor(config.radius)) then return false end
        local drive = output(reader,config)
        if not drive or safe(disk.getID,drive)~=s.id or not emptyDisk(drive) then return false end
        s.output,s.setup,s.last = drive,true,now()
        page("playerSetup")
        return true
    end

    function service.activate(s, pin)
        local problem = checkSetup(s)
        if problem then return problem end
        s.first=nil
        page("playerWait")
        return ask(s,"activate",pin)
    end

    -- After automatic ejection the drive can no longer signal that the
    -- customer has left. Use the sensor when a single visitor is known.
    function service.observeLogin(s)
        s.customer=visitor(config.radius)
        s.scanAt=now()+800
    end

    function service.poll(s)
        if s.token and s.customer and now()>=s.scanAt then
            s.scanAt=now()+800
            if not same(s.customer,visitor(config.radius)) then return "Signed out for privacy" end
        end
        if not s.setup and s.page~="playerIdle" then return end
        if s.claim and now() >= s.claim.deadline then
            if s.setup then return "No reply. Check with the Casino Owner." end
            service.cancel(s)
            s.diskHint,s.retryAt = "No reply. Check the bank update.",now()+6000
            s.eligible = nil
        end
        if s.setup then
            if not s.id then
                local id = safe(disk.getID,s.output)
                if type(id)=="number" and id>=0 and safe(disk.getMountPath,s.output) then
                    s.id = id
                    local problem = checkSetup(s)
                    if problem then return problem end
                    return ask(s,"bind")
                end
                if now()>=s.mountDeadline then return "Drive error. Ask the Casino Owner." end
            elseif safe(disk.getID,s.output)~=s.id then
                return "Card removed. Setup paused."
            elseif now()>=s.scanAt then
                s.scanAt=now()+800
                if not same(s.visitor,visitor(config.radius)) then return "Player changed. Setup paused." end
            end
            return
        end
        if s.scanAt and now()<s.scanAt then return end
        s.scanAt = now()+800
        local person, hint = visitor(config.radius)
        if not person and not s.visitor then s.diskHint=hint return end
        if not same(person,s.visitor) then
            service.cancel(s)
            s.visitor, s.eligible, s.retryAt, s.message, s.claimedCard = person,nil,nil,nil,nil
            s.diskHint, s.resume, s.ticket, s.starter, s.hardware = hint,nil,nil,nil,nil
        end
        if not person then return end
        if not s.online then s.diskHint = "Modem offline" return end
        if s.eligible==nil and not s.claim and (not s.retryAt or now()>=s.retryAt) then
            ask(s, "status")
        end
    end

    function service.start(s, reader)
        if s.page~="playerIdle" or not s.eligible or s.claim then return end
        if not same(visitor(config.radius),s.visitor) then
            s.eligible,s.scanAt = nil,nil
            service.poll(s)
            return
        end
        local supply, problem = ready(config, reader, s)
        if not supply then s.diskHint=problem return end
        ask(s,"reserve")
        if s.claim then s.claim.output,s.claim.source=supply.drive,supply.name end
    end

    local function loadDisk(s, p, reader)
        -- Check both the visitor and the actual stock slot after the round trip.
        local supply, problem = ready(config, reader, s)
        if supply and (supply.drive~=p.output or supply.name~=p.source) then
            supply, problem = nil,"Hardware changed. Try again."
        end
        if not same(visitor(config.radius), p.person) then
            supply, problem = nil,"Player changed. Try again."
        end
        local moved = 0
        if supply then
            local items = safe(supply.chest.list)
            if items and blank(supply.chest,supply.slot,items[supply.slot],config)
                and safe(disk.isPresent,supply.drive)==false then
                local ok, count = pcall(supply.chest.pushItems, supply.drive, supply.slot, 1, 1)
                if ok then moved=count
                else
                    -- Losing the connection mid-transfer makes delivery uncertain.
                    local after=safe(supply.chest.list)
                    local item=after and after[supply.slot]
                    if not isFloppy(item) or item.count~=items[supply.slot].count then moved=nil
                    else problem="Wire chest and drive to the same cable" end
                end
            end
        end
        if moved==0 then
            transmit(p.person, "release", p.id)
            s.diskHint=problem or "Check chest and drive wiring"
            s.eligible=true
            return
        end
        s.eligible=false
        if moved~=1 then
            s.diskHint="Check delivery with the Casino Owner"
            return
        end
        s.setup,s.ticket,s.output = true,p.id,supply.drive
        s.last,s.mountDeadline = now(),now()+6000
        page("playerWait")
        return service.poll(s)
    end

    -- eject() queues the physical drop for a later game tick. Only report
    -- delivery once the output drive is empty, and retry only the same ID.
    function service.eject(s)
        if s.cleared then return end
        if safe(disk.isPresent,s.output)==false then
            s.ejected,s.cleared=true,true
        elseif safe(disk.getID,s.output)~=s.id then
            s.ejected=false
        elseif now()-s.issuedAt>=3000 then
            s.ejected=false
        elseif not s.nextEject or now()>=s.nextEject then
            s.nextEject=now()+1000
            safe(disk.eject,s.output)
            if safe(disk.isPresent,s.output)==false then s.ejected,s.cleared=true,true end
        end
    end

    function service.response(s, msg, reader)
        local p = s.claim
        if not p or type(msg)~="table" or msg.request~=p.id then return end
        s.claim = nil
        if msg.error or not msg.status then
            if s.setup then return msg.error or "Check with the Casino Owner" end
            s.eligible, s.retryAt = nil, now()+6000
            s.diskHint = msg.error or "Update the bank computer"
        elseif p.op=="status" and msg.status=="available" and type(msg.starter)=="number" then
            s.eligible,s.starter,s.claimedCard = true,msg.starter,nil
            local supply, problem=ready(config,reader,s)
            s.diskHint=supply and "One free floppy disk per player" or problem
        elseif msg.status=="claimed" then
            s.eligible,s.claimedCard=false,msg.claimedCard
            s.resume,s.ticket,s.starter=msg.resume,msg.ticket,msg.starter
            s.diskHint=s.resume and "Reinsert your new disk to set the PIN" or "Already claimed. Ask the Casino Owner."
        elseif p.op=="reserve" and msg.status=="reserved" then
            return loadDisk(s,p,reader)
        elseif p.op=="bind" and msg.status=="bound" then
            local problem=checkSetup(s)
            if problem then return problem end
            s.last=now()
            page("playerSetup")
        elseif p.op=="activate" and msg.status=="issued" and msg.card==s.id and msg.balance==s.starter then
            if safe(disk.getID,s.output)==s.id then
                safe(disk.setLabel,s.output,s.visitor.name)
            end
            s.setup,s.ticket,s.resume,s.first=nil,nil,nil,nil
            s.issuedAt,s.balance=now(),msg.balance
            service.eject(s)
            page("playerIssued")
        else
            if s.setup then return "Check with the Casino Owner" end
            s.eligible,s.diskHint=false,"Update the bank computer"
        end
    end
    return service
end
