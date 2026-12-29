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
--
-- Modified 2026-12-18: skip non-table memo lookups in clonerecursfull and reuse
-- serializer callbacks per Savefile, adapted from Faster ToME4 v0.2.13
-- (Yutio888, GPL-3.0-or-later).

--- Base class used by pretty much everything
-- @classmod engine.class

if not _G.__class_module then
	-- betterized version of module
	local oldmodule = module
	local _G = _G
	function _G.module(name, ...)
		setfenv(1, _G)
		oldmodule(name, ...)
		-- dance around since module() returns nothing
		local modtab = _G.getfenv(1)
		_G.setfenv(1, _G)
		local meta = getmetatable(modtab)
		-- remove _G!
		if meta and meta.__index == _G then
			meta.__index = nil
			setmetatable(modtab, meta)
		end
		local env = {}
		for k, v in pairs(modtab) do env[k] = v end
		setmetatable(env, {__index = _G})
		assert(env.getfenv == _G.getfenv)
		local proxy = setmetatable({}, {__index = env,
			__newindex = function(t, k, v)
				env[k] = v
				modtab[k] = v
			end})
		setfenv(2, proxy)
		assert(proxy.getfenv == _G.getfenv)
	end
	_G.__class_module = true
end

module("class", package.seeall)

local base = _G
local run_inherited = {}

