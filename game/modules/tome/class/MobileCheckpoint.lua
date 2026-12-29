-- Android checkpoints. Keep requests, receipts and presentation out of game clones.
local M = {}
local states = setmetatable({}, {__mode="k"})

function M.reset(g)
	states[g] = nil
end

local function mainCharacter(g)
	if type(g.turn) ~= "number" or type(g.player) ~= "table" or g.player.dead or g.creating_player or g._is_chronoworld_snapshot
		or type(g.save_name) ~= "string" or g.save_name == "" then return false end
	local main = g.player
	if g.party then
		if not g.party.findMember then return false end
		main = g.party:findMember{main=true}
		if not main or main.dead then return false end
	end
	if type(g.dialogs) ~= "table" then return main end
	for _, d in ipairs(g.dialogs) do
		local name = type(d) == "table" and tostring(d.__CLASSNAME or d._NAME or "") or ""
		if name:find("Birther", 1, true) or name:find("DeathDialog", 1, true) then return false end
	end
	return main
end

local function current(g, create)
	local main = mainCharacter(g)
	if not main then M.reset(g) return end
	local s = states[g]
	if s and (s.name ~= g.save_name or s.main ~= main or s.uuid ~= main.__te4_uuid) then
		M.reset(g)
		s = nil
	end
	if not s and create then
		s = {name=g.save_name, main=main, uuid=main.__te4_uuid}
		states[g] = s
	end
	return s
end

