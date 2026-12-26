-- WinterGiftFarm.lua | Standalone client, based on EvenMagnetFarm V1 and RealKid's winter event handling.
-- Run only one movement script. Optional getgenv().WinterGiftConfig before loading.
-- Break gift boxes, collect hourly presents, store gifts, roll Winter26Gacha, and store fruits.
-- IslandPosition / NpcPosition = Vector3, BoxNames / MobNames = {"exact name"}.
-- Team defaults to Marines. Set Team = "Pirates" to choose Pirates on join.
local env = type(getgenv) == "function" and getgenv() or _G
repeat task.wait() until game:IsLoaded() and game:GetService("Players").LocalPlayer
local Players = game:GetService("Players")
local player = Players.LocalPlayer
local RS = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local tags = game:GetService("CollectionService")
local input = game:GetService("VirtualInputManager")
local pg = player:WaitForChild("PlayerGui")
local config = {
    Enabled = true, FarmBoxes = true, Collect = true, Roll = true, AutoRejoin = true,
    Team = "Marines", AutoSelectTeam = true, TeamLoadDelay = 5,
    TeamRetryInterval = 2, TeamRequestTimeout = 5,
    AutoBuso = true, BusoCheckDelay = 1, BusoRetryDelay = 3,
    BusoConfirmTimeout = 1.5, BusoRequestTimeout = 5, UseBusoKeyFallback = true,
    WebhookEnabled = true, WebhookURL = "", WebhookOnRandom = true, WebhookOnPickup = false,
    StoreFruit = true, StoreRetryDelay = 15, StoreAttempts = 3, WebhookOnStore = false,
    StoreGift = true, GiftRetryDelay = 5, GiftAttempts = 3,
    Weapon = "Melee", Speed = 190, AttackInterval = 0.3, Patrol = true,
    FastAttack = true, FastAttackInterval = 0.1, AttackNoAnimation = true,
    MobAttackInterval = 0.25, HoverHeight = 10, AttackRange = 12, GiftMobRadius = 300,
    SpawnWindow = 7, SpawnRadius = 85, NearbyRadius = 28, NoDamageTimeout = 14,
    Early = 120, Late = 150, BoxNames = {}, MobNames = {}, NpcName = "",
    IslandPosition = false, NpcPosition = false, LogLimit = 120,
}
for k,v in pairs(env.WinterGiftConfig or {}) do
    if config[k] ~= nil and (type(v) == type(config[k])
        or ((k == "IslandPosition" or k == "NpcPosition") and typeof(v) == "Vector3")) then config[k] = v end
end
config.LogLimit=math.clamp(math.floor(config.LogLimit),1,300)
local wantedTeam = config.Team:lower():match("^%s*(.-)%s*$")
config.Team = (wantedTeam == "pirate" or wantedTeam == "pirates") and "Pirates" or "Marines"
config.TeamLoadDelay = math.max(0, config.TeamLoadDelay)
config.TeamRetryInterval = math.max(0.5, config.TeamRetryInterval)
config.TeamRequestTimeout = math.max(1, config.TeamRequestTimeout)
config.BusoCheckDelay = math.max(0.1, config.BusoCheckDelay)
config.BusoRetryDelay = math.max(0.5, config.BusoRetryDelay)
config.BusoConfirmTimeout = math.max(0.1, config.BusoConfirmTimeout)
config.BusoRequestTimeout = math.max(1, config.BusoRequestTimeout)
config.Speed = math.clamp(config.Speed, 1, 500)
config.AttackInterval = math.max(0.15, config.AttackInterval)
config.MobAttackInterval = math.max(0.1,config.MobAttackInterval)
config.FastAttackInterval = math.clamp(config.FastAttackInterval,0.1,config.MobAttackInterval)
config.StoreRetryDelay = math.max(0.5, config.StoreRetryDelay)
config.StoreAttempts = math.clamp(math.floor(config.StoreAttempts), 1, 10)
config.GiftRetryDelay = math.max(1, config.GiftRetryDelay)
config.GiftAttempts = math.clamp(math.floor(config.GiftAttempts), 1, 10)
config.HoverHeight = math.clamp(config.HoverHeight,2,10)
config.GiftMobRadius = math.clamp(config.GiftMobRadius,1,300)
config.AttackRange = math.max(config.AttackRange,config.HoverHeight+1)
config.Early, config.Late = math.clamp(config.Early, 0, 600), math.clamp(config.Late, 5, 600)
if env.WinterGiftFarm then env.WinterGiftFarm.Destroy() end
local alive, enabled = true, config.Enabled
local api, logs, connections = {}, {}, {}
local version,startedAt="2.7.7",os.clock()
local moveRoot, moveHumanoid, floatForce, oldPlatform
local collisionState = {}
local function contains(text, word)
    return string.find(string.lower(tostring(text or "")), string.lower(word), 1, true) ~= nil
end
local function short(text, length)
    local s=tostring(text):gsub("[%c]", " ")
    local n=length or 150
    -- Keep multibyte Vietnamese characters intact in the UI and clipboard.
    while n>0 and n<#s and s:byte(n+1)>=128 and s:byte(n+1)<192 do n=n-1 end
    return s:sub(1,n)
end

local function log(kind, message)
    table.insert(logs, { time = os.clock(), kind = kind, text = short(message, 260) })
    if #logs > config.LogLimit then table.remove(logs, 1) end
end

local webhookStatus
local webhookQueue, webhookBusy = {}, false
local function webhookURL()
    local url = config.WebhookURL
    if url == "" then url = type(env.WebhookURL) == "string" and env.WebhookURL or "" end
    local host = url:match("^https://([%w.-]+)/api/webhooks/%d+/[%w_-]+$")
    if host == "discord.com" or host == "discordapp.com" or host == "canary.discord.com" or host == "ptb.discord.com" then
        return url
    end
    return nil, url == "" and "Chưa cấu hình" or "URL Discord không hợp lệ"
end

-- Same executor HTTP lookup as FruitWebhook.lua. Keep notification failures
-- separate from the game action that produced the result.
local function webhookRequest()
    return (type(request) == "function" and request)
        or (type(http_request) == "function" and http_request)
        or (type(syn) == "table" and type(syn.request) == "function" and syn.request)
        or (type(http) == "table" and type(http.request) == "function" and http.request)
        or (type(fluxus) == "table" and type(fluxus.request) == "function" and fluxus.request)
end

local function describeWebhook()
    if not config.WebhookEnabled then return "Tắt" end
    local url, reason = webhookURL()
    if not url then return reason end
    if not webhookRequest() then return "Thiếu HTTP request" end
    return webhookStatus or "Sẵn sàng"
end

local function notifyDiscord(title, description)
    if not config.WebhookEnabled then webhookStatus = "Tắt"; return end
    local url, reason = webhookURL()
    if not url then webhookStatus = reason; return end
    if not webhookRequest() then webhookStatus = "Thiếu HTTP request"; return end
    if #webhookQueue >= 12 then
        log("WEBHOOK", "Hàng đợi đầy • Bỏ qua một thông báo")
        return
    end
    table.insert(webhookQueue, {title = title, description = short(description, 1000)})
    if webhookBusy then return end
    webhookBusy = true
    task.spawn(function()
        local httpService = game:GetService("HttpService")
        while alive and config.WebhookEnabled and #webhookQueue > 0 do
            local item = table.remove(webhookQueue, 1)
            local target, detail = webhookURL()
            local send = webhookRequest()
            if not target or not send then webhookStatus = detail or "Thiếu HTTP request"; break end
            local payload = {
                username = "Winter Gift Farm",
                allowed_mentions = {parse = {}},
                embeds = {{title = item.title, description = item.description, color = 16776960}},
            }
            local function post()
                return send({Url = target, Method = "POST", Headers = {["Content-Type"] = "application/json"},
                    Body = httpService:JSONEncode(payload)})
            end
            local ok, result = pcall(post)
            local function code(response)
                return type(response) == "table" and tonumber(response.StatusCode or response.Status) or nil
            end
            if ok and code(result) == 429 then
                local decoded, limit = pcall(function() return httpService:JSONDecode(result.Body or "") end)
                local delay = decoded and type(limit) == "table" and tonumber(limit.retry_after) or 2
                task.wait(math.clamp(delay, 0.5, 30))
                if alive and config.WebhookEnabled and webhookURL() == target then ok, result = pcall(post) end
            end
            local statusCode = ok and code(result)
            if statusCode and statusCode >= 200 and statusCode < 300 then
                webhookStatus = "Đã gửi Discord"
            else
                webhookStatus = statusCode and ("Discord HTTP " .. statusCode) or "Gửi Discord thất bại"
                log("WEBHOOK", webhookStatus)
            end
            if #webhookQueue > 0 then task.wait(0.5) end
        end
        webhookQueue, webhookBusy = {}, false
    end)
end
local function connect(signal, callback)
    local connection = signal:Connect(function(...)
        if alive then callback(...) end
    end)
    table.insert(connections, connection)
    return connection
end

local function rootOf(model)
    local root = model and (model:FindFirstChild("HumanoidRootPart") or model.PrimaryPart)
    return root and root:IsA("BasePart") and root or nil
end
local function livingNPC(model)
    if not model or not model:IsDescendantOf(workspace) then return nil end
    if Players:GetPlayerFromCharacter(model) then return nil end
    local humanoid = model:FindFirstChildOfClass("Humanoid")
    local root = rootOf(model)
    if humanoid and humanoid.Health > 0 and root then return humanoid, root end
end

local function releaseMovement()
    if floatForce then floatForce:Destroy(); floatForce = nil end
    if moveHumanoid and moveHumanoid.Parent then moveHumanoid.PlatformStand = oldPlatform end
    if moveRoot and moveRoot.Parent then
        moveRoot.AssemblyLinearVelocity = Vector3.zero
        moveRoot.AssemblyAngularVelocity = Vector3.zero
    end
    for part, original in pairs(collisionState) do
        if part.Parent then part.CanCollide = original end
    end
    collisionState = {}
    moveRoot, moveHumanoid, oldPlatform = nil, nil, nil
end

local function flyTo(root, humanoid, destination, dt, facing)
    if moveRoot ~= root then
        releaseMovement()
        moveRoot, moveHumanoid, oldPlatform = root, humanoid, humanoid.PlatformStand
        floatForce = Instance.new("BodyVelocity")
        floatForce.Name = "WinterGiftFloat"
        floatForce.MaxForce = Vector3.new(1e5, 1e5, 1e5)
        floatForce.Velocity = Vector3.zero
        floatForce.Parent = root
    end
    humanoid.PlatformStand = true
    root.AssemblyLinearVelocity = Vector3.zero
    root.AssemblyAngularVelocity = Vector3.zero
    local delta = destination - root.Position
    local position = root.Position
    if delta.Magnitude > 0.01 then
        position = position + delta.Unit * math.min(config.Speed * math.clamp(dt, 0, 0.1), delta.Magnitude)
    end
    local flatFacing = facing and Vector3.new(facing.X, position.Y, facing.Z)
    if flatFacing and (flatFacing - position).Magnitude > 0.01 then
        root.CFrame = CFrame.lookAt(position, flatFacing)
    else
        root.CFrame = CFrame.new(position) * root.CFrame.Rotation
    end
end
local sea = ({
    [2753915549] = 1, [85211729168715] = 1,
    [4442272183] = 2, [79091703265657] = 2,
    [7449423635] = 3, [100117331123089] = 3,
})[game.PlaceId]

local equipState = { character = nil, tool = nil, readyAt = 0, retryAt = 0 }
local function equip(character, humanoid)
    local now = os.clock()
    if equipState.character ~= character then
        equipState.character, equipState.tool = character, nil
        equipState.readyAt, equipState.retryAt = 0, 0
    end
    if character ~= player.Character or not humanoid or humanoid.Parent ~= character
        or humanoid.Health <= 0 then return nil, "Character chua san sang" end
    local function normalize(value)
        return tostring(value or ""):lower():match("^%s*(.-)%s*$")
    end
    local wanted = normalize(config.Weapon)
    local function matches(tool)
        if not tool:IsA("Tool") then return false end
        local tooltip = normalize(tool.ToolTip)
        if wanted == "melee" or wanted == "fighting style" then
            return tooltip == "melee" or tooltip == "fighting style"
        end
        return tooltip == wanted or normalize(tool.Name) == wanted
    end
    for _, tool in ipairs(character:GetChildren()) do
        if matches(tool) then
            if equipState.tool ~= tool then
                equipState.tool, equipState.readyAt = tool, now + 0.25
            end
            if now < equipState.readyAt then return nil, "Cho equip: " .. tool.Name end
            return tool
        end
    end
    -- Losing the equipped tool (Portal, pickup, respawn) requires a new settle window.
    equipState.tool = nil
    local backpack = player:FindFirstChildOfClass("Backpack")
    if backpack then
        for _, tool in ipairs(backpack:GetChildren()) do
            if matches(tool) then
                if now < equipState.retryAt then return nil, "Dang equip: " .. tool.Name end
                equipState.retryAt = now + 0.75
                local ok = pcall(function() humanoid:EquipTool(tool) end)
                if not ok then return nil, "Equip that bai: " .. tool.Name end
                if tool.Parent == character then
                    equipState.tool, equipState.readyAt = tool, now + 0.25
                end
                -- Do not send an attack in the same tick as EquipTool.
                return nil, "Cho equip: " .. tool.Name
            end
        end
    end
    return nil, "Khong tim thay vu khi: " .. tostring(config.Weapon)
