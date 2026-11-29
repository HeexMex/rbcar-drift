-- ============================================================
-- DRIFT CAR из модели 2107 (asset 9035096618) | только у тебя
-- E - сесть/выйти | WASD - ехать | SPACE - ручник (дрифт)
-- F - сброс | G - сменить перёд/зад | H - гудок | X - убрать
-- ============================================================

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local ContextActionService = game:GetService("ContextActionService")
local TweenService = game:GetService("TweenService")
local InsertService = game:GetService("InsertService")

local player = Players.LocalPlayer
local camera = workspace.CurrentCamera
local character = player.Character or player.CharacterAdded:Wait()
local humanoid = character:WaitForChild("Humanoid")
local root = character:WaitForChild("HumanoidRootPart")

-- ==========================================
-- НАСТРОЙКИ
-- ==========================================
local CAR_OPTIONS = {
	{
		key = "2107",
		name = "ВАЗ 2107",
		assetId = 9035096618,
		accent = Color3.fromRGB(74, 134, 232),
	},
	{
		key = "priora",
		name = "LADA Priora",
		assetId = 99769554380145,
		accent = Color3.fromRGB(93, 214, 135),
	},
	{
		key = "bmw_m5_f90",
		name = "BMW M5 F90 CS",
		assetId = 110894181943813,
		accent = Color3.fromRGB(74, 160, 255),
	},
	{
		key = "toyota_mark_2",
		name = "Toyota Mark 2",
		assetId = 1561263492,
		accent = Color3.fromRGB(224, 120, 73),
		invertFront = true,
	},
	{
		key = "skoda_octavia",
		name = "Škoda Octavia",
		assetId = 14201702432,
		accent = Color3.fromRGB(88, 184, 112),
		invertFront = true,
	},
}

if _G.DriftCarCleanup then pcall(_G.DriftCarCleanup) end

local activeCleanup
local function startCar(option)
local ASSET_ID = option.assetId

-- Свои звуки (если в модели нет своих). Вставь ID из Creator Store -> Audio.
-- Пример: engine = "123456789" (зацикленный звук мотора)
local SOUND_IDS = {
	engine = "",   -- луп мотора
	screech = "",  -- визг шин при дрифте (луп)
	backfire = "", -- хлопки выхлопа
	turbo = "",    -- свист / сброс турбины
	horn = "",     -- гудок
}

local CFG = {
	maxSpeed = 130,
	maxReverse = 40,
	accel = 85,
	brake = 120,
	coast = 18,
	gripNormal = 7,
	gripPowerSlide = 3,
	gripHandbrake = 1.1,
	maxYaw = 2.7,
	driftThreshold = 14,
	accent = option.accent,
}

local connections = {}
local driving = false
local driftScore, driftTimer, currentYaw = 0, 0, 0
local frontSign = 1 -- 1: перёд машины = -Z шасси, -1: перёд = +Z
local sounds = {}

-- ==========================================
-- ЗАГРУЗКА МОДЕЛИ
-- ==========================================
local carModel = Instance.new("Model")
carModel.Name = "LocalDriftCar"

local function modelWeight(model)
	local weight = 0
	for _, d in ipairs(model:GetDescendants()) do
		if d:IsA("BasePart") then
			weight += d.Size.X * d.Size.Y * d.Size.Z
		end
	end
	return weight
end

-- Некоторые ассеты отдают несколько моделей. Берём крупнейшую — это сама машина,
-- а не вторую копию, тюнинг-комплект или служебный контейнер.
local function attachVehicle(objects)
	local bestModel, bestWeight
	for _, object in ipairs(objects) do
		if object:IsA("Model") then
			local weight = modelWeight(object)
			if not bestModel or weight > bestWeight then
				bestModel, bestWeight = object, weight
			end
		end
	end
	if bestModel then
		bestModel.Parent = carModel
		return true
	end
	for _, object in ipairs(objects) do
		object.Parent = carModel
	end
	return #objects > 0
end

local loaded = false
local okGet, objs = pcall(function() return game:GetObjects("rbxassetid://" .. ASSET_ID) end)
if okGet and type(objs) == "table" and #objs > 0 then
	loaded = attachVehicle(objs)
else
	local okIns, res = pcall(function() return InsertService:LoadAsset(ASSET_ID) end)
	if okIns and res then
		loaded = attachVehicle(res:GetChildren())
	end
