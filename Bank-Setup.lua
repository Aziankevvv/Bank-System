-- Casino Bank | CC:Tweaked | Offline-Installation
local files = {
    ["startup.lua"] = [====[
-- Casino Bank | CC:Tweaked
local config = {
    drive = "bottom",
    modem = "top",
    idleSeconds = 300,
    enableLogging = true,
    monitorScale = 0.5,
    expenseAccount = false,
    -- Optional: only accept these ATM and game computer IDs, e.g. {[12]=true,[14]=true}
    trustedComputers = nil,
    -- Only listed terminals can issue funded cards. They cannot use the ATM API.
    playerComputers = nil,
    allowATMCreation = true, -- Set false to disable account creation through legacy ATMs.
}

assert(os.loadAPI("/bankAPI.lua"), "Missing bankAPI.lua")
bankAPI.init()

-- Only preselected fields are logged. Never serialize requests, PINs or passwords.
local function log(entry)
    if not config.enableLogging then return true end
    return pcall(function()
        entry.date = os.date("%Y-%m-%d %H:%M:%S")
        local line = textutils.serializeJSON(entry)
        if fs.exists("/log") and fs.getSize("/log") > 64000 then
            if fs.exists("/log.old") then fs.delete("/log.old") end
            fs.move("/log", "/log.old")
        end
        local f = assert(fs.open("/log", "a"))
        local ok = pcall(f.writeLine, line)
        f.close()
        assert(ok)
    end)
end

local function validNumber(n)
    return type(n) == "number" and n >= 0 and n < math.huge
end

local function recordAtm(sender, amount, ratio, name)
    amount, ratio = tonumber(amount), tonumber(ratio)
    if not validNumber(amount) or not validNumber(ratio) or type(name) ~= "string"
        or #name > 100 or name == "" or name:find("%c") then return false end
    local f = fs.open("/atms/"..sender, "w")
    if not f then return false end
    f.writeLine(tostring(amount))
    f.writeLine(tostring(ratio))
    f.writeLine(name)
    f.close()
    return true
end

local function inventory()
    local total, coins = 0, {}
    for _, id in ipairs(fs.list("/atms")) do
        if id:match("^%d+$") and not fs.isDir("/atms/"..id) then
            local f = fs.open("/atms/"..id, "r")
            if f then
                local count, ratio, name = tonumber(f.readLine()), tonumber(f.readLine()), f.readLine()
                f.close()
                if validNumber(count) and validNumber(ratio) and name then
                    total = total + count * ratio
                    coins[name] = (coins[name] or 0) + count
                end
            end
        end
    end
    return total, coins
end

-- The optional public monitor only displays aggregate statistics.
local function showTotals(total, count, stored, coins)
    local m = peripheral.find("monitor")
    if not m then return end
    m.setTextScale(config.monitorScale)
    local w, h = m.getSize()
    local function row(y, text, col, bg)
        if y > h then return end
        m.setBackgroundColor(bg or colors.black)
        m.setTextColor(col or colors.white)
        m.setCursorPos(1, y)
        m.write((text..(" "):rep(w)):sub(1, w))
    end
    m.setBackgroundColor(colors.black)
    m.clear()
    row(1, " CASINO BANK", colors.black, colors.lime)
    row(2, (" Reserve  $%.2f"):format(stored), colors.lightBlue)
    row(3, (" Cards    $%.2f"):format(total))
    row(4, (config.expenseAccount and " Profit   $%.2f" or " Net      $%.2f"):format(stored-total),
        stored >= total and colors.lime or colors.red)
    row(6, " INVENTORY  /  "..count.." CARDS", colors.white, colors.gray)
    local y = 7
    for name, quantity in pairs(coins) do
        row(y, " "..quantity.." x "..name)
        y = y + 1
    end
end

local function refreshMonitor()
    if not peripheral.find("monitor") then return end
    local cards, total = bankAPI.listAccounts()
    showTotals(total, #cards, inventory())
end

local function broadcastAccountChanges()
    bankAPI.broadcastAccounts(bankAPI.getLifecycle())
end

-- Explicit protocol whitelist. Claims such as atm="server" never grant admin rights.
local coinIndex = {bal = 5, cre = 5, dep = 6, wit = 6, tra = 7}
local function dispatch(msg)
    local op = msg[1]
    if op == "bal" then return bankAPI.balance(msg[2], msg[3], msg[4]) end
    if op == "dep" then return bankAPI.deposit(msg[2], msg[3], msg[4], msg[5]) end
    if op == "wit" then return bankAPI.withdraw(msg[2], msg[3], msg[4], msg[5]) end
    if op == "tra" then return bankAPI.transfer(msg[2], msg[3], msg[4], msg[5], msg[6]) end
    if op == "cre" and config.allowATMCreation then return bankAPI.create(msg[2], msg[3], msg[4]) end
    return false, "Admin only"
end

local function serveBank(sender, msg)
    if type(msg) ~= "table" or not coinIndex[msg[1]] or not validNumber(sender) or sender % 1 ~= 0 then return end
    if config.playerComputers and config.playerComputers[sender] then return end
    if config.trustedComputers and not config.trustedComputers[sender] then return end
    local op, i = msg[1], coinIndex[msg[1]]
    local ok, success, result = pcall(dispatch, msg)
    if not ok then success, result = false, "Storage error" end
    rednet.send(sender, {op.."R", success, result}, "banking")
    local entry = {type = op, atmId = sender, result = success, response = result,
        account = tonumber(msg[2]), deltaCal = false}
    if op == "tra" then entry.account2 = tonumber(msg[3]) end
    if i > 5 then entry.amount = tonumber(msg[i - 3]) end
    if recordAtm(sender, msg[i], msg[i + 1], msg[i + 2]) then
        local stored, coins = inventory()
        local cards, total = bankAPI.listAccounts()
        entry.deltaCal, entry.delta, entry.profit = true, stored - total, config.expenseAccount
        pcall(showTotals, total, #cards, stored, coins)
    elseif success and op ~= "bal" then
        pcall(refreshMonitor)
    end
    log(entry)
    if success and op ~= "bal" then os.queueEvent("bank_changed") end
end

-- Player terminals never receive account files, PINs, admin permissions or
-- another player's balance. Each transfer consumes one server-side preview.
local playerProtocol = "casino_player_v1"
local sessions, retryAfter = {}, {}
local function servePlayer(sender, msg)
    if not validNumber(sender) or type(msg) ~= "table" or type(msg.request) ~= "string"
        or #msg.request > 64 then return end
    local allowed = config.playerComputers or config.trustedComputers
    local function reply(data)
        data.request = msg.request
        rednet.send(sender, data, playerProtocol)
    end
    if allowed and not allowed[sender] then return reply({error="Terminal not authorized"}) end
    if msg.action == "floppy" then
        if not config.playerComputers then return reply({error="Enable this terminal at the bank"}) end
        local ok, result = pcall(bankAPI.diskClaim, sender, msg)
        reply(ok and result or {error="Check bank storage"})
        if ok and result.status=="issued" then
            log({type="cre",account=result.card,atmId=sender,amount=result.balance,result=true})
            os.queueEvent("bank_changed")
            pcall(refreshMonitor)
        end
        return
    end
    local now = os.epoch("utc")
    local session = sessions[sender]
    if msg.action == "login" then
        sessions[sender] = nil
        if (retryAfter[sender] or 0) > now then return reply({error="Wait before trying again"}) end
        if not validNumber(msg.card) or type(msg.pin) ~= "string" or not msg.pin:match("^%d%d%d%d%d$") then
            return reply({error="Invalid card or PIN"})
        end
        session = {card=msg.card, pin=msg.pin, token=tostring(now).."-"..math.random(1000000000)}
    elseif not session or session.token ~= msg.token or session.expires <= now then
        return reply({error="Session expired", locked=true})
    elseif msg.action == "logout" then
        sessions[sender] = nil
        return
    elseif msg.action ~= "refresh" and msg.action ~= "review" and msg.action ~= "send" then
        return reply({error="Action unavailable"})
    end
    local valid, balance = bankAPI.balance(session.card, sender, session.pin)
    if not valid then
        sessions[sender], retryAfter[sender] = nil, now+2000
        return reply({error="Invalid card or PIN",locked=true})
    end
    balance = tonumber(balance)
    session.expires = now+90000
    sessions[sender] = session
    local result = {balance=balance, name=bankAPI.adminName(session.card)}
    if msg.action == "login" then
        result.token = session.token
    elseif msg.action == "review" then
        session.pending = nil
        local amount, target = msg.amount, msg.target
        if not validNumber(amount) or amount <= 0 or amount >= 1e12 or
            amount ~= math.floor(amount*100+0.5)/100 then return reply({error="Invalid amount"}) end
        if not validNumber(target) or not bankAPI.isAccount(target) then
            return reply({error="Recipient not found"})
        end
        if target == session.card then return reply({error="Choose another card"}) end
        if amount > balance then return reply({error="Insufficient funds",balance=balance}) end
        result.targetName = bankAPI.adminName(target)
        session.pending = {request=msg.request, balance=balance, amount=amount,
            target=target, name=result.targetName}
    elseif msg.action == "send" then
        local p = session.pending
        session.pending = nil
        if not p or msg.review ~= p.request or p.balance ~= balance or
            p.name ~= bankAPI.adminName(p.target) then
            return reply({error="Review the transfer again",balance=balance})
        end
        local ok, value = bankAPI.transfer(session.card, p.target, p.amount, sender, session.pin)
        if not ok then return reply({error="Transfer declined",balance=balance}) end
        result.balance = value
        log({type="tra",account=session.card,account2=p.target,amount=p.amount,
            atmId=sender,result=true,response=value})
        os.queueEvent("bank_changed")
        pcall(refreshMonitor)
    else
        session.pending = nil
    end
    reply(result)
end

local function connect()
    config.online = false
    if peripheral.getType(config.modem) == "modem" then
        local ok = pcall(rednet.open, config.modem)
        config.online = ok and rednet.isOpen(config.modem)
    end
end

-- Recreating an ID must never revive an old session or a transfer preview.
local function revokeCardSessions(id)
    for sender, session in pairs(sessions) do
        if session.card == id then sessions[sender] = nil
        elseif session.pending and session.pending.target == id then session.pending = nil end
    end
end

connect()
pcall(refreshMonitor)
local function audit(entry)
    entry.admin = true
    if entry.type=="delete" and entry.result then revokeCardSessions(entry.account) end
    local ok = log(entry)
    pcall(refreshMonitor)
    return ok
end

-- One foreground console. Network and animation events continue during text
-- input, authentication and confirmation. Ctrl+T locks instead of opening a shell.
local console = dofile("/control.lua")(config, audit)
local broadcast = os.startTimer(0.1)
while true do
    local event, a, b, c = os.pullEventRaw()
    if event == "rednet_message" and c == "banking" then
        local ok = pcall(serveBank, a, b)
        if not ok then console("bank_error") end
    elseif event == "rednet_message" and c == playerProtocol then
        if not pcall(servePlayer, a, b) then console("bank_error") end
    elseif event == "timer" and a == broadcast then
        local now = os.epoch("utc")
        for id, s in pairs(sessions) do if s.expires <= now then sessions[id] = nil end end
        for id, t in pairs(retryAfter) do if t <= now then retryAfter[id] = nil end end
        if config.online then pcall(broadcastAccountChanges) end
        broadcast = os.startTimer(3)
    else
        if event == "peripheral" or event == "peripheral_detach" or event == "monitor_resize" then
            connect()
            pcall(refreshMonitor)
        end
        if console(event, a, b, c) == "stop" then
            if config.online then rednet.close(config.modem) end
            if term.isColor() then
                for i = 0, 15 do term.setPaletteColor(2^i, term.nativePaletteColor(2^i)) end
            end
            term.setCursorBlink(false)
            term.setBackgroundColor(colors.black)
            term.setTextColor(colors.white)
            term.clear()
            term.setCursorPos(1, 1)
            print("Bank stopped. Run reboot to restart.")
            return
        end
    end
end
]====],
    ["control.lua"] = [====[
-- Local admin console. Rednet packets never enter this state machine.
local draw = dofile("/bankUI.lua")
local sha256 = dofile("/sha256.lua")
local adminFile = "/bank_admin"
local rounds = 10000
local function now() return os.epoch("utc") end

local function verify(password, setup, progress)
    local salt, saved
    if setup then
        salt = ("%d-%.0f-%d-%d"):format(os.getComputerID(), now(), math.random(1000000000), math.random(1000000000))
    else
        local f = assert(fs.open(adminFile, "r"))
        salt, saved = f.readLine(), f.readLine()
        f.close()
        assert(salt and saved and #saved == 64, "Admin file damaged")
    end
    local hash = sha256.pbkdf2(password, salt, rounds, progress)
    local hex = hash:gsub(".", function(c) return string.format("%02x", c:byte()) end)
    if not setup then return hex == saved end
    assert(not fs.exists(adminFile))
    local f = assert(fs.open(adminFile..".new", "w"))
    f.writeLine(salt)
    f.writeLine(hex)
    f.close()
    fs.move(adminFile..".new", adminFile)
    return true
end

-- Project older logs onto an explicit set of display fields. Legacy logs
-- may contain PINs, so never display a raw line, even when decoding fails.
local function history()
    local entries = {}
    for _, path in ipairs({"/log.old", "/log"}) do
        if fs.exists(path) then
            local file = fs.open(path, "r")
            if file then
                while true do
                    local line = file.readLine()
                    if not line then break end
                    local ok, e = pcall(textutils.unserializeJSON, line)
                    if ok and type(e) == "table" and type(e.type) == "string" then
                        local id = tostring(e.account)
                        local amount = tonumber(e.amount)
                        entries[#entries+1] = {
                            id = id:match("^%d+$") and id:sub(1,10) or "?",
                            time = tostring(e.date):match("%d%d:%d%d") or "--:--",
                            type = e.type, result = e.result == true, admin = e.admin == true,
                            amount = amount and amount >= 0 and amount < 1e12 and amount or nil,
                        }
                    end
                end
                file.close()
            end
        end
    end
    local newest = {}
    for i = #entries, 1, -1 do newest[#newest+1] = entries[i] end
    return newest
end

local messages = {
    ["Account not found"]="Account not found",
    ["Invalid account data"]="Check the account file",
    ["Already an account"]="Account already exists",
    ["Invalid PIN"]="PIN must be 5 digits",
    ["Invalid amount"]="Check the amount",
    ["Invalid card ID"]="Invalid card ID",
    ["Invalid name"]="Enter a name with 1 to 32 characters",
    ["Balance to low"]="Insufficient funds",
    ["Balance limit"]="Balance limit exceeded",
    ["Same account"]="Select another recipient",
    ["Balance changed"]="Balance changed. Review it again.",
}

return function(config, audit)
    local drive = config.drive
    local s, buttons, checking, blockedUntil = {}, {}, nil, 0
    local timer = os.startTimer(0.13)
    local function notice(text, problem)
        s.message, s.problem, s.untilTime = text, problem, now() + 4000
    end
    local function fail(key)
        notice(messages[key] or key, true)
    end
    local function page(name, input)
        s.page, s.input, s.entered = name, input or "", s.tick
        s.focus, s.message, s.first, s.flash = nil, nil, nil, nil
    end
    local function lock()
        checking = nil
        s = {setup = not fs.exists(adminFile), unlocked = false, tick = 0, last = now()}
        page("login")
    end
    local function diskID()
        if peripheral.getType(drive) ~= "drive" then return nil end
        return disk.getID(drive)
    end
    local function updateDrive()
        s.driveName = drive
        s.drive = peripheral.getType(drive) == "drive"
        s.disk = diskID()
        s.diskName = s.disk and (bankAPI.adminName(s.disk) or disk.getLabel(drive)) or nil
    end
    local function diskName(id)
        if not id or diskID() ~= id then return nil end
        local label = disk.getLabel(drive)
        if label and not label:find("%c") and #label <= 32 then
            return label:match("^%s*(%S.-)%s*$")
        end
    end
    local function syncLabel(id, name)
        if diskID() ~= id then return false end
        if disk.getLabel(drive) == name then return true end
        local ok = pcall(disk.setLabel, drive, name)
        return ok and diskID() == id and disk.getLabel(drive) == name
    end
    local function paginate()
        local _, h = term.getSize()
        s.perPage = math.max(1, h - 9)
        local count = s.page == "list" and #s.filtered or #s.log
        s.pages = math.max(1, math.ceil(count / s.perPage))
        s.pageNo = math.min(s.pages, math.max(1, s.pageNo))
    end
    local function filter()
        s.filtered = {}
        local query = s.input:lower()
        for _, item in ipairs(s.cards) do
            if tostring(item.id):find(query, 1, true) or
                (item.name and item.name:lower():find(query, 1, true)) then
                s.filtered[#s.filtered+1] = item
            end
        end
        if s.byMoney then
            table.sort(s.filtered, function(a,b)
                if a.balance == b.balance then return a.id < b.id end
                return a.balance > b.balance
            end)
        end
        paginate()
    end
    local function refresh()
        s.cards, s.total, s.skipped = bankAPI.listAccounts()
        if s.page == "list" then filter() end
    end
    local function home()
        s.id, s.physical, s.amount, s.target, s.balance = nil, false, nil, nil, nil
        s.name, s.renameList, s.renameOrigin = nil, nil, nil
        s.query, s.pageNo, s.log, s.filtered = "", 1, nil, nil
        page("home")
        updateDrive()
        refresh()
    end
    local function openList()
        s.physical, s.id, s.name = false, nil, nil
        page("list", s.query)
        refresh()
    end
    local function detail(input)
        local balance, reason = bankAPI.adminBalance(s.id)
        if not balance then
            if s.physical then home() else openList() end
            fail(reason)
            return
        end
        s.balance, s.amount, s.target = balance, nil, nil
        s.name = bankAPI.adminName(s.id)
        page("detail", input)
    end
    local function scan(create)
        updateDrive()
        if not s.disk then
            s.create = create
            page("wait")
            if s.drive and disk.isPresent(drive) then
                fail("Insert a floppy disk")
            end
            return
        end
        s.id, s.physical = s.disk, true
        local balance, reason = bankAPI.adminBalance(s.id)
        local stored, canImport = bankAPI.adminName(s.id)
        local label = canImport and diskName(s.id) or nil
        if balance then
            if label then bankAPI.adminRename(s.id, label) end
            detail()
            if stored and not syncLabel(s.id, stored) then
                fail("Could not set the disk label")
            elseif create then notice("Account already exists") end
        elseif reason == "Account not found" then
            s.name = label
            page("cre")
        else
            home()
            fail(reason)
        end
    end
    local function checkCard()
        if not s.physical or diskID() == s.id then return true end
        home()
        fail("Card changed. Action canceled.")
        return false
    end
    local function back()
        if s.page == "login" then
            if not checking then page("login") end
        elseif s.page == "detail" and not s.physical then
            openList()
        elseif s.page == "confirm" or s.page == "tra" then
            detail(s.original)
        elseif s.page == "rename" and s.renameOrigin == "list" then
            openList()
        elseif s.page == "pin" or s.page == "delete" or (s.page == "rename" and s.renameOrigin == "detail") then
            detail()
        else
            home()
        end
    end

    local function authenticate()
        if now() < blockedUntil then fail("Please wait and try again") return end
        local password = s.input
        if s.setup and not s.first then
            if #password < 8 or not password:find("%S") then fail("Use at least 8 characters") return end
            s.first, s.input, s.message = password, "", nil
            return
        end
        if s.setup and password ~= s.first then
            page("login")
            fail("Passwords do not match")
            return
        end
        s.input, s.first, s.progress, s.message = "", nil, 0, nil
        checking = coroutine.create(function()
            return verify(password, s.setup, function(i)
                if i % 100 == 0 then coroutine.yield(i / rounds) end
            end)
        end)
        os.queueEvent("bank_auth")
    end
    local function stepAuth()
        local ok, result = coroutine.resume(checking)
        if not ok then
            lock()
            fail("Check the admin file")
        elseif coroutine.status(checking) ~= "dead" then
            s.progress = result
            os.queueEvent("bank_auth")
        else
            checking, s.progress = nil, nil
            if result then
                s.unlocked, s.setup, s.last = true, false, now()
                home()
                if s.disk then scan(false) end
            else
                blockedUntil = now() + 2000
                fail("Incorrect password")
            end
        end
    end

    local function record(kind, label)
        local ok = audit({type = kind, account = s.id, account2 = s.target,
            amount = s.amount, before = s.balance, result = true})
        if kind == "delete" then
            if s.physical then home() else openList() end
        elseif kind == "rename" and s.renameOrigin == "home" then
            home()
        else
            detail()
        end
        if ok then notice(label) else fail("Saved. Activity log unavailable.") end
    end
    local function savePin()
        if not s.input:match("^%d%d%d%d%d$") then fail("Invalid PIN") return end
        if not s.first then
            s.first, s.input, s.message = s.input, "", nil
        elseif s.first ~= s.input then
            page(s.page)
            fail("PINs do not match")
        else
            local ok, reason
            if s.page == "cre" then
                ok, reason = bankAPI.create(s.id, "server", s.input, s.name)
            else
                ok, reason = bankAPI.adminSetPin(s.id, s.input)
            end
            s.first, s.input = nil, ""
            if ok then
                record(s.page, s.page == "cre" and "Account created" or "PIN updated")
            else
                if reason == "Already an account" then detail() end
                fail(reason)
            end
        end
    end
    local function amount()
        local n = tonumber(s.input)
        if n and n > 0 and n < 1e12 then return n end
    end
    local function prepare(action)
        local n = amount()
        if not n then fail("Enter an amount greater than zero") return end
        if action ~= "dep" and n > s.balance then fail("Balance to low") return end
        if action == "dep" and s.balance + n >= 1e12 then fail("Balance limit") return end
        s.original, s.expected, s.action, s.amount = s.input, s.balance, action, n
        page(action == "tra" and "tra" or "confirm")
    end
    local function beginRename(origin)
        s.renameOrigin = origin
        if origin == "home" then
            if not s.disk then
                s.renameList = true
                openList()
                return
            end
            if diskID() ~= s.disk then home() fail("Reinsert the card") return end
            s.id, s.physical = s.disk, true
            s.balance = bankAPI.adminBalance(s.id)
            s.name = bankAPI.adminName(s.id) or diskName(s.id)
        end
        page("rename")
    end
    local function rename()
        local name = s.input:match("^%s*(%S.-)%s*$")
        if not name then fail("Invalid name") return end
        -- An unissued floppy can still be labelled before creating its account.
        if s.balance == nil then
            if syncLabel(s.id, name) then record("rename", "Card renamed")
            else fail("Could not rename the card") end
            return
        end
        local ok, err = bankAPI.adminRename(s.id, name)
        if not ok then fail(err) return end
        local present = diskID() == s.id
        local synced = present and syncLabel(s.id, name)
        s.renameList = false
        if not tostring(s.id):find(s.query, 1, true) and not name:lower():find(s.query:lower(), 1, true) then
            s.query, s.pageNo = "", 1
        end
        record("rename", synced and "Card renamed" or "Name saved. Insert the card to sync.")
        if present and not synced then fail("Name saved. Check the disk.") end
    end
    local function submit()
        if s.page == "login" then
            authenticate()
        elseif s.page == "cre" or s.page == "pin" then
            savePin()
        elseif s.page == "tra" then
            local id = tonumber(s.input)
            if id == s.id then fail("Same account") return end
            local ok, err = bankAPI.isAccount(id)
            if not ok then fail(err) return end
            s.target = id
            s.targetName = bankAPI.adminName(id)
            page("confirm")
        elseif s.page == "confirm" then
            local ok, res = bankAPI.adminBook(s.id, s.expected, s.action, s.amount, s.target)
            if ok then
                record(s.action, "Transaction complete")
            else
                detail(s.original)
                fail(res)
            end
        elseif s.page == "delete" then
            if s.input ~= "DELETE" then fail("Type DELETE to confirm") return end
            local ok, res, owner = bankAPI.removeAccount(s.id, s.balance)
            if ok then
                record("delete", owner and "Deleted. New disk available." or "Account deleted")
            else detail() fail(res) end
        elseif s.page == "rename" then
            rename()
        end
    end

    local function activate(id)
        s.flash, s.flashUntil = id, s.tick + 2
        if id == "lock" then lock() return end
        if id == "back" or id == "cancel" or id == "backWait" then back() return end
        if not checkCard() then return end
        if id == "submit" then submit() return end
        if not s.unlocked then return end
        if id == "scan" or id == "create" then
            scan(id == "create")
        elseif id == "list" then
            openList()
        elseif id == "log" then
            page("log")
            s.log, s.pageNo = history(), 1
            paginate()
        elseif id == "stop" and s.page == "maintenance" then
            s.stop = true
        elseif id == "eject" then
            if diskID() == s.disk then disk.eject(drive) end
            home()
        elseif id == "rename" then
            beginRename(s.page)
        elseif id == "sort" then
            s.byMoney, s.pageNo = not s.byMoney, 1
            filter()
        elseif id == "next" or id == "prev" then
            s.pageNo = s.pageNo + (id == "next" and 1 or -1)
            paginate()
        elseif id:match("^id%d+$") then
            s.query, s.id, s.physical = s.input, tonumber(id:sub(3)), false
            detail()
            if s.renameList and s.page == "detail" then beginRename("list") end
        elseif id == "pin" or id == "delete" then
            if id=="delete" then s.diskOwner,s.starter=bankAPI.adminDiskOwner(s.id) end
            page(id)
        elseif id == "dep" or id == "wit" or id == "tra" then
            prepare(id)
        elseif id == "clear" then
            s.input, s.message = "", nil
        elseif id:match("^add%d$") then
            local i = tonumber(id:sub(4))
            local n = i == 5 and s.balance or (amount() or 0) + ({10,50,100,500})[i]
            if n >= 1e12 then fail("Balance limit") return end
            s.input, s.message = string.format("%.2f",n), nil
        end
    end

    local function edit(text)
        if s.page == "login" then
            if #text > 64 or text:find("%c") then fail("Use up to 64 characters") return end
        elseif s.page == "detail" then
            text = text:gsub(",", ".")
            local whole = text:match("^(%d*)%.?%d?%d?$")
            if not whole or #whole > 12 then fail("Use up to two decimal places") return end
        elseif s.page == "cre" or s.page == "pin" then
            if #text > 5 or text:find("%D") then fail("Invalid PIN") return end
        elseif s.page == "tra" then
            if #text > 10 or text:find("%D") then fail("Invalid card ID") return end
        elseif s.page == "rename" or s.page == "list" then
            if #text > 32 or text:find("%c") then fail("Use up to 32 characters") return end
        elseif s.page == "delete" then
            if #text > 6 then return end
        else
            return
        end
        s.input, s.focus, s.message = text, nil, nil
        if s.page == "list" then s.pageNo = 1 filter() end
    end

    local function defaultAction()
        if s.page == "home" then return "scan" end
        if s.page == "detail" then return "dep" end
        if s.page == "list" then
            local item = s.filtered[(s.pageNo-1)*s.perPage+1]
            if s.input ~= "" then
                for _, card in ipairs(s.filtered) do
                    if tostring(card.id) == s.input then return "id"..card.id end
                end
            end
            return item and "id"..item.id or "sort"
        end
        if s.page == "log" or s.page == "wait" or s.page == "maintenance" then return "back" end
        return "submit"
    end

    local function navigate(key)
        local current, index
        for i, b in ipairs(buttons) do
            if b.id == s.focus then current, index = b, i break end
        end
        if not current then s.focus = defaultAction() return end
        if key == keys.tab then s.focus = buttons[index % #buttons + 1].id return end
        local best = math.huge
        for _, b in ipairs(buttons) do
            local dx = (b.x + b.w/2) - (current.x + current.w/2)
            local dy = (b.y + b.h/2) - (current.y + current.h/2)
            local horizontal = key == keys.left or key == keys.right
            local forward = horizontal and dx or dy
            if key == keys.left or key == keys.up then forward = -forward end
            local cost = forward + math.abs(horizontal and dy*12 or dx/4)
            if forward > 0 and cost < best then s.focus, best = b.id, cost end
        end
    end

    local function input(event, a, b, c)
        s.last = now()
        if event == "mouse_click" and a == 1 then
            s.focus = nil
            for _, item in ipairs(buttons) do
                if b >= item.x and b < item.x+item.w and c >= item.y and c < item.y+item.h then
                    activate(item.id)
                    return
                end
            end
        elseif event == "mouse_scroll" and (s.page == "list" or s.page == "log") then
            s.focus = nil
            activate(a == 1 and "next" or "prev")
        elseif event == "char" or event == "paste" then
            edit(s.input..a)
        elseif event == "key" then
            if a == keys.backspace then
                edit(s.input:sub(1, -2))
            elseif a == keys.enter or a == keys.numPadEnter then
                if not b then activate(s.focus or defaultAction()) end
            elseif a == keys.escape then
                back()
            elseif a == keys.f8 and s.unlocked and s.page == "home" then
                page("maintenance")
            elseif a == keys.tab or a == keys.left or a == keys.right or a == keys.up or a == keys.down then
                navigate(a)
            elseif (s.page == "list" or s.page == "log") and (a == keys.pageUp or a == keys.pageDown) then
                s.focus = nil
                activate(a == keys.pageUp and "prev" or "next")
            end
        end
    end

    local function handle(event, a, b, c)
        if event == "terminate" or (event == "key" and a == keys.f12) then
            lock()
        elseif (s.unlocked or s.first or s.input ~= "") and now()-s.last >= config.idleSeconds*1000 then
            lock()
            notice("Locked due to inactivity")
        elseif event == "timer" and a == timer then
            s.tick = s.tick + 1
            local expired = s.message and now() >= s.untilTime
            if expired then s.message = nil end
            if s.tick % 8 == 0 and s.physical then checkCard() end
            local static = s.page == "list" or s.page == "log" or s.page == "confirm" or s.page == "maintenance"
            if static and s.tick - s.entered > 4 and not expired and
                (not s.flash or s.tick > s.flashUntil) then return false end
        elseif event == "bank_auth" and checking then
            stepAuth()
            if s.progress and math.floor(s.progress * 100 + 0.5) % 5 ~= 0 then return false end
        elseif event == "term_resize" then
            if s.page == "list" or s.page == "log" then paginate() end
        elseif event == "bank_error" and s.unlocked then
            fail("Check bank data or free space")
        elseif event == "bank_changed" and s.unlocked then
            if s.page == "home" or s.page == "list" then
                refresh()
            elseif s.page == "detail" then
                detail(s.input)
            elseif s.page == "cre" and bankAPI.isAccount(s.id) then
                detail()
                notice("Account already exists")
            end
        elseif s.unlocked and (event == "disk" or event == "disk_eject"
                or event == "peripheral" or event == "peripheral_detach") and a == drive then
            updateDrive()
            if s.physical and (event == "disk_eject" or event == "peripheral_detach" or s.disk ~= s.id) then
                home()
                if event == "disk" then fail("Card changed. Action canceled.") end
            elseif event == "disk" and (s.page == "home" or s.page == "wait") then
                scan(s.page == "wait" and s.create)
            elseif event == "disk" and s.page == "detail" and not s.physical
                and s.disk == s.id and s.name then
                if syncLabel(s.id, s.name) then notice("Disk label updated")
                else fail("Check the disk") end
            end
        elseif not checking and (event == "mouse_click" or event == "mouse_scroll"
                or event == "char" or event == "paste" or event == "key") then
            if #buttons == 0 then return false end
            input(event, a, b, c)
        else
            return false
        end
        return true
    end

    lock()
    buttons = draw(s)
    return function(event, a, b, c)
        local ok, redraw = pcall(handle, event, a, b, c)
        -- Reschedule even if a disk operation fails or the session times out.
        if event == "timer" and a == timer then timer = os.startTimer(0.13) end
        if not ok then
            lock()
            fail("Check bank data and the drive")
        elseif not redraw then
            return
        end
        if s.stop then return "stop" end
        s.online = config.online
        buttons = draw(s)
    end
end
]====],
    ["bankAPI.lua"] = [====[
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
]====],
    ["bankUI.lua"] = [====[
-- Casino Bank | terminal layout. One character per cell, CC's Latin-1 glyphs.
-- Draw into rows and only blit changed rows, including during animations.
local ink, base, surface, raised = "f", "7", "b", "9"
local white, dim, mint, aqua, violet = "0", "8", "5", "3", "2"
local rose, amber, teal, deep, plum, wine = "6", "4", "d", "c", "a", "e"
local palette = {
    0xf1f6ff, 0xf5a762, 0xc3acf9, 0x85e2ff,
    0xffcb70, 0x65efc3, 0xff9198, 0x101725,
    0xa2b4cf, 0x293953, 0x433567, 0x1b2840,
    0x21564f, 0x40ceb6, 0x582e42, 0x08121e,
}
if term.isColor() then
    for i, rgb in ipairs(palette) do term.setPaletteColor(2^(i - 1), rgb) end
end

local W, H, L, R, width, half
local rows, previous, buttons, focus, flash, cursor = {}, {}
local function put(x, y, text, fg, bg)
    if y < 1 or y > H or x > W or x < 1 then return end
    local row = rows[y]
    local str = tostring(text):sub(1, W - x + 1)
    local after = x + #str
    row[1] = row[1]:sub(1, x - 1)..str..row[1]:sub(after)
    row[2] = row[2]:sub(1, x - 1)..(fg or white):rep(#str)..row[2]:sub(after)
    if bg then row[3] = row[3]:sub(1, x - 1)..bg:rep(#str)..row[3]:sub(after) end
end

local function fill(x, y, w, h, bg)
    for i = 0, h - 1 do put(x, y + i, (" "):rep(w), white, bg) end
end

local function center(x, y, w, text, fg)
    text = text:sub(1, w)
    put(x + math.floor((w - #text) / 2), y, text, fg)
end

local function right(x, y, text, fg)
    put(x - #text + 1, y, text, fg)
end

local function money(v)
    local integer, decimals = string.format("%.2f", math.abs(v)):match("^(%d+)%.(%d+)$")
    integer = integer:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
    return (v < 0 and "-$" or "$")..integer.."."..decimals
end

local function region(action, x, y, w, h)
    buttons[#buttons+1] = {id=action, x=x, y=y, w=w, h=h}
    return focus == action
end

local function button(id, x, y, w, h, label, bg, fg)
    local active = region(id, x, y, w, h)
    local pressed = id == flash
    fill(x, y, w, h, pressed and mint or active and white or bg or surface)
    center(x, y + math.floor(h / 2), w, label, (active or pressed) and ink or fg or white)
    if active and #label + 2 <= w then put(x, y + math.floor(h / 2), ">", ink) end
end

local function pair(y, h, a, b)
    button(a[1], L, y, half, h, a[2], a[3], a[4])
    button(b[1], L + half + 1, y, width-half-1, h, b[2], b[3], b[4])
end

local function field(x, y, w, text, placeholder, mask)
    fill(x, y, w, 1, raised)
    put(x, y, "\149", mint)
    local t = mask and ("*"):rep(#text) or text
    if #t > w - 4 then t = t:sub(-(w - 4)) end
    put(x+2, y, t == "" and placeholder:sub(1, w-3) or t, t == "" and dim or white)
    cursor = {x + 2 + #t, y}
end

-- A sweeping light travels across a folded ribbon on the right of each card.
local function ribbon(tick, y, h, size)
    local shine = math.floor(tick / 2) % (size + h + 18)
    for dy = 0, h - 1 do
        for dx = 0, size - 1 do
            local d = dx - math.abs(dy - math.floor(h/2)) * 2
            local color = d >= 10 and deep or d >= 6 and teal or d >= 4 and deep or d >= 0 and teal
            if color then
                if dx + dy == shine then color = color == deep and teal or mint end
                put(R - size + 1 + dx, y + dy, " ", white, color)
            end
        end
    end
end

local function fit(text, room)
    if room <= 3 then return text:sub(1, math.max(0, room)) end
    if #text <= room then return text end
    return text:sub(1, room-3).."..."
end

local function card(s, label, value, caption, name)
    fill(L, 3, width, 5, mint)
    ribbon(s.tick, 3, 5, 16)
    put(L+2, 4, label, ink)
    put(L+2, 6, value, ink)
    if name then put(L+2, 5, name, ink, mint) end
    if caption then
        local n = #caption
        local y = name and 4 or 5
        fill(R-n-2, y, n+2, 1, ink)
        put(R-n-1, y, caption, mint)
    end
end

local function header(s, title, back)
    fill(1, 1, W, 1, surface)
    if back then
        button("back", L, 1, 10, 1, "< "..back, raised, aqua)
        put(L+12, 1, title, white)
    else
        put(L, 1, " // ", ink, mint)
        put(L+5, 1, "CASINO BANK", white)
    end
    if s.player then
        if s.token and s.page ~= "playerAccount" then button("logout", R-9, 1, 10, 1, "Sign out", wine, rose)
        else right(R, 1, "PLAYER", aqua) end
    elseif s.unlocked then
        button("lock", R-8, 1, 9, 1, "Lock", raised, white)
        if not back then
            local status = s.online and "ONLINE" or "LOCAL"
            local id = "#"..os.getComputerID()
            if #id + #status + 29 <= width then status = id.."  "..status end
            right(R-11, 1, status, s.online and mint or amber)
        end
    else
        right(R, 1, "ADMIN", dim)
    end
end

local function footer(s, hint)
    local msg = s.message or hint or ""
    local fg = s.message and (s.problem and rose or mint) or dim
    if s.message then fill(L, H, width, 1, s.problem and wine or deep) end
    center(L, H, width, msg, fg)
end

local function login(s)
    header(s)
    card(s, "CASINO BANK   /   ADMIN", s.setup and "Set up admin access" or "Console locked")
    local prompt = s.setup and (s.first and "Confirm password" or "New password  /  at least 8 characters")
        or "Admin password"
    put(L+2, 9, prompt, dim)
    field(L+2, 10, width-4, s.input, "Enter password", true)
    if s.progress then
        local length = math.floor((width-4)*s.progress)
        fill(L+2, 13, width-4, 3, surface)
        fill(L+2, 13, length, 3, deep)
        center(L+2, 14, width-4, "Verifying  "..math.floor(s.progress*100).."%", mint)
        cursor = nil
    else
        local label = s.setup and (s.first and "Create login" or "Next") or "Unlock"
        button("submit", L+2, 13, width-4, 3, label.."  >", mint, ink)
    end
    footer(s, s.setup and "For this bank computer only" or "Press Enter to confirm")
end

local function home(s)
    header(s)
    card(s, "TOTAL BALANCE", money(s.total), #s.cards.." active")
    pair(9, 3, {"scan","Read card  >",deep,mint},{"create","+  Create account",plum,violet})
    pair(13, 3, {"list","Active ID cards",raised,white},{"log","Activity log",surface,aqua})
    local renameX = s.disk and R-20 or R-10
    button("rename", renameX, 17, 10, 1, "Rename", plum, violet)
    if s.disk then
        local name = s.diskName or "Unnamed"
        put(L, 17, fit("#"..s.disk.."  "..name, renameX-L-1), mint)
        button("eject", R-9, 17, 10, 1, "Eject", surface, amber)
    else
        put(L+1, 17, s.drive and "Insert a card to open it" or "No drive connected", s.drive and aqua or amber)
    end
    footer(s, s.skipped > 0 and (s.skipped.." unreadable account files") or "Arrow keys + Enter    /    F12 to lock")
end

local function waiting(s)
    header(s, s.create and "Create account" or "Read card", "Home")
    fill(L, 4, width, 10, surface)
    local x = math.floor((W-14)/2)
    local offset = math.floor(1.5 + 1.5 * math.sin(s.tick * 0.4))
    fill(x, 5+offset, 15, 4, mint)
    fill(x, 6+offset, 15, 1, deep)
    put(x+1, 7+offset, "ID", ink)
    fill(x-2, 10, 19, 1, ink)
    center(L, 12, width, s.drive and "Insert a card" or "Drive not found", white)
    button("backWait", L, 16, width, 1, "Cancel")
    footer(s, "Drive  /  "..s.driveName)
end

local function pager(s)
    local y = H-2
    if s.pageNo > 1 then button("prev", L, y, 10, 1, "< Back", raised, aqua) end
    if s.pageNo < s.pages then button("next", R-9, y, 10, 1, "Next >", raised, aqua) end
    center(L+10, y, width-20, s.pageNo.." / "..s.pages, dim)
end

local function list(s)
    header(s, s.renameList and "Rename" or "Active ID cards", "Home")
    field(L, 3, width-18, s.input, "Search ID or name", false)
    button("sort", R-16, 3, 17, 1, s.byMoney and "Balance  v" or "Card ID  ^", plum, violet)
    local nameX = L + 9
    for n = 1, s.perPage do
        local item = s.filtered[(s.pageNo-1)*s.perPage+n]
        if item then nameX = math.max(nameX, L+4+#tostring(item.id)) end
    end
    put(L+1, 5, "ID", dim)
    put(nameX, 5, "NAME", dim)
    right(R-3, 5, "BALANCE", dim)
    for n = 1, s.perPage do
        local item = s.filtered[(s.pageNo-1)*s.perPage+n]
        if not item then break end
        local y = 5+n
        local active = region("id"..item.id, L, y, width, 1)
        fill(L, y, width, 1, active and mint or n%2==1 and surface or base)
        put(L+1, y, "#"..item.id, active and ink or white)
        local amount = money(item.balance)
        put(nameX, y, fit(item.name or "Unnamed", R-3-#amount-nameX), active and ink or item.name and white or dim)
        right(R-3, y, amount, active and ink or mint)
        put(R-1, y, ">", active and ink or dim)
    end
    if #s.filtered == 0 then
        center(L, 9, width, s.input == "" and "No active cards" or "No matching cards", dim)
    end
    pager(s)
    footer(s, s.renameList and "Select a card to rename" or
        s.skipped > 0 and s.skipped.." unreadable account files" or "Select a card to edit")
end

local function detail(s)
    header(s, "Account", s.physical and "Home" or "List")
    card(s, "CARD  #"..s.id, money(s.balance), s.physical and "Drive" or "List", s.name or "Unnamed")
    if s.physical then
        button("eject", R-10, 7, 11, 1, "Eject", deep, white)
    end
    put(L, 9, "Amount", white)
    field(L+8, 9, width-14, s.input, "$0.00", false)
    button("clear", R-4, 9, 5, 1, "Clear", surface, rose)
    local quick = {"+10", "+50", "+100", "+500", "Max."}
    for i, label in ipairs(quick) do
        local x = math.floor((i-1)*(width+1)/5)
        local last = math.floor(i*(width+1)/5)
        button("add"..i, L+x, 11, last-x-1, 1, label, surface, aqua)
    end
    pair(13, 3, {"dep","+ Deposit",mint,ink},{"wit","- Withdraw",wine,rose})
    local compact = width < 43
    local actions = {{"tra","Transfer",aqua},
        {"pin",compact and "New PIN" or "Change PIN",violet}}
    actions[#actions+1] = {"rename","Rename",white}
    actions[#actions+1] = {"delete","Delete",rose}
    for i, item in ipairs(actions) do
        local x = math.floor((i-1)*(width+1)/#actions)
        local last = math.floor(i*(width+1)/#actions)
        button(item[1], L+x, 17, last-x-1, 1, item[2], surface, item[3])
    end
    footer(s, "Enter an amount and choose an action")
end

local verbs = {dep="Deposit", wit="Withdraw", tra="Transfer", cre="Create",
    pin="Change PIN", delete="Delete", bal="Balance", rename="Rename"}
local function form(s)
    local mode = s.page
    local isPin = mode == "pin" or mode == "cre"
    header(s, verbs[mode], "Back")
    local value = mode == "cre" and "New account" or s.balance and money(s.balance) or "No account"
    card(s, "CARD  #"..s.id, value, nil, s.name or "Unnamed")
    local labels = {
        pin = "New PIN  /  5 digits",
        cre = "Set PIN  /  5 digits",
        tra = "Recipient ID for "..money(s.amount or 0),
        delete = "Type DELETE to confirm",
        rename = "New card name  /  up to 32 characters",
    }
    put(L+1, 9, s.first and "Confirm PIN" or labels[mode], mode == "delete" and rose or dim)
    field(L+1, 10, width-2, s.input, isPin and "_ _ _ _ _" or "", isPin)
    if mode=="delete" and s.diskOwner then
        center(L,11,width,"New "..money(s.starter).." card for "..s.diskOwner,amber)
    end
    local label = (isPin and not s.first or mode == "tra") and "Next" or verbs[mode]
    if mode == "rename" then label = "Save" end
    pair(13, 3, {"cancel","Cancel"}, {"submit",label,mode=="delete" and rose or mint,ink})
    footer(s, mode == "delete" and "Deletes the account and all its funds!" or
        mode == "cre" and "Opening balance  $0.00" or
        mode == "rename" and s.balance and "Display name on the leaderboard" or "Press Enter to confirm")
end

local function confirm(s)
    header(s, s.player and "Review transfer" or "Review", "Back")
    local positive = s.action == "dep"
    local title = verbs[s.action].."  /  #"..s.id
    if s.target then title = "Transfer  #"..s.id.." > #"..s.target end
    fill(L, 3, width, 9, surface)
    put(L+2, 4, title, white)
    local name = s.name or "Unnamed"
    if s.target then
        local room = math.floor((width-7)/2)
        name = fit(name, room).." > "..fit(s.targetName or "Unnamed", room)
    end
    put(L+2, 5, name, aqua)
    put(L+2, 6, "Before", dim)
    right(R-2, 6, money(s.expected), white)
    put(L+2, 7, "Amount", dim)
    right(R-2, 7, (positive and "+ " or "- ")..money(s.amount), positive and mint or rose)
    fill(L, 9, width, 3, deep)
    put(L+2, 10, "After", mint)
    right(R-2, 10, money(s.expected + (positive and s.amount or -s.amount)), mint)
    pair(13, 3, {"cancel","Cancel"}, {"submit",s.player and "Send money" or "Confirm",positive and mint or rose,ink})
    footer(s, "Check the card ID and amount")
end

local function playerIdle(s)
    header(s)
    card(s, "PLAYER BANKING", s.visitor and "Welcome, "..s.visitor.name.."!" or "Welcome")
    center(L, 9, width, s.drive and "Insert your ID card" or "Connect a disk drive", white)
    center(L, 10, width, s.eligible and s.starter and ("New card  /  "..money(s.starter).." included")
        or "Check your balance or send money", dim)
    if s.eligible and not s.claim and s.online then
        button("getDisk",L,12,width,3,"Get Floppy Disk",mint,ink)
    else
        fill(L,12,width,3,surface)
        local label = s.claim and "Please wait..." or s.resume and "Finish setup"
            or s.eligible==false and "Disk already issued" or "Get Floppy Disk"
        center(L,13,width,label,dim)
    end
    center(L,16,width,fit(s.diskHint or "",width),s.eligible and aqua or amber)
    local status = "CASINO BANK   /   SELF SERVICE"
    if s.hardware then
        local target = " / Drive "..fit(s.hardware.drive or "missing",15)
        status = "Chest "..fit(s.hardware.chest or "missing",width-6-#target)..target
    end
    footer(s, s.online and status or "Modem offline")
end

local function playerIssued(s)
    header(s)
    card(s, "FLOPPY DISK ISSUED", money(s.balance).."  /  #"..s.id, nil, s.visitor.name)
    center(L,8,width,s.ejected and "Collect your floppy disk" or
        s.ejected==nil and "Ejecting your disk..." or "Check the drive for your card",aqua)
    fill(L,9,width,5,surface)
    center(L,10,width,"Don't lose your floppy disk!",amber)
    center(L,11,width,"If you lose it, ask the Casino Owner",white)
    center(L,12,width,"for a replacement card.",white)
    button("done",L,15,width,2,"Done",mint,ink)
    footer(s,"Reinsert the disk and sign in with PIN")
end

local function playerAccount(s)
    header(s)
    card(s, "CARD  #"..s.id, money(s.balance), "Balance", s.name or "Unnamed")
    button("transfer", L, 9, width, 3, "Transfer money  >", mint, ink)
    pair(13, 3, {"refresh","Refresh balance",surface,aqua},{"logout","Sign out",wine,rose})
    footer(s, "Auto sign-out after 60 seconds idle")
end

local function playerInput(s)
    local setup = s.page == "playerSetup"
    local pin = s.page == "playerPin" or setup
    local amount = s.page == "playerAmount"
    header(s)
    if setup then
        card(s,"NEW CARD  #"..s.id,s.first and "Confirm your PIN" or "Choose a 5-digit PIN",
            money(s.starter),s.visitor.name)
    else
        card(s, "CARD  #"..s.id, pin and "Enter your 5-digit PIN" or money(s.balance),
            nil, not pin and (s.name or "Unnamed") or nil)
    end
    local prompt = pin and "PIN" or amount and "Amount" or "To ID"
    put(L, 8, prompt, white)
    field(L+8, 8, width-8, s.input, pin and "_ _ _ _ _" or amount and "$0.00" or "Recipient card ID", pin)
    local labels = {"1","2","3","4","5","6","7","8","9",amount and "." or "Clear","0","< Del"}
    for i, label in ipairs(labels) do
        local col = (i-1)%3
        local x = math.floor(col*(width+1)/3)
        local w = math.floor((col+1)*(width+1)/3)-x-1
        button(label, L+x, 10+math.floor((i-1)/3), w, 1, label, i%2==0 and raised or surface, aqua)
    end
    local action = setup and (s.first and "Activate & eject" or "Next")
        or pin and "Sign in" or amount and "Review" or "Next"
    pair(15, 3, {"cancel",setup and "Pause & eject" or pin and "Cancel" or "Back"}, {"submit",action,mint,ink})
    footer(s, setup and "Leave the disk in until setup finishes"
        or pin and "Collect your disk and enter your PIN"
        or amount and "Sending to card #"..s.target or "Enter the recipient's card ID")
end

local function playerWait(s)
    header(s)
    local text = s.setup and (s.claim and s.claim.op=="activate" and "Activating your card" or "Preparing your card")
        or "Waiting for the bank"
    center(L, 8, width, text..("."):rep(1+s.tick%3), mint)
    footer(s, s.setup and "Keep your card in the drive" or "Your PIN stays hidden")
end

local function logView(s)
    header(s, "Activity log", "Home")
    put(L, 3, "TIME   ACTION     ID", dim)
    right(R, 3, "AMOUNT", dim)
    for n = 1, s.perPage do
        local e = s.log[(s.pageNo-1)*s.perPage+n]
        if not e then break end
        local y = 4+n
        fill(L, y, width, 1, n%2==1 and surface or base)
        local fg = not e.result and rose or e.admin and mint or white
        put(L, y, e.time, dim)
        put(L+6, y, e.admin and "*" or " ", fg)
        put(L+7, y, (verbs[e.type] or "-"):sub(1,10), fg)
        put(L+18, y, "#"..e.id, fg)
        local suffix = e.result and e.amount and money(e.amount) or e.result and "OK" or "Failed"
        if #suffix > width - 20 - #e.id then suffix = "..."..suffix:sub(-(width-23-#e.id)) end
        right(R, y, suffix, fg)
    end
    if #s.log == 0 then center(L, 9, width, "No entries", dim) end
    pager(s)
    footer(s, "* Admin    /    Newest first")
end

local function maintenance(s)
    header(s, "Maintenance", "Home")
    center(L, 3, width, "Bank ID  #"..os.getComputerID(), aqua)
    fill(L, 4, width, 7, surface)
    center(L, 5, width, "Stop the bank service?", amber)
    center(L, 7, width, "ATMs will go offline.", white)
    center(L, 9, width, "The CraftOS shell will open.", white)
    pair(13, 3, {"cancel","Cancel"}, {"stop","Open CraftOS",wine,rose})
    footer(s, "Run reboot to restart the bank")
end

local screens = {login=login, home=home, wait=waiting, list=list, detail=detail,
    playerIdle=playerIdle, playerIssued=playerIssued, playerAccount=playerAccount, playerPin=playerInput,
    playerSetup=playerInput, playerTarget=playerInput, playerAmount=playerInput, playerWait=playerWait,
    confirm=confirm, log=logView, cre=form, pin=form, tra=form, delete=form, rename=form,
    maintenance=maintenance}

return function(s)
    W, H = term.getSize()
    width = math.min(W-2, 61)
    half = math.floor((width-1)/2)
    L = math.floor((W-width)/2)+1
    R = L+width-1
    focus, buttons, rows, cursor = s.focus, {}, {}, nil
    flash = s.flashUntil and s.tick < s.flashUntil and s.flash
    for y = 1, H do rows[y] = {(" "):rep(W), white:rep(W), base:rep(W)} end
    if W < 42 or H < 18 then
        center(1, 1, W, "Minimum size 42 x 18 characters", rose)
    else
        screens[s.page](s)
        -- Short page transition which never blocks input.
        local age = s.tick - s.entered
        if age < 4 then fill(L, 2, math.floor(width*(age+1)/4), 1, age < 2 and teal or deep) end
    end
    term.setCursorBlink(false)
    for y, row in ipairs(rows) do
        local old = previous[y]
        if not old or old[1] ~= row[1] or old[2] ~= row[2] or old[3] ~= row[3] then
            term.setCursorPos(1, y)
            term.blit(row[1],row[2],row[3])
        end
    end
    previous = rows
    if cursor then
        term.setTextColor(colors.white)
        term.setCursorPos(cursor[1], cursor[2])
        term.setCursorBlink(true)
    end
    return buttons
end
]====],
    ["sha256.lua"] = [====[
-- CCryptoLib / sha256.lua, 14489aa1ec408f8a07e1292be5ef91dfe8567c74
-- https://github.com/migeyel/ccryptolib
-- Standalone edition for Lua 5.2. Replaced dependency-specific packing and
-- argument checks, omitted the optional hardware accelerator.
--[[
MIT License

Copyright (c) 2023 Miguel Oliveira

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

]]
local rol = bit32.lrotate
local shr = bit32.rshift
local bxor = bit32.bxor
local bnot = bit32.bnot
local band = bit32.band
local unpack = unpack or table.unpack
local function p1x8(_, n)
    -- Only used for bit lengths of short authentication inputs.
    assert(n < 2 ^ 32)
    return string.char(0, 0, 0, 0, shr(n, 24), band(shr(n, 16), 255), band(shr(n, 8), 255), band(n, 255))
end

local function pack32(_, ...)
    local t = {}
    for i, n in ipairs({...}) do
        t[i] = string.char(shr(n, 24), band(shr(n, 16), 255), band(shr(n, 8), 255), band(n, 255))
    end
    return table.concat(t)
end

local function unpack32(count)
    return function(_, data, pos)
        local t = {}
        for i = 1, count do
            local a, b, c, d = data:byte(pos, pos + 3)
            t[i] = ((a * 256 + b) * 256 + c) * 256 + d
            pos = pos + 4
        end
        return unpack(t)
    end
end

local p16x4, p8x4 = pack32, pack32
local u16x4, u8x4 = unpack32(16), unpack32(8)
local fmt1x8, fmt16x4, fmt8x4

-- FIPS 180-4, sections 4.2.2 and 5.3.3. Loading these words directly
-- avoids an unbounded search when the host rounds large remainders.
local K = {
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5,
    0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
    0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc,
    0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7,
    0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
    0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3,
    0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5,
    0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
    0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
}

local h0 = {
    0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
    0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
}

local function compress(h, w)
    local h0, h1, h2, h3, h4, h5, h6, h7 = unpack(h)
    local K = K

    -- Message schedule.
    for j = 17, 64 do
        local wf = w[j - 15]
        local w2 = w[j - 2]
        local s0 = bxor(rol(wf, 25), rol(wf, 14), shr(wf, 3))
        local s1 = bxor(rol(w2, 15), rol(w2, 13), shr(w2, 10))
        w[j] = w[j - 16] + s0 + w[j - 7] + s1
    end

    -- Block.
    local a, b, c, d, e, f, g, h = h0, h1, h2, h3, h4, h5, h6, h7
    for j = 1, 64 do
        local s1 = bxor(rol(e, 26), rol(e, 21), rol(e, 7))
        local ch = bxor(band(e, f), band(bnot(e), g))
        local temp1 = h + s1 + ch + K[j] + w[j]
        local s0 = bxor(rol(a, 30), rol(a, 19), rol(a, 10))
        local maj = bxor(band(a, b), band(a, c), band(b, c))
        local temp2 = s0 + maj

        h = g
        g = f
        f = e
        e = d + temp1
        d = c
        c = b
        b = a
        a = temp1 + temp2
    end

    return {
        (h0 + a) % 2 ^ 32,
        (h1 + b) % 2 ^ 32,
        (h2 + c) % 2 ^ 32,
        (h3 + d) % 2 ^ 32,
        (h4 + e) % 2 ^ 32,
        (h5 + f) % 2 ^ 32,
        (h6 + g) % 2 ^ 32,
        (h7 + h) % 2 ^ 32,
    }
end

--- Hashes data using SHA256.
--- @param data string Input bytes.
--- @return string hash The 32-byte hash value.
local function digest(data)

    -- Pad input.
    local bitlen = #data * 8
    local padlen = -(#data + 9) % 64
    data = data .. "\x80" .. ("\0"):rep(padlen) .. p1x8(fmt1x8, bitlen)

    -- Digest.
    local h = h0
    for i = 1, #data, 64 do
        h = compress(h, {u16x4(fmt16x4, data, i)})
    end

    return p8x4(fmt8x4, unpack(h))
end

-- Reports once every ~10ms on a standard CCEmuX emulator.
local PBKDF2_CB_ITERATIONS = 50

--- Hashes a password using PBKDF2-HMAC-SHA256.
--- @param password string The password to hash.
--- @param salt string The password's salt.
--- @param iter number The number of iterations to perform.
--- @param progress fun(iter: number)? An optional function to periodically call with the current iteration number as argument.
--- @return string dk The 32-byte derived key.
local function pbkdf2(password, salt, iter, progress)
    assert(iter % 1 == 0, "iteration number must be an integer", 2)
    assert(iter > 0, "iteration number must be positive", 2)

    -- Pad password.
    if #password > 64 then password = digest(password) end
    password = {u16x4(fmt16x4, password .. ("\0"):rep(64), 1)}

    -- Compute password blocks.
    local ikp = {}
    local okp = {}
    for i = 1, 16 do
        ikp[i] = bxor(password[i], 0x36363636)
        okp[i] = bxor(password[i], 0x5c5c5c5c)
    end

    local hikp = compress(h0, ikp)
    local hokp = compress(h0, okp)

    -- 96-byte padding.
    local pad96 = {2 ^ 31, 0, 0, 0, 0, 0, 0, 0x300}

    -- First iteration.
    local pre = p16x4(fmt16x4, unpack(ikp, 1, 16))
    local hs = {u8x4(fmt8x4, digest(pre .. salt .. "\0\0\0\1"), 1)}
    for i = 1, 8 do hs[i + 8] = pad96[i] end
    hs = compress(hokp, hs)

    -- Second iteration onwards.
    local out = {unpack(hs)}
    for i = 2, iter do
        for j = 1, 8 do hs[j + 8] = pad96[j] end
        hs = compress(hikp, hs)
        for j = 1, 8 do hs[j + 8] = pad96[j] end
        hs = compress(hokp, hs)
        for j = 1, 8 do out[j] = bxor(out[j], hs[j]) end
        if progress and i % PBKDF2_CB_ITERATIONS == 0 then progress(i) end
    end

    return p8x4(fmt8x4, unpack(out))
end

return {
    digest = digest,
    pbkdf2 = pbkdf2,
}
]====],
}
local function install(...)
-- CC:Tweaked. Run with Pastebin, via bank-downloader.lua, or as a bundled release.
local source, target = ...
local hashModule = {"sha256.lua", "0x428a2f98, 0x71374491"}
local files = {
    {"bankAPI.lua", "function adminDiskOwner"},
    {"bankUI.lua", "s.diskOwner"},
    hashModule,
    {"control.lua", "bankAPI.adminDiskOwner"},
    {"startup.lua", "local function revokeCardSessions"},
}
local bankID
local function chooseBank(default)
    default=default or "6829"
    write("Bank computer ID ["..default.."] > ")
    local input = read()
    if input == "" then input = default end
    assert(input:match("^%d+$") and tonumber(input)<=2147483647, "Invalid bank ID")
    bankID = tostring(tonumber(input))
end
local function choosePlayer()
    local previous
    if fs.exists("/startup.lua") then
        local old=assert(fs.open("/startup.lua","r"))
        local code=old.readAll()
        old.close()
        if code and code:find("casino_player_v1",1,true) then
            previous=code:match("local bankServer%s*=%s*(%d+)")
        end
    end
    chooseBank(previous)
    print("Player terminal ID  #"..os.getComputerID())
    files = {{"bankUI.lua","s.hardware"},
        {"floppy.lua","msg.claimedCard"},
        {"player.lua","s.claimedCard","/startup.lua"}}
end
local function chooseLeaderboard()
    write("Install as startup.lua? (y/n) > ")
    local boot = read():lower()
    assert(boot=="j" or boot=="y" or boot=="n", "Canceled")
    chooseBank()
    files = {{"leaderboard.lua", "casino_bank_names_v1", boot=="n" and "/leaderboard.lua" or "/startup.lua"}}
end
print("CASINO BANK  /  Installation")
if target == "bank" and fs.exists("/startup.lua") and fs.exists("/sha256.lua") then
    local old = assert(fs.open("/sha256.lua", "r"))
    local code = old.readAll()
    old.close()
    if code and code:find("math.fmod(2 ^ p, p)", 1, true) then
        print("Found a version that can freeze on boot.")
        print("Repair keeps all settings and player IDs.")
        write("Repair sha256.lua only? [Y/n] > ")
        local answer = read():lower()
        if answer=="" or answer=="y" or answer=="j" then
            files = {hashModule}
        elseif answer~="n" then
            error("Canceled", 0)
        end
    end
elseif target == "leaderboard" then
    chooseLeaderboard()
elseif target == "player" then
    choosePlayer()
elseif type(source) ~= "function" then
    print("1  Bank computer")
    print("2  Leaderboard")
    print("3  Player terminal")
    write("Choose > ")
    local choice = read()
    if choice == "2" then
        chooseLeaderboard()
    elseif choice == "3" then
        choosePlayer()
    elseif choice ~= "1" then
        error("Canceled", 0)
    end
    assert(http and http.get, "HTTP is disabled")
    source = function(name)
        write("Pastebin ID for "..name.." > ")
        local input = read():gsub("^%s+", ""):gsub("%s+$", "")
        local id = input:match("pastebin%.com/raw/([%w]+)") or input:match("pastebin%.com/([%w]+)") or input:match("^([%w]+)$")
        assert(id and #id==8, "Invalid Pastebin ID")
        local response = assert(http.get("https://pastebin.com/raw/"..id))
        local data = response.readAll()
        response.close()
        return data
    end
end

local terminalList
if files[1][1]=="bankAPI.lua" then
    print("Allow player terminals to issue $10,000 cards.")
    print("Enter terminal IDs separated by spaces.")
    write("Player IDs [Enter to disable issuance] > ")
    local ids = {}
    for id in read():gmatch("%S+") do
        assert(id:match("^%d+$") and tonumber(id)<=2147483647, "Invalid terminal ID")
        ids[#ids+1] = "["..tonumber(id).."]=true"
    end
    if #ids>0 then terminalList = "{"..table.concat(ids,",").."}" end
end

-- Validate everything before changing installed files. Only replace programs.
for _, file in ipairs(files) do
    local name, marker = file[1], file[2]
    file.path = file[3] or "/"..name
    file.data = source(name)
    assert(file.data and file.data:find(marker, 1, true), "Wrong file - "..name)
    if bankID and (name == "player.lua" or name == "leaderboard.lua") then
        local count
        file.data, count = file.data:gsub("bankServer%s*=%s*%d+", "bankServer = "..bankID, 1)
        assert(count==1, "Could not set the bank ID")
    end
    if terminalList and name=="startup.lua" then
        local count
        file.data, count = file.data:gsub("playerComputers = nil", "playerComputers = "..terminalList, 1)
        assert(count==1, "Could not set the player terminal IDs")
    end
    assert(load(file.data, "@"..name, "t", {}))
    assert(not fs.isDir(file.path) and not fs.isReadOnly(file.path), "Cannot write to "..file.path)
end

local backup = "/casino-update-backup-"..tostring(os.epoch("utc"))
while fs.exists(backup) do backup = backup.."-1" end
fs.makeDir(backup)
local function deploy()
    for i, file in ipairs(files) do
        file.staged = fs.combine(backup, "new-"..i)
        local f = assert(fs.open(file.staged, "w"))
        f.write(file.data)
        f.close()
        if fs.exists(file.path) then
            file.copy = fs.combine(backup, fs.getName(file.path))
            fs.copy(file.path, file.copy)
        end
    end
    for _, file in ipairs(files) do
        if file.copy then fs.delete(file.path) end
        file.changed = true
        fs.move(file.staged, file.path)
    end
end
local ok, err = pcall(deploy)
if not ok then
    for _, file in ipairs(files) do
        if file.changed then
            if fs.exists(file.path) then fs.delete(file.path) end
            if file.copy then fs.copy(file.copy, file.path) end
        end
    end
    printError("Installation failed - "..tostring(err))
    printError("Backup saved in "..backup)
    return
end
print("Installation complete.")
print("Backup saved in "..backup)
print("Accounts and data kept intact.")
if files[1][1]=="bankUI.lua" then
    print("Before reboot, run the following command")
    print("set shell.allow_disk_startup false")
end
print("Remove the disk and type reboot.")
end
install(function(name) return files[name] end, "bank")
