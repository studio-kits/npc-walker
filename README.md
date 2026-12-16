# NPC Walker

NPCs that don't stop at every corner. On the same route it took 7.9 seconds instead of 9.6, and spent no time crawling at half speed. One ModuleScript.

![The usual script stops at every corner, NPC Walker doesn't](images/trail.png)

Same maze, same moving target, three runs each. Green is full speed, yellow and red are slow.

| | Time to catch up | Time spent under half speed |
| --- | --- | --- |
| Walking each waypoint with `MoveToFinished:Wait()` | 9.6 s | 0.6 to 0.8 s |
| NPC Walker | 7.9 s | 0 s |

## Use it

Copy `src/Walker.luau` into a ModuleScript in ServerScriptService, then from a server Script:

```lua
local Walker = require(game.ServerScriptService.Walker)
local walker = Walker.new(workspace.Guard)

-- Walk somewhere once
walker:goTo(workspace.Door)
local arrived, reason = walker:wait()
if not arrived then
	print("Didn't get there: " .. reason)
end

-- Chase something that moves
walker:follow(function()
	local character = workspace:FindFirstChild("PlayerName")
	return character and character:GetPivot().Position
end)
```

A goal can be a position, a part, a model, or a function that returns a position. Return `nil` and the NPC stands still.

## Why NPCs stutter

- **The path is planned again all the time**, and the NPC walks back to the first waypoint each time. The walker plans again only when the goal has moved far enough or the path is blocked, and joins the new path where the NPC is now.
- **It waits at every waypoint.** The walker turns just before it gets there.
- **It stands still while planning.** The walker keeps following the old path meanwhile.
- **The NPC changes owner.** Roblox hands nearby NPCs to players' devices. The walker keeps them on the server.

## When it can't get there

`walker:wait()` and `onFailed` give the reason:

| Reason | Meaning |
| --- | --- |
| `no path` | Nothing connects the two places, or the NPC is too big for the gap |
| `stuck` | It has a path but something is in the way, usually an invisible collider |
| `anchored` | The HumanoidRootPart is anchored, so it can't walk |
| `died` | Its health ran out |
| `replaced` | You gave it a newer order (only from `wait`) |

## Settings

Pass them as the second argument of `Walker.new`.

| Setting | Default | Meaning |
| --- | --- | --- |
| `agent` | normal character | Sizes and costs for `PathfindingService:CreatePath`, such as `{ AgentRadius = 3 }` |
| `repathDistance` | 4 | How far the goal can move before a new path, in studs. Goes up when the goal is far away |
| `minRepathTime` | 0.3 | Shortest time between two plans, in seconds |
| `arriveDistance` | 3 | How close counts as there |
| `stuckTime`, `stuckTries` | 1, 4 | How often it checks for progress, and how many bad checks mean stuck |
| `onArrived`, `onFailed(reason)` | | Called when it gets there, or can't |
| `onLink(label, position)` | | Called at a `PathfindingLink`. The NPC waits until your function returns, so open the door or climb the ladder there |

`walker:stop()` stops it, and `walker:destroy()` is automatic when the NPC is destroyed.

## Limits

- It needs a Humanoid.
- While following, it tells you it's stuck but keeps trying.
- The numbers above are from an empty test place. A busy server makes planning slower for everyone.
- It walks. What the NPC does when it gets there is up to you.

## Tests

`python scripts/make_test_place.py` builds `dist/TestPlace.rbxlx`. Open it in Studio, press Play and read the Output window. It takes about a minute, because the NPCs really walk.

Bug reports are welcome, see [CONTRIBUTING.md](CONTRIBUTING.md). Built with help from AI coding tools. Not made by or connected to Roblox. [MIT licence](LICENSE).