end

local function collectParts()
	local list = {}
	for _, d in ipairs(carModel:GetDescendants()) do
		if d:IsA("BasePart") then table.insert(list, d) end
	end
	return list
end

local parts = collectParts()
if #parts == 0 then loaded = false end

if not loaded then
	warn("[DriftCar] Не удалось загрузить модель " .. ASSET_ID .. ", ставлю простую запасную машину.")
	local body = Instance.new("Part")
	body.Name = "Body"
	body.Size = Vector3.new(6.2, 1.4, 12)
	body.Color = Color3.fromRGB(30, 30, 38)
	body.Material = Enum.Material.Metal
	body.CFrame = CFrame.new(0, 0, 0)
	body.Parent = carModel
	local cab = Instance.new("Part")
	cab.Name = "Cabin"
	cab.Size = Vector3.new(5, 1.3, 5)
	cab.Color = Color3.fromRGB(20, 22, 28)
	cab.Transparency = 0.25
	cab.CFrame = CFrame.new(0, 1.35, 1)
	cab.Parent = carModel
	parts = collectParts()
end

-- Безопасность: убираем все скрипты из чужой модели
for _, d in ipairs(carModel:GetDescendants()) do
	if d:IsA("LuaSourceContainer") then d:Destroy() end
end

-- Достаём звуки модели (если есть)
local function classify(s)
	local n = (s.Name .. " " .. (s.Parent and s.Parent.Name or "")):lower()
	if n:find("skid") or n:find("screech") or n:find("drift") or n:find("tire") or n:find("squeal") then return "screech" end
	if n:find("backfire") or n:find("pop") or n:find("exhaust") then return "backfire" end
	if n:find("turbo") or n:find("blow") or n:find("bov") or n:find("whistle") or n:find("flutter") then return "turbo" end
	if n:find("horn") or n:find("klaxon") then return "horn" end
	if n:find("engine") or n:find("motor") or n:find("idle") or n:find("rev") then return "engine" end
	return nil
end

local foundSounds = {}
for _, d in ipairs(carModel:GetDescendants()) do
	if d:IsA("Sound") then
		local kind = classify(d)
		if kind and not foundSounds[kind] and d.SoundId ~= "" then
			foundSounds[kind] = d
		else
			d:Destroy()
		end
	end
end

-- Убираем всё, что мешает: соединения, двигатели, констрейнты
for _, d in ipairs(carModel:GetDescendants()) do
	if d:IsA("JointInstance") or d:IsA("Constraint") or d:IsA("BodyMover") then
		d:Destroy()
	elseif d:IsA("Seat") or d:IsA("VehicleSeat") then
		d.Disabled = true
	end
end

-- ==========================================
-- ШАССИ: считаем габариты, ориентацию и перёд
-- ==========================================
local biggest, biggestVol = parts[1], 0
for _, p in ipairs(parts) do
	local v = p.Size.X * p.Size.Y * p.Size.Z
	if p.Transparency < 0.99 and v > biggestVol then
		biggest, biggestVol = p, v
	end
end

local lv = biggest.CFrame.LookVector
local snapYaw = math.round(math.atan2(-lv.X, -lv.Z) / (math.pi / 2)) * (math.pi / 2)
local frame0 = CFrame.Angles(0, snapYaw, 0)

local minV = Vector3.new(math.huge, math.huge, math.huge)
local maxV = Vector3.new(-math.huge, -math.huge, -math.huge)
local function accumulate(onlyVisible)
	for _, p in ipairs(parts) do
		if not onlyVisible or p.Transparency < 0.99 then
			local h = p.Size / 2
			for _, sx in ipairs({ -1, 1 }) do
				for _, sy in ipairs({ -1, 1 }) do
					for _, sz in ipairs({ -1, 1 }) do
						local w = p.CFrame:PointToWorldSpace(Vector3.new(sx * h.X, sy * h.Y, sz * h.Z))
						local l = frame0:PointToObjectSpace(w)
						minV = minV:Min(l)
						maxV = maxV:Max(l)
					end
				end
			end
		end
	end
end
accumulate(true)
if minV.X == math.huge then accumulate(false) end

local center = (minV + maxV) / 2
local size = maxV - minV
local worldCenter = frame0:PointToWorldSpace(center)
local chassisRot = frame0
if size.X > size.Z then -- длинная сторона должна идти вдоль Z
	chassisRot = frame0 * CFrame.Angles(0, math.pi / 2, 0)
	size = Vector3.new(size.Z, size.Y, size.X)
