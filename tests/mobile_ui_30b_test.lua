-- Batch 30b unit tests: physical-pixel logical-coordinate full_fbo,
-- scaled SurfaceZone/TreeList surface creation, and font word_size_cache zoom sync.

local passed, failed = 0, 0
local scenarios_passed, scenarios_failed = 0, 0
local function assert_eq(a, b, msg)
	if a ~= b then
		failed = failed + 1
		io.stderr:write(string.format("FAIL: %s (got %s, expected %s)\n", msg or "", tostring(a), tostring(b)))
	else
		passed = passed + 1
	end
end
local function assert_true(v, msg)
	if not v then
		failed = failed + 1
		io.stderr:write(string.format("FAIL: %s (expected truthy, got %s)\n", msg or "", tostring(v)))
	else
		passed = passed + 1
	end
end
local function test(name, fn)
	local before_failed = failed
	local ok, err = pcall(fn)
	if not ok then
		failed = failed + 1
		scenarios_failed = scenarios_failed + 1
		io.stderr:write(string.format("ERROR in %s: %s\n", name, tostring(err)))
	elseif failed > before_failed then
		scenarios_failed = scenarios_failed + 1
	else
		scenarios_passed = scenarios_passed + 1
		print("PASS: " .. name)
	end
end

local function extract_createFBOs(path)
	local f = assert(io.open(path, "r"))
	local src = f:read("*a")
	f:close()
	local helper = src:match("\n(function _M:computeMapFBOSize%(.-)\nend")
	local body = assert(src:match("\n(function _M:createFBOs%(.-)\nend"), "createFBOs not found in " .. path) .. "\nend"
	if helper then
		return helper .. "\nend\n" .. body
	end
	return body
end

