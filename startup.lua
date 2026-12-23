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
