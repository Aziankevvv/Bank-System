-- Casino Bank | Standalone recovery for cards deleted before the update
local _ENV = setmetatable({}, {__index=_ENV})
-- CC:Tweaked | Casino Bank
-- Keep the two-line account format and the original ATM entry points.
local lifecyclePath = "/bank_account_lifecycle"
local claimsPath = "/bank_disk_claims"
local pending = "/bank_pending"
local maxCents = 99999999999999

local function cardID(value)
    if type(value) ~= "number" and type(value) ~= "string" then return end
    local n = tonumber(value)
    if n and n >= 0 and n <= 2147483647 and n % 1 == 0 then
        local key = n == 0 and "0" or string.format("%.0f", n)
        if type(value) == "number" or value == key then return key end
    end
end

-- Compare and add integer cents. Never round a fractional cent into a booking.
local function cents(value)
    if type(value) ~= "number" and type(value) ~= "string" then return end
    local n = tonumber(value)
    if not n or n ~= n or n < 0 or n > maxCents / 100 then return end
    local rounded = math.floor(n * 100 + 0.5)
    if math.abs(n - rounded / 100) > 0.00000001 then return end
    return rounded
end

local function readText(path)
    local f = assert(fs.open(path, "r"))
    local text = f.readAll()
    f.close()
    return text
end

local function writeText(path, text)
    local f = assert(fs.open(path, "w"))
    local ok, err = pcall(f.write, text)
    f.close()
    if not ok then error(err, 0) end
end

-- Stage all files (including both sides of a transfer) before publishing the
-- commit marker. Recovery can replay a partially applied commit without adding
-- the amount twice. No staged files are considered cards.
local function recover()
    if not fs.exists(pending) then return end
    local entries = assert(textutils.unserialize(readText(pending)), "Invalid bank journal")
    for _, entry in ipairs(entries) do
        local path = entry.path
        assert(path == lifecyclePath or path == claimsPath or path:match("^/saves/%d+$"), "Invalid journal path")
        if entry.remove then
            if fs.exists(path) then fs.delete(path) end
        elseif fs.exists(path..".new") then
            if fs.exists(path) then
                if path == lifecyclePath or path == claimsPath then
                    if fs.exists(path..".bak") then fs.delete(path..".bak") end
                    fs.move(path, path..".bak")
                else
                    fs.delete(path)
                end
            end
            fs.move(path..".new", path)
        else
            assert(fs.exists(path), "Missing staged account")
        end
    end
    fs.delete(pending)
end

local function commit(changes)
    local entries = {}
    for i, change in ipairs(changes) do
        if change.data then writeText(change.path..".new", change.data) end
        entries[i] = {path = change.path, remove = not change.data}
    end
    writeText(pending..".new", textutils.serialize(entries))
    fs.move(pending..".new", pending)
    recover()
end

function init()
    if not fs.exists("/saves") then fs.makeDir("/saves") end
    if not fs.exists("/atms") then fs.makeDir("/atms") end
    recover()
    for _, path in ipairs({lifecyclePath, claimsPath}) do
        if not fs.exists(path) and fs.exists(path..".bak") then fs.move(path..".bak", path) end
    end
end

local function readClaims()
    recover()
    if not fs.exists(claimsPath) then return {} end
    local claims = textutils.unserialize(readText(claimsPath))
    assert(type(claims) == "table", "Invalid disk claim data")
    return claims
end

local function claimOwner(msg)
    local name, uuid = msg.player, msg.uuid
    if type(name) ~= "string" or #name > 16 or not name:match("^[%w_]+$") then
        return nil, "Player name unavailable"
    end
    if uuid ~= nil then
        if type(uuid) ~= "string" then return nil, "Invalid player ID" end
        uuid = uuid:lower():gsub("-", "")
        if #uuid ~= 32 or uuid:find("[^%da-f]") then return nil, "Invalid player ID" end
    end
    local claims = readClaims()
    local key = name:lower()
    if uuid then
        for id, entry in pairs(claims) do
            if entry.uuid == uuid then key = id break end
        end
    end
    return claims, key, uuid
