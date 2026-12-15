--Bank server api v7--

-- Kept outside saves/: each entry records deletion even if the leaderboard is offline.
local lifecyclePath = '/bank_account_lifecycle'
local function loadLifecycle()
    if not fs.exists(lifecyclePath) and fs.exists(lifecyclePath..'.bak') then
        fs.move(lifecyclePath..'.bak', lifecyclePath)
    end
    if not fs.exists(lifecyclePath) then return {} end
    local f = assert(fs.open(lifecyclePath, 'r'))
    local data = f.readAll()
    f.close()
    local ok, state = pcall(textutils.unserialize, data)
    assert(ok and type(state) == 'table', 'Account lifecycle data damaged; preserve it for recovery')
    return state
end

local function saveLifecycle(state)
    local f = assert(fs.open(lifecyclePath..'.new', 'w'))
    f.write(textutils.serialize(state))
    f.close()
    if fs.exists(lifecyclePath..'.bak') then fs.delete(lifecyclePath..'.bak') end
    if fs.exists(lifecyclePath) then fs.move(lifecyclePath, lifecyclePath..'.bak') end
    fs.move(lifecyclePath..'.new', lifecyclePath)
end

function getLifecycle()
    return loadLifecycle()
end

local function updateLifecycle(acc, active)
    local state = loadLifecycle()
    local key = tostring(acc)
    local old = state[key] or {}
    local revision = math.max(os.epoch('utc'), (old.revision or 0) + 1)
    state[key] = {revision = revision, deletedAt = active and old.deletedAt or revision, active = active}
    saveLifecycle(state)
    -- The startup program also retries this state periodically while online.
    pcall(rednet.broadcast, {account = tonumber(acc), revision = revision,
        deletedAt = state[key].deletedAt, active = active}, 'casino_bank_accounts_v1')
end

function removeAccount(acc)
    local id = tonumber(acc)
    if not id or id < 0 or id % 1 ~= 0 or tostring(id) ~= tostring(acc) then
        return false, 'Invalid card ID'
    end
    local path = 'saves/'..id
    if not fs.exists(path) or fs.isDir(path) then return false, 'Account not found' end
    -- Record first: a restart can never leave a deleted account without a notice.
    updateLifecycle(id, false)
    fs.delete(path)
    return true, 'Account '..id..' removed'
end

function isAccount(acc, atm)
    file = fs.open("saves/".. acc, "r")
    if file ~= nil then
        return true, "Account exists"
    end
    return false, "Not real id"
end

function balance(acc, atm, pin)
    file = fs.open("saves/".. acc, "r")
    if file ~= nil then
        local fileData = {}
        local line = file.readLine()
        repeat
        table.insert(fileData, line)
        line = file.readLine()
        until line == nil
        file.close()
        if fileData[2] == pin then
            return true, fileData[1]
        else
            return false, "Incorrect pin"
        end
    end
    return false, "Not real id"
end

function deposit(acc, amm, atm, pin)
    file = fs.open("saves/".. acc, "r")
    if file ~= nil then
        local fileData = {}
        local line = file.readLine()
        repeat
        table.insert(fileData,line)
        line = file.readLine()
        until line == nil
        file.close()
        if fileData[2] == pin then
            fs.delete("saves/"..acc)
            file = fs.open("saves/".. acc, "a")
            local newBal = tonumber(fileData[1]) + amm
            file.writeLine(newBal)
            file.writeLine(fileData[2])
            file.close()
            return true, newBal
        else
            return false, "Incorrect pin"
        end
    end
    return false, "Not a real id"
end

function withdraw(acc, amm, atm, pin)
    file = fs.open("saves/".. acc, "r")
    if file ~= nil then
        local fileData = {}
        local line = file.readLine()
        repeat
        table.insert(fileData,line)
        line = file.readLine()
        until line == nil
        file.close()
        if fileData[2] == pin then
            if (tonumber(fileData[1]) - amm) >= 0 then
                fs.delete("saves/".. acc)
                file = fs.open("saves/".. acc, "a")
                local newBal = tonumber(fileData[1]) - amm
                file.writeLine(newBal)
                file.writeLine(fileData[2])
                file.close()
                return true, newBal
            else
                return false, "Balance to low"
            end
        else
            return false, "Incorrect pin"
        end
    end
    return false, "Not a real id"
end

function transfer(acc, acc2, amm, atm, pin)
    local suc, res = isAccount(acc, atm)
    if (suc) then
        local suc2, res2 = isAccount(acc2, atm)
        if (suc2) then
            local suc3, res3 = withdraw(acc, amm, atm, pin)
            if (suc3) then
                file = fs.open("saves/".. acc2, "r")
                if file ~= nil then
                    local fileData = {}
                    local line = file.readLine()
                    repeat
                    table.insert(fileData,line)
                    line = file.readLine()
                    until line == nil
                    file.close()
                    fs.delete("saves/".. acc2)
                    file = fs.open("saves/".. acc2, "a")
                    file.writeLine(tonumber(fileData[1]) + amm)
                    file.writeLine(fileData[2])
                    file.close()
                    return true, res3
                else
                    local suc4, res4 = deposit(acc, amm, pin)
                    if (suc4) then
                        return false, "Transfer refund successful"
                    else
                        return false, "Transfer refund failed: ".. res4
                    end
                end
            else
                return false, res3
            end
        else
            return false, "Payee not real id"
        end
    else
        return false, "Payor not real id"
    end
end

function create(acc, atm, pin)
    file = fs.open("saves/".. acc, "r")
    if file == nil then
        file = fs.open("saves/".. acc, "a")
        file.writeLine(0)
        file.writeLine(pin)
		file.close()
        -- Re-enable a previously removed ID while retaining its deletion time.
        local previous = loadLifecycle()[tostring(acc)]
        if previous then updateLifecycle(acc, true) end
        return true, acc
    else
        file.close()
        return false, "Already an account"
    end
end