end
local chassisCF = CFrame.new(worldCenter) * chassisRot

-- Определяем перёд по названиям деталей (если ошибся — нажми G)
local score = 0
for _, p in ipairs(parts) do
	local n = p.Name:lower()
	local z = chassisCF:PointToObjectSpace(p.Position).Z
	if n:find("head") or n:find("front") or n:find("grill") or n:find("hood") or n:find("bonnet") then
		score += z
	elseif n:find("tail") or n:find("rear") or n:find("back") or n:find("brake") or n:find("trunk") or n:find("spoiler") or n:find("exhaust") then
		score -= z
	end
end
frontSign = (score > 0) and -1 or 1
if option.invertFront then frontSign = -frontSign end

-- Переносим машину перед игроком
local _, playerYaw = root.CFrame:ToEulerAnglesYXZ()
local spawnPos = root.Position + root.CFrame.LookVector * (size.Z / 2 + 10)
spawnPos = Vector3.new(spawnPos.X, root.Position.Y - 3 + size.Y / 2 + 0.5, spawnPos.Z)
local targetCF = CFrame.new(spawnPos) * CFrame.Angles(0, playerYaw + (frontSign == 1 and 0 or math.pi), 0)
for _, p in ipairs(parts) do
	p.CFrame = targetCF * chassisCF:ToObjectSpace(p.CFrame)
end

-- Невидимое шасси = физика и коллизия всей машины
local noFriction = PhysicalProperties.new(0.7, 0, 0, 100, 100)
local chassis = Instance.new("Part")
chassis.Name = "Chassis"
chassis.Size = size
chassis.CFrame = targetCF
chassis.Transparency = 1
chassis.CanCollide = true
chassis.Anchored = false
chassis.CustomPhysicalProperties = noFriction
chassis.Parent = carModel
carModel.PrimaryPart = chassis
carModel.Parent = workspace

for _, p in ipairs(parts) do
	p.Anchored = false
	p.CanCollide = false
	p.Massless = true
	local w = Instance.new("WeldConstraint")
	w.Part0 = chassis
	w.Part1 = p
	w.Parent = chassis
end
local body = chassis

-- Свет и дым
local headLight = Instance.new("SpotLight")
headLight.Range = 45
headLight.Angle = 70
headLight.Brightness = 2
headLight.Parent = chassis

local glow = Instance.new("PointLight")
glow.Color = CFG.accent
glow.Range = 14
glow.Brightness = 1.2
glow.Parent = chassis

local smokeAtts, smokeEmitters = {}, {}
for _, xs in ipairs({ -1, 1 }) do
	local att = Instance.new("Attachment")
	att.Parent = chassis
	table.insert(smokeAtts, att)
	att.Position = Vector3.new(xs * size.X * 0.38, -size.Y / 2 + 0.4, 0)
	local pe = Instance.new("ParticleEmitter")
	pe.Color = ColorSequence.new(Color3.fromRGB(230, 230, 235))
	pe.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1.2), NumberSequenceKeypoint.new(1, 4.5) })
	pe.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.5), NumberSequenceKeypoint.new(1, 1) })
	pe.Lifetime = NumberRange.new(0.6, 1.1)
	pe.Rate = 70
	pe.Speed = NumberRange.new(2, 5)
	pe.SpreadAngle = Vector2.new(25, 25)
	pe.Enabled = false
	pe.Parent = att
	table.insert(smokeEmitters, pe)
end

local function applyFront()
	headLight.Face = (frontSign == 1) and Enum.NormalId.Front or Enum.NormalId.Back
	for _, att in ipairs(smokeAtts) do
		att.Position = Vector3.new(att.Position.X, att.Position.Y, size.Z * 0.36 * frontSign)
	end
end
applyFront()

-- ==========================================
-- ЗВУКИ
-- ==========================================
local function setupSound(kind, looped, volume)
	local s = foundSounds[kind]
	if not s and SOUND_IDS[kind] and SOUND_IDS[kind] ~= "" then
		s = Instance.new("Sound")
		local id = tostring(SOUND_IDS[kind])
		s.SoundId = tonumber(id) and ("rbxassetid://" .. id) or id
	end
	if not s then return end
	s.Parent = chassis
	s.Looped = looped
	s.Volume = volume
	s.RollOffMaxDistance = 250
	s.Playing = false
	sounds[kind] = s