test("boot createFBOs uses physical-pixel full_fbo (7th/8th size retval), falls back, and stays 1x on desktop", function()
	local body = extract_createFBOs("game/engines/default/modules/boot/class/Game.lua")
	local calls = {}
	local fail_scaled = false
	local disp_rw, disp_rh = 2400, 1080
	local disp_pw, disp_ph = 2400, 1080
	local lw, lh = 2400 / 1.4, 1080 / 1.4
	local env = setmetatable({
		_M = {},
		game = { w = lw, h = lh },
		Shader = { new = function() return { shad = {}, setUniform = function() end } end },
		core = {
			display = {
				size = function() return lw, lh, false, false, disp_rw, disp_rh, disp_pw, disp_ph end,
				newFBO = function(w, h, nbt, cw, ch)
					calls[#calls + 1] = { w = w, h = h, nbt = nbt, cw = cw, ch = ch }
					if fail_scaled and cw then return nil end
					return { w = w, h = h, cw = cw, ch = ch }
				end,
			},
		},
	}, { __index = _G })
	setfenv(assert(loadstring(body, "boot_createFBOs")), env)()

	local self = { w = lw, h = lh }
	env._M.createFBOs(self)
	assert_eq(#calls, 2, "boot zoomed creates map fbo + full_fbo")
	assert_eq(calls[1].w, 2400, "boot map fbo pixel w is 2400 (Batch 47)")
	assert_eq(calls[1].h, 1080, "boot map fbo pixel h is 1080 (Batch 47)")
	assert_eq(calls[1].cw, lw, "boot map fbo coord_w is game.w")
	assert_eq(calls[2].w, 2400, "full_fbo pixel w is 2400")
	assert_eq(calls[2].h, 1080, "full_fbo pixel h is 1080")
	assert_eq(calls[2].nbt, 1, "full_fbo nbt is 1")
	assert_eq(calls[2].cw, lw, "full_fbo coord_w is self.w")
	assert_eq(calls[2].ch, lh, "full_fbo coord_h is self.h")

	-- Desktop HiDPI: window 1280x720 (5th/6th), drawable 2560x1440 (7th/8th)
	calls = {}
	disp_rw, disp_rh = 1280, 720
	disp_pw, disp_ph = 2560, 1440
	self.w, self.h = 1280, 720
	lw, lh = 1280, 720
	env.game.w, env.game.h = 1280, 720
	env._M.createFBOs(self)
	assert_eq(calls[2].w, 2560, "HiDPI full_fbo uses 7th retval pix_w")
	assert_eq(calls[2].h, 1440, "HiDPI full_fbo uses 8th retval pix_h")
	assert_eq(calls[2].cw, 1280, "HiDPI full_fbo coord_w stays window logical w")

	-- Fallback when scaled newFBO fails (both fbo and full_fbo fall back to 2-arg logical)
	calls = {}
	fail_scaled = true
	disp_rw, disp_rh = 2400, 1080
	disp_pw, disp_ph = nil, nil
	lw, lh = 2400 / 1.4, 1080 / 1.4
	self.w, self.h = lw, lh
	env.game.w, env.game.h = lw, lh
	env._M.createFBOs(self)
	assert_eq(#calls, 4, "boot falls back to logical fbo + full_fbo on scaled failure")
	assert_eq(calls[3].w, 2400, "nil pix_w falls back to real_w before logical fallback")
	assert_eq(calls[4].w, lw, "fallback full_fbo w is self.w")
	assert_eq(calls[4].cw, nil, "fallback full_fbo has no coord override")

	-- Desktop 1.0x
	calls = {}
	fail_scaled = false
	disp_rw, disp_rh = 1280, 720
	disp_pw, disp_ph = 1280, 720
	self.w, self.h = 1280, 720
	lw, lh = 1280, 720
	env.game.w, env.game.h = 1280, 720
	env._M.createFBOs(self)
	assert_eq(#calls, 2, "boot desktop creates 2 fbos")
	assert_eq(calls[1].cw, nil, "desktop map fbo has no coord override")
	assert_eq(calls[2].w, 1280, "desktop full_fbo w is 1280")
	assert_eq(calls[2].cw, nil, "desktop full_fbo has no coord override")
end)

test("tome createFBOs uses physical-pixel map fbo/fbo2 and full_fbo when zoomed (Batch 47)", function()
	local body = extract_createFBOs("game/modules/tome/class/Game.lua")
	local calls = {}
	local lw, lh = 2400 / 1.4, 1080 / 1.4
	local env = setmetatable({
		_M = {},
		print = function() end,
		Map = { viewport = { width = 1714, height = 771 }, enableFBORenderer = function() end },
		Shader = { new = function() return { shad = {} } end },
		core = {
			display = {
				size = function() return lw, lh, false, false, 2400, 1080 end,
				newFBO = function(w, h, nbt, cw, ch)
					calls[#calls + 1] = { w = w, h = h, nbt = nbt, cw = cw, ch = ch }
					return { w = w, h = h, cw = cw, ch = ch }
				end,
			},
			particles = { defineFramebuffer = function() end },
		},
	}, { __index = _G })
	setfenv(assert(loadstring(body, "tome_createFBOs")), env)()

	local self = { w = lw, h = lh }
	env._M.createFBOs(self)
	assert_eq(#calls, 3, "tome creates full_fbo, fbo, fbo2")
	assert_eq(calls[1].w, 2400, "tome full_fbo pixel w is 2400")
	assert_eq(calls[1].h, 1080, "tome full_fbo pixel h is 1080")
	assert_eq(calls[1].cw, lw, "tome full_fbo coord_w is self.w")
	assert_eq(calls[1].ch, lh, "tome full_fbo coord_h is self.h")
	assert_eq(calls[2].w, 2400, "tome fbo pixel w is 2400 (Batch 47)")
	assert_eq(calls[2].h, 1079, "tome fbo pixel h is 1079 (Batch 47)")
	assert_eq(calls[2].cw, 1714, "tome fbo coord_w is Map.viewport.width")
	assert_eq(calls[3].w, 2400, "tome fbo2 pixel w matches fbo")
	assert_eq(calls[3].h, 1079, "tome fbo2 pixel h matches fbo")
	assert_eq(calls[3].cw, 1714, "tome fbo2 coord_w is Map.viewport.width")
end)

test("SurfaceZone and TreeList forward screen_zoom to core.display.newSurface only when > 1", function()
	local sz_src = assert(io.open("game/engines/default/engine/ui/SurfaceZone.lua", "r")):read("*a")
	local tl_src = assert(io.open("game/engines/default/engine/ui/TreeList.lua", "r")):read("*a")
	assert_true(sz_src:find("core.display.newSurface(sw, sh, surf_scale)", 1, true) ~= nil, "SurfaceZone passes surf_scale")
	assert_true(sz_src:find("core.display.newSurface(sw, sh)", 1, true) ~= nil, "SurfaceZone keeps 2-arg path at 1x")
	assert_true(tl_src:find("core.display.newSurface(col.width, self.fh, surf_scale)", 1, true) ~= nil, "TreeList passes surf_scale")
	assert_true(tl_src:find("core.display.newSurface(col.width, self.fh)", 1, true) ~= nil, "TreeList keeps 2-arg path at 1x")
end)

test("utils.lua syncs word_size_cache when screen_zoom changes", function()
	local u_src = assert(io.open("game/engines/default/engine/utils.lua", "r")):read("*a")
	assert_true(u_src:find("word_size_cache_zoom", 1, true) ~= nil, "word_size_cache_zoom present in utils.lua")
	assert_true(u_src:find("sync_word_size_cache_zoom()", 1, true) ~= nil, "sync_word_size_cache_zoom called")
end)

print(string.format("\nSummary: %d/%d scenarios passed, %d assertions passed, %d failed",
	scenarios_passed, scenarios_passed + scenarios_failed, passed, failed))
if failed > 0 then os.exit(1) end