end

-- Seed coordinates copied from auto_farm_level.lua QuestDatabase (not executed).
-- Historical fallback only; live EnemySpawns adds points for the current map.
local seedRoutes = {
    [1] = {
        { "Bandit", Vector3.new(1185.03, 16.48, 1618.34) },
        { "Monkey", Vector3.new(-1610.96, 21.70, 142.13) },
        { "Gorilla", Vector3.new(-1237.52, 6.27, -485.45) },
        { "Pirate", Vector3.new(-1215.17, 4.75, 3915.22) },
        { "Brute", Vector3.new(-1379.88, 14.85, 4132.89) },
        { "Desert Bandit", Vector3.new(990.22, 6.43, 4440.89) },
        { "Desert Officer", Vector3.new(1573.49, 13.91, 4426.68) },
        { "Snow Bandit", Vector3.new(1288.75, 105.77, -1451.98) },
        { "Snowman", Vector3.new(1288.75, 105.77, -1451.98) },
        { "Chief Petty Officer", Vector3.new(-4892.47, 21.05, 4280.97) },
        { "Sky Bandit", Vector3.new(-4981.49, 717.67, -2614.93) },
        { "Dark Master", Vector3.new(-5251.27, 388.58, -2270.82) },
        { "Prisoner", Vector3.new(5412.35, 1.65, 502.82) },
        { "Dangerous Prisoner", Vector3.new(5544.75, 1.65, 689.47) },
        { "Toga Warrior", Vector3.new(-1805.88, 7.35, -2758.62) },
        { "Gladiator", Vector3.new(-1432.88, 7.35, -3130.98) },
        { "Mil. Soldier", Vector3.new(-5414.28, 12.23, 8466.82) },
        { "Mil. Spy", Vector3.new(-5822.48, 86.85, 8828.21) },
        { "Fishman Warrior", Vector3.new(60846.54, 43.19, 1378.89) },
        { "Fishman Commando", Vector3.new(61794.75, 43.19, 1464.38) },
        { "God's Guard", Vector3.new(-4714.29, 845.27, -1885.64) },
        { "Shanda", Vector3.new(-7678.43, 5566.94, -499.78) },
        { "Royal Squad", Vector3.new(-7725.29, 5610.45, -1445.69) },
        { "Royal Soldier", Vector3.new(-7861.64, 5610.45, -1774.22) },
        { "Galley Pirate", Vector3.new(5591.95, 38.50, 3971.95) },
        { "Galley Captain", Vector3.new(5654.49, 38.50, 4945.89) },
    },
    [2] = {
        { "Raider", Vector3.new(-738.74, 82.98, 2378.96) },
        { "Mercenary", Vector3.new(-962.77, 72.98, 1438.45) },
        { "Swan Pirate", Vector3.new(878.89, 121.72, 1221.75) },
        { "Factory Staff", Vector3.new(295.34, 73.10, -56.32) },
        { "Marine Lieutenant", Vector3.new(-2824.52, 73.01, -3038.98) },
        { "Marine Captain", Vector3.new(-1867.75, 73.01, -3320.12) },
        { "Zombie", Vector3.new(-5642.45, 48.51, -720.89) },
        { "Vampire", Vector3.new(-6018.98, 6.45, -1312.45) },
        { "Snow Trooper", Vector3.new(508.89, 401.55, -5578.45) },
        { "Winter Warrior", Vector3.new(1185.74, 429.85, -5189.65) },
        { "Lab Subordinate", Vector3.new(-5778.45, 15.95, -4468.89) },
        { "Horned Warrior", Vector3.new(-6402.12, 15.95, -5812.45) },
        { "Magma Ninja", Vector3.new(-5212.89, 15.95, -4822.45) },
        { "Lava Pirate", Vector3.new(-5245.78, 15.95, -4720.12) },
        { "Ship Deckhand", Vector3.new(1185.45, 125.06, 32989.12) },
        { "Ship Engineer", Vector3.new(912.45, 125.06, 33022.45) },
        { "Ship Steward", Vector3.new(912.45, 125.06, 33455.78) },
        { "Ship Officer", Vector3.new(1055.89, 125.06, 33312.45) },
        { "Arctic Warrior", Vector3.new(6022.45, 28.19, -6245.89) },
        { "Snow Lurker", Vector3.new(5522.78, 28.19, -6812.45) },
        { "Sea Soldier", Vector3.new(-3245.89, 237.28, -9812.45) },
        { "Water Fighter", Vector3.new(-3389.12, 237.28, -10512.78) },
    },
    [3] = {
        { "Pirate Millionaire", Vector3.new(-375.45, 43.76, 5322.89) },
        { "Pistol Billionaire", Vector3.new(-180.12, 43.76, 5912.45) },
        { "Dragon Crew Warrior", Vector3.new(6412.89, 51.68, -985.45) },
        { "Dragon Crew Archer", Vector3.new(6612.45, 51.68, -1250.78) },
        { "Female Islander", Vector3.new(5212.89, 601.62, 1022.45) },
        { "Giant Islander", Vector3.new(4822.45, 601.62, 589.12) },
        { "Marine Commodore", Vector3.new(2455.89, 27.81, -6512.45) },
        { "Marine Rear Admiral", Vector3.new(1912.45, 27.81, -7022.78) },
        { "Fishman Raider", Vector3.new(-10312.45, 331.66, -8412.89) },
        { "Fishman Captain", Vector3.new(-10822.89, 331.66, -9012.45) },
        { "Forest Pirate", Vector3.new(-13455.89, 331.78, -7312.45) },
        { "Mythological Pirate", Vector3.new(-13688.12, 331.78, -7912.89) },
        { "Jungle Pirate", Vector3.new(-9122.45, 142.13, 5788.89) },
        { "Musketeer Pirate", Vector3.new(-8822.89, 142.13, 6012.45) },
        { "Reborn Skeleton", Vector3.new(-8755.12, 142.13, 6212.89) },
        { "Living Zombie", Vector3.new(-10122.45, 142.13, 5912.89) },
        { "Demonic Soul", Vector3.new(-9512.89, 175.13, 6112.45) },
        { "Posessed Mummy", Vector3.new(-9612.45, 6.13, 6212.89) },
        { "Peanut Scout", Vector3.new(-2312.45, 38.10, -10412.89) },
        { "Peanut President", Vector3.new(-1912.89, 38.10, -10512.45) },
        { "Ice Cream Chef", Vector3.new(-612.45, 65.82, -11122.89) },
        { "Ice Cream Commander", Vector3.new(-1022.89, 65.82, -11212.45) },
        { "Cookie Crafter", Vector3.new(-2312.45, 37.80, -12212.89) },
        { "Cake Guard", Vector3.new(-1712.89, 37.80, -12312.45) },
        { "Baking Staff", Vector3.new(-1612.45, 37.79, -12912.89) },
        { "Head Baker", Vector3.new(-2112.89, 37.79, -13012.45) },
        { "Cocoa Warrior", Vector3.new(412.45, 25.33, -12412.89) },
        { "Chocolate Bar Battler", Vector3.new(52.89, 25.33, -12612.45) },
        { "Sweet Thief", Vector3.new(-912.45, 15.93, -14612.89) },
        { "Candy Rebel", Vector3.new(-1388.89, 15.93, -14712.45) },
        { "Candy Pirate", Vector3.new(-1122.45, 15.94, -15212.89) },
        { "Snow Demon", Vector3.new(-1512.89, 15.94, -15312.45) },
        { "Isle Outlaw", Vector3.new(-16212.45, 54.87, -312.89) },
        { "Island Boy", Vector3.new(-16812.89, 54.87, -412.45) },
        { "Sun-kissed Warrior", Vector3.new(-16312.45, 54.87, -689.12) },
        { "Isle Champion", Vector3.new(-16788.89, 54.87, -789.45) },
        { "Serpent Hunter", Vector3.new(-16212.45, 54.87, -1212.89) },
        { "Submerged Stalker", Vector3.new(-16812.89, 54.87, -1312.45) },
    },
}

local function getFruitOriginalName(item)
    if not item then return nil end
    local ok, value = pcall(function() return item:GetAttribute("OriginalName") end)
    if ok and type(value) == "string" and value ~= "" then return value end
    local child = item:FindFirstChild("OriginalName")
    if child and child:IsA("StringValue") and child.Value ~= "" then return child.Value end
end

local function serverNow()
    local ok, t = pcall(function() return workspace:GetServerTimeNow() end)
    return ok and t or os.time()
end
local function weak() return setmetatable({}, {__mode="k"}) end
local function norm(s) return (tostring(s or ""):lower():gsub("Đ","đ"):gsub("[%s%p]", "")) end
local function match(list, s)
    for _, name in ipairs(list) do if norm(name) == s then return true end end
    return false
end
local function anchor(o)
    if not o then return end
    if o:IsA("BasePart") then return o end
    if o:IsA("Model") then return rootOf(o) or o:FindFirstChildWhichIsA("BasePart", true) end
end
local function health(o)
    local h = o:FindFirstChildOfClass("Humanoid")
    if h then return h.Health end
    local v = o:FindFirstChild("Health") or o:FindFirstChild("HP")
    if v and (v:IsA("NumberValue") or v:IsA("IntValue")) then return v.Value end
    return tonumber(o:GetAttribute("Health") or o:GetAttribute("HP"))
end
local function childPath(o,...)
    for i=1,select("#",...) do
        if not o then return end
        local name=select(i,...)
        o=o:FindFirstChild(name)
    end
    return o
end

-- Join a team before waiting for the character. Haki is confirmed on the
-- current character, so a request from the previous spawn cannot mark it ready.
local readiness = {team = {nextAttempt = 0}, buso = {nextAttempt = 0}}
do
    local team, buso = readiness.team, readiness.buso
    team.status, buso.status = "Chờ chọn team", "Chờ nhân vật"

    function readiness.selectedTeam()
        local selected = player.Team
        local name = selected and selected.Name
        return (name == "Marines" or name == "Pirates") and name or nil
    end

    function readiness.resetTeam()
        team.request, team.readyAt, team.nextAttempt = nil, nil, 0
        team.status = "Chờ chọn team"
    end

    function readiness.teamStep(now)
        local selected = readiness.selectedTeam()
        if selected then
            if team.selected ~= selected then log("TEAM", "Đã vào " .. selected) end
            team.selected, team.request, team.status = selected, nil, "Đã vào " .. selected
            return true
        end
        team.selected = nil
        if not config.AutoSelectTeam then
            team.status = "Tự chọn team đã tắt • Chọn team trong game"
            return false
        end
        team.readyAt = team.readyAt or (now + config.TeamLoadDelay)
        if now < team.readyAt then
            team.status = "Chờ game ổn định trước khi chọn " .. config.Team
            return false
        end
        if team.request then
            if now - team.request.started < config.TeamRequestTimeout then return false end
            team.request, team.nextAttempt = nil, now + config.TeamRetryInterval
            team.status = "Chọn team quá hạn • Sẽ thử lại"
            log("TEAM", team.status)
        end
        if now < team.nextAttempt then return false end

        local remote = childPath(RS, "Remotes", "CommF_")
        if not remote or not remote:IsA("RemoteFunction") then
            team.nextAttempt, team.status = now + config.TeamRetryInterval, "Chờ CommF_ để chọn team"
            return false
        end
        local job = {started = now, team = config.Team}
        team.request, team.status = job, "Đang chọn " .. job.team
        task.spawn(function()
            if not alive or not enabled or not config.AutoSelectTeam or team.request ~= job
                or readiness.selectedTeam() then return end
            local ok, response = pcall(function() return remote:InvokeServer("SetTeam", job.team) end)
            if not alive or team.request ~= job then return end
            team.request, team.nextAttempt = nil, os.clock() + config.TeamRetryInterval
            if ok and response ~= false then
                team.status = "Chờ game xác nhận " .. job.team
            else
                team.status = "Chọn " .. job.team .. " thất bại • Sẽ thử lại"
            end
            log("TEAM", team.status)
        end)
        return false
    end

    local function releaseBusoKey(token)
        if not buso.key or (token and token ~= buso.key) then return end
        buso.key = nil
        pcall(function() input:SendKeyEvent(false, Enum.KeyCode.J, false, game) end)
    end

    function readiness.resetBuso()
        releaseBusoKey()
        buso.character, buso.request, buso.confirmUntil = nil, nil, nil
        buso.source, buso.active, buso.nextAttempt = nil, false, 0
        buso.status = "Chờ nhân vật"
    end

    local function retryBuso(now, reason)
        buso.request, buso.confirmUntil, buso.source = nil, nil, nil
        buso.nextAttempt, buso.status = now + config.BusoRetryDelay, reason
        log("BUSO", reason)
    end

    local function tryBusoKey(now)
        if not config.UseBusoKeyFallback or buso.key then return false end
        local ui = game:GetService("UserInputService")
        if ui and ui:GetFocusedTextBox() then return false end
        local ok = pcall(function() input:SendKeyEvent(true, Enum.KeyCode.J, false, game) end)
        if not ok then return false end
        local token = {}
        buso.key, buso.source, buso.confirmUntil = token, "J", now + 0.75
        buso.status = "Đã bấm J • Chờ Haki"
        task.delay(0.05, function() releaseBusoKey(token) end)
        return true
    end

    function readiness.busoStep(character, humanoid, now)
        if buso.character ~= character then
            readiness.resetBuso()
            buso.character = character
        end
        if not config.AutoBuso then buso.status = "Tắt auto Haki"; return true end
        if character:FindFirstChild("HasBuso") then
            if not buso.active then log("BUSO", "Đã bật Haki Vũ Trang") end
            buso.active, buso.request, buso.confirmUntil = true, nil, nil
            buso.status = "Haki Vũ Trang đã bật"
            return true
        end
        if buso.active then
            buso.active, buso.nextAttempt = false, now + config.BusoCheckDelay
            buso.status = "Haki đã tắt • Chờ kiểm tra lại"
        end
        if buso.request then
            if now - buso.request.started >= config.BusoRequestTimeout then
                retryBuso(now, "Yêu cầu bật Haki quá hạn • Sẽ thử lại")
            end
            return false
        end
        if buso.confirmUntil then
            if now < buso.confirmUntil then return false end
            if buso.source == "Buso" and tryBusoKey(now) then return false end
            retryBuso(now, "Chưa thấy HasBuso • Sẽ thử lại")
            return false
        end
        if now < buso.nextAttempt then return false end

        local remote = childPath(RS, "Remotes", "CommF_")
        if not remote or not remote:IsA("RemoteFunction") then
            if not tryBusoKey(now) then retryBuso(now, "Chờ CommF_ để bật Haki") end
            return false
        end
        local job = {started = now}
        buso.request, buso.status = job, "Đang bật Haki Vũ Trang"
        task.spawn(function()
            if not alive or not enabled or not config.AutoBuso or buso.request ~= job
                or character ~= player.Character or humanoid.Health <= 0 or character:FindFirstChild("HasBuso") then
                if buso.request == job then buso.request = nil end
                return
            end
            local ok = pcall(function() return remote:InvokeServer("Buso") end)
            if not alive or buso.request ~= job then return end
            buso.request, buso.source, buso.confirmUntil = nil, "Buso", os.clock() + config.BusoConfirmTimeout
            buso.status = ok and "Đã gửi Buso • Chờ HasBuso" or "Lệnh Buso lỗi • Chờ thử phím J"
        end)
        return false
    end
