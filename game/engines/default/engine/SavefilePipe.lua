-- TE4 - T-Engine 4
-- Copyright (C) 2009 - 2019 Nicolas Casalini
--
-- This program is free software: you can redistribute it and/or modify
-- it under the terms of the GNU General Public License as published by
-- the Free Software Foundation, either version 3 of the License, or
-- (at your option) any later version.
--
-- This program is distributed in the hope that it will be useful,
-- but WITHOUT ANY WARRANTY; without even the implied warranty of
-- MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
-- GNU General Public License for more details.
--
-- You should have received a copy of the GNU General Public License
-- along with this program.  If not, see <http://www.gnu.org/licenses/>.
--
-- Nicolas Casalini "DarkGod"
-- darkgod@te4.org

require "engine.class"
local Dialog = require "engine.ui.Dialog"

--- Savefile code
-- Creates a savefile pipe, savefiles requests can be pushed into it, it will execute them
-- in order and, as much as possible, as a background process, thus not preventing the game from running.<br/>
-- There can only be one pipe! DO NOT TRY TO MAKE MORE
-- @classmod engine.SavefilePipe
module(..., package.seeall, class.make)

_M.current = nil

--- Init a savefile pipe
-- @param class the name of the Savefile class to use. Defaults to engine.Savefile
-- @param max_before_wait Number of saves allowed in the pipe before the game pauses to do the saves (this is to prevent pushing too many saves and making it very very long)
function _M:init(class, max_before_wait)
	assert(not _M.current, "Tried to create more than one savefile pipe!")
	_M.current = self

	self.saveclass = class or "engine.Savefile"
	self.pipe = {}
	self.pipe_types = {}
	self.pipe_type_counts = {}
	self.on_done = {}
	self.archive_on_done = {}
	self.max_before_wait = max_before_wait or 6
	self.co = nil
	self.current_nb = 0
	self.total_nb = 1
	self.retry_batch = nil
	self.unresolved_waiton = nil
	self.failure_count = 0
	self.last_save_failed = false
	self.last_save_error = nil
	self._active_save_entry = nil
	self._waiting_native_io = false
end