end

setupSound("engine", true, 0)
setupSound("screech", true, 0)
setupSound("backfire", false, 0.8)
setupSound("turbo", false, 0.7)
setupSound("horn", false, 0.9)

local function playOnce(kind, chance)
	local s = sounds[kind]
	if s and math.random() <= (chance or 1) then
		s.TimePosition = 0
		s:Play()
	end
end

local soundList = {}
for _, k in ipairs({ "engine", "screech", "backfire", "turbo", "horn" }) do
	table.insert(soundList, k .. (sounds[k] and " ✓" or " ✗"))
end
print("[DriftCar] Звуки: " .. table.concat(soundList, " | "))

-- ==========================================
-- HUD
-- ==========================================
local gui = Instance.new("ScreenGui")
gui.Name = "LocalDriftHUD"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.Parent = player:WaitForChild("PlayerGui")

local hud = Instance.new("CanvasGroup")
hud.Size = UDim2.new(0, 220, 0, 92)
hud.Position = UDim2.new(0.5, -110, 1, -120)
hud.BackgroundColor3 = Color3.fromRGB(26, 27, 32)
hud.BorderSizePixel = 0
hud.GroupTransparency = 1
hud.Parent = gui
Instance.new("UICorner", hud).CornerRadius = UDim.new(0, 12)
local hs = Instance.new("UIStroke", hud)
hs.Color = Color3.fromRGB(60, 62, 72)

local function hudLabel(text, y, h, size, font, color)
	local l = Instance.new("TextLabel")
	l.Size = UDim2.new(1, 0, 0, h)
	l.Position = UDim2.new(0, 0, 0, y)
	l.BackgroundTransparency = 1
	l.Text = text
	l.TextColor3 = color
	l.Font = font
	l.TextSize = size
	l.Parent = hud
	return l
end

local speedLbl = hudLabel("0", 6, 36, 30, Enum.Font.GothamBlack, Color3.fromRGB(255, 255, 255))
hudLabel("KM/H", 40, 12, 10, Enum.Font.GothamBold, Color3.fromRGB(140, 143, 163))
local driftLbl = hudLabel("E — сесть", 54, 18, 11, Enum.Font.GothamBold, Color3.fromRGB(110, 113, 128))
hudLabel("G — перёд | H — гудок | F — сброс", 72, 14, 9, Enum.Font.Gotham, Color3.fromRGB(110, 113, 128))

TweenService:Create(hud, TweenInfo.new(0.35, Enum.EasingStyle.Quart), { GroupTransparency = 0 }):Play()

-- ==========================================
-- УПРАВЛЕНИЕ
-- ==========================================
local sinkKeys = {
	Enum.KeyCode.W, Enum.KeyCode.A, Enum.KeyCode.S, Enum.KeyCode.D,
	Enum.KeyCode.Up, Enum.KeyCode.Down, Enum.KeyCode.Left, Enum.KeyCode.Right,
	Enum.KeyCode.Space,
}

local function setDriving(state)
	driving = state
	if state then
		ContextActionService:BindActionAtPriority("DriftCarSink", function()
			return Enum.ContextActionResult.Sink
		end, false, Enum.ContextActionPriority.High.Value, unpack(sinkKeys))
		camera.CameraSubject = body
		driftLbl.Text = "DRIFT 0"
		driftLbl.TextColor3 = Color3.fromRGB(140, 143, 163)
		if sounds.engine then sounds.engine:Play() end
	else
		ContextActionService:UnbindAction("DriftCarSink")
		camera.CameraSubject = humanoid
		driftLbl.Text = "E — сесть"
		driftLbl.TextColor3 = Color3.fromRGB(110, 113, 128)
		for _, pe in ipairs(smokeEmitters) do pe.Enabled = false end
		if sounds.engine then sounds.engine:Stop() end
		if sounds.screech then sounds.screech:Stop() end
	end
end

local function down(key)
	return UserInputService:IsKeyDown(key) and UserInputService:GetFocusedTextBox() == nil
end

local function resetCar()
	local look = body.CFrame.LookVector * Vector3.new(1, 0, 1)
	if look.Magnitude < 0.01 then look = Vector3.new(0, 0, -1) end
	local pos = body.Position + Vector3.new(0, 4, 0)
	carModel:PivotTo(CFrame.lookAt(pos, pos + look))
	body.AssemblyLinearVelocity = Vector3.zero
	body.AssemblyAngularVelocity = Vector3.zero