end

local function winter(n)
    return contains(n,"christmas") or contains(n,"winter") or contains(n,"holiday")
        or contains(n,"festive") or contains(n,"xmas")
end
-- Prefer the live countdown. A new countdown can already be running while
-- the presents for the previous drop are still on the pad.
local function eventHour(t)
    local at=tonumber(workspace:GetAttribute("ChristmasPresentsAt"))
    local dropped=tonumber(workspace:GetAttribute("ChristmasPresentsDropped"))
    if dropped and dropped>0 and dropped<=t+1 and t-dropped<=config.Late then
        return math.floor(dropped/3600+0.5),dropped
    end
    if at and at>0 and at>=t-config.Late then
        if at-t<=config.Early then return math.floor(at/3600+0.5),at end
        return nil,at
    end
    local k = math.floor((t + config.Early)/3600)
    if t <= k * 3600 + config.Late then return k,k*3600 end
    return nil,(k+1)*3600
end
local key = tostring(player.UserId)
env.__WinterGiftHours = env.__WinterGiftHours or {}
local ledger = env.__WinterGiftHours[key] or {nextRoll=0}
env.__WinterGiftHours[key] = ledger
local stats = {boxes=0, kills=0, picked=0, attempts=0, rolls=0, fruitsStored=0, giftsStored=0, giftsOpened=0}
local status, rollText = "Đang quét", "Chờ NPC"
local retry, enemies = weak(), weak()
local focus, battle, visit, drop, npc, hold
local recentBoxes = {}
local gui, render
local mapKey = "island"..tostring(game.PlaceId)
config.IslandPosition = config.IslandPosition or ledger[mapKey] or false
local nextBoxHit, nextMobHit, nextScan, nextNpc = 0, 0, 0, 0
local route, waypoint, waitAt = seedRoutes[sea] or {}, 1, nil
local function live(o) return o and o:IsDescendantOf(workspace) end
local gifts={folder="ChristmasGiftBoxes",core="Core",state="State",hits="Hits",broken="Broken",retryAt=0}
local function loadGiftConfig(now)
    if gifts.ready or gifts.loading or now<gifts.retryAt then return end
    gifts.retryAt=now+5
    local module=childPath(player,"PlayerScripts","ChristmasLocal","GiftBoxConfig")
    if not module or not module:IsA("ModuleScript") then return end
    gifts.loading=true
    task.spawn(function()
        local ok,cfg=pcall(require,module)
        gifts.loading=false
        if not alive or not ok or type(cfg)~="table" then return end
        local attr,states=cfg.ATTRIBUTES or {},cfg.STATES or {}
        if type(cfg.FOLDER)=="string" then gifts.folder=cfg.FOLDER end
        if type(cfg.CORE)=="string" then gifts.core=cfg.CORE end
        if type(attr.State)=="string" then gifts.state=attr.State end
        if type(attr.Hits)=="string" then gifts.hits=attr.Hits end
        if states.Broken~=nil then gifts.broken=states.Broken end
        if type(cfg.MOB_TAG)=="string" and cfg.MOB_TAG~="" then gifts.mobTag=cfg.MOB_TAG end
        gifts.required=tonumber(cfg.HITS_TO_BREAK)
        gifts.ready=true
        log("CONFIG","GiftBoxConfig • "..(gifts.mobTag or "Chưa có thẻ quái"))
    end)
end
local function brokenBox(o)
    return o:GetAttribute(gifts.state)==gifts.broken
end
local function hitPart(o)
    if focus.hit and focus.hit:IsDescendantOf(o)
        and focus.hit:IsA("BasePart") and tags:HasTag(focus.hit,"M1HitRegistry") then
        return focus.hit
    end
    focus.hit=nil
    for _,part in ipairs(o:GetDescendants()) do
        if part:IsA("BasePart") and tags:HasTag(part,"M1HitRegistry") then
            focus.hit=part
            return part
        end
    end
end
-- Only the top-level event models are breakable. GiftBox is also the name of
-- their visual child. The hundreds of unrelated gift meshes in Map are scenery.
local function validBox(o)
    if not live(o) or not o:IsA("Model") or Players:GetPlayerFromCharacter(o) then return end
    local folder=workspace:FindFirstChild(gifts.folder)
    if not folder or o.Parent~=folder or brokenBox(o) then return end
    if not gifts.ready and o.Name~="ChristmasGiftBox" and not match(config.BoxNames,norm(o.Name)) then return end
    local hp=health(o)
    if hp and hp<=0 then return end
    local core=o:FindFirstChild(gifts.core)
    if core and core:IsA("BasePart") then return core end
    local root=childPath(o,"GiftBox","RootPart")
    if root and root:IsA("BasePart") then return root end
end
local function findBox(pos,now)
    local folder=workspace:FindFirstChild(gifts.folder)
    if not folder then return end
    local best,distance=nil,math.huge
    for _,o in ipairs(folder:GetChildren()) do
        if (retry[o] or 0)<=now then
            local p=validBox(o)
            if p and (p.Position-pos).Magnitude<distance then
                best,distance=o,(p.Position-pos).Magnitude
            end
        end
    end
    return best
end
local function enemyList()
    local folder = workspace:FindFirstChild("Enemies")
    return folder and folder:GetChildren() or {}
end
local function watchBox(o, pos)
    battle = {origin=pos, prior=weak(), box=o}
    for _,m in ipairs(enemyList()) do battle.prior[m] = true end
end
local function closeBox(now)
    if not battle or not battle.box then return end
    if not gifts.mobTag and config.SpawnWindow > 0 then
        -- Remember the spawn area during travel without waiting there.
        recentBoxes[#recentBoxes + 1] = {
            origin = battle.origin, prior = battle.prior, expires = now + config.SpawnWindow,
        }
    end
    battle.box = nil
end
local function allowedMob(m)
    local owner=m:GetAttribute("LocalEnemy")
    if owner and owner~=player.Name and tostring(owner)~=tostring(player.UserId) then return false end
    return not gifts.mobTag or tags:HasTag(m,gifts.mobTag)
end
local function scanMobs(now,pos)
    if not config.FarmBoxes then return end
    for i = #recentBoxes, 1, -1 do
        if recentBoxes[i].expires <= now then table.remove(recentBoxes, i) end
    end
    if not battle and not gifts.mobTag and #recentBoxes == 0 then return end
    local function matchesBox(box, mob, humanoid, root)
        if not box or not box.prior or box.prior[mob] then return false end
        local distance = (root.Position - box.origin).Magnitude
        if distance > config.SpawnRadius or (root.Position - pos).Magnitude > config.GiftMobRadius then return false end
        local name = norm(mob.Name)
        return distance <= config.NearbyRadius or winter(name)
            or winter(norm(humanoid.DisplayName)) or match(config.MobNames, name)
    end
    for _,m in ipairs(enemyList()) do
        if m:IsA("Model") and not enemies[m] and (retry[m] or 0) <= now and allowedMob(m) then
            local h,p = livingNPC(m)
            if h then
                local take=false
                if gifts.mobTag then
                    take=(p.Position-pos).Magnitude<=config.GiftMobRadius
                else
                    take = battle and battle.box and matchesBox(battle, m, h, p)
                    if not take then
                        for _, box in ipairs(recentBoxes) do
                            if matchesBox(box, m, h, p) then take = true; break end
                        end
                    end
                end
                if take then
                    if not battle then battle = {} end
                    enemies[m] = h
                end
            end
        end
    end
end
local function nextMob(pos,now)
    local best,dist,locked = nil,math.huge,nil
    for m,h in pairs(enemies) do
        local current,p = livingNPC(m)
        if current~=h or not p or h.Health <= 0 or not allowedMob(m)
            or (gifts.mobTag and (p.Position-pos).Magnitude>config.GiftMobRadius) then
            -- The gift tag can also match NPCs that die elsewhere in the area.
            -- Count only a tracked target observed dead shortly after our swing.
            local target=battle.target
            if h.Health<=0 and target and target.humanoid==h and target.lastSent
                and now-target.lastSent<=3 then
                stats.kills=stats.kills+1
                log("MOB",m.Name.." • HP 0")
            end
            enemies[m] = nil
        else
            local d = (pos-p.Position).Magnitude
            if (retry[m] or 0) <= now then
                if battle.target and m==battle.target.model then
                    locked=m
                elseif d < dist then
                    best,dist = m,d
                end
            end
        end
    end
    -- Keep a productive target, but don't let one unreachable thief hold the
    -- entire group. Try the nearest remaining tagged NPC before retrying it.
    local target=battle.target
    if locked and best and target.damageAt and now-target.damageAt>=5
        and target.lastSent and target.hp==enemies[locked].Health then
        retry[locked]=now+4
        log("MOB",locked.Name.." • HP không giảm, chuyển sang "..best.Name)
        locked=nil
    end
    if not locked then battle.target=nil end
    return locked or best
end
-- Mouse input is only used for the hourly present UI.
local pressed
local function mouseUp()
    local p=pressed
    if not p then return end
    pressed=nil
    local ok,err=pcall(function() input:SendMouseButtonEvent(p.x,p.y,0,false,game,1) end)
    if not ok then log("INPUT","Lỗi nhả chuột • "..tostring(err)) end
end
local function clickAt(x,y,onDown)
    if pressed then return false,"Chờ nhả chuột" end
    local inset=game:GetService("GuiService"):GetGuiInset()
    local p={x=math.floor(x+inset.X),y=math.floor(y+inset.Y)}
    pcall(function() input:SendMouseMoveEvent(p.x,p.y,game) end)
    local ok,err=pcall(function()
        input:SendMouseButtonEvent(p.x,p.y,0,true,game,1)
    end)
    if not ok then
        local msg="Lỗi chuột • "..short(err,100)
        log("INPUT",msg)
        return false,msg
    end
    pressed=p
    task.delay(0.075,function() if pressed==p then mouseUp() end end)
    if onDown then onDown() end
    return true
end
local sendBoxHit
local function attackBox(o, part, root, hum, dt, now)
    if not focus or focus.o ~= o then
        focus = {o=o, hp=health(o), progress=now, closest=math.huge}
    end
    local pos,hp = part.Position,health(o)
    local hits=tonumber(o:GetAttribute(gifts.hits))
    if hits and hits>(focus.serverHits or 0) then focus.progress=now end
    focus.serverHits=hits
    local dest=part.CFrame and (part.CFrame*CFrame.new(0,3,6)).Position or pos+Vector3.new(0,3,6)
    local d = (root.Position-dest).Magnitude
    if d < focus.closest-1 or (hp and focus.hp and hp < focus.hp) then
        focus.progress, focus.closest = now,d
    end
    focus.hp = hp
    if now-focus.progress > config.NoDamageTimeout then
        retry[o],focus = now+45,nil
        closeBox(now)
        log("SKIP","Không thấy tiến triển • "..o.Name)
        releaseMovement()
        return
    end
    status = focus.message or ("Đến hộp • "..o.Name)
    local offset=root.Position-pos
    if not focus.landed or offset.Magnitude>12 then
        flyTo(root,hum,dest,dt,pos)
        if (root.Position-dest).Magnitude>1 then focus.landed=nil; return end
        releaseMovement()
        focus.landed=now
    end
    if now-focus.landed<0.15 or now<nextBoxHit or offset.Magnitude>12 then return end
    local hit=hitPart(o)
    if not hit then status="Chờ hitbox M1HitRegistry • "..o.Name; return end
    local tool,reason = equip(player.Character,hum)
    if not tool then status = reason; return end
    if not battle then watchBox(o,part.Position) end
    local sent,why=sendBoxHit(hit)
    nextBoxHit = now+(sent and config.AttackInterval or 0.25)
    if sent then
        focus.hits=(focus.hits or 0)+1
        local progress=hits and (hits.."/"..tostring(gifts.required or "?")) or ("Đòn × "..focus.hits)
        focus.message="Đánh hộp • "..tool.Name.." • "..progress
    else
        focus.message=why
    end
    status=focus.message
