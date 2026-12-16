--Bank server control v7--

term.clear()
term.setCursorPos(1, 1)

local ATM = "server"
local drive = "bottom"
local logFile = "log" --No log yet. Future plans
local PASSWORD = "Filipp"

local buttons = {
    {label="Read log", value="0"}, {label="Balance", value="1"},
    {label="Deposit", value="2"}, {label="Withdraw", value="3"},
    {label="Transfer", value="4"}, {label="Create account", value="5"},
    {label="Remove account", value="6"}, {label="Rename floppy", value="7"},
}

local function clearScreen()
    term.setBackgroundColor(colors.black)
    term.setTextColor(colors.white)
    term.clear()
    term.setCursorPos(1, 1)
end

local function unlock()
    while true do
        clearScreen()
        term.setTextColor(colors.yellow)
        print("BANK CONTROL - LOCKED")
        term.setTextColor(colors.white)
        write("Password: ")
        if read("*") == PASSWORD then return end
        printError("Incorrect password")
        sleep(1)
    end
end

local function chooseButton()
    local selected = 1
    while true do
        clearScreen()
        local width, height = term.getSize()
        local columns = width >= 38 and 2 or 1
        local gap = columns == 2 and 1 or 0
        local buttonWidth = math.floor((width - 2 - gap) / columns)
        local rowHeight = columns == 2 and 3 or 1
        local regions = {}
        term.setTextColor(colors.yellow)
        term.setCursorPos(2, 1)
        term.write("BANK CONTROL")
        for i, button in ipairs(buttons) do
            local x = 2 + ((i - 1) % columns) * (buttonWidth + gap)
            local y = 3 + math.floor((i - 1) / columns) * rowHeight
            local label = button.label:sub(1, buttonWidth - 2)
            local left = math.floor((buttonWidth - #label) / 2)
            if y <= height then
                term.setCursorPos(x, y)
                term.setBackgroundColor(i == selected and colors.blue or colors.gray)
                term.setTextColor(colors.white)
                term.write(string.rep(" ", left)..label..string.rep(" ", buttonWidth-left-#label))
                regions[#regions+1] = {x=x, y=y, last=x+buttonWidth-1, index=i}
            end
        end
        term.setBackgroundColor(colors.black)
        term.setTextColor(colors.lightGray)
        if height >= 16 then
            term.setCursorPos(2, height)
            term.write(("Click or use arrows + Enter"):sub(1, width-1))
        end
        local event, a, b, c = os.pullEvent()
        if event == "mouse_click" and a == 1 then
            for _, region in ipairs(regions) do
                if b >= region.x and b <= region.last and c == region.y then
                    return buttons[region.index].value
                end
            end
        elseif event == "key" then
            if a == keys.enter or a == keys.numPadEnter then return buttons[selected].value end
            if a == keys.left then selected = math.max(1, selected-1)
            elseif a == keys.right then selected = math.min(#buttons, selected+1)
            elseif a == keys.up then selected = math.max(1, selected-columns)
            elseif a == keys.down then selected = math.min(#buttons, selected+columns) end
        end
    end
end

local function renameFloppy()
    if peripheral.getType(drive) ~= "drive" then printError("Disk drive not found on "..drive); return end
    print("Insert a floppy disk (Q to cancel).")
    while not disk.isPresent(drive) do
        local event, key = os.pullEvent()
        if event == "key" and key == keys.q then return end
    end
    local id = disk.getID(drive)
    if id == nil then
        printError("This is not a floppy disk.")
        disk.eject(drive)
        return
    end
    print("Card ID: "..id)
    print("Current name: "..(disk.getLabel(drive) or "(none)"))
    write("New name (leave empty to cancel): ")
    local name = read()
    if name == "" then
        print("Cancelled.")
    elseif disk.getID(drive) ~= id then
        printError("The floppy was removed or changed. Nothing renamed.")
        return
    else
        local ok, err = pcall(disk.setLabel, drive, name)
        if ok then print("Floppy renamed to: "..name)
        else printError("Could not rename floppy: "..tostring(err)) end
    end
    if disk.getID(drive) == id then disk.eject(drive) end
end

while true do
    unlock()
    local txt = chooseButton()
    clearScreen()
    if txt == "0" then
        print("Please enter the line you want to start at, this will read the next 3 lines")
        local number = read()
        if (tonumber(number)) then
            if tonumber(number) < 1 then
                printError("Number must be more than 0")
            else
                logRead = fs.open("log", "r")
                if logRead == nil then
                    printError("No log file found")
                else
                    local num = 1
                    while num < tonumber(number) do
                        logRead.readLine()
                        num = num + 1
                    end
                    num = 1
                    local line = logRead.readLine()
                    repeat
                        print(line)
                        line = logRead.readLine()
                        num = num + 1
                    until num > 3 or line == nil
                    logRead.close()
                end
            end
        else
            printError("Must be a number")
        end 
    elseif txt == "7" then
        renameFloppy()
    elseif txt == "6" then
        print("Enter the floppy disk ID to remove:")
        local id = read()
        local number = tonumber(id)
        if not number or number < 0 or number % 1 ~= 0 or tostring(number) ~= id then
            printError("Enter a valid whole-number card ID")
        elseif not fs.exists("saves/"..id) or fs.isDir("saves/"..id) then
            printError("Account not found")
        else
            local account = fs.open("saves/"..id, "r")
            local balance = account and account.readLine() or "unknown"
            if account then account.close() end
            print("Card ID "..id.."; balance: $"..balance)
            print("This deletes the account and its balance.")
            print("Type DELETE to confirm:")
            if read() == "DELETE" then
                print(bankAPI.removeAccount(number))
            else
                print("Cancelled")
            end
        end
    elseif txt == "1" or txt == "2" or txt == "3" or txt == "4" or txt == "5" then
        print("Please enter the card")
        while disk.isPresent(drive) == false do
            sleep(0.1)
        end
        local id = disk.getID(drive)
        disk.eject(drive)
        if id == nil then
            printError("Must be valid card")
        else
            print("Please enter 5 number pin")
            local pin = read("*")
            if (tonumber(pin)) then
                if string.len(pin) ~= 5 then
                    printError("Must be 5 numbers")
                else
                    if txt == "1" then
                        print(bankAPI.balance(id, ATM, pin))
                    elseif txt == "2" then
                        print("Please enter deposit amount")
                        local amount = read()
                        if (tonumber(amount)) then
                            amount = tonumber(amount)
                            print(bankAPI.deposit(id, amount, ATM, pin))
                        else
                            printError("Must be a number")
                        end
                    elseif txt == "3" then
                        print("Please enter withdraw amount")
                        local amount = read()
                        if (tonumber(amount)) then
                            amount = tonumber(amount)
                            print(bankAPI.withdraw(id, amount, ATM, pin))
                        else
                            printError("Must be a number")
                        end
                    elseif txt == "4" then
                        print("Please enter transfer amount")
                        local amount = read()
                        if (tonumber(amount)) then
                            print("Please enter id to transfer to")
                            local id2 = read()
                            if (tonumber(id2)) then
                                id2 = tonumber(id2)
                                print(bankAPI.transfer(id, id2, amount, ATM, pin))
                            else
                                printError("Must be a valid id")
                            end
                            
                        else
                            printError("Must be a number")
                        end
                    elseif txt == "5" then    
                        print(bankAPI.create(id, ATM, pin))
                    end
                end
            else
                printError("Must be a number")
            end
        end
    else
        printError("Must be a number from the list")
    end
    term.setTextColor(colors.lightGray)
    print("\nPress Enter to return to the lock screen.")
    read()
end
