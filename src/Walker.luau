--!strict
-- Walks an NPC along paths smoothly. It plans a new path only when it has to, and keeps walking while it plans.
--
--	local walker = Walker.new(workspace.Guard)
--	walker:follow(function() return target position end)
--	walker:goTo(Vector3.new(0, 0, 50))
--	local arrived, reason = walker:wait()

local PathfindingService = game:GetService("PathfindingService")
local RunService = game:GetService("RunService")

export type Goal = Vector3 | BasePart | Model | (() -> Vector3?)
export type Settings = {
	agent: { [string]: any }?,
	repathDistance: number?,
	minRepathTime: number?,
	arriveDistance: number?,
	stuckTime: number?,
	stuckTries: number?,
	onArrived: (() -> ())?,
	onFailed: ((reason: string) -> ())?,
	onLink: ((label: string, position: Vector3) -> ())?,
}

local DEFAULTS = {
	repathDistance = 4,
	minRepathTime = 0.3,
	arriveDistance = 3,
	stuckTime = 1,
	stuckTries = 4,
}
-- How close to a waypoint counts as reached. Turning a little early is what keeps the walk smooth.
local REACH = 1.5
-- Humanoid:MoveTo gives up after 8 seconds, so it is sent again well before that.
local RESEND = 2

local Walker = {}
Walker.__index = Walker

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

function Walker.new(model: Model, settings: Settings?)
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	local root = model:FindFirstChild("HumanoidRootPart") or model.PrimaryPart
	if not humanoid or not root then
		error(model:GetFullName() .. " needs a Humanoid and a HumanoidRootPart", 2)
	end
	local s: any = table.clone(DEFAULTS)
	for key, value in (settings or {}) :: any do
		s[key] = value
	end
	local self = setmetatable({
		model = model,
		humanoid = humanoid :: Humanoid,
		root = root :: BasePart,
		settings = s,
		state = "idle",
		reason = nil :: string?,
		plans = 0,
		_path = PathfindingService:CreatePath(s.agent),
		_points = {} :: { PathWaypoint },
		_index = 1,
		_job = 0,
		_connections = {} :: { RBXScriptConnection },
	}, Walker) :: any
	table.insert(self._connections, self._path.Blocked:Connect(function(index)
		if index >= self._index then
			self._dirty = true
		end
	end))
	table.insert(self._connections, RunService.Heartbeat:Connect(function()
		self:_step()
	end))
	table.insert(self._connections, self.humanoid.Died:Connect(function()
		self:_finish("failed", "died")
	end))
	table.insert(self._connections, model.Destroying:Connect(function()
		self:destroy()
	end))
	return self
end

function Walker._start(self: any, goal: Goal, follow: boolean)
	if self.state == "destroyed" then
		error("This walker was destroyed", 3)
	end
	self._job += 1
	self._goal, self._follow = goal, follow
	self._points, self._index, self._planGoal = {}, 1, nil
	self._dirty, self._busy, self._noPath, self._tries, self._linking = true, false, 0, 0, false
	self._sent, self._resting = nil, false
	self._checkAt, self._checkFrom = os.clock() + self.settings.stuckTime, self.root.Position
	self._nextPlan = 0
	self.state, self.reason = "walking", nil
end

-- Walks to the goal once. A newer goTo or follow replaces this one.
function Walker.goTo(self: any, goal: Goal)
	self:_start(goal, false)
end

-- Keeps after a goal that moves, until you call stop.
function Walker.follow(self: any, goal: Goal)
	self:_start(goal, true)
end

function Walker.stop(self: any)
	if self.state == "walking" then
		self:_finish("idle", "stopped")
	end
end

-- Yields until the current goTo ends. Returns true, or false and the reason.
function Walker.wait(self: any): (boolean, string?)
	local job = self._job
	while self._job == job and self.state == "walking" do
		task.wait()
	end
	if self._job ~= job then
		return false, "replaced"
	end
	return self.state == "arrived", self.reason
end

function Walker.destroy(self: any)
	if self.state == "destroyed" then
		return
	end
	self:_finish("destroyed", "destroyed")
	for _, connection in self._connections do
		connection:Disconnect()
	end
end

function Walker._halt(self: any)
	self._sent = nil
	if self.root.Parent then
		self.humanoid:MoveTo(self.root.Position)
	end
end

function Walker._finish(self: any, state: string, reason: string?)
	local was = self.state
	if was == "destroyed" then
		return
	end
	self.state, self.reason = state, reason
	if was ~= "walking" then
		return
	end
	self:_halt()
	local s = self.settings
	if state == "arrived" and s.onArrived then
		task.spawn(s.onArrived)
	elseif state == "failed" and s.onFailed then
		task.spawn(s.onFailed, reason)
	end
end

function Walker._position(self: any): Vector3?
	local goal = self._goal
	if typeof(goal) == "Vector3" then
		return goal
	elseif type(goal) == "function" then
		return goal()
	elseif goal.Parent == nil then
		return nil
	end
	return if goal:IsA("Model") then goal:GetPivot().Position else goal.Position
end