end

-- NPCs only: FastAttack controls input cadence.
-- AttackNoAnimation uses the same combat remotes as EvenMagnetFarm.
local combat={loading=false,retryAt=0,utilRetry=0,lastSwing=-math.huge}
local combatRemote={register=nil,hit=nil,resolving=false,retryAt=0,
    status="Chờ combat remotes"}
local function resolveCombatRemotes()
    if combatRemote.register and combatRemote.register.Parent
        and combatRemote.hit and combatRemote.hit.Parent then return true end
    if combatRemote.resolving or os.clock()<combatRemote.retryAt then return false end
    local modules=RS:FindFirstChild("Modules")
    local net=modules and modules:FindFirstChild("Net")
    local register=net and net:FindFirstChild("RE/RegisterAttack")
    local hit=net and net:FindFirstChild("RE/RegisterHit")
    combatRemote.retryAt=os.clock()+2
    if register and register:IsA("RemoteEvent") and hit and hit:IsA("RemoteEvent") then
        combatRemote.register,combatRemote.hit=register,hit
        return true
    end
    if not register or not net or not net:IsA("ModuleScript") then
        combatRemote.status="Thiếu Modules.Net/RegisterAttack"
        return false
    end
    combatRemote.resolving,combatRemote.status=true,"Đang lấy RegisterHit qua Modules.Net"
    task.spawn(function()
        local ok,result=pcall(function()
            local netApi=require(net)
            return netApi:RemoteEvent("RegisterHit",true)
        end)
        if not alive then return end
        combatRemote.resolving=false
        if ok and typeof(result)=="Instance" and result:IsA("RemoteEvent") then
            combatRemote.register,combatRemote.hit=register,result
            combatRemote.status="Attack No Animation"
        else
            combatRemote.status="Không lấy được RegisterHit"
            log("COMBAT",combatRemote.status.." • "..short(result,80))
        end
    end)
    return false
end
sendBoxHit=function(hit)
    if not hit or not hit.Parent or not tags:HasTag(hit,"M1HitRegistry") then
        return false,"Hitbox hộp đã thay đổi"
    end
    if not resolveCombatRemotes() then return false,combatRemote.status end
    local ok,err=pcall(function()
        combatRemote.register:FireServer(0.1)
        combatRemote.hit:FireServer(hit)
    end)
    if not ok then
        combatRemote.register,combatRemote.hit=nil,nil
        combatRemote.status="Combat remote lỗi • "..short(err,80)
    end
    return ok,ok and "Đã gửi đòn vào hitbox" or combatRemote.status
end
function combat.usingR2()
    return combat.r2 or (battle and battle.target and battle.target.r2) or false
end
local function combatMode()
    return config.AttackNoAnimation or (config.FastAttack and (combat.usingR2() or combat.controller~=nil))
end
function combat.interval()
    return config.FastAttack and config.FastAttackInterval or config.MobAttackInterval
end
-- WeaponToolClient also accepts ButtonR2. Keep NPC input separate from the
-- gift click and let the game handle weapon cooldowns and hit detection.
function combat.useR2(reason,target)
    local state=target or combat
    if state.r2 then return end
    state.r2=true
    nextMobHit=math.max(nextMobHit,combat.lastSwing+combat.interval())
    log("COMBAT","Quái • R2 • "..short(reason,150))
end
function combat.release()
    if not combat.held then return end
    combat.held=nil
    local ok,err=pcall(function() input:SendKeyEvent(false,Enum.KeyCode.ButtonR2,false,game) end)
    if not ok then log("COMBAT","Lỗi nhả R2 • "..short(err,90)) end
end
function combat.press()
    if combat.held then return false,"Chờ nhả R2" end
    local ok,err=pcall(function() input:SendKeyEvent(true,Enum.KeyCode.ButtonR2,false,game) end)
    if not ok then return false,"Không gửi được R2 • "..short(err,90) end
    local token={}
    combat.held=token
    task.delay(0.05,function() if combat.held==token then combat.release() end end)
    return true
end
function api.SetFastAttack(value)
    config.FastAttack=value==true
    if not config.FastAttack then
        combat.release()
        nextMobHit=math.max(nextMobHit,combat.lastSwing+config.MobAttackInterval)
    end
end
local function retryReadiness(reason)
    combat.util=nil
    combat.utilRetry=os.clock()+5
    if not combat.fallback then log("COMBAT",reason.." • Để game kiểm tra hồi chiêu") end
    combat.fallback=true
end
local function loadReadiness(now)
    if not config.FastAttack or combat.util or combat.utilLoading or now<combat.utilRetry then return end
    local mod=childPath(RS,"Modules","CombatUtil")
    if not mod then retryReadiness("Chưa có CombatUtil"); return end
    combat.utilLoading=true
    task.spawn(function()
        local ok,util=pcall(require,mod)
        combat.utilLoading=false
        if not alive then return end
        if ok and type(util)=="table" and type(util.CanAttack)=="function" then
            combat.util=util
        else
            retryReadiness("Không tải được CombatUtil")
        end
    end)
end
local function loadCombat(now)
    if combat.usingR2() then return end
    if combat.controller then loadReadiness(now); return end
    if combat.loading or now<combat.retryAt then return end
    combat.retryAt=now+3
    local module=childPath(RS,"Controllers","CombatController")
    if not module then
        combat.error="Chờ CombatController"
        combat.retryAt=now+0.5
        return
    end
    combat.loading=true
    task.spawn(function()
        local ok,controller=pcall(require,module)
        combat.loading=false
        if not alive then return end
        if ok and type(controller)=="table" and type(controller.Attack)=="function" then
            combat.controller,combat.error=controller,nil
            loadReadiness(os.clock())
        else
            combat.error="Không tải được CombatController"
            combat.useR2(combat.error.." • "..short(controller,100))
        end
    end)
end
-- Poll local readiness while a valid target is in reach. CombatController
-- remains responsible for applying the weapon's normal cooldown and hit tests.
local function swingAtMob(target,tool,root,now)
    local fast=combatMode()
    if config.AttackNoAnimation then
        if pressed or hold or not alive or not enabled or not battle or battle.target~=target
            or root.Parent~=player.Character or tool.Parent~=player.Character then return end
        local h,part=livingNPC(target.model)
        if not h or h~=enemies[target.model] or not allowedMob(target.model)
            or (root.Position-part.Position).Magnitude>config.AttackRange then return end
        if not resolveCombatRemotes() then status=combatRemote.status; return end
        local ok,err=pcall(function()
            combatRemote.register:FireServer(0)
            combatRemote.hit:FireServer(part,{})
        end)
        if not ok then
            combatRemote.register,combatRemote.hit=nil,nil
            combatRemote.status="Combat remote lỗi • "..short(err,80)
            status=combatRemote.status
            nextMobHit=now+1
            return
        end
        target.lastSent=now
        target.attempts=(target.attempts or 0)+1
        combat.lastSwing=now
        nextMobHit=now+combat.interval()
        return
    end
    if tool.Enabled==false or pressed or hold then return end
    local ui=game:GetService("UserInputService")
    if ui and ui:GetFocusedTextBox() then status="Đang nhập văn bản"; return end
    if fast and combat.util and not combat.usingR2() then
        local weapon=tool.ToolTip
        if weapon=="Fighting Style" then weapon="Melee" end
        local ok,ready=pcall(combat.util.CanAttack,combat.util,player.Character,weapon)
        if not ok then
            if contains(ready,"cannot require") then
                combat.useR2("CanAttack • "..short(ready,110))
            else
                retryReadiness("CanAttack • "..short(ready,100))
            end
            return
        end
        if not combatMode() then return end
        if combat.fallback then
            combat.fallback=false
            log("COMBAT","Fast Attack đã sẵn sàng")
        end
        if not ready then return end
    end
    if not alive or not enabled or not battle or battle.target~=target
        or root.Parent~=player.Character or tool.Parent~=player.Character then return end
    local h,part=livingNPC(target.model)
    if not h or h~=enemies[target.model] or not allowedMob(target.model)
        or (root.Position-part.Position).Magnitude>config.AttackRange then return end
    if combat.usingR2() then
        local sent,why=combat.press()
        if not sent then
            status=why
            nextMobHit=now+0.3
            if target.blocked~=why then log("COMBAT",why); target.blocked=why end
            return
        end
        target.blocked=nil
    else
        local ok,err=pcall(combat.controller.Attack,combat.controller,tool)
        if not ok then
            if alive and battle and battle.target==target then
                combat.useR2("Attack • "..short(err,110))
                nextMobHit=now+combat.interval()
            end
            return
        end
        target.firstTry=target.firstTry or now
    end
    target.lastSent=now
    target.attempts=(target.attempts or 0)+1
    combat.lastSwing=now
    nextMobHit=now+combat.interval()
end
local function attackMob(model,root,hum,dt,now)
    local h,part=livingNPC(model)
    if not part or enemies[model]~=h then return end
    if not battle.target or battle.target.humanoid~=h then
        mouseUp()
        combat.release()
        focus=nil
        battle.target={model=model,humanoid=h,hp=h.Health,started=now,progress=now,closest=math.huge}
        log("MOB",model.Name.." • HP "..math.ceil(h.Health))
    end
    local target=battle.target
    if not config.AttackNoAnimation then loadCombat(now) end
    if not config.AttackNoAnimation and not combat.controller and not combat.usingR2() then
        if now-target.started<2 then
            flyTo(root,hum,part.Position+Vector3.new(0,config.HoverHeight,2),dt,part.Position)
            status=combat.error or "Đang tải CombatController"
            return
        end
        combat.useR2("Chưa có CombatController",target)
    end
    local pos=part.Position
    local distance=(root.Position-pos).Magnitude
    if h.Health<target.hp then
        if target.lastSent and not target.confirmed then
            log("COMBAT",model.Name.." • HP "..math.ceil(target.hp).." → "..math.ceil(h.Health))
            target.confirmed=true
        end
        target.damageAt,target.firstTry=now,nil
    end
    target.hp=h.Health
    if distance<target.closest-1 then target.closest,target.progress=distance,now end
    if distance>config.AttackRange then
        target.damageAt,target.firstTry=nil,nil
    else
        target.damageAt=target.damageAt or now
        target.progress,target.closest=now,distance
    end
    if now-(target.damageAt or target.progress)>config.NoDamageTimeout then
        retry[model],battle.target=now+4,nil
        log("MOB",model.Name.." • HP "..math.ceil(h.Health).." • "..(target.attempts or 0).." lần đánh • Thử lại sau 4 giây")
        return
    end
    if not config.AttackNoAnimation and target.firstTry and now-target.firstTry>=2 and not combat.usingR2() then
        combat.useR2(model.Name.." • Attack không làm giảm HP",target)
    end
    -- Lower to normal melee reach if the higher position misses.
    local height=target.height or config.HoverHeight
    if target.damageAt and now-math.max(target.damageAt,target.adjusted or 0)>2 and height>4 then
        height=height>7 and 7 or 4
        target.height=height
        target.adjusted=now
    end
    flyTo(root,hum,pos+Vector3.new(0,height,target.adjusted and 4 or 2),dt,pos)
    local fast=combatMode()
    status=(config.AttackNoAnimation and "Attack No Animation • "
        or fast and "Fast Attack • " or "Dọn quái • ")
        ..(not config.AttackNoAnimation and combat.usingR2() and "R2 • " or "")
        ..model.Name.." • HP "..math.ceil(h.Health)
    if combat.busy or now<nextMobHit or (not fast and distance>config.AttackRange) then return end
    local tool,reason=equip(player.Character,hum)
    if not tool then status=reason; return end
    if (root.Position-part.Position).Magnitude>config.AttackRange then return end
    if fast then nextMobHit=now+0.04 end
    combat.busy=true
    local ok,err=pcall(swingAtMob,target,tool,root,now)
    combat.busy=false
    if not ok and alive then
        log("COMBAT",short(err,120))
        nextMobHit=now+1
    end
end

local function isGift(item)
    return item:IsA("Tool") and (contains(item.Name,"holiday gift")
        or contains(getFruitOriginalName(item),"holiday gift") or contains(item.Name,"Quà Ngày Lễ")
        or item.Name=="Gift" or item.Name=="Tặng Quà"
        or (contains(item.Name,"gift") and item:FindFirstChild("ConsumeEvent",true)~=nil))
end
local function inventory()
    local found = {}
    for _,bag in pairs({player.Character,player:FindFirstChildOfClass("Backpack")}) do
        if bag then
            for _,item in ipairs(bag:GetChildren()) do
                if isGift(item) then found[item] = true end
            end
        end
    end
    return found
end