end

local function cleanup()
	if driving then setDriving(false) end
	for _, c in ipairs(connections) do c:Disconnect() end
	connections = {}
	pcall(function() ContextActionService:UnbindAction("DriftCarSink") end)
	pcall(function() camera.CameraSubject = humanoid end)
	carModel:Destroy()
	gui:Destroy()
	activeCleanup = nil
end
activeCleanup = cleanup

table.insert(connections, UserInputService.InputBegan:Connect(function(input, processed)
	if processed then return end
	local k = input.KeyCode
	if k == Enum.KeyCode.E then
		setDriving(not driving)
	elseif k == Enum.KeyCode.F then
		resetCar()
	elseif k == Enum.KeyCode.G then
		frontSign = -frontSign
		applyFront()
	elseif k == Enum.KeyCode.H then
		if sounds.horn and driving then sounds.horn:Play() end
	elseif k == Enum.KeyCode.X then
		cleanup()
	end
end))

table.insert(connections, UserInputService.InputEnded:Connect(function(input)
	if input.KeyCode == Enum.KeyCode.H and sounds.horn then sounds.horn:Stop() end
end))

-- ==========================================
-- ФИЗИКА ДРИФТА + ЗВУКИ
-- ==========================================
local lastGear, prevThrottle, enginePitch = 1, 0, 0.7

table.insert(connections, RunService.Heartbeat:Connect(function(dt)
	if not body.Parent then return end

	local vel = body.AssemblyLinearVelocity
	local flat = Vector3.new(vel.X, 0, vel.Z)
	local cf = body.CFrame
	local look = Vector3.new(cf.LookVector.X, 0, cf.LookVector.Z) * frontSign
	if look.Magnitude < 0.01 then return end
	look = look.Unit
	local right = look:Cross(Vector3.yAxis).Unit

	local throttle, steer, handbrake = 0, 0, false
	if driving then
		throttle = (down(Enum.KeyCode.W) and 1 or 0) - (down(Enum.KeyCode.S) and 1 or 0)
		steer = (down(Enum.KeyCode.A) and 1 or 0) - (down(Enum.KeyCode.D) and 1 or 0)
		handbrake = down(Enum.KeyCode.Space)
	end

	local fwdSpeed = flat:Dot(look)

	if throttle > 0 then
		flat += look * CFG.accel * dt
	elseif throttle < 0 then
		if fwdSpeed > 2 then
			flat -= look * CFG.brake * dt
		elseif fwdSpeed > -CFG.maxReverse then
			flat -= look * CFG.accel * 0.5 * dt
		end
	else
		local mag = flat.Magnitude
		if mag > 0.1 then flat -= flat.Unit * math.min(mag, CFG.coast * dt) end
	end

	local lat = flat:Dot(right)
	local speed = flat.Magnitude
	local grip = CFG.gripNormal
	if handbrake then
		grip = CFG.gripHandbrake
		if speed > 0.1 then flat -= flat.Unit * math.min(speed, 12 * dt) end
	elseif throttle > 0 and steer ~= 0 and speed > 40 then
		grip = CFG.gripPowerSlide
	end
	flat -= right * lat * math.clamp(grip * dt, 0, 1)

	if flat.Magnitude > CFG.maxSpeed then flat = flat.Unit * CFG.maxSpeed end

	speed = flat.Magnitude
	local steerStrength = math.clamp(speed / 18, 0, 1) * (1 - math.clamp(speed / CFG.maxSpeed, 0, 1) * 0.35)
	local dir = (flat:Dot(look) >= -1) and 1 or -1
	local targetYaw = steer * CFG.maxYaw * steerStrength * dir * (handbrake and 1.35 or 1)
	currentYaw += (targetYaw - currentYaw) * math.clamp(dt * 8, 0, 1)

	body.AssemblyLinearVelocity = Vector3.new(flat.X, vel.Y, flat.Z)
	body.AssemblyAngularVelocity = Vector3.new(0, currentYaw, 0)

	-- Дрифт: дым + очки
	local drifting = driving and math.abs(lat) > CFG.driftThreshold and speed > 25
	for _, pe in ipairs(smokeEmitters) do pe.Enabled = drifting end

	if drifting then
		driftScore += math.abs(lat) * dt * 10
		driftTimer = 0
		driftLbl.Text = "DRIFT " .. math.floor(driftScore)
		driftLbl.TextColor3 = CFG.accent
	elseif driving then
		driftTimer += dt
		if driftTimer > 1.2 and driftScore > 0 then
			driftScore = 0
			driftLbl.Text = "DRIFT 0"
			driftLbl.TextColor3 = Color3.fromRGB(140, 143, 163)
		end
	end

	speedLbl.Text = tostring(math.floor(speed))

	-- Звуки
	if driving then
		-- Мотор: 5 «передач», питч растёт и падает при переключении
		local sp = math.clamp(speed / CFG.maxSpeed, 0, 0.999)
		local gear = math.floor(sp * 5) + 1
		local inGear = (sp * 5) % 1
		if gear ~= lastGear then
			if gear > lastGear and throttle > 0 then playOnce("backfire", 0.4) end
			lastGear = gear
		end
		local targetPitch = 0.65 + inGear * 0.85 + (throttle > 0 and 0.12 or 0)
		enginePitch += (targetPitch - enginePitch) * math.clamp(dt * 10, 0, 1)

		if sounds.engine then
			sounds.engine.PlaybackSpeed = enginePitch
			local targetVol = 0.35 + sp * 0.3 + (throttle > 0 and 0.2 or 0)
			sounds.engine.Volume += (targetVol - sounds.engine.Volume) * math.clamp(dt * 6, 0, 1)
		end

		-- Визг шин
		if sounds.screech then
			local vol = drifting and math.clamp((math.abs(lat) - 8) / 25, 0.2, 1) * 0.9 or 0
			sounds.screech.Volume += (vol - sounds.screech.Volume) * math.clamp(dt * 12, 0, 1)
			sounds.screech.PlaybackSpeed = 0.9 + math.clamp(speed / 100, 0, 1) * 0.25
			if drifting and not sounds.screech.IsPlaying then sounds.screech:Play() end
			if not drifting and sounds.screech.Volume < 0.02 and sounds.screech.IsPlaying then sounds.screech:Stop() end
		end

		-- Сброс газа на скорости: турбина или хлопки
		if prevThrottle > 0 and throttle == 0 and speed > 45 then
			if sounds.turbo then playOnce("turbo", 1) else playOnce("backfire", 0.6) end
		end
	end
	prevThrottle = throttle
end))

