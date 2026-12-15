--Bank server control v7--

term.clear()
term.setCursorPos(1, 1)

local ATM = "server"
local drive = "bottom"
local logFile = "log" --No log yet. Future plans

while true do
    term.setTextColor(colors.yellow)
    print("To read log type 0. for balance type 1")
    print("For deposit type 2, for withdraw type 3")
    print("For transfer type 4, for add account type 5")
    print("For remove account by card ID type 6")
    term.setTextColor(1)
    local txt = read()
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
end