--- Search
-- @local
local function search(k, plist)
	for i=1, #plist do
		local v = plist[i][k]     -- try `i'-th superclass
		if v then return v end
	end
end

--- Calls init() for module and sets up some variables
-- @param[type=table] c class
-- @return class
function make(c)
	setmetatable(c, {__index=_M})
	c.__CLASS = true
	c.new = function(...)
		local obj = {}
		obj.__CLASSNAME = c._NAME
		obj.__ATOMIC = true
		setmetatable(obj, {__index=c})
		if obj.init then obj:init(...) end
		return obj
	end
	c.castAs = function(o)
		o.__CLASSNAME = c._NAME
		setmetatable(o, {__index=c})
		return o
	end
	return c
end

local skip_key = {init=true, _NAME=true, _M=true, _PACKAGE=true, new=true, _BASES=true, castAs=true}
--- Inherit
-- @return function(c)
function inherit(...)
	local bases = {...}
	local basenames = {}
	for _, b in ipairs(bases) do if b._NAME then basenames[b._NAME] = true end end
	return function(c)
		c._BASES = bases
		-- Recursive inheritance caching
		-- Inheritance proceeds from the first to last argument, so if the first and last base classes share a key the value will match the last base class
		if #bases > 1 then
			local completed_bases = {}
--			local inheritance_mapper = {}
			local cache_inheritance
			cache_inheritance = function(c, base)
				-- Only cache a base class once
				if not completed_bases[base] then
					-- Recurse first so we replace those values
					if base._BASES and type(base._BASES) == "table" then
						for i, _base in ipairs(base._BASES) do
							cache_inheritance(c, _base)
						end
					end
					-- Cache all the immediate variables
--					local ncopied = 0
					for k, e in pairs(base) do
						if not skip_key[k] and (base[k] ~= nil) then
--							if c[k] ~= nil then
--								print(("INHERIT: *WARNING* replacing interface value %s (%s) from %s with (%s) from %s"):format(k, tostring(c[k]), inheritance_mapper[k], tostring(base[k]), base._NAME))
--							else
--								print(("INHERIT: caching interface value %s (%s) from %s to %s"):format(k, tostring(e), base._NAME, c._NAME))
--							end
							c[k] = base[k]
--							inheritance_mapper[k] = base._NAME
--							ncopied = ncopied + 1
						end
					end
--					print(("INHERIT: cached %d values from %s to %s"):format(ncopied, base._NAME, c._NAME))
					completed_bases[base] = true
					completed_bases[#completed_bases+1] = base
				end
			end
			local i = 1
			while i <= #bases do
--				print(("INHERIT: base class #%d, %s"):format(i, bases[i]._NAME))
				cache_inheritance(c, bases[i])
				i = i + 1
			end
--			print(("INHERIT: recursed through %d base classes for %s"):format(#completed_bases, c._NAME))
		end
		setmetatable(c, {__index=bases[1]})
		c.new = function(...)
			local obj = {}
			obj.__CLASSNAME = c._NAME
			obj.__ATOMIC = true
			setmetatable(obj, {__index=c})
			if obj.init then obj:init(...) end
			return obj
		end
		c.castAs = function(o)
			o.__CLASSNAME = c._NAME
			setmetatable(o, {__index=c})
			return o
		end
		if c.inherited then
			run_inherited[#run_inherited+1] = function()
				local i = 1
				while i <= #bases do
					c:inherited(bases[i], i)
					i = i + 1
				end
			end
		end
		return c
	end
end

function _M:importInterface(base)
	for k, e in pairs(base) do
		if not skip_key[k] and (base[k] ~= nil) then
			self[k] = base[k]
		end
	end
end

function _M:getClassName()
	return self.__CLASSNAME or self._NAME
end

function _M:getClass()
	return getmetatable(self).__index
end

function _M:isClassName(name)
	if self.__CLASSNAME == name then return true end
	if self._NAME == name then return true end
	if self._BASES then
		for _, b in ipairs(self._BASES) do
			if b._NAME == name then return true end
			if b:isClassName(name) then return true end
		end
	end
	return false
end

function _M:runInherited()
	for _, f in ipairs(run_inherited) do
		f()
	end
end

local function clonerecurs(d)
	local n = {}
	for k, e in pairs(d) do
		local nk, ne = k, e
		if type(k) == "table" and not k.__ATOMIC and not k.__CLASSNAME then nk = clonerecurs(k) end
		if type(e) == "table" and not e.__ATOMIC and not e.__CLASSNAME then ne = clonerecurs(e) end
		n[nk] = ne
	end
	setmetatable(n, getmetatable(d))
	return n
end
--[[
local function cloneadd(dest, src)
	for k, e in pairs(src) do
		local nk, ne = k, e
		if type(k) == "table" then nk = cloneadd(k) end
		if type(e) == "table" then ne = cloneadd(e) end
		dest[nk] = ne
	end
end
]]
function _M:clone(t)
	local n = clonerecurs(self)
	if t then
--		error("cloning mutation not yet implemented")
--		cloneadd(n, t)
		for k, e in pairs(t) do n[k] = e end
	end
	setmetatable(n, getmetatable(self))
	if n.cloned then n:cloned(self) end
	return n
end

-- Bind builtins and the iterator once. Ordinary clones keep the original next
-- loop without a filter lookup, module-proxy global hop, or extra call argument.
local next, type, rawequal, rawget, getmetatable, setmetatable, pcall, error =
	next, type, rawequal, rawget, getmetatable, setmetatable, pcall, error
local function clonerecursfullWith(next)
	local function clonerecursfull(clonetable, d, noclonecall, use_saveinstead)
		local orig = d
		if use_saveinstead and (d.__ATOMIC or d.__CLASSNAME) and d.__SAVEINSTEAD then
			d = d.__SAVEINSTEAD
			if clonetable[d] then
				clonetable[orig] = clonetable[d]
				return clonetable[d], 0
			end
		end

		local nb = 0
		local add
		local n = {}
		clonetable[d] = n
		if orig ~= d then clonetable[orig] = n end

		local k, e = next(d)
		while k ~= nil do
			local nk, ne = k, e
			if type(k) == "table" then
				if clonetable[k] then nk = clonetable[k]
				else nk, add = clonerecursfull(clonetable, k, noclonecall, use_saveinstead) nb = nb + add
				end
			end

			if type(e) == "table" then
				if clonetable[e] then ne = clonetable[e]
				elseif k ~= "__threads" then ne, add = clonerecursfull(clonetable, e, noclonecall, use_saveinstead) nb = nb + add
				end
			end
			n[nk] = ne

			k, e = next(d, k)
		end
		setmetatable(n, getmetatable(d))
		if not noclonecall and n.cloned and (n.__ATOMIC or n.__CLASSNAME) then n:cloned(d) end
		if n.__ATOMIC or n.__CLASSNAME then nb = nb + 1 end
		return n, nb
	end
	return clonerecursfull
end
local clonerecursfull = clonerecursfullWith(next)
local browserClone = core and core.browser and core.browser.bindSaveClone
	and core.browser.bindSaveClone(next, type, getmetatable, setmetatable)

--- Clones the object, and all subobjects without cloning a subobject twice
-- @param[type=table] self  Object to be cloned.
-- @param[type=table] post_copy  Optional, a table to be merged (recursively) with the new object after cloning.
-- @return a reference to the clone
function _M:cloneFull(post_copy)
	local clonetable = {}
	local n = clonerecursfull(clonetable, self, nil, nil)
	if post_copy then
		table.merge(n, post_copy, true)
	end
	return n
--	return core.serial.cloneFull(self)
end

--- Automatically called by cloneCustom()
local function cloneCustomRecurs(clonetable, d, noclonecall, use_saveinstead, alt_nodes, type_checker, first)
	local orig = d
	if use_saveinstead and (d.__ATOMIC or d.__CLASSNAME) and d.__SAVEINSTEAD then
		d = d.__SAVEINSTEAD
		if clonetable[d] then
			clonetable[orig] = clonetable[d]
			return clonetable[d], 0
		end
	end
	if not first and type_checker and d.__CLASSNAME then
		if not type_checker(d) then return d, 1 end
	end

	local nb = 0
	local add
	local n = {}
	clonetable[d] = n
	if orig ~= d then clonetable[orig] = n end

	local k, e = next(d)
	while k ~= nil do
		local skip = false
		local nk_alt, ne_alt = nil, nil
		if alt_nodes and first then
			local alt = alt_nodes[k]
			local matched_key = (alt ~= nil)
			if alt == nil then
				alt = alt_nodes[e]
			end
			if alt == false then
				skip = true
			elseif type(alt) == "table" then
				if matched_key and alt.k ~= nil then nk_alt = alt.k end
				if alt.v ~= nil then ne_alt = alt.v end
			end
		end
		if not skip then
			local nk, ne
			if nk_alt ~= nil then nk = nk_alt else nk = k end
			if ne_alt ~= nil then ne = ne_alt else ne = e end
			
			if clonetable[nk] then nk = clonetable[nk]
			elseif type(nk) == "table" then nk, add = cloneCustomRecurs(clonetable, nk, noclonecall, use_saveinstead, alt_nodes, type_checker, false) nb = nb + add
			end

			if clonetable[ne] then ne = clonetable[ne]
			elseif type(ne) == "table" and (type(nk) ~= "string" or nk ~= "__threads") then ne, add = cloneCustomRecurs(clonetable, ne, noclonecall, use_saveinstead, alt_nodes, type_checker, false) nb = nb + add
			end
			
			n[nk] = ne
		end
		k, e = next(d, k)
	end
	setmetatable(n, getmetatable(d))
	if not noclonecall and n.cloned and (n.__ATOMIC or n.__CLASSNAME) then n:cloned(d) end
	if n.__ATOMIC or n.__CLASSNAME then nb = nb + 1 end
	return n, nb
end

--- Clones the object, with custom logic
-- Based on cloneFull(), with added functionality to skip/replace specified nodes.
-- @param[type=table] self  Object to be cloned.
-- @param[type=table] alt_nodes  Optional, these nodes will use a specified key/value on the clone instead of copying from the target.
-- @  Table keys should be the nodes to skip/replace (field name or object reference).
-- @  Each key should be set to false (to skip assignment entirely) or a table with up to two nodes:
-- @    k = a name/ref to substitute for instances of this field,
-- @      or nil to use the default name/ref as keys on the clone
-- @    v = the value to assign for instances of this node,
-- @      or nil to use the default assignment value
-- @param[type=function] type_checker  Optional, a function that returns true if the given object is to be cloned and false if it is to be referenced
-- @param[type=table] post_copy  Optional, a table to be merged (recursively) with the new object after cloning.
-- @return a reference to the clone
function _M:cloneCustom(alt_nodes, type_checker, post_copy)
	local clonetable = {}
	local n = cloneCustomRecurs(clonetable, self, nil, nil, alt_nodes, type_checker, true)
	if post_copy then
		table.merge(n, post_copy, true)
	end
	return n
end

--- Clones the object, and all subobjects without cloning a subobject twice
-- Does not invoke clone methods as this is not for reloading, just for saving
-- @return the clone and the number of cloned objects
function _M:cloneForSave()
	local clonetable = {}
	if browserClone then return browserClone(self, clonetable, clonerecursfull) end
	return clonerecursfull(clonetable, self, true, true)
--	return core.serial.cloneFull(self)
end

-- Internal pipe variant. Skip edges, never values: another path to a list
-- or one of its prototypes still goes through the same deep clone memo.
local saveClone = _M.cloneForSave
local rejectSnapshot = {}
function _M.cloneForZoneSave(root, zone, standard, level, allow_plain, floors)
	local has_level = level ~= nil
	if (has_level and (type(level) ~= "table" or rawequal(level, root) or rawequal(level, zone)))
		or not standard(root) or root.cloneForSave ~= saveClone then return end
	local owners = {}
	if zone ~= nil then owners[zone] = true end
	if has_level then owners[level] = true end
	if floors then
		for floor in next, floors do owners[floor] = true end
	end
	-- A skipped predecessor can have memoized a redirecting object as
	-- itself. Only inspect earlier omissions when a new redirect is reached.
	-- Keep this identity set separate from the clone memo: shared objects
	-- still need real copies when reached from a retained edge.
	local pending, seen = {}, nil
	local function inspect(o, depth)
		if seen[o] then return end
		if depth > 128 then error(rejectSnapshot, 0) end
		local safe, replacement = standard(o)
		if not safe then error(rejectSnapshot, 0) end
		seen[o] = true
		if replacement then
			if not seen[replacement] then return inspect(replacement, depth + 1) end
			return
		end
		local next_depth = depth + 1
		for k, v in next, o do
			if type(k) == "table" and not seen[k] then inspect(k, next_depth) end
			if type(v) == "table" and not seen[v] then inspect(v, next_depth) end
		end
	end
	-- A memo miss precedes recursion into either a key or a value, including
	-- the one-hop replacement. Reject before even the clone's normal lookups
	-- can invoke an unknown metamethod and then repeat it on fallback.
	local memo = setmetatable({}, {__index=function(m, o)
		local safe, replacement = standard(o)
		if not safe then error(rejectSnapshot, 0) end
		if replacement and #pending > 0 then
			-- Omitted edges come only from ancestors already in the clone memo.
			if not seen then seen = {[root]=true} end
			for owner in next, owners do
				if rawget(m, owner) then seen[owner] = true end
			end
			for i = #pending, 1, -1 do
				inspect(pending[i], 1)
				pending[i] = nil
			end
		end
	end})
	local function advance(d, key)
		local k, v = next(d, key)
		if rawequal(d, zone) then
			while k == "npc_list" or k == "grid_list" or k == "object_list" or k == "trap_list" do
				if type(v) == "table" then pending[#pending+1] = v end
				k, v = next(d, k)
			end
		elseif k == "entities_list" and owners[d] then
			if type(v) == "table" then pending[#pending+1] = v end
			k, v = next(d, k)
		end
		-- The legacy thread exception can depend on an earlier memo hit.
		if k == "__threads" and type(v) == "table" then error(rejectSnapshot, 0) end
		return k, v
	end
	local recurse = clonerecursfullWith(advance)
	local ok, copy, count
	if browserClone then
		ok, copy, count = pcall(browserClone, root, memo, recurse, owners, advance, rejectSnapshot, allow_plain)
	else
		ok, copy, count = pcall(recurse, memo, root, true, true)
	end
	if ok then return copy, count end
	if not rawequal(copy, rejectSnapshot) then error(copy, 0) end
end

--- Replaces the object with an other, by copying (not deeply)
function _M:replaceWith(t)
	if self.replacedWith then self:replacedWith(false, t) end

	-- Delete fields
	while next(self) do
		self[next(self)] = nil
	end
	for k, e in pairs(t) do
		self[k] = e
	end
	setmetatable(self, getmetatable(t))

	if self.replacedWith then self:replacedWith(true) end
end

-- ---------------------------------------------------------------------
-- ---------------------------------------------------------------------
-- Hooks & Events system
-- ---------------------------------------------------------------------
-- ---------------------------------------------------------------------

local _hooks = {hooks={}, list={}}
local _current_hook_dir = nil

function _M:setCurrentHookDir(dir)
	_current_hook_dir = dir
end

function _M:loadHooksFile(file)
	assert(_current_hook_dir, "loadHooksFile can only be used in hooks/load.lua")	

	local f, err = loadfile(_current_hook_dir.."/"..file)
	if not f and err then error(err) end
	setfenv(f, setmetatable({}, {__index = _G}))
	return f()
end

function _M:bindHook(hook, fct)
	if type(fct) == "string" and _current_hook_dir then
		local f, err = loadfile(_current_hook_dir..fct..".lua")
		if not f then error(err) end
		local ok, hook = pcall(f)
		if not ok then error(hook) end
		fct = hook
	end

	_hooks.list[hook] = _hooks.list[hook] or {}
	table.insert(_hooks.list[hook], fct)

	local sfct = [[return function(l, self, data) local ok=false]]

	for i, fct in ipairs(_hooks.list[hook]) do
		sfct = sfct..([[ if l[%d](self, data) then ok=true end]]):format(i)
	end

	sfct = sfct..[[ return ok end]]
	local f, err = loadstring(sfct)
	if not f then error(err) end
	_hooks.hooks[hook] = f()
end

function _M:hasHook(hook)
	return _hooks.hooks[hook] ~= nil
end

function _M:triggerHook(hook)
	local h = hook[1]
	if not _hooks.hooks[h] then return end
	return _hooks.hooks[h](_hooks.list[h], self, hook)
end

-- ---------------------------------------------------------------------
-- ---------------------------------------------------------------------
-- LOAD & SAVE
-- ---------------------------------------------------------------------
-- ---------------------------------------------------------------------

-- Weak key+value cache (both weak to avoid Lua 5.1 non-ephemeron retention
-- since pair closures upvalue savefile). Each pair only calls savefile methods
-- and never captures `self`, so concurrent/sequential object saves stay isolated.
local save_callbacks = setmetatable({}, {__mode = "kv"})

__zipname_zf_store = {}
function _M:save(filter, allow)
	filter = filter or {}
	if self._no_save_fields then table.merge(filter, self._no_save_fields) end
	if not allow then
		filter.new = true
		filter._no_save_fields = true
		filter._mo = true
		filter._last_mo = true
		filter._mo_final = true
		filter._hooks = true
	else
		filter.__CLASSNAME = true
	end
	local mt = getmetatable(self)
	setmetatable(self, {})
	local savefile = engine.Savefile.current_save
	local pair = save_callbacks[savefile]
	if not pair then
		pair = {}
		pair.name = function(t)
			local _ = pair
			return savefile:getFileName(t)
		end
		pair.add = function(t)
			local _ = pair
			savefile:addToProcess(t)
		end
		save_callbacks[savefile] = pair
	end

	local ok, err = pcall(function()
		local s = core.serial.new(
			-- Zip to write to
			savefile.current_save_zip,
			-- Namer
			pair.name,
			-- Processor
			pair.add,
			-- Allowed table
			allow and filter or nil,
			-- Disallowed table
			not allow and filter or nil,
			-- 2nd disallowed table
			self._no_save_fields
		)
		s:toZip(self)
	end)

	setmetatable(self, mt)
	if not ok then error(err, 0) end
end

_M.LOAD_SELF = {}

local function deserialize(string, src)
	local compatible, code, message = core.serial.checkFormat(string)
	if not compatible then
		error(("refusing serialized data [%s]: %s"):format(
			tostring(code), tostring(message)), 0)
	end
	local f, err = loadstring(string)
	if not f then error("error compiling serialized data: "..tostring(err), 0) end
	local self_obj = nil
	setfenv(f, {
		setLoaded = function(name, t)
--			print("[setLoaded]", name, t)
			local cur = engine.Savefile.current_save
			cur.loaded[name] = t
			if cur.registerLoadedRoot then
				cur:registerLoadedRoot(t)
			end
			if src ~= nil and name == src then
				self_obj = t
			end
		end,
		loadstring = loadstring,
		loadObject = function(n)
			if src ~= nil and n == src then
				if self_obj ~= nil then
					return self_obj
				end
				local cur = engine.Savefile.current_save
				if cur and cur.loaded and cur.loaded[n] ~= nil then
					return cur.loaded[n]
				end
				return _M.LOAD_SELF
			else
				return engine.Savefile.current_save:loadReal(n)
			end
		end,
	})
	return f()
end

function load(str, delayloading)
	local obj = deserialize(str, delayloading)
	if obj then
--		print("setting obj class", obj.__CLASSNAME)
		setmetatable(obj, {__index=require(obj.__CLASSNAME)})
		if obj.loaded then
--			print("loader found for class", obj, obj.__CLASSNAME, obj.loadNoDelay, obj.loaded, require(obj.__CLASSNAME).loaded)
			if delayloading and not obj.loadNoDelay then
				engine.Savefile.current_save:addDelayLoad(obj)
			else
				obj:loaded()
			end
		end
	end
	return obj
end

--- "Reloads" a cloneFull result object
-- This will make sure each object and subobject method :loaded() is called
function _M:cloneReloaded()
	local all_objs = {}
	local obj_seen = {}
	local nodelay_objs = {}
	local delay_load = {}
	local seen = {}

	local function collectObj(obj)
		if obj_seen[obj] then return end
		obj_seen[obj] = true
		all_objs[#all_objs + 1] = obj
	end

	local function recurs(t)
		if seen[t] then return end
		seen[t] = true
		for k, e in pairs(t) do
			if type(k) == "table" then
				recurs(k)
			end
			if type(e) == "table" then
				recurs(e)
			end
		end
		if t.__CLASSNAME then collectObj(t) end
	end

	-- Phase 1: read-only DFS post-order traversal so :loaded() never mutates tables during pairs()
	-- and root/ancestors are always collected after descendants (even with back-edges).
	recurs(self)

	-- Phase 2: attach all metatables first, then run immediate and delayed loaders
	for i = 1, #all_objs do
		local obj = all_objs[i]
		setmetatable(obj, {__index = require(obj.__CLASSNAME)})
		if obj.loaded then
			if not obj.loadNoDelay then
				delay_load[#delay_load + 1] = obj
			else
				nodelay_objs[#nodelay_objs + 1] = obj
			end
		end
	end

	for i = 1, #nodelay_objs do
		nodelay_objs[i]:loaded()
	end

	-- Compute delayed loads in reverse order (parent before child, matching Savefile)
	for i = #delay_load, 1, -1 do
		delay_load[i]:loaded()
	end
end

return _M
