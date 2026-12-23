-- Casino Bank | CC:Tweaked | Offline-Installation
local files = {
    ["leaderboard.lua"] = [====[
-- Casino leaderboard for CC:Tweaked. Monitor: 5 wide x 3 high.
local CONFIG = {
  bankServer = 6829, -- Used to verify account lifecycle messages; never displayed.
  monitor = nil, -- nil = first connected monitor; or e.g. 'monitor_0'
  data = '/leaderboard_data',
  -- Optional allowlist: { [123] = true, [456] = true }; nil accepts all computers.
  trustedComputers = nil,
}
local PROTOCOL, ACK = 'casino_leaderboard_v1', 'casino_leaderboard_ack_v1'
local games = {'Texas Poker','Roulette','Blackjack MP','Blackjack Solo','Slot Machine'}
local monitor = CONFIG.monitor and peripheral.wrap(CONFIG.monitor) or peripheral.find('monitor')
assert(monitor, 'Connect a monitor')
local monitorName = peripheral.getName(monitor)
local W,H
for _,scale in ipairs({2,1.5,1,0.5}) do
  monitor.setTextScale(scale); W,H=monitor.getSize()
  if W>=39 and H>=19 then break end
end
assert(W>=32 and H>=16, 'Monitor must have at least 32 x 16 characters at scale 0.5')
local modemCount=0
for _,name in ipairs(peripheral.getNames()) do
  if peripheral.getType(name)=='modem' then
    rednet.open(name); modemCount=modemCount+1
  end
end
assert(modemCount>0, 'Connect a modem')
local function load()
  if not fs.exists(CONFIG.data) and fs.exists(CONFIG.data..'.bak') then fs.move(CONFIG.data..'.bak',CONFIG.data) end
  if not fs.exists(CONFIG.data) then return {players={}, seen={}} end
  local f=assert(fs.open(CONFIG.data,'r')); local data=f.readAll(); f.close()
  local ok,value=pcall(textutils.unserialize,data)
  assert(ok and type(value)=='table' and type(value.players)=='table' and type(value.seen)=='table', 'Leaderboard data damaged; preserve the files for recovery')
  return value
end
local db=load()
db.accountLifecycle=db.accountLifecycle or {}
local function save()
  local f=assert(fs.open(CONFIG.data..'.new','w')); f.write(textutils.serialize(db)); f.close()
  if fs.exists(CONFIG.data..'.bak') then fs.delete(CONFIG.data..'.bak') end
  if fs.exists(CONFIG.data) then fs.move(CONFIG.data,CONFIG.data..'.bak') end
  fs.move(CONFIG.data..'.new',CONFIG.data)
end
local allowed={} for _,game in ipairs(games) do allowed[game]=true end
local function number(n) return type(n)=='number' and n==n and n~=math.huge and n~=-math.huge end
local function accept(sender,e)
  if CONFIG.trustedComputers and not CONFIG.trustedComputers[sender] then return false end
  if type(e)~='table' or type(e.id)~='string' or not (e.id:match('^'..sender..':%d+$') or e.id:match('^'..sender..':poker:%d+:%d+$')) or
    not number(e.account) or e.account<0 or e.account%1~=0 or not number(e.time) then return false end
  if e.game~=nil and (not allowed[e.game] or not number(e.bet) or not number(e.payout) or e.bet<0 or e.payout<0) then return false end
  if e.balance~=nil and not number(e.balance) then return false end
  if db.seen[e.id] then return true end
  local key=tostring(e.account)
  local lifecycle=db.accountLifecycle[key]
  if lifecycle and e.time<=lifecycle.deletedAt then return true end
  if lifecycle and not lifecycle.active then return false end
  local p=db.players[key] or {account=e.account, games={}, wins=0, losses=0, draws=0, net=0}
  db.players[key]=p
  if lifecycle and lifecycle.name then
    p.name=lifecycle.name
  elseif type(e.name)=='string' and e.name~='' and #e.name<=100 and (not p.nameTime or e.time>=p.nameTime) then
    p.name=e.name:gsub('[%c]',' '); p.nameTime=e.time
  end
  if e.balance~=nil and (not p.balanceTime or e.time>=p.balanceTime) then p.balance=e.balance; p.balanceTime=e.time end
  if e.game then
    local s=p.games[e.game] or {plays=0,wins=0,losses=0,draws=0,net=0}
    local delta=e.payout-e.bet
    local result=delta>0 and 'wins' or (delta<0 and 'losses' or 'draws')
    s.plays=s.plays+1; s[result]=s[result]+1; s.net=s.net+delta
    p.games[e.game]=s; p[result]=p[result]+1; p.net=p.net+delta
  end
  db.seen[e.id]=true
  save() -- acknowledge only after data and duplicate marker are durable
  return true
end
local function accountUpdate(sender,e)
  if sender~=CONFIG.bankServer or type(e)~='table' or not number(e.account) or
    e.account<0 or e.account%1~=0 or not number(e.revision) or
    not number(e.deletedAt) or e.deletedAt>e.revision or type(e.active)~='boolean' then return false end
  if e.name~=nil and (not e.active or type(e.name)~='string' or #e.name>32 or
      e.name:find('%c') or not e.name:find('%S')) then return false end
  local key=tostring(e.account)
  local old=db.accountLifecycle[key]
  if old and (e.revision<=old.revision or e.deletedAt<old.deletedAt) then return false end
  -- Renaming is not a new account. Remember names even before the first game.
  if not e.active or e.deletedAt>(old and old.deletedAt or 0) then db.players[key]=nil end
  db.accountLifecycle[key]={revision=e.revision,deletedAt=e.deletedAt,active=e.active,name=e.name}
  if db.players[key] and e.name then db.players[key].name=e.name end
  return true
end
local page,selected=1,nil
local rows={}
local function put(x,y,text,fg,bg)
  if y<1 or y>H or x>W then return end
  monitor.setCursorPos(math.max(1,x),y)
  monitor.setTextColor(fg or colors.white); monitor.setBackgroundColor(bg or colors.black)
  monitor.write(tostring(text):sub(1,W-math.max(1,x)+1))
end
local function bar(y,text,bg,fg)
  monitor.setBackgroundColor(bg); monitor.setTextColor(fg or colors.white); monitor.setCursorPos(1,y); monitor.write((' '..text):sub(1,W)..string.rep(' ',math.max(0,W-#text-1)))
end
local function block(x,y,width,height,bg)
  for row=y,math.min(H,y+height-1) do
    monitor.setCursorPos(x,row); monitor.setBackgroundColor(bg)
    monitor.write(string.rep(' ',math.min(width,W-x+1)))
  end
end
local function button(x,y,width,height,title,bg,fg)
  block(x,y,width,height,bg)
  put(x+math.max(0,math.floor((width-#title)/2)),y+math.floor(height/2),title,fg or colors.white,bg)
end
local function cash(n) if n==nil then return '?' end return string.format('%+.0f',n) end
local function rate(w,l) if w+l==0 then return '--' end return string.format('%.0f%%',w*100/(w+l)) end
local function cardName(p,room)
  local name=p.name or 'Unnamed'
  if #name<=room then return name end
  return name:sub(1,math.max(0,room-3))..'...'
end
local function list()
  local a={} for _,p in pairs(db.players) do a[#a+1]=p end
  table.sort(a,function(a,b) if a.net~=b.net then return a.net>b.net end return a.account<b.account end)
  return a
end
local function render()
  monitor.setBackgroundColor(colors.black); monitor.clear(); rows={}
  if selected and not db.players[selected] then selected=nil end
  bar(1,'CASINO  /  LEADERBOARD',colors.blue,colors.white)
  bar(2,'LIVE  -  TAP A PLAYER',colors.gray,colors.lightBlue)
  if selected and db.players[selected] then
    local p=db.players[selected]
    local suffix='  #'..p.account
    put(2,4,cardName(p,W-1-#suffix)..suffix,colors.yellow)
    put(2,5,'TOTAL: '..cash(p.net),p.net>=0 and colors.lime or colors.red)
    put(2,6,'BALANCE: '..(p.balance and string.format('%.0f',p.balance) or '?'),colors.white)
    put(2,7,'W '..p.wins..'  L '..p.losses..'  D '..p.draws..'  WR '..rate(p.wins,p.losses),colors.lightBlue)
    bar(8,W<35 and 'GAME            N WIN%     NET' or 'GAME          PLAY  WIN%     NET',colors.gray)
    for i,game in ipairs(games) do
      local s=p.games[game] or {plays=0,wins=0,losses=0,net=0}
      local line=W<35 and string.format('%-14s %2d %4s %7s',game,s.plays,rate(s.wins,s.losses),cash(s.net))
        or string.format('%-14s %3d %5s %8s',game,s.plays,rate(s.wins,s.losses),cash(s.net))
      put(2,8+i,line,s.net>=0 and colors.lime or colors.red)
    end
    if H>=19 then put(2,H-3,'BAL: last known bank balance',colors.lightGray) end
    button(2,H-2,math.min(14,W-2),3,'< BACK',colors.blue,colors.white)
  else
    local a=list(); local perPage=math.max(1,math.floor((H-6)/3)); local pages=math.max(1,math.ceil(#a/perPage))
    page=math.max(1,math.min(page,pages))
    put(2,3,'RANK  /  NAME  /  ID',colors.lightGray)
    for slot=1,perPage do
      local index=(page-1)*perPage+slot; local p=a[index]; local y=4+(slot-1)*3
      if p then
        local bg=slot%2==0 and colors.gray or colors.black
        local prefix='#'..index..'  '; local suffix='  [ID '..p.account..']'
        local title=prefix..cardName(p,W-3-#prefix-#suffix)..suffix
        block(1,y,W,3,bg)
        put(2,y,title,index==1 and colors.yellow or colors.white,bg)
        put(2,y+1,'NET '..cash(p.net)..'  W'..p.wins..' L'..p.losses..'  '..rate(p.wins,p.losses),p.net>=0 and colors.lime or colors.red,bg)
        put(2,y+2,'BAL '..(p.balance and string.format('%.0f',p.balance) or '?')..'   DETAILS >',colors.lightBlue,bg)
        rows[y]=tostring(p.account); rows[y+1]=tostring(p.account); rows[y+2]=tostring(p.account)
      end
    end
    if #a==0 then put(2,5,'Waiting for game results...',colors.lightGray) end
    button(2,H-2,10,3,'< PREV',page>1 and colors.blue or colors.gray)
    button(W-10,H-2,10,3,'NEXT >',page<pages and colors.blue or colors.gray)
    local caption=string.format('%d / %d',page,pages)
    put(math.floor((W-#caption)/2)+1,H-1,caption,colors.white)
  end
end
render()
while true do
  local ev={os.pullEvent()}
  if ev[1]=='rednet_message' and ev[4]==PROTOCOL then
    if accept(ev[2],ev[3]) then rednet.send(ev[2],ev[3].id,ACK); render() end
  elseif ev[1]=='rednet_message' and ev[4]=='casino_bank_accounts_v1' then
    if accountUpdate(ev[2],ev[3]) then save(); render() end
  elseif ev[1]=='rednet_message' and ev[4]=='casino_bank_names_v1' and
      ev[2]==CONFIG.bankServer and type(ev[3])=='table' then
    local changed=false
    for _,entry in ipairs(ev[3]) do
      if type(entry)=='table' and entry.deletedAt==0 and entry.name and accountUpdate(ev[2],entry) then
        changed=true
      end
    end
    if changed then save(); render() end
  elseif ev[1]=='monitor_touch' and ev[2]==monitorName then
    local x,y=ev[3],ev[4]
    if y>=H-2 then
      if selected and x<=15 then selected=nil
      elseif not selected and x>=2 and x<=11 then page=page-1
      elseif not selected and x>=W-10 and x<=W-1 then page=page+1 end
    elseif not selected and rows[y] then selected=rows[y] end
    render()
  elseif ev[1]=='monitor_resize' and ev[2]==monitorName then W,H=monitor.getSize(); render() end
end
]====],
}
local function install(...)
-- CC:Tweaked. Run with Pastebin, via bank-downloader.lua, or as a bundled release.
local source, target = ...
local files = {
    {"bankAPI.lua", "local starterBalance"},
    {"bankUI.lua", "playerSetup"},
    {"sha256.lua", "pbkdf2 = pbkdf2"},
    {"control.lua", "local function beginRename"},
    {"startup.lua", "Enable this terminal at the bank"},
}
local bankID
local function chooseBank()
    write("Bank computer ID [6829] > ")
    local input = read()
    if input == "" then input = "6829" end
    assert(input:match("^%d+$") and tonumber(input)<=2147483647, "Invalid bank ID")
    bankID = tostring(tonumber(input))
end
local function choosePlayer()
    chooseBank()
    print("Player terminal ID  #"..os.getComputerID())
    files = {{"bankUI.lua","playerSetup"},
        {"floppy.lua","function service.activate"},
        {"player.lua","playerSetup","/startup.lua"}}
end
local function chooseLeaderboard()
    write("Install as startup.lua? (y/n) > ")
    local boot = read():lower()
    assert(boot=="j" or boot=="y" or boot=="n", "Canceled")
    chooseBank()
    files = {{"leaderboard.lua", "casino_bank_names_v1", boot=="n" and "/leaderboard.lua" or "/startup.lua"}}
end
print("CASINO BANK  /  Installation")
if target == "leaderboard" then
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
install(function(name) return files[name] end, "leaderboard")
