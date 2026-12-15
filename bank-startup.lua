--Bank server program v7--
--Must have a directory called saves on the computer--
--Must have a directory called atms on the computer--

local modem = "top"
local logFile = "log"
local enableLogging = true
local deltaCal = true --Add up all atm and card currency to work out profit or revenue
local expenseAccount = false --True when a card has been used to add or remove banks coins from atm. Therefore tracking expenses, needed to calcuate profit from revenue
local textScale = 0.5 --Range 0.5 to 5. Default is 0.5 but you can increase the text scale if you have a larger screen connected

if (enableLogging) then
    os.loadAPI("json.lua") --No need to load up json api and waste ram if not logging json
end

local screen = false --stores whether a screen could be init at startup
m = peripheral.find("monitor") --code will automaticaly corrects if it cant find one
if (m ~= nil) then
    screen = true
    m.setBackgroundColor(colors.black)
    m.setTextScale(textScale)
    m.clear()
end

term.clear()
rednet.open(modem)
os.loadAPI("bankAPI.lua")
term.setCursorPos(1, 1)

shell.openTab("control.lua")
shell.openTab()

function insertCoins(coinsTable, atmCoins) --2d array with coin name and ammount for each, 1d array with coin amount, ratio, and name
    for k, v in pairs(coinsTable) do
        if (v[1] == atmCoins[3]) then --Coin type already in table
            coinsTable[k][2] = coinsTable[k][2] + tonumber(atmCoins[1])
            return coinsTable
        end
    end
    local temp = {atmCoins[3], tonumber(atmCoins[1])} --Coin type not yet in table
    table.insert(coinsTable, temp)
    return coinsTable
end

function recordAtm(id, amount, ratio, name)
    file = fs.open("atms/".. id, "w")
    if file ~= nil then
        file.writeLine(amount)
        file.writeLine(ratio)
        file.writeLine(name)
        file.close()
        local atmFiles = fs.list("atms/")
        local coins = {}
        local currencyTotal = 0
        for _, v in pairs(atmFiles) do
            file = fs.open("atms/".. v, "r")
            if file ~= nil then
                local fileData = {}
                local line = file.readLine()
                repeat
                table.insert(fileData, line)
                line = file.readLine()
                until line == nil
                file.close()
                currencyTotal = currencyTotal + (tonumber(fileData[1]) * tonumber(fileData[2]))
                coins = insertCoins(coins, fileData)
            end
        end
        return true, currencyTotal, coins
    end
    return false, 0, {}
end

function totalCards()
    local cardFiles = fs.list("saves/")
    local currencyTotal = 0
    for _, v in pairs(cardFiles) do
        --term.write("saves/".. v)
        file = fs.open("saves/".. v, "r")
        if file ~= nil then
            local line = file.readLine() --Balance always first line in file
            file.close()
            --print(" - ".. tonumber(line))
            currencyTotal = currencyTotal + tonumber(line)
        end
        
    end
    return currencyTotal
end

local function broadcastAccountChanges()
    while true do
        for id, state in pairs(bankAPI.getLifecycle()) do
            rednet.broadcast({account = tonumber(id), revision = state.revision,
                deletedAt = state.deletedAt, active = state.active}, 'casino_bank_accounts_v1')
        end
        sleep(3)
    end
end