-- Store fruits already in the backpack or in hand, using EvenMagnetFarm's
-- OriginalName and server/inventory confirmation. This job never drives movement.
local fruitStore = {records = weak(), nextScan = 0, status = "Chờ trái"}
do
    local function ownedByPlayer(item)
        local parent = item.Parent
        return parent ~= nil and (parent == player.Character or parent == player:FindFirstChildOfClass("Backpack"))
    end

    local function fruitTool(item)
        if not item:IsA("Tool") or not item:FindFirstChild("Handle") or isGift(item) then return false end
        local kind = tostring(item.ToolTip or ""):lower()
        if kind == "melee" or kind == "fighting style" or kind == "sword" or kind == "gun" then return false end
        return contains(kind, "fruit") or contains(item.Name, "fruit")
    end

    local function findFruit(now, backpack, character)
        for _, container in pairs({backpack, character}) do
            for _, item in ipairs(container:GetChildren()) do
                local record = fruitStore.records[item]
                if fruitTool(item) and (not record or (not record.blocked and now >= record.retryAt)) then
                    local storageName = getFruitOriginalName(item)
                    if storageName then return item, storageName end
                    fruitStore.records[item] = {attempts = 0, retryAt = now + config.StoreRetryDelay}
                    fruitStore.status = "Chờ OriginalName"
                end
            end
        end
    end

    local function inventoryCount(remote, storageName)
        local ok, rows = pcall(function() return remote:InvokeServer("getInventoryFruits") end)
        if not ok or type(rows) ~= "table" then return nil end
        local count = 0
        for _, row in pairs(rows) do
            if type(row) == "table" and row.Name == storageName then count = count + 1 end
        end
        return count
    end

    local function rejects(response)
        if response == false then return true end
        if type(response) == "table" then
            if response.Success == false or response.Stored == false then return true end
            response = response.ErrorMessage or response.Message
        end
        return type(response) == "string" and (contains(response, "full") or contains(response, "maximum")
            or contains(response, "cannot store") or contains(response, "already have") or contains(response, "not stored"))
    end

    local function confirms(response)
        if response == true then return true end
        if type(response) == "table" then return response.Success == true or response.Stored == true end
        if type(response) ~= "string" then return false end
        local text = response:lower()
        return text == "success" or text == "stored" or text == "stored."
            or contains(text, "stored successfully") or contains(text, "successfully stored")
    end

    function fruitStore.step(now, character, humanoid)
        if not config.StoreFruit or fruitStore.job or battle or npc or hold or pressed or now < fruitStore.nextScan then return end
        fruitStore.nextScan = now + 0.5
        local item, storageName = findFruit(now, player:FindFirstChildOfClass("Backpack"), character)
        if not item then return end
        local remote = childPath(RS, "Remotes", "CommF_")
        if not remote or not remote:IsA("RemoteFunction") then
            fruitStore.status = "Chờ CommF_"
            fruitStore.nextScan = now + 2
            return
        end
        local record = fruitStore.records[item] or {attempts = 0, retryAt = 0}
        fruitStore.records[item] = record
        fruitStore.job = item
        fruitStore.status = "Đang kiểm tra " .. short(item.Name, 80)
        task.spawn(function()
            local ran, err = pcall(function()
                local before = inventoryCount(remote, storageName)
                local hour = eventHour(serverNow())
                if not alive or not enabled or not config.StoreFruit or battle or npc or hold or pressed
                    or (config.Collect and hour and ledger.collected ~= hour)
                    or (config.AutoBuso and not character:FindFirstChild("HasBuso"))
                    or character ~= player.Character or humanoid.Health <= 0 or not ownedByPlayer(item) then
                    fruitStore.status = "Chờ lượt lưu"
                    return
                end
                record.attempts = record.attempts + 1
                record.retryAt = os.clock() + config.StoreRetryDelay
                fruitStore.status = "Đang lưu " .. short(item.Name, 80)
                local ok, response = pcall(function() return remote:InvokeServer("StoreFruit", storageName, item) end)
                if not alive then return end
                local rejected = ok and rejects(response)
                if ok and not rejected then
                    local deadline = os.clock() + 0.5
                    while alive and ownedByPlayer(item) and os.clock() < deadline do task.wait(0.1) end
                end
                if not alive then return end
                local stillOwned = ownedByPlayer(item)
                local confirmed = ok and not rejected and not stillOwned and confirms(response)
                if ok and not rejected and not confirmed and not stillOwned and before ~= nil then
                    local after = inventoryCount(remote, storageName)
                    confirmed = after ~= nil and after > before
                end
                if not alive then return end
                if confirmed then
                    stats.fruitsStored = stats.fruitsStored + 1
                    fruitStore.status = "Đã lưu " .. short(item.Name, 80)
                    if config.WebhookOnStore then notifyDiscord("Đã lưu trái", item.Name) end
                else
                    record.blocked = rejected or (ok and stillOwned) or record.attempts >= config.StoreAttempts
                    fruitStore.status = (record.blocked and "Bỏ qua " or "Sẽ thử lại ") .. short(item.Name, 80)
                end
                log("STORE", fruitStore.status)
            end)
            fruitStore.job = nil
            if alive and not ran then
                record.retryAt = os.clock() + config.StoreRetryDelay
                record.blocked = record.attempts >= config.StoreAttempts
                fruitStore.status = "Lỗi lưu trái"
                log("STORE", fruitStore.status .. " • " .. short(err, 100))
            end
        end)
    end
end

-- Same client-side inventory source as RealKid Plain_Inv_GetInventory.
-- Resolve the material by storage key, never by a reward ID.
local itemMeta={}
local function ownedCount(name,kind)
    local module=assert(RS:FindFirstChild("ItemReplicationService"),"ItemReplicationService")
    local keysModule=assert(module:FindFirstChild("KEYS"),"KEYS")
    local cfgModule=assert(RS:FindFirstChild("ItemConfig"),"ItemConfig")
    local service,keys,cfg=require(module),require(keysModule),require(cfgModule)
    local items=service:GetItems(keys.IS_OWNED)
    assert(type(items)=="table","Kho chưa tải")
    local count,id=0,nil
    for _,entry in pairs(items) do
        if type(entry)=="table" and entry.Value and entry.ItemId then
            local meta=itemMeta[entry.ItemId]
            if not meta then
                local ok,index=pcall(function() return cfg.match(entry.ItemId):unwrap().Index end)
                if ok and type(index)=="table" then
                    meta={name=index.StorageKey or index.DebugLabel,kind=index.IdType}
                    itemMeta[entry.ItemId]=meta
                end
            end
            if meta and meta.name==name and (not kind or kind==meta.kind) then
                local n=1
                if meta.kind=="Material" then
                    n=tonumber(service:ReadItem(keys.QUANTITY,entry.ItemId,entry.NetworkedUID)) or 0
                end
                count=count+n
                id=entry.ItemId
            end
        end
    end
    return count,id
end

-- Holiday Gifts use the equipped tool and a separate server command. Fruit
-- storage must never handle these tools.
local giftStore = {records = weak(), nextScan = 0, status = "Chờ quà"}
local function ownsGift(item, character)
    local parent = item.Parent
    return parent ~= nil and (parent == character or parent == player:FindFirstChildOfClass("Backpack"))
end
local function giftAcceptedResponse(response)
    if response == false then return false end
    if type(response) == "table" then
        if response.Success == false or response.Stored == false then return false end
        if response.Success == true or response.Stored == true then return true end
        response = response.ErrorMessage or response.Message
    end
    if type(response) == "string" then
        if contains(response,"full") or contains(response,"maximum")
            or contains(response,"cannot") or contains(response,"already")
            or contains(response,"failed") or contains(response,"not stored")
            or contains(response,"không") then return false end
    end
    return true
end
local function giftLimitReached(response)
    if type(response)=="table" then
        response=response.ErrorMessage or response.Message or response.Reason or response.Error
    end
    if type(response)~="string" then return false end
    return contains(response,"full") or contains(response,"maximum")
        or contains(response,"limit") or contains(response,"capacity")
        or contains(response,"max gifts") or contains(response,"đầy")
        or contains(response,"giới hạn")
end
function giftStore.step(now, character, humanoid)
    if giftStore.job then
        if now < giftStore.job.busyUntil then return true end
        if not giftStore.job.timedOut then
            giftStore.job.timedOut = true
            giftStore.status = "Lệnh lưu quà chưa phản hồi"
            log("GIFT",giftStore.status)
        end
        return false
    end
    if not config.StoreGift or not enabled or not alive or npc or hold or fruitStore.job
        or now < giftStore.nextScan then return false end
    giftStore.nextScan = now + 0.5
    local item
    for candidate in pairs(inventory()) do
        local record = giftStore.records[candidate]
        if not record or (not record.blocked and now >= record.retryAt) then
            item = candidate
            break
        end
    end
    if not item then return false end
    local record = giftStore.records[item] or {attempts = 0, retryAt = 0}
    giftStore.records[item] = record
    local remote = childPath(RS,"Remotes","CommF_")
    if record.mode~="open" and (not remote or not remote:IsA("RemoteFunction")) then
        giftStore.status = "Chờ CommF_ để lưu quà"
        giftStore.nextScan = now + 2
        return false
    end
    local job = {item = item, busyUntil = now + 8}
    giftStore.job = job
    giftStore.status = "Đang cất " .. short(item.Name,80)
    combat.release()
    mouseUp()
    releaseMovement()
    task.spawn(function()
        local ran, err = pcall(function()
            if not alive or not enabled or not config.StoreGift or character ~= player.Character
                or humanoid.Health <= 0 or not ownsGift(item,character) then return end
            if item.Parent ~= character then
                humanoid:EquipTool(item)
                task.wait(0.25)
            end
            if not alive or not enabled or not config.StoreGift or character ~= player.Character
                or humanoid.Health <= 0 or item.Parent ~= character then
                giftStore.status = "Chờ cầm quà"
                record.retryAt = os.clock() + config.GiftRetryDelay
                return
            end
            local function openGift()
                local consume=item:FindFirstChild("ConsumeEvent",true)
                if not consume or not consume:IsA("RemoteFunction") then
                    record.blocked=true
                    giftStore.status="Kho quà đầy • Thiếu ConsumeEvent để mở "..short(item.Name,60)
                    return
                end
                record.openAttempts=(record.openAttempts or 0)+1
                record.retryAt=os.clock()+config.GiftRetryDelay
                giftStore.status="Kho quà đầy • Đang mở "..short(item.Name,60)
                local opened, result=pcall(function() return consume:InvokeServer("Use") end)
                if opened then
                    local deadline=os.clock()+1.5
                    while alive and ownsGift(item,character) and os.clock()<deadline do task.wait(0.1) end
                end
                if not alive then return end
                if opened and result~=false and not ownsGift(item,character) then
                    stats.giftsOpened=stats.giftsOpened+1
                    record.blocked=true
                    giftStore.status="Kho quà đầy • Đã mở "..short(item.Name,60)
                else
                    record.blocked=record.openAttempts>=config.GiftAttempts or not ownsGift(item,character)
                    giftStore.status=(record.blocked and "Không mở được " or "Thử lại mở ")
                        ..short(item.Name,60).." ("..record.openAttempts.."/"..config.GiftAttempts..")"
                end
            end
            if record.mode=="open" then
                openGift()
                log("GIFT",giftStore.status)
                return
            end
            local before
            local counted, amount = pcall(ownedCount,"Holiday Gift")
            if counted then before = amount end
            record.attempts = record.attempts + 1
            record.retryAt = os.clock() + config.GiftRetryDelay
            local ok, response, detail = pcall(function() return remote:InvokeServer("StoreHolidayGift") end)
            if not alive then return end
            if ok and giftAcceptedResponse(response) then
                local deadline = os.clock() + 1.5
                while alive and ownsGift(item,character) and os.clock() < deadline do task.wait(0.1) end
            end
            if not alive then return end
            local stillOwned = ownsGift(item,character)
            local confirmed = ok and giftAcceptedResponse(response) and not stillOwned
            if ok and not confirmed and before ~= nil then
                local afterOk, after = pcall(ownedCount,"Holiday Gift")
                confirmed = afterOk and after > before
            end
            if confirmed then
                stats.giftsStored = stats.giftsStored + 1
                record.blocked = true
                giftStore.status = "Đã cất " .. short(item.Name,80)
            elseif stillOwned and ok and (giftLimitReached(response) or giftLimitReached(detail)) then
                record.mode="open"
                openGift()
            else
                record.blocked = not stillOwned or record.attempts >= config.GiftAttempts
                giftStore.status = (record.blocked and "Không cất được " or "Thử lại lưu ")
                    .. short(item.Name,80) .. " (" .. record.attempts .. "/" .. config.GiftAttempts .. ")"
                if not ok then giftStore.status = giftStore.status .. " • " .. short(response,80) end
            end
            log("GIFT",giftStore.status)
        end)
        giftStore.job = nil
        if alive and not ran then
            record.retryAt = os.clock() + config.GiftRetryDelay
            record.blocked = record.attempts >= config.GiftAttempts
            giftStore.status = "Lỗi lưu quà • " .. short(err,100)
            log("GIFT",giftStore.status)
        end
    end)
    return giftStore.job ~= nil and now < job.busyUntil
end
local function endHold()
    local h=hold
    if not h then return end
    hold=nil
    if h.key then pcall(function() input:SendKeyEvent(false,h.key,false,game) end)
    else pcall(function() h.prompt:InputHoldEnd() end) end