print("🏎️ " .. option.name .. " загружена (видна только тебе). E — сесть. Если перёд/зад перепутаны — нажми G.")
end

-- ==========================================
-- ВЫБОР МАШИНЫ
-- ==========================================
local selectorGui = Instance.new("ScreenGui")
selectorGui.Name = "LocalDriftCarSelector"
selectorGui.ResetOnSpawn = false
selectorGui.IgnoreGuiInset = true
selectorGui.Parent = player:WaitForChild("PlayerGui")

local selectorConnections = {}
local menuRoot = Instance.new("Frame")
menuRoot.Name = "CarMenuRoot"
menuRoot.Size = UDim2.new(0, 252, 0, 391)
menuRoot.AnchorPoint = Vector2.new(1, 0)
menuRoot.Position = UDim2.new(1, -18, 0, 74)
menuRoot.BackgroundTransparency = 1
menuRoot.BorderSizePixel = 0
menuRoot.Parent = selectorGui

local openButton = Instance.new("TextButton")
openButton.Name = "OpenCarMenu"
openButton.Size = UDim2.new(0, 142, 0, 40)
openButton.Position = UDim2.new(1, -142, 0, 0)
openButton.BackgroundColor3 = Color3.fromRGB(26, 27, 32)
openButton.BorderSizePixel = 0
openButton.Text = "🚗  МАШИНЫ"
openButton.TextColor3 = Color3.fromRGB(245, 245, 248)
openButton.TextSize = 13
openButton.Font = Enum.Font.GothamBold
openButton.Parent = menuRoot
Instance.new("UICorner", openButton).CornerRadius = UDim.new(0, 10)
local openStroke = Instance.new("UIStroke")
openStroke.Color = Color3.fromRGB(74, 134, 232)
openStroke.Transparency = 0.25
openStroke.Parent = openButton