local function serveBank()
while true do
    local ret, msg, pro = rednet.receive("banking")
    printError(os.date().. " - ".. msg[1])
    local logArray = {deltaCal = false}
    local msgR = {}
    local coinAmount = 0
    local coinRatio = 0
    local coinName = ""
    if msg[1] == "bal" then
        local succ, resp = bankAPI.balance(msg[2], msg[3], msg[4])
        logArray = {date = os.date(), type = msg[1], account = msg[2], atm = msg[3], atmId = ret, pin = msg[4], result = succ, response = resp}
        coinAmount = msg[5]
        coinRatio = msg[6]
        coinName = msg[7]
        msgR = {"balR", succ, resp}
        rednet.send(ret, msgR, "banking")
    elseif msg[1] == "dep" then
        local succ, resp = bankAPI.deposit(msg[2], msg[3], msg[4], msg[5])
        logArray = {date = os.date(), type = msg[1], account = msg[2], amount = msg[3], atm = msg[4], atmId = ret, pin = msg[5], result = succ, response = resp}
        coinAmount = msg[6]
        coinRatio = msg[7]
        coinName = msg[8]
        msgR = {"depR", succ, resp}
        rednet.send(ret, msgR, "banking")
    elseif msg[1] == "wit" then
        local succ, resp = bankAPI.withdraw(msg[2], msg[3], msg[4], msg[5])
        logArray = {date = os.date(), type = msg[1], account = msg[2], amount = msg[3], atm = msg[4], atmId = ret, pin = msg[5], result = succ, response = resp}
        coinAmount = msg[6]
        coinRatio = msg[7]
        coinName = msg[8]
        msgR = {"witR", succ, resp}
        rednet.send(ret, msgR, "banking")
    elseif msg[1] == "tra" then
        local succ, resp = bankAPI.transfer(msg[2], msg[3], msg[4], msg[5], msg[6])
        logArray = {date = os.date(), type = msg[1], account = msg[2], account2 = msg[3], amount = msg[4], atm = msg[5], atmId = ret, pin = msg[6], result = succ, response = resp}
        coinAmount = msg[7]
        coinRatio = msg[8]
        coinName = msg[9]
        msgR = {"traR", succ, resp}
        rednet.send(ret, msgR, "banking")
    elseif msg[1] == "cre" then
        local succ, resp = bankAPI.create(msg[2], msg[3], msg[4])
        logArray = {date = os.date(), type = msg[1], account = msg[2], atm = msg[3], atmId = ret, pin = msg[4], result = succ, response = resp}
        coinAmount = msg[5]
        coinRatio = msg[6]
        coinName = msg[7]
        msgR = {"creR", succ, resp}
        rednet.send(ret, msgR, "banking")
    end

    if (deltaCal) then
        if ((coinAmount == nil or coinRatio == nil) or coinName == nil) then
            printError("Coin amount, coin ratio, or coin name was nil")
        else
            local result, storedTotal, coinList = recordAtm(ret, coinAmount, coinRatio, coinName) --id, items stored, exchange rate, item name
            if (result) then
                local cardsTotal = totalCards()
                local delta = storedTotal - cardsTotal
                logArray.deltaCal = true
                logArray.delta = delta
                logArray.profit = expenseAccount --True for delta = profit, false for delta = revenue
                if (screen) then
                    m.setBackgroundColor(colors.black)
                    m.clear()
                    m.setTextColor(colors.blue)
                    m.setCursorPos(1, 1)
                    m.write("Stored $")
                    m.write(storedTotal)
                    m.setTextColor(colors.red)
                    m.setCursorPos(1, 2)
                    m.write("Cards $")
                    m.write(cardsTotal)
                    m.setTextColor(colors.green)
                else
                    term.write("Stored $")
                    term.write(storedTotal)
                    print(", Cards $".. cardsTotal) --No need to write it twice if screen is attached
                end

                if (expenseAccount) then
                    --print(", Profit $".. delta)
                    if (screen) then
                        m.setCursorPos(1, 3)
                        m.write("Profit $")
                        m.write(delta)
                    end
                else
                    --print(", Revenue $".. delta)
                    if (screen) then
                        m.setCursorPos(1, 3)
                        m.write("Revenue $")
                        m.write(delta)
                    end
                end

                if (screen) then
                    m.setTextColor(1)
                    m.setCursorPos(1, 4)
                    m.write("Inventory: name - amount")
                else
                    printError("Inventory: name - amount")
                end

                for k, v in pairs(coinList) do
                    if (screen) then
                        m.setCursorPos(1, 4 + k)
                        m.write(v[1])
                        m.write(" - ")
                        m.write(v[2])
                    else
                        term.write(v[1])
                        print(" - ".. v[2]) --No need to write it twice if screen is attached
                    end
                end
            else
                printError("Error adding atm coin count")
            end
        end
    end

    local tempText = ""
    for k, v in pairs(logArray) do
        tempText = tempText.. k.. ":".. tostring(v).. " # "
    end
    print(tempText)

    if (enableLogging) then
        local logLine = json.encode(logArray)
        local log = fs.open(logFile, "a")
        log.writeLine(logLine)
        log.close()
    end
end
end

parallel.waitForAny(serveBank, broadcastAccountChanges)