end
local function promptAction(prompt,attempt)
    if hold or not prompt.Enabled or not live(prompt) then return false end
    local h={prompt=prompt}
    local key=prompt.KeyboardKeyCode
    local ui=game:GetService("UserInputService")
    if ui and ui:GetFocusedTextBox() then return false end
    -- Use the actual interaction key first, then try the prompt's hold API.
    if attempt%2==1 and key and key==Enum.KeyCode.E then
        if pcall(function() input:SendKeyEvent(true,key,false,game) end) then h.key=key end
    end
    if not h.key and not pcall(function() prompt:InputHoldBegin() end) then return false end
    hold=h
    task.delay(prompt.HoldDuration+0.18,function() if hold==h then endHold() end end)
    log("PICKUP",(h.key and "Giữ E" or "Giữ nút Mở").." • Lần "..attempt)
    return true
end
local function onPad(part,pad)
    if not pad or not pad:IsA("BasePart") then return false end
    local delta=pad.CFrame:PointToObjectSpace(part.Position)
    return math.abs(delta.X)<=pad.Size.X/2 and math.abs(delta.Z)<=pad.Size.Z/2
end
local function findDrop(pos,now)
    local origin = workspace:FindFirstChild("_WorldOrigin")
    if not origin then return end
    local pad=workspace:FindFirstChild("PresentPad")
    local best,dist = nil,math.huge
    for _,gift in ipairs(origin:GetChildren()) do
        local box,base=gift:FindFirstChild("Box"),gift:FindFirstChild("Root")
        if (box or base) and (retry[gift] or 0)<=now then
            local prompt=gift:FindFirstChildWhichIsA("ProximityPrompt",true)
            if prompt and not prompt.Enabled then
                prompt=nil
                for _,p in ipairs(gift:GetDescendants()) do
                    if p:IsA("ProximityPrompt") and p.Enabled then prompt=p; break end
                end
            end
            local part=prompt and prompt:FindFirstAncestorWhichIsA("BasePart") or anchor(box) or anchor(base)
            if not prompt and base and base:IsA("BasePart") and base.CanTouch
                and base:FindFirstChildOfClass("TouchTransmitter") then part=base end
            local inBounds=part and (onPad(part,pad) or (not pad and gift.Name=="Present"))
            local touch=part and part.CanTouch and part:FindFirstChildOfClass("TouchTransmitter")
            if inBounds and (prompt or touch) then
                local d=(pos-part.Position).Magnitude
                if d<dist then
                    best,dist={o=gift,part=part,prompt=prompt},d
                end
            end
        end
    end
    return best
end
local function island()
    if config.IslandPosition then return config.IslandPosition end
    -- The island location can stream in before the pad used for the gift drop.
    local pad=workspace:FindFirstChild("PresentPad")
    if pad and pad:IsA("BasePart") then return pad.Position+Vector3.new(0,4,0) end
    local pole=childPath(workspace,"_WorldOrigin","Locations","North Pole")
    if pole and pole:IsA("BasePart") then return pole.Position+Vector3.new(0,12,0) end
end
local function visible(o)
    while o and o~=pg do
        if o:IsA("GuiObject") and not o.Visible or o:IsA("ScreenGui") and not o.Enabled then return false end
        o = o.Parent
    end
    return o==pg
end
local function clickButton(b,onDown)
    if not b or not b.Active or not visible(b) or b.AbsoluteSize.X<1 or b.AbsoluteSize.Y<1 then
        return false,"Chờ nút hiện và cho phép bấm"
    end
    local center = b.AbsolutePosition+b.AbsoluteSize/2
    for _,fraction in ipairs({0.5,0.25,0.75}) do
        local x=b.AbsolutePosition.X+b.AbsoluteSize.X*fraction
        for _,hit in ipairs(pg:GetGuiObjectsAtPosition(x,center.Y)) do
            if hit:IsA("GuiButton") and hit~=b then break end
            if hit==b or hit:IsDescendantOf(b) then return clickAt(x,center.Y,onDown) end
            if hit.Active then break end
        end
    end
    return false,"Nút "..b.Name.." bị che"
end
local function compass()
    local b=childPath(pg,"HUDRoot","Root","HUD","CoreSafeArea","Compass","Dial","Events","Event_Christmas Event")
    local hud=pg:FindFirstChild("HUDRoot")
    b=b or (hud and hud:FindFirstChild("Event_Christmas Event",true))
    if b and b:IsA("GuiButton") and visible(b) then return b end
end
local function collectStep(root,hum,dt,now,t)
    local hour = eventHour(t)
    if not config.Collect or not hour or ledger.collected==hour then endHold(); visit=nil; drop=nil; return false end
    if not visit or visit.hour~=hour then
        endHold()
        visit={hour=hour,checkAt=0,shortcut=0,attempts=weak()}
        drop=nil
    end
    if visit.finish and now>=visit.finish and not drop then
        ledger.collected=hour
        releaseMovement()
        return false
    end
    if drop and (drop.before or drop.touchBag) then
        local previous=drop.before or drop.touchBag
        for item in pairs(inventory()) do
            if not previous[item] then
                endHold()
                stats.picked = stats.picked+1
                retry[drop.o],drop,visit.finish = math.huge,nil,now+6
                log("PICKUP",item.Name)
                if config.WebhookOnPickup then notifyDiscord("Đã nhặt quà giờ", item.Name) end
                return true
            end
        end
        if drop.before then
            if now<drop.timeout then
                status=hold and "Đang giữ nút Mở" or "Kiểm tra quà trong ba lô"
                return true
            end
            endHold()
            if drop.prompt and live(drop.prompt) and drop.prompt.Enabled and (visit.attempts[drop.o] or 0)%2==1 then
                drop.before,drop.arrived=nil,nil
                log("PICKUP","Nút Mở còn hiện • Thử lại")
            else
                retry[drop.o],drop,visit.checkAt=now+4,nil,now
                log("PICKUP","Chưa nhận quà • Tìm hộp khác trên sân")
            end
        end
    end
    if drop and (not live(drop.part) or (drop.prompt and
        (not live(drop.prompt) or not drop.prompt.Enabled))) then drop=nil end
    if now>=visit.checkAt then
        visit.checkAt=now+0.4
        drop=drop or findDrop(root.Position,now)
        visit.pos=island() or visit.pos
    end
    if drop then
        status="Nhặt quà trên đảo"
        local prompt=drop.prompt
        local pos=drop.part.Position
        if prompt and prompt.Parent and prompt.Parent:IsA("Attachment") then pos=prompt.Parent.WorldPosition end
        local range=prompt and prompt.MaxActivationDistance or 1
        if range<=0 then retry[drop.o],drop=now+2,nil; return true end
        if not prompt then
            drop.touchBag=drop.touchBag or inventory()
            flyTo(root,hum,pos,dt)
            if (pos-root.Position).Magnitude<=1 then drop.before,drop.timeout=drop.touchBag,now+3 end
        elseif (pos-root.Position).Magnitude>math.min(4,range*0.85) then
            drop.arrived=nil
            flyTo(root,hum,pos+Vector3.new(0,0,math.min(2,range*0.4)),dt,pos)
        else
            releaseMovement()
            drop.arrived=drop.arrived or now
            if not hold and now-drop.arrived>=0.18 then
                local attempt=(visit.attempts[drop.o] or 0)+1
                local before=inventory()
                if promptAction(prompt,attempt) then
                    visit.attempts[drop.o]=attempt
                    drop.before,drop.timeout=before,now+prompt.HoldDuration+2
                else
                    drop.arrived=now+0.4
                    status="Chờ nút Mở sẵn sàng"
                end
            end
        end
    elseif visit.pos then
        status="Đến đảo • Chờ Present"
        local pad=workspace:FindFirstChild("PresentPad")
        local waitPos=visit.pos
        if pad and pad:IsA("BasePart") and not config.IslandPosition then
            waitPos=pad.Position+Vector3.new(0,root.Size.Y/2+hum.HipHeight,0)
        end
        flyTo(root,hum,waitPos,dt)
    else
        releaseMovement()
        status="Chờ vị trí đảo • Tìm nút quà trên la bàn"
        if now>=visit.shortcut then
            visit.shortcut=now+15
            if clickButton(compass()) then log("ISLAND","Đã chọn nút quà") end
        end
    end
    return true
end