local menu = Instance.new("Frame")
menu.Name = "CarMenu"
menu.Size = UDim2.new(0, 252, 0, 343)
menu.Position = UDim2.new(0, 0, 0, 48)
menu.BackgroundColor3 = Color3.fromRGB(26, 27, 32)
menu.BorderSizePixel = 0
menu.Visible = false
menu.Parent = menuRoot
Instance.new("UICorner", menu).CornerRadius = UDim.new(0, 12)
local menuStroke = Instance.new("UIStroke")
menuStroke.Color = Color3.fromRGB(60, 62, 72)
menuStroke.Parent = menu

local title = Instance.new("TextLabel")
title.Size = UDim2.new(1, -28, 0, 32)
title.Position = UDim2.new(0, 14, 0, 9)
title.BackgroundTransparency = 1
title.Text = "ВЫБОР МАШИНЫ"
title.TextXAlignment = Enum.TextXAlignment.Left
title.TextColor3 = Color3.fromRGB(245, 245, 248)
title.TextSize = 13
title.Font = Enum.Font.GothamBold
title.Parent = menu

local dragHandle = Instance.new("TextButton")
dragHandle.Name = "DragHandle"
dragHandle.Size = UDim2.new(0, 34, 0, 32)
dragHandle.Position = UDim2.new(1, -43, 0, 9)
dragHandle.BackgroundTransparency = 1
dragHandle.Text = "⠿"
dragHandle.TextColor3 = Color3.fromRGB(150, 154, 168)
dragHandle.TextSize = 22
dragHandle.Font = Enum.Font.GothamBold
dragHandle.Parent = menu

local selectedLabel = Instance.new("TextLabel")
selectedLabel.Size = UDim2.new(1, -28, 0, 18)
selectedLabel.Position = UDim2.new(0, 14, 1, -27)
selectedLabel.BackgroundTransparency = 1
selectedLabel.TextXAlignment = Enum.TextXAlignment.Left
selectedLabel.TextColor3 = Color3.fromRGB(150, 154, 168)
selectedLabel.TextSize = 10
selectedLabel.Font = Enum.Font.Gotham
selectedLabel.Parent = menu

local function addCarButton(option, order)
	local button = Instance.new("TextButton")
	button.Name = option.key
	button.Size = UDim2.new(1, -28, 0, 46)
	button.Position = UDim2.new(0, 14, 0, 39 + (order - 1) * 51)
	button.BackgroundColor3 = Color3.fromRGB(39, 41, 49)
	button.BorderSizePixel = 0
	button.Text = option.name
	button.TextColor3 = Color3.fromRGB(245, 245, 248)
	button.TextSize = 13
	button.Font = Enum.Font.GothamBold
	button.Parent = menu
	Instance.new("UICorner", button).CornerRadius = UDim.new(0, 8)

	button.MouseButton1Click:Connect(function()
		if activeCleanup then activeCleanup() end
		startCar(option)
		selectedLabel.Text = "Выбрано: " .. option.name
		openStroke.Color = option.accent
		menu.Visible = false
	end)
end

for index, option in ipairs(CAR_OPTIONS) do
	addCarButton(option, index)
end

openButton.MouseButton1Click:Connect(function()
	menu.Visible = not menu.Visible
end)

-- Перетаскивать меню можно за значок ⠿ в его правом верхнем углу.
local dragging, dragInput, dragStart, menuStart
table.insert(selectorConnections, dragHandle.InputBegan:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
		dragging = true
		dragStart = input.Position
		menuStart = menuRoot.Position
	end
end))
table.insert(selectorConnections, dragHandle.InputChanged:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
		dragInput = input
	end
end))
table.insert(selectorConnections, UserInputService.InputChanged:Connect(function(input)
	if dragging and input == dragInput then
		local delta = input.Position - dragStart
		menuRoot.Position = UDim2.new(menuStart.X.Scale, menuStart.X.Offset + delta.X, menuStart.Y.Scale, menuStart.Y.Offset + delta.Y)
	end
end))
table.insert(selectorConnections, UserInputService.InputEnded:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
		dragging = false
	end
end))

_G.DriftCarCleanup = function()
	if activeCleanup then activeCleanup() end
	for _, connection in ipairs(selectorConnections) do connection:Disconnect() end
	selectorGui:Destroy()
	_G.DriftCarCleanup = nil
end

selectedLabel.Text = "Выбрано: " .. CAR_OPTIONS[1].name
startCar(CAR_OPTIONS[1])