end

function getLifecycle()
    recover()
    if not fs.exists(lifecyclePath) then return {} end
    local state = textutils.unserialize(readText(lifecyclePath))
    assert(type(state) == "table", "Invalid bank lifecycle")
    return state
end

local function validName(name)
    return type(name) == "string" and #name <= 32 and not name:find("%c") and name:find("%S")
end

-- Old leaderboard versions interpret a first lifecycle event as a deletion.
-- Send pure names separately so an update never resets a current player's stats.
local function publish(id, state, names)
    local event = {account = tonumber(id), revision = state.revision,
        deletedAt = state.deletedAt, active = state.active, name = state.name}
    if state.deletedAt == 0 then
        names[#names + 1] = event
    else
        rednet.broadcast(event, "casino_bank_accounts_v1")
    end
end

function broadcastAccounts(states)
    local names = {}
    for id, state in pairs(states) do
        publish(id, state, names)
        if #names == 32 then
            rednet.broadcast(names, "casino_bank_names_v1")
            names = {}
        end
    end
    if #names > 0 then rednet.broadcast(names, "casino_bank_names_v1") end
end

local function saveLifecycle(changes, id, active, name)
    local state = getLifecycle()
    local old = state[id]
    if active and not old and not name then
        commit(changes)
        return
    end
    local revision = math.max(os.epoch("utc"), (old and old.revision or 0) + 1)
    local event = {revision = revision, deletedAt = active and (old and old.deletedAt or 0) or revision,
        active = active, name = name}
    state[id] = event
    changes[#changes + 1] = {path = lifecyclePath, data = textutils.serialize(state)}
    commit(changes)
    -- startup.lua also retries for offline leaderboards.
    pcall(broadcastAccounts, {[id] = event})
end

local function account(acc)
    local id = cardID(acc)
    if not id then return nil, "Invalid card ID" end
    recover()
    local path = "/saves/"..id
    if not fs.exists(path) or fs.isDir(path) then return nil, "Account not found" end
    local f = fs.open(path, "r")
    if not f then return nil, "Invalid account data" end
    local amount, pin = f.readLine(), f.readLine()
    f.close()
    local value = cents(amount)
    if not value or not pin or pin == "" then return nil, "Invalid account data" end
    return {id = id, value = value, pin = pin}
end

local function saved(a)
    return {path = "/saves/"..a.id, data = string.format("%.2f\n%s\n", a.value / 100, a.pin)}
end

local function validPin(pin)
    return type(pin) == "string" and pin:match("^%d%d%d%d%d$")
end

-- Reserve before moving stock. Once bound, only this disk can finish setup.
-- The account, name and claim share one recoverable commit.
local starterBalance = 10000
function diskClaim(sender, msg)
    local claims, key, uuid = claimOwner(msg)
    if not claims then return {error=key} end
    local old, op = claims[key], msg.op
    local function persist(status)
        commit({{path=claimsPath,data=textutils.serialize(claims)}})
        return {status=status}
    end
    if op == "status" then
        if old and not old.issued and old.card and old.terminal == sender and old.uuid == uuid
            and not fs.exists("/saves/"..old.card) and not getLifecycle()[old.card] then
            return {status="claimed", starter=starterBalance, resume=tonumber(old.card), ticket=old.ticket}
        end
        local issued=old and old.issued and cardID(old.card)
        return {status=old and "claimed" or "available", starter=starterBalance,
            claimedCard=issued and fs.exists("/saves/"..issued) and tonumber(issued) or nil}
    elseif op == "reserve" then
        if old then return {status="claimed"} end
        if msg.version ~= 2 then return {error="Update the player terminal"} end
        claims[key] = {terminal=sender, uuid=uuid, ticket=msg.request, time=os.epoch("utc")}
        return persist("reserved")
    end
    if not old or old.issued or old.terminal ~= sender or old.uuid ~= uuid or
        not old.ticket or msg.ticket ~= old.ticket then
        return {error="Invalid or finished disk request"}
    end
    if op == "release" and not old.card then
        claims[key] = nil
        return persist("available")
    end
    local id = cardID(msg.card)
    if not id or fs.exists("/saves/"..id) or getLifecycle()[id] then
        return {error="Card already used or invalid"}
    end
    if op == "bind" and not old.card then
        for _, entry in pairs(claims) do
            if entry.card == id then return {error="Card already reserved"} end
        end
        old.card = id
        return persist("bound")
    elseif op == "activate" and old.card == id and validPin(msg.pin) then
        old.issued, old.ticket = true, nil
        saveLifecycle({
            saved({id=id, value=starterBalance*100, pin=msg.pin}),
            {path=claimsPath, data=textutils.serialize(claims)}
        }, id, true, msg.player)
        return {status="issued", card=tonumber(id), balance=starterBalance}
    end
    return {error="Invalid disk request or PIN"}
end

function create(acc, atm, pin, name)
    local id = cardID(acc)
    if not id then return false, "Invalid card ID" end
    if not validPin(pin) then return false, "Invalid PIN" end
    recover()
    if fs.exists("/saves/"..id) then return false, "Already an account" end
    if name and not validName(name) then return false, "Invalid name" end
    saveLifecycle({saved({id = id, value = 0, pin = pin})}, id, true, name)
    return true, acc
end

function isAccount(acc)
    local a, err = account(acc)
    if not a then return false, err end
    return true, "Account exists"
end

function balance(acc, atm, pin)
    local a, err = account(acc)
    if not a then return false, err end
    if a.pin ~= pin then return false, "Incorrect pin" end
    return true, tostring(a.value / 100)
end

local function book(a, action, amount, target)
    local delta = cents(amount)
    if not delta or delta == 0 then return false, "Invalid amount" end
    if action == "dep" then
        a.value = a.value + delta
    elseif action == "wit" or action == "tra" then
        if delta > a.value then return false, "Balance to low" end
        a.value = a.value - delta
    else
        return false, "Invalid action"
    end
    if a.value > maxCents then return false, "Balance limit" end
    local changes = {saved(a)}
    if action == "tra" then
        local other, err = account(target)
        if not other then return false, err end
        if other.id == a.id then return false, "Same account" end
        other.value = other.value + delta
        if other.value > maxCents then return false, "Balance limit" end
        changes[2] = saved(other)
    end
    commit(changes)
    return true, a.value / 100
end

-- ATM requests always require the actual PIN, including when an admin is logged in.
local function authenticated(acc, pin, action, amount, target)
    local a, err = account(acc)
    if not a then return false, err end
    if a.pin ~= pin then return false, "Incorrect pin" end
    return book(a, action, amount, target)
end

function deposit(acc, amount, atm, pin)
    return authenticated(acc, pin, "dep", amount)
end

function withdraw(acc, amount, atm, pin)
    return authenticated(acc, pin, "wit", amount)
end

function transfer(acc, target, amount, atm, pin)
    return authenticated(acc, pin, "tra", amount, target)
end

-- Local console only. Never return credentials or dispatch these over Rednet.
function adminBalance(acc)
    local a, err = account(acc)
    if not a then return nil, err end
    return a.value / 100
end

function adminName(acc)
    local id = cardID(acc)
    if not id then return nil end
    local state = getLifecycle()[id]
    -- A reissued card must never import the previous holder's disk label.
    return state and state.active and state.name or nil, state == nil
end

function adminRename(acc, name)
    if not validName(name) then return false, "Invalid name" end
    local a, err = account(acc)
    if not a then return false, err end
    saveLifecycle({}, a.id, true, name)
    return true
end

function listAccounts()
    local states = getLifecycle()
    local cards, total, skipped = {}, 0, 0
    for _, name in ipairs(fs.list("/saves")) do
        if cardID(name) and not fs.isDir("/saves/"..name) then
            local a = account(name)
            if a then
                local state = states[name]
                cards[#cards + 1] = {id = tonumber(name), balance = a.value / 100,
                    name = state and state.active and state.name or nil}
                total = total + a.value
            else
                skipped = skipped + 1
            end
        end
    end
    table.sort(cards, function(a, b) return a.id < b.id end)
    return cards, total / 100, skipped
end

function adminBook(acc, expected, action, amount, target)
    local a, err = account(acc)
    if not a then return false, err end
    if a.value ~= cents(expected) then return false, "Balance changed" end
    return book(a, action, amount, target)
end

function adminSetPin(acc, pin)
    if not validPin(pin) then return false, "Invalid PIN" end
    local a, err = account(acc)
    if not a then return false, err end
    a.pin = pin
    commit({saved(a)})
    return true, tonumber(a.id)
end

-- A display name can be changed or shared. Only the issued disk ID links
-- an account to a player's claim. Leave unfinished reservations untouched.
local function issuedTo(claims, id)
    if not id then return end
    local owner
    for key, entry in pairs(claims) do
        if entry.issued and cardID(entry.card)==id then
            assert(not owner, "Multiple claims for this card")
            owner=key
        end
    end
    return owner
end

function adminDiskOwner(acc)
    return issuedTo(readClaims(),cardID(acc)), starterBalance
end

function removeAccount(acc, expected)
    local a, err = account(acc)
    if not a then return false, err end
    if expected ~= nil and a.value ~= cents(expected) then return false, "Balance changed" end
    local claims=readClaims()
    local owner=issuedTo(claims,a.id)
    local changes={{path="/saves/"..a.id}}
    if owner then
        claims[owner]=nil
        changes[#changes+1]={path=claimsPath,data=textutils.serialize(claims)}
    end
    -- One journal entry removes the balance, releases the owner and
    -- retires the disk ID. An interrupted deletion can be replayed safely.
    saveLifecycle(changes, a.id, false)
    return true, tonumber(a.id), owner
end

-- Appended to the bank storage module by package.py. Run the resulting
-- standalone Reset-Disk.lua at the stopped admin bank's CraftOS prompt.
local function resetDeletedDisk()
    print("CASINO BANK  /  Restore disk eligibility")
    if fs.exists(pending) then
        print("Restart the bank to finish recovery first.")
        return
    end
    if not fs.exists(claimsPath) or not fs.exists(lifecyclePath) or not fs.isDir("/saves") then
        print("Missing bank records. Check the computer.")
        return
    end
    write("Original Minecraft username > ")
    local name = read():match("^%s*([%w_]+)%s*$")
    if not name or #name > 16 then print("Invalid username.") return end
    local key = name:lower()
    local original = readText(claimsPath)
    local claims = readClaims()
    local entry = claims[key]
    if not entry then
        print("No claim for that name. Nothing changed.")
        return
    end
    local id = cardID(entry.card)
    if entry.issued ~= true or not id then
        print("Unfinished or unlinked claim. No change.")
        return
    end
    for other, record in pairs(claims) do
        if other ~= key and (cardID(record.card)==id or (entry.uuid and record.uuid==entry.uuid)) then
            print("Ambiguous claim. Nothing changed.")
            return
        end
    end
    local function deleted()
        local event = getLifecycle()[id]
        return event and event.active==false and type(event.deletedAt)=="number"
            and event.deletedAt>0 and not fs.exists("/saves/"..id)
    end
    if not deleted() then
        print("Card #"..id.." has no confirmed deletion.")
        print("No change. Check Active ID cards.")
        return
    end
    print("Player  "..name.."  /  Deleted card #"..id)
    print("Allow one new $10,000 card for this player.")
    write("Type RESET to confirm > ")
    if read()~="RESET" then print("Canceled.") return end
    if fs.exists(pending) or readText(claimsPath)~=original or not deleted() then
        print("Bank data changed. Nothing was reset.")
        return
    end
    local backup=claimsPath..".before-reset-"..id
    while fs.exists(backup) do backup=backup.."-1" end
    fs.copy(claimsPath,backup)
    assert(readText(backup)==original,"Backup failed. Nothing was reset.")
    claims[key]=nil
    commit({{path=claimsPath,data=textutils.serialize(claims)}})
    print("Backup saved to "..backup)
    print("Disk unlocked for "..name..". Run reboot.")
end

resetDeletedDisk()