-- Winter26Gacha: one Candy roll, in range of the dealer, subject to server checks.
local WINTER_BOX, DEALER, COST = "Winter26Gacha", "Blox Fruit Gacha", 250
local cafe = sea==2 and Vector3.new(-382,74,356) or nil
local spinEvent, spinConnection
local function onWinterSpin(data)
    if type(data)~="table" or data.BoxName~=WINTER_BOX or type(data.Winners)~="table" then return end
    local rewards={}
    for _,v in ipairs(data.Winners) do
        if type(v)=="table" then
            rewards[#rewards+1]=tostring(v.DisplayName or v.StorageName or v.ItemId or "?")
        end
    end
    if #rewards==0 then return end
    local now=serverNow()
    if ledger.lastResult and now-ledger.lastResult<2 then return end
    ledger.lastResult=now
    ledger.nextRoll=math.max(ledger.nextRoll,now+3600)
    stats.rolls=stats.rolls+1
    rollText="Đã nhận • "..table.concat(rewards," + ")
    log("WINTER",rollText)
    npc=nil
    if config.WebhookOnRandom then notifyDiscord("Winter26Gacha • Phần thưởng", table.concat(rewards, " + ")) end
end
local function watchSpin()
    local event=childPath(RS,"Modules","Net","RE/SpinGacha")
    if spinEvent==event then return end
    if spinConnection then spinConnection:Disconnect(); spinConnection=nil end
    spinEvent=event
    if event and event:IsA("RemoteEvent") then
        spinConnection=connect(event.OnClientEvent,onWinterSpin)
    end
end
local function findNpc()
    local name=config.NpcName~="" and config.NpcName or DEALER
    local o=childPath(workspace,"NPCs",name)
    if o and o:IsA("Model") and not Players:GetPlayerFromCharacter(o) then return o end
end
local function retryRoll(job,message,seconds)
    if npc~=job then return end
    rollText=message
    log("WINTER",message)
    npc,nextNpc=nil,os.clock()+(seconds or 15)
end
local function cooldownEnd(req)
    local cd=type(req)=="table" and req.Cooldown
    if type(cd)=="table" and cd.RequirementMet==false then
        return math.max(tonumber(cd.TimeEnds) or 0,serverNow()+15)
    end
end
local function checkPrice(req,id)
    -- RealKid uses the owned Candy material count. Some Check replies also
    -- include a price. Reject any conflict, including Candy Corn or a new price.
    local p=req.Price
    if p==nil then return true end
    if type(p)~="table" or p.RequirementMet==false then return false end
    if p.ItemId~=nil and tostring(p.ItemId)~=tostring(id) then return false end
    if p.Name~=nil and norm(p.Name)~="candy" then return false end
    if p.Value~=nil and tonumber(p.Value)~=COST then return false end
    if p.Current~=nil and (tonumber(p.Current) or 0)<COST then return false end
    return true
end
local function nearDealer(job)
    local h=job.character:FindFirstChildOfClass("Humanoid")
    local r=rootOf(job.character)
    local dealer=findNpc()
    local p=anchor(dealer)
    local hour=eventHour(serverNow())
    return alive and enabled and config.Roll and npc==job and player.Character==job.character
        and h and h.Health>0 and r and p and dealer==job.dealer and (p.Position-r.Position).Magnitude<=8
        and (not config.AutoBuso or job.character:FindFirstChild("HasBuso"))
        and not battle and not (config.Collect and hour and ledger.collected~=hour)
end
local function purchase(job)
    local rf=childPath(RS,"Modules","Net","RF/GachaNetworkRF")
    if not rf or not rf:IsA("RemoteFunction") then return retryRoll(job,"Chờ GachaNetworkRF") end
    local function check()
        local a,b=rf:InvokeServer({Context="Check",BoxName=WINTER_BOX,SpokeNPC=DEALER})
        if type(a)=="table" then return a end
        if type(b)=="table" then return b end
    end
    if not nearDealer(job) then return retryRoll(job,"Chờ đứng gần NPC",5) end
    local req=check()
    if npc~=job then return end
    if not req then return retryRoll(job,"Chưa có phản hồi Check") end
    local untilTime=cooldownEnd(req)
    if untilTime then
        ledger.nextRoll=math.max(ledger.nextRoll,untilTime)
        return retryRoll(job,"NPC đang hồi lượt",0)
    end
    if req.RequirementsMet~=true or (type(req.PaidRandomItemsRestricted)=="table"
        and req.PaidRandomItemsRestricted.Value==true) then
        return retryRoll(job,short(req.ErrorMessage or "Chưa đủ điều kiện quay",100),30)
    end
    local amount,id=ownedCount("Candy","Material")
    if amount<COST or not id or not checkPrice(req,id) then
        return retryRoll(job,"Chưa xác nhận đủ 250 Candy",15)
    end
    if not nearDealer(job) or os.clock()>job.deadline or serverNow()<ledger.nextRoll then
        return retryRoll(job,"Đã hủy lượt kiểm tra cũ",5)
    end
    -- Reserve the full hour before yielding. A lost response must not cause a second purchase.
    local lock=serverNow()+3600
    ledger.nextRoll=lock
    job.sent=true
    job.deadline=os.clock()+12
    stats.attempts=stats.attempts+1
    rollText="Đã gửi 1 lượt • Chờ kết quả"
    log("WINTER",rollText.." • Candy trước quay "..amount)
    local accepted,details=rf:InvokeServer({Context="Purchase",BoxName=WINTER_BOX})
    if npc~=job then return end -- SpinGacha can arrive before the request returns.
    if accepted==false then
        if ledger.nextRoll==lock then ledger.nextRoll=cooldownEnd(details) or 0 end
        local why=type(details)=="table" and details.ErrorMessage
        return retryRoll(job,short(why or "NPC từ chối lượt quay",100),30)
    end
    if accepted==true then
        rollText="NPC đã nhận lượt • Chờ thưởng"
        local after=check()
        local ends=cooldownEnd(after)
        if alive and ends then ledger.nextRoll=math.max(ledger.nextRoll,ends) end
    else
        rollText="Chưa rõ kết quả • Không gửi lại"
    end
    if npc==job then npc=nil end
end
local function rollStep(root,hum,dt,now,t)
    if not config.Roll then npc=nil; return false end
    if t<ledger.nextRoll or now<nextNpc then
        if npc and not npc.sent then npc=nil end
        if npc and now>npc.deadline then npc=nil; rollText="Chưa thấy kết quả • Đã khóa lượt" end
        return npc~=nil
    end
    if not npc then
        local job={character=player.Character,phase="balance",deadline=now+10}
        npc=job
        rollText="Đang kiểm tra Candy"
        task.spawn(function()
            local ok,count=pcall(ownedCount,"Candy","Material")
            if npc~=job then return end
            if not ok then return retryRoll(job,"Chờ kho vật liệu • "..short(count,70)) end
            if count<COST then return retryRoll(job,"Candy "..count.."/250",10) end
            job.phase,job.deadline="travel",os.clock()+110
            rollText="Candy "..count.." • Tới NPC"
        end)
        releaseMovement()
        return true
    end
    local job=npc
    if now>job.deadline or job.character~=player.Character then
        retryRoll(job,"Hết thời gian • "..job.phase,15)
        return false
    end
    if job.phase~="travel" then return true end
    local model=findNpc()
    local p=anchor(model)
    local pos=p and p.Position or config.NpcPosition or cafe
    if not pos then retryRoll(job,"Chờ NPC Blox Fruit Gacha",20); return false end
    status="Đến Blox Fruit Gacha"
    if not p or (root.Position-pos).Magnitude>7 then
        flyTo(root,hum,p and (p.CFrame*CFrame.new(0,0,5)).Position or pos,dt,pos)
        if not p and (root.Position-pos).Magnitude<12 then job.deadline=math.min(job.deadline,now+10) end
        job.arrived=nil
        return true
    end
    releaseMovement()
    job.arrived=job.arrived or now
    if now-job.arrived<0.5 then return true end
    job.phase,job.deadline,job.dealer="Check",now+12,model
    rollText="Đang kiểm tra điều kiện quay"
    task.spawn(function()
        local ok,err=pcall(purchase,job)
        if not ok and npc==job then
            log("ERROR",short(err,120))
            retryRoll(job,job.sent and "Chưa rõ kết quả • Đã khóa lượt" or "Lỗi kiểm tra tại NPC",15)
        end
    end)
    return true
end
local function patrol(root,hum,now,dt)
    if not config.Patrol or #route==0 then releaseMovement(); status="Chờ hộp quà"; return end
    local point=route[waypoint]
    status="Tìm hộp • "..point[1]
    local pos=point[2]+Vector3.new(0,10,0)
    flyTo(root,hum,pos,dt)
    if (root.Position-pos).Magnitude<=6 then
        waitAt=waitAt or now+1
        if now>=waitAt then waypoint,waitAt=waypoint%#route+1,nil end
    else waitAt=nil end
end
function api.SetOption(k,value)
    if k=="FastAttack" then api.SetFastAttack(value); return end
    if k=="Enabled" then api.SetEnabled(value); return end
    if type(config[k])~="boolean" or k=="IslandPosition" or k=="NpcPosition" then return end
    config[k]=value==true
    if k=="FarmBoxes" and not config.FarmBoxes then
        battle,focus,enemies,recentBoxes=nil,nil,weak(),{}
        combat.release()
        mouseUp()
    end
    if k=="Collect" and not config.Collect then endHold(); visit,drop=nil,nil end
    if k=="Roll" then npc,nextNpc=nil,0 end
    if k=="StoreGift" then giftStore.nextScan=0 end
    if k=="StoreFruit" then fruitStore.nextScan=0 end
    if k=="AutoSelectTeam" then readiness.resetTeam() end
    if k=="AutoBuso" then readiness.resetBuso() end
end
local viewingLog=false
local function step(dt)
    watchSpin()
    if not enabled or viewingLog then return end
    local now = os.clock()
    if not readiness.teamStep(now) then
        combat.release()
        mouseUp()
        endHold()
        releaseMovement()
        status = readiness.team.status
        return
    end
    local character=player.Character
    local root=rootOf(character)
    local hum=character and character:FindFirstChildOfClass("Humanoid")
    if not root or not hum or hum.Health<=0 then
        combat.release()
        releaseMovement(); status="Chờ nhân vật"; return
    end
    if not readiness.busoStep(character, hum, now) then
        combat.release()
        mouseUp()
        endHold()
        releaseMovement()
        status = readiness.buso.status
        return
    end
    -- Let the pickup detector see a newly collected tool before it leaves the bag.
    if (giftStore.job or not (drop and (drop.before or drop.touchBag)))
        and giftStore.step(now, character, hum) then
        status = giftStore.status
        return
    end
    local t=serverNow()
    local event=eventHour(t)
    if config.Collect and event and ledger.collected~=event and battle then
        -- Do not spend the whole drop window chasing a distant or stuck enemy.
        combat.release()
        mouseUp()
        battle,focus,enemies,recentBoxes=nil,nil,weak(),{}
    end
    if now>=nextScan then
        loadGiftConfig(now)
        nextScan=now+(battle and 0.1 or 0.25)
        if battle or not (config.Collect and event and ledger.collected~=event) then
            scanMobs(now,root.Position)
        end
    end
    if battle and battle.box and not validBox(battle.box) then
        mouseUp()
        local hp=health(battle.box)
        if not live(battle.box) or brokenBox(battle.box) or (hp and hp<=0) then stats.boxes=stats.boxes+1 end
        closeBox(now)
        focus=nil
        log("BOX","Hộp mất hoặc hết máu")
    end
    if battle then
        local mob=nextMob(root.Position,now)
        if not mob then combat.release() end
        if mob then
            if npc and not npc.sent then npc=nil end
            attackMob(mob,root,hum,dt,now)
            return
        elseif battle.box then
            attackBox(battle.box,validBox(battle.box),root,hum,dt,now)
            return
        end
        battle,focus,enemies=nil,nil,weak()
    end
    if collectStep(root,hum,dt,now,t) then focus,npc=nil,nil; return end
    if rollStep(root,hum,dt,now,t) then focus=nil; return end
    if not giftStore.job then fruitStore.step(now, character, hum) end
    if config.FarmBoxes then
        local o=focus and focus.o
        if not validBox(o) then
            if now>=(api.searchAt or 0) then
                api.searchAt=now+0.35
                o=findBox(root.Position,now)
            else o=nil end
        end
        if o then attackBox(o,validBox(o),root,hum,dt,now); return end
        focus=nil
        patrol(root,hum,now,dt)
    else releaseMovement(); status="Đang chờ lịch sự kiện" end
end

local function reset()
    readiness.resetTeam()
    readiness.resetBuso()
    combat.release()
    mouseUp()
    endHold()
    releaseMovement()
    battle,focus,visit,drop,npc=nil,nil,nil,nil,nil
    enemies,recentBoxes=weak(),{}
    nextScan,nextNpc,nextBoxHit,nextMobHit=0,0,0,0
    fruitStore.nextScan=0
    giftStore.nextScan=0
end
function api.SetEnabled(value)
    if enabled and value~=true then
        log("PAUSE",string.format("Hộp %d • Nhặt %d • Quay %d",stats.boxes,stats.picked,stats.rolls))
        log("LAST",status)
    end
    enabled=value==true
    reset()
    status=enabled and "Đang quét" or "Đã dừng"
    log("STATE",status)
end
function api.GetLogText()
    local now=os.clock()
    local report={
        string.format("WinterGiftFarm %s | Sea %s | +%.1fs | %d events",version,tostring(sea or "?"),now-startedAt,#logs),
        "enabled="..tostring(enabled).." | "..short(status,180).." | webhook="..describeWebhook(),
        "team="..(readiness.selectedTeam() or config.Team).." | "..readiness.team.status.." | buso="..readiness.buso.status,
        "box=RegisterHit | combat="..(config.AttackNoAnimation and "No Animation" or config.FastAttack and "Fast" or "Normal")
            .." | input="..(config.AttackNoAnimation and "RegisterHit"
                or combat.usingR2() and "R2" or combat.controller and "Controller" or "Waiting")
            .." | interval="..tostring(combat.interval())
            .." | attempts="..tostring(battle and battle.target and battle.target.attempts or 0),
        string.format("boxes=%d kills=%d picked=%d rolls=%d giftsStored=%d giftsOpened=%d fruitsStored=%d",
            stats.boxes,stats.kills,stats.picked,stats.rolls,stats.giftsStored,stats.giftsOpened,stats.fruitsStored),
        "storeGift="..(config.StoreGift and giftStore.status or "Tắt"),
        "storeFruit="..(config.StoreFruit and fruitStore.status or "Tắt"),
    }
    for _,v in ipairs(logs) do
        report[#report+1]=string.format("+%.2fs [%s] %s",v.time-startedAt,v.kind,v.text)
    end
    local result=table.concat(report,"\n")
    -- Mask player paths in error messages. Never include the game console or chat.
    if player.Name and player.Name~="" then
        result=result:gsub("%f[%w_]"..player.Name.."%f[^%w_]","<player>")
    end
    return result
end
function api.CopyLog()
    local report=api.GetLogText()
    local write=env.setclipboard or setclipboard or env.toclipboard or toclipboard
    if type(write)=="function" then
        local ok,result=pcall(write,report)
        if ok and result~=false then return true end
    end
    return false,report
end
function api.GetState()
    return {enabled=enabled,status=status,roll=rollText,stats=stats,
        webhook=describeWebhook(),
        storeGift=config.StoreGift,giftStoreStatus=config.StoreGift and giftStore.status or "Tắt",
        storeFruit=config.StoreFruit,store=config.StoreFruit and fruitStore.status or "Tắt",
        team=readiness.selectedTeam(),wantedTeam=config.Team,teamStatus=readiness.team.status,
        autoBuso=config.AutoBuso,busoStatus=readiness.buso.status,
        fastAttack=config.FastAttack,fastReady=combatMode(),attackNoAnimation=config.AttackNoAnimation,
        mobInput=config.AttackNoAnimation and "RegisterHit"
            or combat.usingR2() and "R2" or combat.controller and "Controller" or "Waiting",
        nextRoll=ledger.nextRoll,island=island(),logs=logs}
end
function api.Destroy()
    if not alive then return end
    alive,enabled=false,false
    reset()
    for _,c in ipairs(connections) do c:Disconnect() end
    if gui then gui:Destroy() end
    if env.WinterGiftFarm==api then env.WinterGiftFarm=nil end
end

local function watchDisconnect()
    local guiService = game:GetService("GuiService")
    local teleportService = game:GetService("TeleportService")
    local placeId = game.PlaceId
    local retryDelays = {5, 15, 30}
    local reconnectable = {[266] = true, [277] = true, [278] = true, [279] = true}
    local attempt = 0
    local waiting = false
    local requestPending = false

    local function disconnectCode()
        local ok, code = pcall(function() return guiService:GetErrorCode().Value end)
        if ok then return code end
    end

    local function scheduleRetry()
        if not alive or not enabled or not config.AutoRejoin or waiting or requestPending then return end
        local code = disconnectCode()
        if not reconnectable[code] then return end
        local delay = retryDelays[attempt + 1]
        if not delay then
            log("REJOIN", "Đã thử vào lại " .. #retryDelays .. " lần")
            return
        end
        waiting = true
        log("REJOIN", string.format("Mã Roblox %d • Thử vào lại sau %d giây", code, delay))
        task.delay(delay, function()
            waiting = false
            if not alive or not enabled or not config.AutoRejoin or not reconnectable[disconnectCode()] then return end
            attempt = attempt + 1
            requestPending = true
            local ok, err = pcall(function() teleportService:Teleport(placeId) end)
            if not ok and requestPending and alive then
                requestPending = false
                log("REJOIN", "Không vào lại được • " .. short(err, 100))
                scheduleRetry()
            end
        end)
    end

    local ok = pcall(function()
        assert(disconnectCode() ~= nil)
        connect(guiService.UiMessageChanged, scheduleRetry)
    end)
    if not ok then
        if config.AutoRejoin then log("REJOIN", "Máy khách không cho đọc mã ngắt kết nối") end
        return
    end
    connect(teleportService.TeleportInitFailed, function(who, result, _, failedPlaceId)
        if who ~= player or failedPlaceId ~= placeId or not requestPending then return end
        requestPending = false
        log("REJOIN", "Roblox từ chối yêu cầu vào lại • " .. tostring(result))
        if result == Enum.TeleportResult.Failure or result == Enum.TeleportResult.Flooded
            or result == Enum.TeleportResult.GameFull then
            scheduleRetry()
        else
            attempt = #retryDelays
        end
    end)
    scheduleRetry()
end

local function mount()
    gui=Instance.new("ScreenGui")
    gui.Name,gui.ResetOnSpawn,gui.DisplayOrder="WinterGiftFarmUI",false,1000
    gui.IgnoreGuiInset,gui.ZIndexBehavior,gui.Parent=true,Enum.ZIndexBehavior.Sibling,pg
local UIS = game:GetService("UserInputService")
local C = {
    bg = Color3.fromRGB(3, 20, 35), card = Color3.fromRGB(4, 28, 47),
    cyan = Color3.fromRGB(0, 218, 255), line = Color3.fromRGB(12, 89, 125),
    text = Color3.fromRGB(228, 243, 255), muted = Color3.fromRGB(142, 188, 224),
    green = Color3.fromRGB(0, 241, 130), yellow = Color3.fromRGB(255, 207, 0),
    red = Color3.fromRGB(225, 15, 62), button = Color3.fromRGB(5, 43, 81),
}
local panel = Instance.new("Frame")
local panelHeight=444
panel.Name, panel.Size = "WinterGiftDashboard", UDim2.fromOffset(560, panelHeight)
panel.AnchorPoint, panel.Position = Vector2.new(0.5, 0.5), UDim2.fromScale(0.5, 0.5)
panel.BackgroundColor3, panel.BorderSizePixel = C.bg, 0
panel.Active, panel.ClipsDescendants, panel.Parent = true, true, gui
local scale = Instance.new("UIScale")
scale.Parent = panel
local function rounded(parent, radius, color, thickness)
    local corner = Instance.new("UICorner")
    corner.CornerRadius, corner.Parent = UDim.new(0, radius), parent
    if color then
        local outline = Instance.new("UIStroke")
        outline.Color, outline.Thickness, outline.Parent = color, thickness or 1, parent
    end
end
rounded(panel, 16, C.cyan, 2)
local function text(parent, value, x, y, w, h, size, color, bold)
    local label = Instance.new("TextLabel")
    label.Position, label.Size = UDim2.fromOffset(x, y), UDim2.fromOffset(w, h)
    label.Text, label.TextSize = value, size or 16
    label.TextColor3, label.BackgroundTransparency = color or C.text, 1
    label.Font = bold and Enum.Font.GothamBold or Enum.Font.Gotham
    label.TextWrapped, label.TextXAlignment = true, Enum.TextXAlignment.Left
    label.Parent = parent
    return label
end
local function card(parent, x, y, w, h)
    local frame = Instance.new("Frame")
    frame.Position, frame.Size = UDim2.fromOffset(x, y), UDim2.fromOffset(w, h)
    frame.BackgroundColor3, frame.BorderSizePixel, frame.Parent = C.card, 0, parent
    rounded(frame, 10, C.line, 1)
    return frame
end
local function button(parent, label, x, y, w, h, color)
    local item = Instance.new("TextButton")
    item.Position, item.Size = UDim2.fromOffset(x, y), UDim2.fromOffset(w, h)
    item.Text, item.Font, item.TextSize = label, Enum.Font.GothamBold, 18
    item.BackgroundColor3, item.TextColor3 = color or C.button, C.text
    item.BorderSizePixel, item.Parent = 0, parent
    rounded(item, 9, C.cyan, 1)
    return item
end
local header = Instance.new("Frame")
header.Name, header.Size, header.BackgroundTransparency = "DragHandle", UDim2.new(1, 0, 0, 54), 1
header.Active, header.Parent = true, panel
local title="WINTER  •  GIFTS   "..version
local titleLabel = text(header, title, 20, 9, 268, 34, 21, C.text, true)
local copyButton=button(header,"Copy log",296,10,100,32)
copyButton.TextSize=14
local onLabel = text(header, "● ON", 405, 10, 68, 32, 20, C.green, true)
local minimize = button(header, "−", 476, 10, 32, 32)
local topClose = button(header, "×", 516, 10, 32, 32)
local body = Instance.new("Frame")
body.Name, body.Size, body.BackgroundTransparency = "DashboardBody", UDim2.fromScale(1, 1), 1
body.Parent = panel
-- Keep header above the transparent body so drag/minimize/close remain clickable.
header.ZIndex = 3
for _, child in ipairs(header:GetChildren()) do if child:IsA("GuiObject") then child.ZIndex = 4 end end
local summary=card(body,18,64,524,60)
local counters=text(summary,"",12,6,506,48,17,C.text,true)
local info=card(body,18,134,524,143)
local actionLabel=text(info,"",12,4,500,33,16,C.cyan,true)
local eventLabel=text(info,"",12,39,500,30,15,C.text)
local rollLabel=text(info,"",12,70,500,35,15,C.yellow)
local readinessLabel=text(info,"",12,105,500,29,14,C.muted)
local switches={}
for i,spec in ipairs({
    {"FarmBoxes","Đánh hộp"},{"Collect","Nhặt quà giờ"},{"Roll","Random 250 kẹo"},
    {"StoreGift","Lưu quà"},{"StoreFruit","Lưu trái"},
}) do
    local opt,label=spec[1],spec[2]
    local b=button(body,label,18+(i-1)*106,290,100,39)
    b.TextSize=14
    switches[opt]={b,label}
    connect(b.Activated,function() api.SetOption(opt,not config[opt]) end)
end
local toggle=button(body,"",18,339,142,46)
local fastButton=button(body,"",168,339,172,46)
fastButton.TextSize=15
connect(fastButton.Activated,function() api.SetFastAttack(not config.FastAttack) end)
local mark=button(body,"",348,339,194,46)
mark.TextSize=15
connect(mark.Activated,function()
    local r=rootOf(player.Character)
    if config.IslandPosition then config.IslandPosition=false
    elseif r then config.IslandPosition=r.Position end
    ledger[mapKey]=config.IslandPosition
    visit=nil
end)
local note=text(body,"",19,394,522,39,14,C.muted)
connect(toggle.Activated,function() api.SetEnabled(not enabled) end)
connect(topClose.Activated,api.Destroy)
local collapsed, dragging, dragInput, dragStart, startPosition = false, false, nil, nil, nil
local copiedUntil=0
local manual=Instance.new("TextBox")
manual.Name,manual.Visible,manual.ClearTextOnFocus="WinterLogText",false,false
manual.Position,manual.Size=UDim2.fromOffset(18,112),UDim2.fromOffset(524,314)
manual.MultiLine,manual.TextWrapped,manual.ClipsDescendants=true,true,true
manual.TextXAlignment,manual.TextYAlignment=Enum.TextXAlignment.Left,Enum.TextYAlignment.Top
manual.TextColor3,manual.BackgroundColor3,manual.TextSize=C.text,C.card,14
manual.Text,manual.Parent="",panel
rounded(manual,9,C.line,1)
local hint=text(panel,"Chọn tất cả (Ctrl+A) rồi sao chép (Ctrl+C). Đóng log để tiếp tục.",18,60,524,45,15,C.yellow,true)
hint.Visible=false
local cameraConnection
local function viewport()
    return workspace.CurrentCamera and workspace.CurrentCamera.ViewportSize or Vector2.new(1280, 720)
end
local function fitPanel()
    local size = viewport()
    if size.X < 40 or size.Y < 40 then return end
    -- Same scale in expanded/collapsed states prevents position jumps on reopening.
    scale.Scale = math.min(1, (size.X - 24) / 560, (size.Y - 24) / panelHeight)
    local half = Vector2.new(560, collapsed and 54 or panelHeight) * scale.Scale / 2
    local x = panel.Position.X.Scale * size.X + panel.Position.X.Offset
    local y = panel.Position.Y.Scale * size.Y + panel.Position.Y.Offset
    panel.Position = UDim2.fromOffset(
        math.clamp(x, half.X + 8, size.X - half.X - 8),
        math.clamp(y, half.Y + 8, size.Y - half.Y - 8))
end
local function setCollapsed(value)
    collapsed = value
    body.Visible = not collapsed and not viewingLog
    panel.Size = UDim2.fromOffset(560, collapsed and 54 or panelHeight)
    minimize.Text = collapsed and "+" or "−"
    titleLabel.Text = collapsed and (title.." | @" .. player.Name) or title
    titleLabel.TextSize = collapsed and 14 or 21
    fitPanel()
end
local restoreCollapsed=false
local function closeLog()
    manual:ReleaseFocus()
    viewingLog,manual.Visible,hint.Visible=false,false,false
    manual.Text=""
    setCollapsed(restoreCollapsed)
    render()
end
connect(minimize.Activated,function()
    if viewingLog then closeLog() else setCollapsed(not collapsed) end
end)
connect(copyButton.Activated,function()
    if viewingLog then closeLog(); return end
    local copied,report=api.CopyLog()
    if copied then
        copiedUntil=os.clock()+2.5
    else
        copiedUntil=0
        restoreCollapsed,viewingLog=collapsed,true
        combat.release()
        mouseUp()
        endHold()
        releaseMovement()
        setCollapsed(false)
        manual.Text,manual.Visible,hint.Visible=report,true,true
        manual:CaptureFocus()
        manual.CursorPosition,manual.SelectionStart=#report+1,1
    end
    render()
end)
local function bindCamera()
    if cameraConnection then cameraConnection:Disconnect() end
    local camera = workspace.CurrentCamera
    if camera then cameraConnection = connect(camera:GetPropertyChangedSignal("ViewportSize"), fitPanel) end
    fitPanel()
end
connect(workspace:GetPropertyChangedSignal("CurrentCamera"), bindCamera)
bindCamera()
connect(header.InputBegan, function(input)
    local kind = input.UserInputType
    if kind ~= Enum.UserInputType.MouseButton1 and kind ~= Enum.UserInputType.Touch then return end
    if input.Position.X >= copyButton.AbsolutePosition.X then return end
    dragging, dragInput, dragStart, startPosition = true, input, input.Position, panel.Position
end)
connect(UIS.InputChanged, function(input)
    if not dragging or not dragStart then return end
    if input.UserInputType ~= Enum.UserInputType.MouseMovement and input ~= dragInput then return end
    local delta = input.Position - dragStart
    panel.Position = UDim2.fromOffset(startPosition.X.Offset + delta.X, startPosition.Y.Offset + delta.Y)
    fitPanel()
end)
connect(UIS.InputEnded, function(input)
    if input == dragInput or input.UserInputType == Enum.UserInputType.MouseButton1 then
        dragging, dragInput, dragStart, startPosition = false, nil, nil, nil
    end
end)
render=function()
    local t=serverNow()
    local copied=os.clock()<copiedUntil
    copyButton.Text=viewingLog and "Đóng log" or (copied and "Đã copy ✓" or "Copy log")
    copyButton.TextColor3=copied and C.green or C.text
    onLabel.Text=viewingLog and "DỪNG" or (enabled and "BẬT" or "TẮT")
    onLabel.TextColor3=viewingLog and C.yellow or (enabled and C.green or C.red)
    toggle.Text=enabled and "DỪNG" or "TIẾP TỤC"
    fastButton.Text="Fast Attack  "..(config.FastAttack and (not config.AttackNoAnimation and combat.usingR2() and "R2" or "BẬT") or "TẮT")
    fastButton.TextColor3=config.FastAttack and C.green or C.muted
    mark.Text=config.IslandPosition and "Xóa mốc đảo" or "Đánh dấu đảo tại đây"
    for k,pair in pairs(switches) do
        pair[1].Text=pair[2]..(config[k] and "  ✓" or "  –")
        pair[1].TextColor3=config[k] and C.green or C.muted
    end
    counters.Text=string.format("Hộp %d  •  Quái %d  •  Nhặt %d  •  Quay %d\nLưu quà %d  •  Mở %d  •  Lưu trái %d",
        stats.boxes,stats.kills,stats.picked,stats.rolls,stats.giftsStored,stats.giftsOpened,stats.fruitsStored)
    actionLabel.Text=status
    local event,at=eventHour(t)
    if event and ledger.collected==event then
        local nextAt=tonumber(workspace:GetAttribute("ChristmasPresentsAt"))
        at=nextAt and nextAt>t and nextAt or at+3600
    end
    local secs=math.max(0,math.ceil(at-t))
    eventLabel.Text=(secs==0 and "Đang thả quà" or string.format("Thả quà sau %02d:%02d",math.floor(secs/60),secs%60))
        .."    •    "..(island() and "Đã thấy mốc đảo" or "Chưa thấy mốc đảo")
    rollLabel.Text=not config.Roll and "Tắt vòng quay" or (ledger.nextRoll>t
        and ("Chờ "..math.ceil((ledger.nextRoll-t)/60).." phút • "..rollText) or rollText)
    readinessLabel.Text="Team: "..(readiness.selectedTeam() or ("Chờ "..config.Team))
        .."  •  "..readiness.buso.status
    note.Text=logs[#logs] and logs[#logs].text or "Kéo thanh tiêu đề để di chuyển • Thu nhỏ bằng nút −"
end
render()
end
env.WinterGiftFarm=api
mount()
watchDisconnect()
connect(player.CharacterRemoving,reset)
connect(RunService.Stepped,function()
    if not enabled or not moveRoot or not player.Character then return end
    for _,part in ipairs(player.Character:GetDescendants()) do
        if part:IsA("BasePart") then
            if collisionState[part]==nil then collisionState[part]=part.CanCollide end
            part.CanCollide=false
        end
    end
end)
local redraw,lastError=0,-math.huge
connect(RunService.Heartbeat,function(dt)
    local ok,err=pcall(step,dt)
    if not ok and os.clock()-lastError>3 then
        lastError=os.clock()
        releaseMovement()
        log("ERROR",tostring(err))
        warn("[WinterGiftFarm] "..tostring(err))
    end
    if os.clock()>=redraw then redraw=os.clock()+0.3; render() end
end)
return api

