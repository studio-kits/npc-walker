return function(t, modules)
	local Walker = modules.Walker
	local area = 0

	-- Each test gets its own floor, far from the others.
	local function place()
		area += 1
		local origin = Vector3.new(area * 300, 100, 0)
		local folder = Instance.new("Folder")
		folder.Name = "WalkerTest" .. area
		folder.Parent = workspace
		local function block(size: Vector3, at: Vector3): Part
			local part = Instance.new("Part")
			part.Anchored, part.Size, part.Position = true, size, origin + at
			part.TopSurface, part.BottomSurface = Enum.SurfaceType.Smooth, Enum.SurfaceType.Smooth
			part.Parent = folder
			return part
		end
		block(Vector3.new(120, 2, 120), Vector3.new(0, -1, 0))
		local function npc(at: Vector3): Model
			local model = Instance.new("Model")
			model.Name = "Npc"
			local root = Instance.new("Part")
			root.Name, root.Size, root.Position = "HumanoidRootPart", Vector3.new(2, 2, 1), origin + at + Vector3.new(0, 3, 0)
			root.Parent = model
			local humanoid = Instance.new("Humanoid")
			humanoid.RequiresNeck, humanoid.HipHeight = false, 2
			humanoid.Parent = model
			model.PrimaryPart = root
			model.Parent = folder
			return model
		end
		task.wait(0.5)
		return { origin = origin, folder = folder, block = block, npc = npc }
	end

	t.test("walks round a wall without slowing down", function()
		local p = place()
		p.block(Vector3.new(40, 12, 2), Vector3.new(0, 6, 0))
		local npc = p.npc(Vector3.new(0, 0, -25))
		task.wait(0.5)
		local walker = Walker.new(npc)
		walker:goTo(p.origin + Vector3.new(0, 0, 25))
		local slowest, began = math.huge, os.clock()
		local watch = game:GetService("RunService").Heartbeat:Connect(function()
			local toGoal = (npc.PrimaryPart.Position - (p.origin + Vector3.new(0, 0, 25))).Magnitude
			if os.clock() - began > 0.8 and toGoal > 8 and walker.state == "walking" then
				local v = npc.PrimaryPart.AssemblyLinearVelocity
				slowest = math.min(slowest, Vector3.new(v.X, 0, v.Z).Magnitude)
			end
		end)
		local ok, reason = walker:wait()
		watch:Disconnect()
		t.expect.equal(reason, nil)
		t.expect.truthy(ok)
		t.expect.truthy(walker.plans <= 2)
		if slowest < 9 then
			error(string.format("slowed down to %.1f of 16 studs a second", slowest))
		end
		walker:destroy()
		p.folder:Destroy()
	end)

	t.test("keeps up with a moving goal on a few plans", function()
		local p = place()
		local npc = p.npc(Vector3.new(-40, 0, 0))
		local began = os.clock()
		local function target()
			return p.origin + Vector3.new(-25 + 10 * (os.clock() - began), 0, 20 * math.sin(os.clock() - began))
		end
		local walker = Walker.new(npc)
		walker:follow(target)
		task.wait(5)
		t.expect.equal(walker.state, "walking")
		local gap = (npc.PrimaryPart.Position - target()).Magnitude
		if gap > 14 or walker.plans > 17 then
			error(string.format("%.1f studs behind after %d plans", gap, walker.plans))
		end
		walker:stop()
		t.expect.equal(walker.state, "idle")
		walker:destroy()
		p.folder:Destroy()
	end)

	t.test("finds another way when the path gets blocked", function()
		local p = place()
		p.block(Vector3.new(40, 12, 2), Vector3.new(-25, 6, 0))
		p.block(Vector3.new(40, 12, 2), Vector3.new(25, 6, 0))
		local npc = p.npc(Vector3.new(0, 0, -40))
		task.wait(0.5)
		local walker = Walker.new(npc)
		walker:goTo(p.origin + Vector3.new(0, 0, 30))
		task.wait(1)
		p.block(Vector3.new(12, 12, 2), Vector3.new(0, 6, 0))
		local ok, reason = walker:wait()
		t.expect.equal(reason, nil)
		t.expect.truthy(ok)
		t.expect.truthy(walker.plans >= 2)
		walker:destroy()
		p.folder:Destroy()
	end)

	t.test("says when there is no path", function()
		local p = place()
		p.block(Vector3.new(10, 2, 10), Vector3.new(0, 60, 0))
		local failed
		local walker = Walker.new(p.npc(Vector3.new(0, 0, -20)), { onFailed = function(reason) failed = reason end })
		walker:goTo(p.origin + Vector3.new(0, 62, 0))
		local ok, reason = walker:wait()
		t.expect.falsy(ok)
		t.expect.equal(reason, "no path")
		t.expect.equal(failed, "no path")
		walker:destroy()
		p.folder:Destroy()
	end)

	t.test("says when it is stuck behind something the path goes through", function()
		local p = place()
		local wall = p.block(Vector3.new(120, 30, 2), Vector3.new(0, 15, 0))
		local modifier = Instance.new("PathfindingModifier")
		modifier.PassThrough = true
		modifier.Parent = wall
		local npc = p.npc(Vector3.new(0, 0, -10))
		task.wait(0.5)
		local walker = Walker.new(npc, { stuckTime = 0.5 })
		walker:goTo(p.origin + Vector3.new(0, 0, 20))
		local ok, reason = walker:wait()
		t.expect.falsy(ok)
		t.expect.equal(reason, "stuck")
		walker:destroy()
		p.folder:Destroy()
	end)

	t.test("a new order replaces the old one", function()
		local p = place()
		local npc = p.npc(Vector3.new(0, 0, 0))
		local walker = Walker.new(npc)
		walker:goTo(p.origin + Vector3.new(40, 0, 0))
		local old
		task.spawn(function()
			old = select(2, walker:wait())
		end)
		task.wait(0.5)
		walker:goTo(p.origin + Vector3.new(0, 0, 12))
		t.expect.truthy((walker:wait()))
		task.wait()
		t.expect.equal(old, "replaced")
		t.expect.truthy((npc.PrimaryPart.Position - (p.origin + Vector3.new(0, 3, 12))).Magnitude < 5)
		walker:destroy()
		p.folder:Destroy()
	end)

	t.test("the server owns the NPC, and an anchored one is reported", function()
		local p = place()
		local npc = p.npc(Vector3.new(0, 0, 0))
		local walker = Walker.new(npc)
		walker:goTo(p.origin + Vector3.new(20, 0, 0))
		walker:wait()
		t.expect.equal(npc.PrimaryPart:GetNetworkOwner(), nil)
		npc.PrimaryPart.Anchored = true
		walker:goTo(p.origin)
		t.expect.equal(select(2, walker:wait()), "anchored")
		npc:Destroy()
		t.expect.equal(walker.state, "destroyed")
		t.expect.throws(function()
			Walker.new(Instance.new("Model"))
		end)
		p.folder:Destroy()
	end)
end