--- Cleanup old saves in steam cloud if needed
function _M:steamCleanup()
	if not util.steamCanCloud() then return end
	local oldns = core.steam.getFileNamespace()
	core.steam.setFileNamespace("")

	print("[SAVEFILE PIPE] Cleaning up steam cloud")
	local avail = core.steam.getCloudSize() / 1024 / 1024
	print("[SAVEFILE PIPE] Cloud has "..avail.."MB available")

	-- Still have room left
	local MAX_ALLOWED = 200
	if avail >= MAX_ALLOWED then core.steam.setFileNamespace(oldns) return end
	print("[SAVEFILE PIPE] Steam cloud missing space, cleaning up old saves")

	local saves = {}
	local list = core.steam.listFilesEndingWith("game.teag")
	for _, file in ipairs(list) do
		local _, _, modname, char = file:find("^([^/]+)/save/([^/]+)/game%.teag$")
		if modname then
			local ts = core.steam.timestampFile(file)
			saves[#saves+1] = {file=file, ts=ts, name=char, mod=modname}
		end
	end
	table.sort(saves, function(a, b) return a.ts < b.ts end)

	-- Forget until we have space
	while avail < MAX_ALLOWED and #saves > 0 do
		local save = table.remove(saves, 1)
		print("[SAVEFILE PIPE] Cloud Forgetting save", save.mod, save.name)
		for _, file in ipairs(core.steam.listFilesStartingWith(save.mod.."/save/"..save.name.."/")) do
			print("\t* "..file)
			core.steam.forgetFile(file)
		end
		avail = core.steam.getCloudSize() / 1024 / 1024
		print("\t => Cloud has "..avail.."MB available")
	end


	core.steam.setFileNamespace(oldns)
end

--- Disables/enables clean saves
-- @param v true or false
function _M:ignoreCloudSave(v)
	self.disable_cloud_saves = v
end

-- Stock Lua 5.1 cannot yield through pcall/xpcall. Forward all four
-- yielding scopes to the pipe coroutine, including retry and error drains.
local browser = core and core.browser
local bridge = _VERSION == "Lua 5.1" and not jit and require "engine.BrowserTalent"
local savePcall = bridge and bridge.call or pcall
local saveXpcall = bridge and bridge.call or xpcall

local saveCoroutine = bridge and bridge.running or coroutine.running

local function normalizeSavename(savename)
	if browser then return engine.Savefile.shortName(tostring(savename or "")) end
	return tostring(savename or ""):gsub("[^a-zA-Z0-9_-.]", "_"):lower()
end

local function addPipeType(self, stype, savename)
	local norm = normalizeSavename(savename)
	self.pipe_types[stype] = self.pipe_types[stype] or {}
	self.pipe_type_counts = self.pipe_type_counts or {}
	self.pipe_type_counts[stype] = self.pipe_type_counts[stype] or {}
	local next_cnt = (self.pipe_type_counts[stype][norm] or 0) + 1
	self.pipe_type_counts[stype][norm] = next_cnt
	self.pipe_types[stype][norm] = true
end

local type, rawget, rawequal, pcall, ipairs = type, rawget, rawequal, pcall, ipairs

local function fromFile(fn, path)
	if type(fn) ~= "function" or type(debug) ~= "table" or type(debug.getinfo) ~= "function" then return false end
	local ok, info = pcall(debug.getinfo, fn, "S")
	return ok and type(info) == "table" and info.source == "@"..path
end

-- Prove that field reads can only follow raw table links. A protected
-- metatable can disguise a functional __index from ordinary getmetatable.
local actualMeta = debug and debug.getmetatable
local function plainChain(mt)
	local o = rawget(mt, "__index")
	if o == nil then return true end
	for _ = 2, 16 do
		if type(o) ~= "table" then return false end
		local omt = actualMeta(o)
		if not omt then return true end
		if rawget(omt, "__metatable") ~= nil or rawget(omt, "__eq") then return false end
		o = rawget(omt, "__index")
		if o == nil then return true end
	end
	return false
end

local function plain(o)
	if type(o) ~= "table" then return false end
	local mt = actualMeta(o)
	if not mt then return true end
	if rawget(mt, "__metatable") ~= nil or rawget(mt, "__eq") then return false end
	return plainChain(mt)
end

local function instance(o, name)
	if not plain(o) or rawget(o, "__CLASSNAME") ~= name then return false end
	local loaded = type(package) == "table" and rawget(package, "loaded")
	local mt = actualMeta(o)
	return type(loaded) == "table" and mt and rawequal(rawget(mt, "__index"), rawget(loaded, name))
		and type(rawget(mt, "__index")) == "table"
end

local function nativeMethod(o, name, key)
	local loaded = type(package) == "table" and rawget(package, "loaded")
	local c = type(loaded) == "table" and rawget(loaded, "mod.class."..name)
	return plain(c) and rawequal(o[key], rawget(c, key)) and fromFile(o[key], "/mod/class/"..name..".lua")
end

-- Shader:init delays "shad" only. Verify its original class directly,
-- without calling the lazy index to discover its serialization methods.
local function delayedShader(o, allowed)
	if type(o) ~= "table" or rawget(o, "__CLASSNAME") ~= "engine.Shader" then return false end
	local mt, old, shader = actualMeta(o), rawget(o, "old_meta"), rawget(engine, "Shader")
	return mt and not rawget(mt, "__eq") and rawget(mt, "__metatable") == nil
		and fromFile(rawget(mt, "__index"), "/engine/Shader.lua")
		and type(old) == "table" and rawequal(rawget(old, "__index"), shader)
		and plain(shader) and allowed[shader.save] and not shader.onSaving and not shader.__SAVEINSTEAD
		and not rawget(o, "save") and not rawget(o, "onSaving") and not rawget(o, "__SAVEINSTEAD")
end

local origPush, origPushGeneric, origDoThread

local levelMethods = {"onSaving", "save", "loaded", "setEntitiesList", "getEntitiesList"}
local function standardEntityList(level)
	local list = rawget(level, "entities_list")
	return rawequal(level.entities_list, list) and (list == nil or
		(type(list) == "table" and not actualMeta(list) and rawget(list, "__CLASSNAME") == nil
		and rawget(list, "__ATOMIC") == nil and rawget(list, "__SAVEINSTEAD") == nil))
end

-- Zone:leaveLevel retains earlier campaign floors in memory. Only opt in
-- the main floors of this exact zone with the same verified Level methods.
-- Level:save omits entities_list and Level:loaded recreates it. Permanent
-- lists, sublevels and game-wide/temporary caches keep their usual paths.
local function cachedCampaignFloors(zone, current)
	local cache = rawget(zone, "memory_levels")
	if type(cache) ~= "table" or actualMeta(cache) or zone.save_per_level then return end
	local floors
	for number, level in next, cache do
		if type(number) == "number" and not rawequal(level, current) and instance(level, "engine.Level")
			and rawget(level, "level") == number and rawget(level, "id") == zone.short_name.."-"..number
			and rawget(level, "sublevel_id") == "__main__" and not level.__SAVEINSTEAD
			and level._no_save_fields == nil and not level.loadNoDelay and rawget(actualMeta(level), "__pairs") == nil
			and plain(level.data) and level.data.short_name == zone.short_name and level.data.persistent == "zone"
			and not level.data.infinite_dungeon and rawget(level, "entities_list") and standardEntityList(level) then
			local stock = true
			for _, key in ipairs(levelMethods) do
				if not rawequal(level[key], current[key]) then stock = false break end
			end
			if stock then
				floors = floors or {}
				floors[level] = true
			end
		end
	end
	return floors
end

-- Only the normal ToME game request can discard filtered prototype edges.
-- A mixed hotfix with an older class module simply uses cloneForSave().
local function gameSnapshot(pipe, writer, root, zone)
	-- config.loadFunction installs a lazy index on both tables. Only a
	-- concrete offline setting is sufficient; never invoke that index.
	local settings = type(config) == "table" and rawget(config, "settings")
	local tome = type(settings) == "table" and rawget(settings, "tome")
	local loaded = type(package) == "table" and rawget(package, "loaded")
	if type(actualMeta) ~= "function" or not plain(class) or type(class.cloneForZoneSave) ~= "function"
		or not plain(engine) or type(loaded) ~= "table"
		or not plain(engine.Zone) or not engine.Zone.canSkipDungeonLists
		or not instance(pipe, "engine.SavefilePipe") or not plain(writer) or not plain(engine.Entity)
		or not plain(engine.Game) or not plain(engine.Level)
		or not rawequal(engine.Level, rawget(loaded, "engine.Level"))
		or not rawequal(pipe, _M.current) or not rawequal(pipe, savefile_pipe)
		or pipe.push ~= origPush or pipe.pushGeneric ~= origPushGeneric or pipe.doThread ~= origDoThread
		or not fromFile(pipe.push, "/engine/SavefilePipe.lua")
		or not fromFile(pipe.pushGeneric, "/engine/SavefilePipe.lua")
		or not fromFile(pipe.doThread, "/engine/SavefilePipe.lua")
		or not rawequal(writer, engine.Savefile) or not rawequal(writer, rawget(loaded, "engine.Savefile"))
		or pipe.saveclass ~= "engine.Savefile"
		or not (browser or (util and util.isAndroid and util.isAndroid()))
		or type(tome) ~= "table" or rawget(tome, "upload_charsheet") ~= false
		or not instance(root, "mod.class.Game") then return end
	local level, party = rawget(root, "level"), root.party
	local campaign = browser and type(zone) == "table" and rawget(zone, "short_name") ~= "infinite-dungeon"
	if root._is_chronoworld_snapshot or not plain(root.__mod_info) or root.__mod_info.short_name ~= "tome"
		or root.__SAVEINSTEAD or root.onSaving or not rawequal(zone, root.zone)
		or not instance(zone, "mod.class.Zone") or not instance(level, "engine.Level")
		or level.__SAVEINSTEAD or level._no_save_fields ~= nil or level.loadNoDelay
		or not plain(level.data) or (not campaign and level.data.infinite_dungeon ~= true)
		or not rawequal(level.data.short_name, zone.short_name)
		or rawget(actualMeta(root), "__pairs") ~= nil
		or rawget(actualMeta(zone), "__pairs") ~= nil or rawget(actualMeta(level), "__pairs") ~= nil
		or (campaign and (level.data.infinite_dungeon or not engine.Zone.canSkipCampaignLists
			or not engine.Zone.canSkipCampaignLists(zone, plain)))
		or (not campaign and not engine.Zone.canSkipDungeonLists(zone, plain)) then return end
	if engine.Level.entities_list ~= nil or not standardEntityList(level) then return end

	-- Savefile:saveGame also queries the snapshot for desc.lua after toZip.
	if not instance(party, "mod.class.Party") or party.__SAVEINSTEAD
		or not nativeMethod(party, "Party", "findMember") then return end
	for _, key in ipairs{"save", "getSaveDescription", "getPlayer", "isLoadable", "isTainted"} do
		if not nativeMethod(root, "Game", key) then return end
	end

	local fns = {}
	for _, key in ipairs{"init", "close", "addToProcess", "getFileName", "saveObject", "saveScreenshot", "nameSaveGame", "saveGame", "checkValidity", "md5Upload"} do
		local fn = writer[key]
		if fns[fn] or not rawequal(fn, rawget(writer, key)) or not fromFile(fn, "/engine/Savefile.lua") then return end
		fns[fn] = true
	end
	for _, key in ipairs(levelMethods) do
		local fn = level[key]
		if fns[fn] or not rawequal(fn, rawget(engine.Level, key)) or not fromFile(fn, "/engine/Level.lua") then return end
		fns[fn] = true
	end
	if not fromFile(writer.new, "/engine/class.lua") or not fromFile(class.save, "/engine/class.lua")
		or not fromFile(class.load, "/engine/class.lua")
		or not fromFile(engine.Entity.loadList, "/engine/Entity.lua") or not fromFile(zone.load, "/engine/Zone.lua")
		or not fromFile(zone.loaded, "/engine/Zone.lua") or not fromFile(zone.onLoadZoneFile, "/mod/class/Zone.lua")
		or zone.getEntities ~= engine.Zone.getEntities or zone.computeRarities ~= engine.Zone.computeRarities
		or not fromFile(zone.getEntities, "/engine/Zone.lua") or not fromFile(zone.computeRarities, "/engine/Zone.lua")
		or root.defaultSavedFields ~= engine.Game.defaultSavedFields
		or not fromFile(root.defaultSavedFields, "/engine/Game.lua") then return end

	-- Other archive members may also inspect the zone or level during serialization.
	-- Unknown callbacks require the full graph, including on a native retry.
	local allowed = {[class.save]=true, [root.save]=true, [level.save]=true}
	for _, name in ipairs{"Map","Particles","ParticlesCallback","Projectile","Shader","Quadratic","Emote"} do
		local c = rawget(engine, name)
		if plain(c) and fromFile(c.save, "/engine/"..name..".lua") then allowed[c.save] = true end
	end
	local levelOnSaving = level.onSaving
	local stockLine = campaign and util and util.isStockFovLine
	if not fromFile(stockLine, "/engine/utils.lua") then stockLine = nil end
	return class.cloneForZoneSave(root, zone, function(o)
		if type(o) ~= "table" then return false end
		local mt = actualMeta(o)
		if mt == nil then
			local cname = rawget(o, "__CLASSNAME")
			local atomic = rawget(o, "__ATOMIC")
			-- Kept in sync with plain_value() in web/save_clone.c.
			if cname == nil and not atomic then return true, nil end
			local replacement = (atomic or cname) and rawget(o, "__SAVEINSTEAD")
			if replacement and (not plain(replacement) or replacement.__SAVEINSTEAD) then return false end
			return cname == nil or
				(allowed[rawget(o, "save")] and (not rawget(o, "onSaving") or rawget(o, "onSaving") == levelOnSaving)), replacement
		end
		if rawget(mt, "__metatable") ~= nil or rawget(mt, "__eq") or not plainChain(mt) then
			return delayedShader(o, allowed) or (stockLine and stockLine(o))
		end
		-- A -> B -> C is order-dependent: visiting A first memoizes B
		-- itself, whereas visiting B first memoizes C for B.
		local cname = rawget(o, "__CLASSNAME")
		local replacement = (cname or o.__ATOMIC or o.__CLASSNAME) and o.__SAVEINSTEAD
		if replacement and (not plain(replacement) or replacement.__SAVEINSTEAD) then return false end
		return cname == nil or
			(allowed[o.save] and (not o.onSaving or o.onSaving == levelOnSaving)), replacement
	end, level, browser ~= nil, campaign and cachedCampaignFloors(zone, level))
end

--- Push a savefile request
-- @param savename the name of the savefile to handle
-- @param type the Savefile method to use. I.e: "game", "level", "zone". This will cann the Savefile:saveGame, Savefile:saveLevel, Savefile:saveZone methods
-- @param object the object to save
-- @param class a class name, if different from the default one
-- @param on_end a function to call when this object is saved; this can be nil
-- @param opts optional table: { skip_screenshot = bool, headless = bool, receipt = result cell }
function _M:push(savename, type, object, class, on_end, opts)
	local skip_screenshot = self._bg_checkpoint_mode or (_G.type(opts) == "table" and opts.skip_screenshot)
	local headless = self._bg_checkpoint_mode or (_G.type(opts) == "table" and opts.headless)
	core.game.resetLocale()
	if game.onSavefilePush then game:onSavefilePush(savename, type, object, class) end

	-- Cant save twice the same thing before it finishes
	local norm_name = normalizeSavename(savename)
	if self.pipe_types[type] and self.pipe_types[type][norm_name] then
		print("[SAVEFILE PIPE] Already saving data", type, savename, "waiting for finish before piping...")
		if headless and _G.type(opts) == "table" and opts.receipt then
			error("Checkpoint archive is already queued")
		elseif headless then
			self:drainHeadless(2500)
		else
			self:forceWait()
		end
		print("[SAVEFILE PIPE] All pipe saving emptied, resuming next save")
	end

	if not self.saving and #self.pipe == 0 and (not self.co or coroutine.status(self.co) == "dead")
		and not (self.unresolved_waiton and next(self.unresolved_waiton) ~= nil) then
		self.last_save_failed = false
		self.last_save_error = nil
	end

	local screenshot = nil
	if type == "game" and not skip_screenshot then
		screenshot = game:takeScreenshot(true)
	end

	local snapshot_zone = class == nil and not on_end and type == "game" and rawequal(object, game)
		and _G.type(opts) == "table" and rawget(opts, "receipt") and rawequal(savename, rawget(game, "save_name"))
		and rawget(opts, "snapshot_zone")
	class = class or self.saveclass
	local Savefile = require(class)
	local id = Savefile["nameSave"..type:lower():capitalize()](Savefile, object)

	if not self.saving and #self.pipe == 0 then savefile_pipe.start_time = os.time() savefile_pipe.current_nb = 0 self:steamCleanup() end

	local clone, nb
	if snapshot_zone then clone, nb = gameSnapshot(self, Savefile, object, snapshot_zone) end
	if not clone then clone, nb = object:cloneForSave() end
	addPipeType(self, type, savename)

	local receipt = _G.type(opts) == "table" and opts.receipt or nil
	self.pipe[#self.pipe+1] = {id=id, savename = savename, type=type, object=clone, nb_objects=nb, baseobject=object, class=class, saveversion=game:saveVersion("new"), screenshot=screenshot, on_end=on_end,
		receipt=receipt, cooperative=headless and receipt ~= nil}
	if self.saving then
		self.total_nb = (self.total_nb or 0) + nb
	else
		local total_nb = 0
		for i, p in ipairs(self.pipe) do total_nb = total_nb + p.nb_objects end
		self.total_nb = total_nb
	end
	if browser then core.serial.saveState(true, type == "game") end
	if not self.co or coroutine.status(self.co) == "dead" then
		self.co = coroutine.create(function() return self:doThread() end)
		game:registerCoroutine("savefilepipe", self.co)
	end

	if game.onSavefilePushed then game:onSavefilePushed(savename, type, object, class) end


	-- Refuse to continue, make the user wait (headless background checkpoints drain via drainHeadless instead)
	if not headless and (#self.pipe >= self.max_before_wait or not config.settings.background_saves) then
		self:forceWait()
	end

	return clone
end

--- Push a generic action to be done once saves complete
function _M:pushGeneric(name, fct)
	if self._active_save_entry ~= nil and self.co ~= nil and saveCoroutine() == self.co then
		local list = self._active_save_entry._on_done_generics
		if not list then
			list = {}
			self._active_save_entry._on_done_generics = list
		end
		list[#list + 1] = {name=name, fct=fct}
	else
		self.on_done[#self.on_done+1] = {name=name, fct=fct}
	end
end

local function abortTmpArchive(zip_path, stage_gen)
	if (zip_path or stage_gen) and core and core.serial and core.serial.abortSave then
		local ok, res = pcall(core.serial.abortSave, zip_path, stage_gen)
		if not ok then
			print("[SAVEFILE PIPE] abortSave error:", zip_path, stage_gen, res)
		elseif res == false then
			print("[SAVEFILE PIPE] abortSave returned false (no staged/active archive):", zip_path, stage_gen)
		end
	end
end

local function clearPipeType(self, entry, result)
	if not entry or entry._pipe_type_cleared then return end
	entry._pipe_type_cleared = true
	-- Only the normal post-validation path can confirm this archive. Missing
	-- native booleans remain unknown even for legacy pipes accepting them.
	if entry.receipt then
		entry.receipt.result = result
		entry.receipt.unconfirmed = result == nil
		local summary = entry.receipt.summary
		if summary then summary[entry.type] = result end
	end
	if not self.pipe_types or not self.pipe_types[entry.type] then return end
	local norm = normalizeSavename(entry.savename)
	if self.pipe_type_counts and self.pipe_type_counts[entry.type] then
		local cnt = (self.pipe_type_counts[entry.type][norm] or 1) - 1
		if cnt > 0 then
			self.pipe_type_counts[entry.type][norm] = cnt
			return
		end
		self.pipe_type_counts[entry.type][norm] = nil
	end
	self.pipe_types[entry.type][norm] = nil
end

local function hasActiveSameArchive(waiton, p)
	if not waiton or not p then return false end
	local p_norm = normalizeSavename(p.savename)
	for _, entry in pairs(waiton) do
		if entry and entry.type == p.type and normalizeSavename(entry.savename) == p_norm then
			return true
		end
	end
	return false
end

local function pollArchive()
	if browser and engine.Savefile.browserSaveBudgetMs then
		return core.serial.popSaveReturn(engine.Savefile.browserSaveBudgetMs())
	end
	return core.serial.popSaveReturn()
end

local function drainUnresolvedWaiton(self)
	if not self.unresolved_waiton or next(self.unresolved_waiton) == nil then
		self.unresolved_waiton = nil
		return true, nil, false
	end
	if not (core and core.serial and core.serial.popSaveReturn) then
		return false, "missing popSaveReturn while draining unresolved completions", false
	end
	local any_unresolved_failed = false
	local ok_drain, err_drain = savePcall(function()
		while self.unresolved_waiton and next(self.unresolved_waiton) ~= nil do
			local pop, save_ok = pollArchive()
			if not pop then
				self._waiting_native_io = true
				coroutine.yield()
				self._waiting_native_io = false
			else
				if save_ok == false then
					any_unresolved_failed = true
				end
				local done_entry = self.unresolved_waiton[pop]
				self.unresolved_waiton[pop] = nil
				if save_ok ~= false then save_ok = nil end
				clearPipeType(self, done_entry, save_ok)
			end
		end
	end)
	self._waiting_native_io = false
	if ok_drain and (not self.unresolved_waiton or next(self.unresolved_waiton) == nil) then
		self.unresolved_waiton = nil
		return true, nil, any_unresolved_failed
	end
	print("[SAVEFILE PIPE] Failed draining unresolved completions:", err_drain)
	return false, tostring(err_drain or "unresolved worker completions remain"), any_unresolved_failed
end

local function drainArchiveOnDone(self)
	while self.archive_on_done and #self.archive_on_done > 0 do
		local entry = table.remove(self.archive_on_done, 1)
		if entry and entry.fct then
			print("[SAVEFILE PIPE] on end", entry.name)
			local ok, err = pcall(entry.fct)
			if not ok then
				print("[SAVEFILE PIPE] archive_on_done callback error:", entry.name, err)
			end
		end
	end
end

local function drainExternalOnDone(self)
	while self.on_done and #self.on_done > 0 do
		local entry = table.remove(self.on_done, 1)
		if entry and entry.fct then
			print("[SAVEFILE PIPE] on end", entry.name)
			local ok, err = pcall(entry.fct)
			if not ok then
				print("[SAVEFILE PIPE] on_done callback error:", entry.name, err)
			end
		end
	end
end

local function recordPipeFailure(self, err_msg)
	self.failure_count = (self.failure_count or 0) + 1
	self.last_save_failed = true
	self.last_save_error = tostring(err_msg or "Saving failed; previous save preserved.")
end

local function serializePipeEntry(self, p, waiton)
	local Savefile = require(p.class)
	local o = p.object
	p._on_done_generics = {}
	local stage_gen = (core and core.serial and core.serial.beginArchive) and core.serial.beginArchive() or nil
	p._stage_gen = stage_gen
	local save = nil
	local ok, err = savePcall(function()
		save = Savefile.new(p.savename, p.cooperative or config.settings.background_saves)
		p.save = save
		self._active_save_entry = p
		o.__saved_saveversion = p.saveversion
		save["save"..p.type:lower():capitalize()](save, o, true)
		if p.screenshot then save:saveScreenshot(p.screenshot) end
	end)
	self._active_save_entry = nil
	if core and core.serial and core.serial.endArchive then
		pcall(core.serial.endArchive)
	end
	local raw_zip = save and save.current_save_zip or nil
	if save then
		local ok_close, err_close = pcall(save.close, save)
		if not ok_close then
			print("[SAVEFILE PIPE] save:close error:", p.savename, p.type, err_close)
		end
	end
	if not ok then
		p._on_done_generics = nil
		if stage_gen then
			abortTmpArchive(nil, stage_gen)
		else
			abortTmpArchive(raw_zip, nil)
		end
		return false, tostring(err)
	end
	if type(raw_zip) ~= "string" or raw_zip == "" then
		p._on_done_generics = nil
		abortTmpArchive(nil, stage_gen)
		return false, "missing save archive path"
	end
	local zip_key = raw_zip:gsub("%.tmp$", "")
	if waiton[zip_key] ~= nil then
		if stage_gen then
			abortTmpArchive(nil, stage_gen)
		else
			abortTmpArchive(raw_zip, nil)
		end
		p._on_done_generics = nil
		return nil, "collision"
	end
	p.save = save
	waiton[zip_key] = p
	return true, nil
end

--- Actually do the saves
-- This should run in a coroutine.<br/>
-- Do not call this, this is automatic!
function _M:doThread()
	local prev_failed = self.last_save_failed
	local prev_error = self.last_save_error
	local ran_any_new_archive = false
	local unconfirmed = false
	-- Android game/world archives can succeed independently. Report one
	-- summary without implying that both previous files were preserved.
	local pair_failed = false
	local summaries
	local function logArchiveFailure(entry)
		if entry.receipt and util and util.isAndroid and util.isAndroid() then
			pair_failed = true
		elseif game and game.log then
			game.log("#LIGHT_RED#Saving failed; previous save preserved.")
		end
	end
	self.retry_batch = nil
	self._active_save_entry = nil
	self._waiting_native_io = false
	self.archive_on_done = self.archive_on_done or {}

	local any_failed_overall = false
	local last_err_overall = nil
	local unresolved_blocked = false

	-- The first resume can be in the input frame that already captured the
	-- screen and cloned the game. Start the writer on the next frame.
	if browser and config.settings.background_saves and self.pipe[1] and self.pipe[1].type == "game" then
		self.saving = true
		coroutine.yield()
	end
	repeat
		self.saving = true
		local batch_failed = false
		local batch_has_pair = false
		local waiton = {}
		local batch_dispatched = false
		unresolved_blocked = false

		local ok_batch, err_batch = saveXpcall(function()
			-- The Web VM already collects incrementally. A forced full heap
			-- walk here stalls the same frame as the screenshot and snapshot.
			if browser then collectgarbage("step", 128) else collectgarbage("collect") end
			if game and game.getPlayer and game:getPlayer() then game:getPlayer().changed = true end

			if self.unresolved_waiton and next(self.unresolved_waiton) ~= nil then
				local ok_unres, err_unres, any_unres_failed = drainUnresolvedWaiton(self)
				if any_unres_failed then
					any_failed_overall = true
					last_err_overall = "Unresolved save failed; previous save preserved."
					recordPipeFailure(self, last_err_overall)
				end
				if not ok_unres then
					batch_failed = true
					any_failed_overall = true
					last_err_overall = tostring(err_unres)
					recordPipeFailure(self, err_unres)
					unresolved_blocked = true
					return
				end
			end

			while #self.pipe > 0 do
				if not ran_any_new_archive then
					ran_any_new_archive = true
					self.last_save_failed = false
					self.last_save_error = nil
				end
				waiton = {}
				self.waiton = waiton
				batch_dispatched = false

				while #self.pipe > 0 do
					if hasActiveSameArchive(waiton, self.pipe[1]) then
						break
					end
					local p = table.remove(self.pipe, 1)
					if p.receipt then
						batch_has_pair = true
						if p.receipt.summary then
							summaries = summaries or {}
							summaries[p.receipt.summary] = true
						end
					end
					print("[SAVEFILE PIPE] new save running in the pipe:", p.savename, p.type, "::", p.id, "::", p.baseobject, "=>", p.object, "("..p.nb_objects..")")
					local ok_ser, err_ser = serializePipeEntry(self, p, waiton)
					if ok_ser == nil and err_ser == "collision" then
						table.insert(self.pipe, 1, p)
						break
					elseif not ok_ser then
						print("[SAVEFILE PIPE] Serialization failed; preserving previous save:", p.savename, p.type, err_ser)
						logArchiveFailure(p)
						batch_failed = true
						any_failed_overall = true
						last_err_overall = tostring(err_ser)
						recordPipeFailure(self, err_ser)
						clearPipeType(self, p, false)
					end
				end

				if next(waiton) ~= nil then
					-- Unleash the fury of the offthread saving
					print("[SAVEFILE PIPE] unleashing save thread")
					if browser then core.serial.threadSave(true) else core.serial.threadSave() end
					batch_dispatched = true

					-- Wait for feedback (drain full batch before retrying any failed archives so the
					-- worker thread is idle before re-opening zip files)
					while next(waiton) do
						local retry_batch = {}
						self.retry_batch = retry_batch
						while next(waiton) do
							local pop, save_ok = pollArchive()
							if not pop then
								self._waiting_native_io = true
								coroutine.yield()
								self._waiting_native_io = false
							else
								local p = waiton[pop]
								waiton[pop] = nil
								if p then
									local Savefile = require(p.class)

									print("[SAVEFILE PIPE] Checking save", p.savename, p.type, p.save.current_save_zip, "ok=", save_ok)
									local okmain = false
									if save_ok ~= false then
										local ok_chk, chk_res = pcall(function()
											local save = Savefile.new(p.savename, config.settings.background_saves)
											local ok_v, res_v = pcall(save.checkValidity, save, p.type, p.object)
											local ok_close, err_close = pcall(save.close, save)
											if not ok_close then
												print("[SAVEFILE PIPE] checkValidity save:close error:", p.savename, p.type, err_close)
											end
											if not ok_v then error(res_v, 0) end
											return res_v
										end)
										if ok_chk then
											okmain = chk_res and true or false
										else
											print("[SAVEFILE PIPE] checkValidity error:", p.savename, p.type, chk_res)
											okmain = false
										end
									end

									if not okmain then
										p._save_retries = (p._save_retries or 0) + 1
										if p._save_retries <= 1 then
											retry_batch[#retry_batch + 1] = p
										else
											print("[SAVEFILE PIPE] Save failed after retry; preserving previous save:", p.savename, p.type)
											logArchiveFailure(p)
											batch_failed = true
											any_failed_overall = true
											last_err_overall = "Saving failed; previous save preserved."
											recordPipeFailure(self, last_err_overall)
											p._on_done_generics = nil
											clearPipeType(self, p, false)
										end
									else
										if p._on_done_generics then
											for gi = 1, #p._on_done_generics do
												self.archive_on_done[#self.archive_on_done + 1] = p._on_done_generics[gi]
											end
											p._on_done_generics = nil
										end
										if p.receipt and save_ok ~= true then unconfirmed = true end
										clearPipeType(self, p, save_ok == true or nil)
										if p.on_end then
											local ok_end, err_end = pcall(p.on_end, p.save)
											if not ok_end then
												print("[SAVEFILE PIPE] on_end callback error:", p.savename, p.type, err_end)
											end
										end
									end
								end
							end
						end

						if #retry_batch > 0 then
							batch_dispatched = false
							for i = 1, #retry_batch do
								local p = retry_batch[i]
								print("[SAVEFILE PIPE] *RE*new save running in the pipe:", p.savename, p.type, "::", p.id, "::", p.baseobject, "=>", p.object, "("..p.nb_objects..")")
								local ok_ser, err_ser = serializePipeEntry(self, p, waiton)
								if ok_ser == nil and err_ser == "collision" then
									table.insert(self.pipe, 1, p)
								elseif not ok_ser then
									print("[SAVEFILE PIPE] Retry serialization failed; preserving previous save:", p.savename, p.type, err_ser)
									logArchiveFailure(p)
									batch_failed = true
									any_failed_overall = true
									last_err_overall = tostring(err_ser)
									recordPipeFailure(self, err_ser)
									clearPipeType(self, p, false)
								end
							end
							if next(waiton) ~= nil then
								if browser then core.serial.threadSave(true) else core.serial.threadSave() end
								batch_dispatched = true
								print("[SAVEFILE PIPE] Resaving batch sent:", #retry_batch)
							end
						end
						self.retry_batch = nil
					end
				end
			end
		end, debug.traceback)

		if not ok_batch then
			print("[SAVEFILE PIPE] Unhandled error in save coroutine:", err_batch)
			batch_failed = true
			any_failed_overall = true
			last_err_overall = tostring(err_batch)
			recordPipeFailure(self, err_batch)
			if self._active_save_entry then
				local active_zip = self._active_save_entry.save and self._active_save_entry.save.current_save_zip or nil
				if active_zip or self._active_save_entry._stage_gen then
					abortTmpArchive(active_zip, self._active_save_entry._stage_gen)
				end
				clearPipeType(self, self._active_save_entry, false)
			end
			if self.retry_batch then
				for i = 1, #self.retry_batch do
					clearPipeType(self, self.retry_batch[i], false)
				end
			end
			if not batch_dispatched then
				for _, entry in pairs(waiton) do
					local entry_zip = entry and entry.save and entry.save.current_save_zip or nil
					if entry_zip or (entry and entry._stage_gen) then
						abortTmpArchive(entry_zip, entry._stage_gen)
					end
					clearPipeType(self, entry, false)
				end
				for i = 1, #self.pipe do
					clearPipeType(self, self.pipe[i], false)
				end
				self.pipe = {}
			elseif next(waiton) ~= nil and core and core.serial and core.serial.popSaveReturn then
				-- Drain remaining in-flight worker completions without discarding newly pushed saves
				local ok_drain, err_drain = savePcall(function()
					while next(waiton) do
						local pop, save_ok = pollArchive()
						if not pop then
							self._waiting_native_io = true
							coroutine.yield()
							self._waiting_native_io = false
						else
							local done_entry = waiton[pop]
							waiton[pop] = nil
							if save_ok ~= false then save_ok = nil end
							clearPipeType(self, done_entry, save_ok)
						end
					end
				end)
				self._waiting_native_io = false
				if not ok_drain or next(waiton) ~= nil then
					print("[SAVEFILE PIPE] Recovery drain failed; retaining unresolved completions:", err_drain)
					self.unresolved_waiton = self.unresolved_waiton or {}
					for k, v in pairs(waiton) do
						self.unresolved_waiton[k] = v
					end
					unresolved_blocked = true
				end
			end
			self.archive_on_done = {}
			if batch_has_pair and util and util.isAndroid and util.isAndroid() then
				pair_failed = true
			elseif game and game.log then
				pcall(game.log, "#LIGHT_RED#Saving failed; previous save preserved.")
			end
		end

		-- Shared post-iteration tail (runs on BOTH normal and exceptional completion)
		self.waiton = nil
		self.retry_batch = nil
		self._active_save_entry = nil
		self._waiting_native_io = false
		if not ran_any_new_archive then
			any_failed_overall = any_failed_overall or prev_failed
			last_err_overall = last_err_overall or prev_error
		end
		self.last_save_failed = any_failed_overall
		self.last_save_error = any_failed_overall and (last_err_overall or "Saving failed; previous save preserved.") or nil
		self.saving = false
		pcall(function()
			if game and game.getPlayer and game:getPlayer() then game:getPlayer().changed = true end
		end)

		-- Archive-scoped callbacks run only when THIS batch had no archive failures
		if batch_failed then
			self.archive_on_done = {}
		else
			drainArchiveOnDone(self)
		end

		-- External callbacks (e.g. PlayerProfile) always drain once saving == false
		drainExternalOnDone(self)
	until #self.pipe == 0 or unresolved_blocked

	-- One worker may handle either half, both halves or several requests.
	-- Never infer pair success from this worker's local failure count.
	local duplicate_failure = false
	if summaries then
		local failed, fresh = false, false
		for summary in pairs(summaries) do
			if summary.game ~= true or summary.world ~= true then unconfirmed = true end
			if summary.game == false or summary.world == false then
				failed = true
				if not summary.reported then fresh = true end
				summary.reported = true
			end
		end
		duplicate_failure = failed and not fresh
	end
	if any_failed_overall then
		if game and game.log then
			if pair_failed then
				if not duplicate_failure then pcall(game.log, "#LIGHT_RED#Save incomplete.") end
			else
				pcall(game.log, "#LIGHT_RED#Saving completed with errors; previous save preserved.")
			end
		end
	elseif ran_any_new_archive and not unconfirmed and not browser then
		if game and game.log then pcall(game.log, "Saving done.") end
	end

	if savefile_pipe and savefile_pipe.start_time then
		print("[SAVEFILE PIPE] saving took "..(os.time() - savefile_pipe.start_time).." seconds")
	end
	-- Persist only closed, validated archives with their matching metadata.
	-- A browser save completes when the IndexedDB transaction commits.
	if browser then
		if any_failed_overall or unconfirmed then core.serial.saveFailed()
		else core.serial.saveState(false) end
	end
end

local function waitForNativeSaveIo(max_wait_ms)
	local ms = tonumber(max_wait_ms)
	if not ms or ms ~= ms or ms == math.huge or ms == -math.huge then
		ms = 5
	end
	if ms < 1 then ms = 1 end
	if ms > 100 then ms = 100 end
	if _G.type(core) == "table" and _G.type(core.serial) == "table"
			and _G.type(core.serial.waitSaveReturn) == "function" then
		core.serial.waitSaveReturn(ms)
	elseif _G.type(core) == "table" and _G.type(core.game) == "table"
			and _G.type(core.game.sleep) == "function" then
		core.game.sleep(math.min(ms, 2))
	end
end

local function getPipeClockMs()
	if _G.type(core) == "table" and _G.type(core.game) == "table"
			and _G.type(core.game.getTime) == "function" then
		return core.game.getTime(), true
	end
	return os.time() * 1000, false
end

--- Force to wait for the saves
function _M:forceWait()
	print("[SAVEFILE PIPE] force waiting")
	if self.co and saveCoroutine() == self.co then return true end

	local co_alive = (self.co ~= nil and coroutine.status(self.co) ~= "dead")
	local has_unresolved = (self.unresolved_waiton and next(self.unresolved_waiton) ~= nil)
	local has_pending = self.saving
		or (#self.pipe > 0)
		or (self.waiton and next(self.waiton) ~= nil)
		or has_unresolved
		or (self.retry_batch and #self.retry_batch > 0)
	if not co_alive and not has_pending then
		return not self.last_save_failed, self.last_save_error
	end
	if not co_alive and (#self.pipe > 0 or has_unresolved) then
		self.co = coroutine.create(function() return self:doThread() end)
		if game and game.registerCoroutine then
			game:registerCoroutine("savefilepipe", self.co)
		end
	end
	if not self.co or coroutine.status(self.co) == "dead" then
		return not self.last_save_failed, self.last_save_error
	end

	local popup = Dialog:simpleWaiter(_t"Saving...", _t"Please wait while saving...", nil, 1000, self.total_nb)
	core.display.forceRedraw()

	local last_redraw_ms, has_ms_clock = getPipeClockMs()
	local cnt = 0
	while self.co and coroutine.status(self.co) ~= "dead" do
		local ok, err = coroutine.resume(self.co)
		if not ok then
			self.pipe = {}
			self.pipe_types = {}
			self.pipe_type_counts = {}
			self.saving = false
			self.waiton = nil
			self.retry_batch = nil
			self._active_save_entry = nil
			self._waiting_native_io = false
			self.archive_on_done = {}
			recordPipeFailure(self, err)
			drainExternalOnDone(self)
			popup:done()
			if browser then core.serial.saveFailed() end
			error(err, 0)
		end

		if self.co and coroutine.status(self.co) ~= "dead" then
			if self._waiting_native_io then
				waitForNativeSaveIo(5)
			end
			if has_ms_clock then
				local now_ms = core.game.getTime()
				if now_ms < last_redraw_ms or (now_ms - last_redraw_ms) >= 50 then
					last_redraw_ms = now_ms
					core.display.forceRedraw()
					pcall(function()
						if game and game.getPlayer and game:getPlayer() then game:getPlayer().changed = true end
					end)
				end
			else
				cnt = cnt + 1
				if cnt >= 1000 then
					core.display.forceRedraw()
					pcall(function()
						if game and game.getPlayer and game:getPlayer() then game:getPlayer().changed = true end
					end)
					cnt = 0
				end
			end
		end
	end

	popup:done()
	return not self.last_save_failed, self.last_save_error
end

--- Step the save coroutine headlessly (no UI popup, no forceRedraw) up to max_ms milliseconds
-- so background checkpoints flush serialized archives to disk before Android suspends the process.
-- @param max_ms maximum time budget in milliseconds (defaults to 2500)
-- @return true if the pipe fully drained with no errors, false otherwise
function _M:drainHeadless(max_ms)
	if self.co and saveCoroutine() == self.co then return true end
	max_ms = tonumber(max_ms)
	if not max_ms or max_ms ~= max_ms or max_ms == math.huge or max_ms == -math.huge then
		max_ms = 2500
	end
	if max_ms < 0 then max_ms = 0 end

	local function isIdle()
		local co_alive = (self.co ~= nil and coroutine.status(self.co) ~= "dead")
		local has_waiton = (self.waiton and next(self.waiton) ~= nil)
		local has_unresolved = (self.unresolved_waiton and next(self.unresolved_waiton) ~= nil)
		local has_retry = (self.retry_batch and #self.retry_batch > 0)
		return not co_alive
			and not self.saving
			and #self.pipe == 0
			and not has_waiton
			and not has_unresolved
			and not has_retry
	end

	if isIdle() then
		return not self.last_save_failed, self.last_save_error
	end

	local has_unresolved = (self.unresolved_waiton and next(self.unresolved_waiton) ~= nil)
	if (not self.co or coroutine.status(self.co) == "dead") and (#self.pipe > 0 or has_unresolved) then
		self.co = coroutine.create(function() return self:doThread() end)
		if game and game.registerCoroutine then
			game:registerCoroutine("savefilepipe", self.co)
		end
	end

	local start_ms = getPipeClockMs()
	local max_iters = 50000
	for _ = 1, max_iters do
		if self.co and coroutine.status(self.co) ~= "dead" then
			local ok, err = coroutine.resume(self.co)
			if not ok then
				self.pipe = {}
				self.pipe_types = {}
				self.pipe_type_counts = {}
				self.saving = false
				self.waiton = nil
				self.retry_batch = nil
				self._active_save_entry = nil
				self._waiting_native_io = false
				self.archive_on_done = {}
				recordPipeFailure(self, err)
				drainExternalOnDone(self)
				return false, err
			end
		end
		if isIdle() then
			self._waiting_native_io = false
			return not self.last_save_failed, self.last_save_error
		end
		local now_ms = getPipeClockMs()
		local elapsed = (now_ms >= start_ms) and (now_ms - start_ms) or 0
		if elapsed >= max_ms then
			break
		end
		-- Wait ONLY when yielded waiting on native threadSave worker completion;
		-- never sleep or block during Lua serialization yields so multi-archive saves drain at full speed.
		if self._waiting_native_io then
			local rem_ms = max_ms - elapsed
			waitForNativeSaveIo(math.min(5, math.max(1, math.floor(rem_ms))))
		end
	end

	return isIdle() and not self.last_save_failed, self.last_save_error
end

--- Allow to ignore saveversion token
function _M:ignoreSaveToken(v)
	self.ignore_save_token = v
end

--- Load a savefile
-- @param savename the name of the savefile to handle
-- @param type the Savefile method to use. I.e: "game", "level", "zone". This will cann the Savefile:saveGame, Savefile:saveLevel, Savefile:saveZone methods
-- @param class a class name, if different from the default one
function _M:doLoad(savename, type, class, ...)
	class = class or self.saveclass
	local Savefile = require(class)
	local id = Savefile["nameLoad"..type:lower():capitalize()](Savefile, ...)

	-- Look for it across all pending save stages (pipe, active serialization, waiton, retry_batch)
	local norm_savename = normalizeSavename(savename)
	local function matchesPending(p)
		return p and p.id == id and p.type == type and normalizeSavename(p.savename) == norm_savename
	end
	for i = 1, #self.pipe do
		local p = self.pipe[i]
		print("[SAVEFILE PIPE] looking for savefile to recover in the memory pipe", p.id, "?=?", id)
		if matchesPending(p) then
			print("[SAVEFILE PIPE] recovering save from memory in pipe:", savename, type, "::", id)
			return p.baseobject
		end
	end
	if matchesPending(self._active_save_entry) then
		print("[SAVEFILE PIPE] recovering save from active serialization:", savename, type, "::", id)
		return self._active_save_entry.baseobject
	end
	if self.waiton then
		for _, p in pairs(self.waiton) do
			if matchesPending(p) then
				print("[SAVEFILE PIPE] recovering save from waiton:", savename, type, "::", id)
				return p.baseobject
			end
		end
	end
	if self.unresolved_waiton then
		for _, p in pairs(self.unresolved_waiton) do
			if matchesPending(p) then
				print("[SAVEFILE PIPE] recovering save from unresolved_waiton:", savename, type, "::", id)
				return p.baseobject
			end
		end
	end
	if self.retry_batch then
		for i = 1, #self.retry_batch do
			local p = self.retry_batch[i]
			if matchesPending(p) then
				print("[SAVEFILE PIPE] recovering save from retry_batch:", savename, type, "::", id)
				return p.baseobject
			end
		end
	end

	local cur = Savefile:getCurrent()
	local save = Savefile.new(savename)
	local ret = save["load"..type:lower():capitalize()](save, ...)
	save:close()
	Savefile:setCurrent(cur)

	-- Check for validity
	if _G.type(ret) == "table" and type ~= "game" and type ~= "world" and not self.ignore_save_token then
		if not game:saveVersion(ret.__saved_saveversion) then
			print("Loading savefile", savename, type, class," with id", ret.__saved_saveversion, "but current game does not know this token => ignoring")
			return nil
		end
	end

	return ret
end

origPush, origPushGeneric, origDoThread = _M.push, _M.pushGeneric, _M.doThread