local function busy(p)
	return p.saving or p._active_save_entry or (p.pipe and #p.pipe > 0)
		or (p.co and coroutine.status(p.co) ~= "dead")
		or (p.waiton and next(p.waiton)) or (p.unresolved_waiton and next(p.unresolved_waiton))
		or (p.retry_batch and next(p.retry_batch))
end

local function sliced(g)
	return g._tick_time_sliced or g._tick_slice_state or (g._tick_in_progress or 0) > 0
		or g._saving_after_slice_drain or g._deferred_save_after_slice
end

local function ready(g, s, p, now)
	return not s.running and not p._bg_checkpoint_mode and not sliced(g) and not g.quit_dialog and not busy(p)
		and (not s.at or now < s.at or now - s.at >= 15000)
end

-- The pipe owns two separate result cells, including across its native retry.
-- A duplicate push drains the previous pair inside forceWait, after begin.
-- Keep just that predecessor for history, never for the current outcome.
local function confirmed(r)
	return r and r.submitted and r.game.result == true and r.world.result == true
end

local function settle(s)
	if confirmed(s.previous) then
		s.last = s.previous.turn
		s.previous = nil
	end
	local r = s.request
	if not r then return end
	if r.game.result == false or r.world.result == false then
		s.status = "failed"
	elseif confirmed(r) then
		s.previous = nil
		s.last = r.turn
		s.status = "saved"
	else
		return
	end
	s.request = nil
end

function M.begin(g)
	local s = current(g, true)
	if not s or (s.running and s.request) then return end
	settle(s)
	-- forceWait can finish the game archive before world is even queued.
	local summary = {}
	local r = {turn=g.turn, game={summary=summary}, world={summary=summary}, started=core.game.getTime()}
	if s.shown_status == "saved" then s.until_ms = nil end
	s.previous, s.request, s.pending, s.status = s.request, r, nil, "unknown"
	return r
end

local function attempt(g, s, p, now, background)
	settle(s)
	s.request = nil
	s.at, s.running, s.pending = now, true, nil
	local prev = p._bg_checkpoint_mode
	p._bg_checkpoint_mode = true
	local ok, saved = pcall(g.saveGame, g)
	local drained = false
	if ok and saved ~= false then
		if background and p.drainHeadless then
			local finished, result = pcall(p.drainHeadless, p, 2500)
			drained = finished and result == true
		end
		s.status = "unknown"
		if background and s.request then s.request.timed_out = not drained end
		settle(s)
	else
		s.request, s.status = nil, "failed"
	end
	p._bg_checkpoint_mode, s.running = prev, nil
	return drained and s.status == "saved"
end

function M.background(g, p, now)
	local s = current(g, true)
	if not s or type(p) ~= "table" or s.running or p._bg_checkpoint_mode then return false end
	settle(s)
	if not sliced(g) and s.status == "saved" and s.last == g.turn then
		s.pending = nil
		return false
	end
	s.notify = true
	if not sliced(g) and s.request and s.request.turn == g.turn and busy(p) then return false end
	s.pending = true
	if not ready(g, s, p, now) then return false end
	return attempt(g, s, p, now, true)
end

-- Only the regular, active main loop may service deferred work. Never drain
-- here. Let engine.Game.tick resume the registered save coroutine normally.
function M.tick(g, p)
	if not states[g] or not states[g].pending then return end
	if game ~= g then M.reset(g) return end
	local s = current(g)
	if not s or not s.pending or not g.level or g:onTickEndExists() then return end
	local now = core.game.getTime()
	if ready(g, s, p, now) then
		attempt(g, s, p, now, false)
		return true
	end
end

-- Game:onTurn counts energy ticks. A normal-speed action usually takes ten.
local function message(s, status)
	if status == "saved" then return (_t"Saved · game turn %d"):tformat(s.last) end
	if status == "failed" then return _t"Save failed · retry from Menu → Save Game" end
	if status == "unknown" then return _t"Save result unconfirmed" end
	if s.last then return (_t"Save pending · last saved at game turn %d"):tformat(s.last) end
	return _t"Save pending"
end

-- Native waits yield in the save coroutine. Poll once per foreground frame
-- while paused, even after a load, a cancelled checkpoint or a manual save.
function M.waiting(p)
	return p and p._waiting_native_io and p.co and coroutine.status(p.co) == "suspended"
		and util.isAndroid and util.isAndroid()
end

function M.display(g, p)
	if not states[g] or not (states[g].notify or states[g].until_ms) then return end
	if game ~= g then M.reset(g) return end
	local s = current(g)
	if not s or not p or s.running or g.quit_dialog then return end
	local now = core.game.getTime()
	if s.until_ms and now >= s.until_ms then s.until_ms = nil end
	if not s.notify then return end
	settle(s)
	if s.pending and g.level and ready(g, s, p, now) then core.game.requestNextTick() end
	-- SDL can still have tickPaused set after a timed-out headless drain.
	if not p._waiting_native_io and p.co and coroutine.status(p.co) == "suspended" and not sliced(g) then
		core.game.requestNextTick()
	end
	local r = s.request
	-- Only completed serialization work renews the foreground progress
	-- window. Polling the native worker cannot extend it.
	local progress = r and math.max(r.started, r.game.progress_ms or 0, r.world.progress_ms or 0)
	local writing = r and not r.timed_out and not r.game.unconfirmed and not r.world.unconfirmed
		and busy(p) and now - progress < 2500
	local status = (s.pending or writing) and "pending" or s.status
	if status == s.shown_status and s.last == s.shown_last then
		if status == "saved" then s.notify = nil end
		return
	end
	local text = message(s, status)
	s.shown_status, s.shown_last = status, s.last
	s.shown, s.until_ms = text, now + 3000
	g.log("%s", text)
	if status ~= "saved" and status ~= "pending" and s.last then
		g.log("%s", (_t"Last confirmed save at game turn %d"):tformat(s.last))
	end
	if s.last and not s.explained then
		g.log("%s", _t"Game turns measure time. A normal-speed action usually takes 10 turns.")
		s.explained = true
	end
	if status == "saved" then s.notify = nil end
end

function M.toast(g, now)
	local s = states[g]
	if s and s.until_ms and now < s.until_ms then return s.shown, (s.until_ms - now) / 3000 end
end

return M