-- Finds a path in the background, so the NPC keeps walking its old one meanwhile.
function Walker._plan(self: any, goal: Vector3)
	local job = self._job
	self._busy, self._dirty = true, false
	self._nextPlan = os.clock() + self.settings.minRepathTime
	self.plans += 1
	task.spawn(function()
		local ok = pcall(function()
			self._path:ComputeAsync(self.root.Position, goal)
		end)
		if self._job ~= job or self.state ~= "walking" then
			return
		end
		self._busy = false
		if not ok or self._path.Status ~= Enum.PathStatus.Success then
			self._noPath += 1
			self._dirty = true
			self._nextPlan = os.clock() + math.min(0.3 * self._noPath, 1)
			if self._noPath >= 4 and not self._follow then
				self:_finish("failed", "no path")
			end
			return
		end
		self._noPath, self._planGoal = 0, goal
		self._points = self._path:GetWaypoints()
		-- The NPC moved while the path was being planned. Join it at the nearest stretch and don't walk back.
		local here, best, join = self.root.Position, math.huge, 2
		for i = 2, math.min(#self._points, 8) do
			local a, b = self._points[i - 1].Position, self._points[i].Position
			local along = flat(b - a)
			local t = math.clamp(flat(here - a):Dot(along) / math.max(along:Dot(along), 1e-6), 0, 1)
			local away = flat(here - a:Lerp(b, t)).Magnitude
			if away < best - 0.01 then
				best, join = away, i
			end
			if self._points[i].Action ~= Enum.PathWaypointAction.Walk then
				break
			end
		end
		self._index, self._sent = join, nil
	end)
end

-- The server has to own the NPC. When ownership jumps between players, it stutters.
function Walker._own(self: any, now: number)
	if now < (self._ownAt or 0) or not RunService:IsServer() then
		return
	end
	self._ownAt = now + 1
	if self.root:CanSetNetworkOwnership() and self.root:GetNetworkOwner() ~= nil then
		self.root:SetNetworkOwner(nil)
	elseif not self._owned and self.root:CanSetNetworkOwnership() then
		self.root:SetNetworkOwner(nil)
		self._owned = true
	end
end

function Walker._stuck(self: any, now: number, here: Vector3)
	local s = self.settings
	if now < self._checkAt then
		return
	end
	local moved = flat(here - self._checkFrom).Magnitude
	self._checkAt, self._checkFrom = now + s.stuckTime, here
	if not self._sent or self.humanoid.WalkSpeed <= 0 then
		return
	end
	if moved > 0.25 * self.humanoid.WalkSpeed * s.stuckTime then
		self._tries = 0
		return
	end
	self._tries += 1
	self._dirty = true
	if self._tries >= s.stuckTries then
		self._tries = 0
		if self._follow then
			if s.onFailed then
				task.spawn(s.onFailed, "stuck")
			end
		else
			self:_finish("failed", "stuck")
		end
	elseif self._tries >= 2 then
		self.humanoid.Jump = true
	end
end

function Walker._step(self: any)
	if self.state ~= "walking" then
		return
	end
	local now, s, here = os.clock(), self.settings, self.root.Position
	if self.root.Anchored then
		self:_finish("failed", "anchored")
		return
	end
	self:_own(now)
	if self._linking then
		self._checkAt, self._checkFrom = now + s.stuckTime, here
		return
	end
	local goal = self:_position()
	if not goal then
		if self._sent then
			self:_halt()
		end
		return
	end

	local distance = flat(goal - here).Magnitude
	-- 6 studs up or down still counts as here, because goals are often on the floor and not at hip height.
	if distance <= s.arriveDistance and math.abs(goal.Y - here.Y) < 6 then
		if not self._follow then
			self:_finish("arrived")
		elseif not self._resting then
			self._resting = true
			self:_halt()
			if s.onArrived then
				task.spawn(s.onArrived)
			end
		end
		return
	end
	if self._resting and distance < s.arriveDistance + 1 then
		return
	end
	self._resting = false

	-- A far goal may move further before it is worth a new path.
	local slack = math.max(s.repathDistance, 0.15 * distance)
	local changed = not self._planGoal or (goal - self._planGoal).Magnitude > slack
	if (changed or self._dirty) and not self._busy and now >= self._nextPlan then
		self:_plan(goal)
		if self.state ~= "walking" then
			return
		end
	end

	local points = self._points
	while self._index < #points do
		local point = points[self._index]
		local away = here - point.Position
		local back = flat(point.Position - (if self._index > 1 then points[self._index - 1].Position else here))
		local side = if back.Magnitude > 0.01 then flat(away) - back.Unit * flat(away):Dot(back.Unit) else flat(away)
		local passed = back.Magnitude > 0.01 and flat(away):Dot(back.Unit) > 0 and side.Magnitude < REACH
		if math.abs(away.Y) > 6 or not (passed or flat(away).Magnitude < REACH) then
			break
		end
		self._index += 1
		self._sent = nil
		local nextPoint = points[self._index]
		if nextPoint.Action == Enum.PathWaypointAction.Custom and s.onLink then
			local job = self._job
			self._linking = true
			self:_halt()
			task.spawn(function()
				local ok, err = pcall(s.onLink, nextPoint.Label, nextPoint.Position)
				if not ok then
					warn("[Walker] onLink failed: " .. tostring(err))
				end
				if self._job == job then
					self._linking = false
				end
			end)
			return
		end
	end

	local point = points[self._index]
	if point then
		local aim = if self._index == #points and (goal - point.Position).Magnitude < slack + 6 then goal else point.Position
		if not self._sent or (aim - self._sent).Magnitude > 1 or now >= self._resendAt then
			if point.Action == Enum.PathWaypointAction.Jump and not self._sent then
				self.humanoid.Jump = true
			end
			self.humanoid:MoveTo(aim)
			self._sent, self._resendAt = aim, now + RESEND
		end
	end
	self:_stuck(now, here)
end

return Walker
