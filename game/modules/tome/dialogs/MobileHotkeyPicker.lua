-- ToME - Tales of Maj'Eyal
-- Mobile Hotkey Icon-Grid Picker Dialog (Batch 42)
-- Replaces narrow text listPopup on mobile with a high-density icon grid,
-- right-side talent detail preview, and two-tap instant bind.

require "engine.class"
local Dialog = require "engine.ui.Dialog"
local Base = require "engine.ui.Base"
local Focusable = require "engine.ui.Focusable"
local Button = require "engine.ui.Button"
local Textzone = require "engine.ui.Textzone"
local Slider = require "engine.ui.Slider"
local Separator = require "engine.ui.Separator"
local Tiles = require "engine.Tiles"
local MobileTalentConfig = require "mod.class.uiset.MobileTalentConfig"

local function mtr(en, zh)
	if zh and util and util.isZhHans and util.isZhHans() then return zh end
	return (_t and _t(en)) or en
end

local FILTER_DEFS = {
	{ key = "all",       en = "All",       en_short = "All",  zh = "全部" },
	{ key = "active",    en = "Active",    en_short = "Act",  zh = "主动" },
	{ key = "sustained", en = "Sustained", en_short = "Sus",  zh = "持续" },
	{ key = "item",      en = "Items",     en_short = "Item", zh = "物品" },
}

local function itemCategory(item)
	if not item then return "active" end
	if item.category == "active" or item.category == "sustained" or item.category == "item" then
		return item.category
	end
	if item.kind == "inventory" or item.is_item then return "item" end
	if item.is_sustained then return "sustained" end
	return "active"
end

local function dp(v)
	if util and util.dp then return util.dp(v) end
	return v
end

local function getMobileSafeSize()
	local sw = (game and game.w) or 800
	local sh = (game and game.h) or 600
	if util and type(util.getHudSafeArea) == "function" then
		local safe = util.getHudSafeArea()
		if type(safe) == "table" and type(safe.w) == "number" and safe.w > 0 and type(safe.h) == "number" and safe.h > 0 then
			return safe.w, safe.h
		end
	end
	if type(core) == "table" and core.display and type(core.display.getSafeArea) == "function" then
		local _, _, saw, sah = core.display.getSafeArea()
		if type(saw) == "number" and saw > 0 and type(sah) == "number" and sah > 0 then
			return saw, sah
		end
	end
	return sw, sh
end

local function firstUtf8Char(s)
	s = tostring(s or "")
	if #s == 0 then return "?" end
	local b = s:byte(1)
	if b < 0x80 then return s:sub(1, 1):upper() end
	if b >= 0xF0 then return s:sub(1, 4) end
	if b >= 0xE0 then return s:sub(1, 3) end
	if b >= 0xC0 then return s:sub(1, 2) end
	return s:sub(1, 1)
end

local function isObjectIdentifiedSafe(o)
	if type(o) ~= "table" or type(o.isIdentified) ~= "function" then
		return false
	end
	local ok, res = pcall(o.isIdentified, o)
	return (ok and res == true) and true or false
end

local function sanitizeDisplayName(s)
	if type(s) ~= "string" then return nil end
	local clean = s:gsub("#[^#]*#", ""):gsub("[~&]", "")
	clean = clean:match("^%s*(.-)%s*$")
	if clean and clean ~= "" then return clean end
	return nil
end

local function mobileUI()
	return util and util.isMobileUI and util.isMobileUI()
end

local function isPositiveFinite(v)
	return type(v) == "number" and v > 0 and v == v and v < math.huge
end

local function queryLiveItemStatus(player, item, is_live_fn)
	if type(player) ~= "table" or player.dead or type(item) ~= "table" then return nil end
	if type(is_live_fn) == "function" then
		local ok_live, live = pcall(is_live_fn)
		if not (ok_live and live) then return nil end
	end
	local mobile = mobileUI()
	local obj = (mobile and item.obj) or item.object
	local is_inv = (item.kind == "inventory" or item.is_item or item.category == "item" or (mobile and obj ~= nil))
	if is_inv then
		if obj == nil then return nil end
		if mobile and not isObjectIdentifiedSafe(obj) then return nil end
		local cooldown = nil
		local unavailable = false
		if type(obj.talent_cooldown) == "string" and type(player.talents_cd) == "table" then
			local cd = player.talents_cd[obj.talent_cooldown]
			if isPositiveFinite(cd) then
				cooldown = math.ceil(cd)
			end
		else
			local raw_need = (type(obj.use_power) == "table" and type(obj.use_power.power) == "number" and obj.use_power.power)
				or (type(obj.use_talent) == "table" and type(obj.use_talent.power) == "number" and obj.use_talent.power)
				or nil
			if raw_need and type(obj.power) == "number" then
				local reduce_raw = (type(player.use_object_cooldown_reduce) == "number") and player.use_object_cooldown_reduce or 0
				local reduce = 100 - util.bound(reduce_raw, 0, 100)
				local need = math.ceil(raw_need * reduce / 100)
				if obj.power < need then
					if type(obj.power_regen) == "number" and obj.power_regen > 0 then
						cooldown = math.ceil((need - obj.power) / obj.power_regen)
					else
						unavailable = true
					end
				end
			end
		end
		if not cooldown and not unavailable then return nil end
		return {
			is_item = true,
			is_sustained = false,
			is_active = false,
			cooldown = cooldown,
			unavailable = unavailable,
		}
	end

	local tid = item.id or item.tid
	local t = item.talent
	if not t and tid and type(player.talents_def) == "table" then
		local def = player.talents_def[tid]
		if type(def) == "table" then t = def end
	end
	local eff_tid = (t and t.id) or tid
	if not eff_tid and not t then return nil end

	local is_sustained = ((t and t.mode == "sustained") or item.is_sustained) and true or false
	local is_active = false
	if is_sustained and eff_tid and type(player.sustain_talents) == "table" then
		is_active = player.sustain_talents[eff_tid] and true or false
	end
	local cooldown = nil
	if eff_tid and type(player.talents_cd) == "table" then
		local cd = player.talents_cd[eff_tid]
		if isPositiveFinite(cd) then
			cooldown = math.ceil(cd)
		end
	end
	-- Strictly side-effect-free raw field checks only (never invoke preUseTalent / on_pre_use / hooks)
	local unavailable = false
	if eff_tid and type(player.forbid_talents) == "table" and player.forbid_talents[eff_tid] then
		unavailable = true
	elseif not (type(player.no_talent_fail) == "number" and player.no_talent_fail > 0)
		and not is_active and type(t) == "table" then
		if t.no_silence and type(player.silence) == "number" and player.silence > 0 then
			unavailable = true
		elseif t.is_spell and type(player.forbid_arcane) == "number" and player.forbid_arcane > 0 then
			unavailable = true
		elseif t.is_nature and type(player.forbid_nature) == "number" and player.forbid_nature > 0 then
			unavailable = true
		elseif not t.never_fail and type(player.feared) == "number" and player.feared > 0 then
			unavailable = true
		elseif t.no_energy ~= true and type(player.sleep) == "number" and player.sleep > 0
			and not (type(player.lucid_dreamer) == "number" and player.lucid_dreamer > 0) then
			unavailable = true
		end
	end
	return {
		is_talent = true,
		is_sustained = is_sustained,
		is_active = is_active,
		cooldown = cooldown,
		unavailable = unavailable,
	}
end

local function formatCooldownTurns(turns)
	if turns == 1 then
		return mtr("#LIGHT_RED#Cooldown: 1 turn#LAST#", "#LIGHT_RED#冷却：1 回合#LAST#")
	end
	return mtr("#LIGHT_RED#Cooldown: %d turns#LAST#", "#LIGHT_RED#冷却：%d 回合#LAST#"):format(turns)
end

local function formatLiveStatusDetailLine(status)
	if not status then return nil end
	local sep = (util and util.isZhHans and util.isZhHans()) and " · " or " | "
	local parts = {}
	if status.is_sustained then
		if status.is_active then
			parts[#parts + 1] = mtr("#YELLOW#Sustaining (Active)#LAST#", "#YELLOW#持续中（已开启）#LAST#")
		else
			parts[#parts + 1] = mtr("#GREY#Inactive#LAST#", "#GREY#未开启#LAST#")
		end
		if status.cooldown then
			parts[#parts + 1] = formatCooldownTurns(status.cooldown)
		end
		if status.unavailable then
			parts[#parts + 1] = mtr("#GREY#Unavailable#LAST#", "#GREY#不可用#LAST#")
		end
	elseif status.is_talent then
		if status.cooldown then
			parts[#parts + 1] = formatCooldownTurns(status.cooldown)
		end
		if status.unavailable then
			parts[#parts + 1] = mtr("#GREY#Unavailable#LAST#", "#GREY#不可用#LAST#")
		end
		if #parts == 0 then
			parts[#parts + 1] = mtr("#LIGHT_GREEN#Off cooldown#LAST#", "#LIGHT_GREEN#无冷却#LAST#")
		end
	else
		if status.cooldown then
			parts[#parts + 1] = formatCooldownTurns(status.cooldown)
		end
		if status.unavailable then
			parts[#parts + 1] = mtr("#GREY#Unavailable#LAST#", "#GREY#不可用#LAST#")
		end
	end
	if #parts == 0 then return nil end
	return mtr("Status: ", "状态：") .. table.concat(parts, sep)
end

local function formatLiveStatusCompact(status)
	if not status then return nil end
	local parts = {}
	if status.is_sustained then
		if status.is_active then
			parts[#parts + 1] = mtr("#YELLOW#[Active]#LAST#", "#YELLOW#[持续中]#LAST#")
		elseif not status.cooldown and not status.unavailable then
			parts[#parts + 1] = mtr("#GREY#[Off]#LAST#", "#GREY#[未开]#LAST#")
		end
	end
	if status.cooldown then
		parts[#parts + 1] = mtr("#LIGHT_RED#[CD:%dt]#LAST#", "#LIGHT_RED#[冷却%d回合]#LAST#"):format(status.cooldown)
	end
	if status.unavailable then
		parts[#parts + 1] = mtr("#GREY#[Unavail]#LAST#", "#GREY#[不可用]#LAST#")
	end
	if #parts == 0 then return nil end
	return table.concat(parts, " ")
end

local function safeItemDisplayName(item)
	if not item then return "" end
	local obj = item.obj or item.object
	local is_inv = (item.kind == "inventory" or item.is_item or item.category == "item" or obj ~= nil)
	if obj ~= nil and not isObjectIdentifiedSafe(obj) then
		if type(obj.getUnidentifiedName) == "function" then
			local ok, unid = pcall(obj.getUnidentifiedName, obj)
			if ok then
				local clean = sanitizeDisplayName(unid)
				if clean then return clean end
			end
		end
		-- Preserve the legacy desktop name lookup only.
		if not mobileUI() and item.obj == nil and type(obj.isIdentified) ~= "function" and type(obj.getName) == "function" then
			local ok1, disp = pcall(obj.getName, obj, { no_add_name = true, no_count = true })
			local ok2, fid = pcall(obj.getName, obj, { force_id = true, no_add_name = true, no_count = true })
			if ok1 and ok2 and type(disp) == "string" and disp ~= "" and type(fid) == "string" and disp ~= fid then
				local clean = sanitizeDisplayName(disp)
				if clean then return clean end
			end
		end
		return mtr("Unidentified item", "未鉴定物品")
	end
	if type(item.name) == "string" and item.name ~= "" then
		return item.name
	end
	if is_inv then
		return mtr("Unidentified item", "未鉴定物品")
	end
	return tostring(item.id or item.tid or "")
end

local function staticPlainItemName(item)
	if not item then return "" end
	local obj = item.obj or item.object
	local is_inv = (item.kind == "inventory" or item.is_item or item.category == "item" or obj ~= nil)
	if mobileUI() and obj ~= nil then
		return mtr("Unidentified item", "未鉴定物品")
	end
	if type(item.name) == "string" and item.name ~= "" then
		local clean = sanitizeDisplayName(item.name)
		if clean then return clean end
	end
	if is_inv then
		return mtr("Unidentified item", "未鉴定物品")
	end
	return tostring(item.id or item.tid or "")
end

local function resolveDefaultFontPath()
	local ok_fp, FontPackage = pcall(require, "engine.FontPackage")
	if ok_fp and FontPackage and FontPackage.getFont then
		local ok_gf, fp = pcall(FontPackage.getFont, FontPackage, "default")
		if ok_gf and type(fp) == "string" and fp ~= "" then
			return fp
		end
	end
	return "/data/font/DroidSans.ttf"
end

-- =========================================================================
-- High-density Icon Grid Widget
-- =========================================================================
local TalentIconGrid = {}
TalentIconGrid.__index = TalentIconGrid
setmetatable(TalentIconGrid, { __index = function(_, k)
	local v = Focusable[k]
	if v ~= nil then return v end
	return Base[k]
end })
TalentIconGrid.ui = "metal"

function TalentIconGrid.new(t)
	local self = setmetatable({}, TalentIconGrid)
	self:init(t)
	return self
end

function TalentIconGrid:init(t)
	self.items = t.items or {}
	self.player = t.player
	self.is_live_fn = t.is_live_fn
	self.w = math.max(1, math.floor(t.width or 1))
	self.h = math.max(1, math.floor(t.height or 1))
	self.on_tap_item = t.on_tap_item
	self.on_clear_tap = t.on_clear_tap
	self.selected_idx = t.selected_idx
	self.empty_text = t.empty_text
	self.can_focus = true
	self.can_focus_mouse = true

	Base.init(self, t)
end

function TalentIconGrid:setItems(items, selected_idx, empty_text)
	self.items = items or {}
	self.selected_idx = selected_idx
	if empty_text ~= nil then self.empty_text = empty_text end
	self.rows = math.max(1, math.ceil(#self.items / math.max(1, self.cols or 1)))
	self.content_h = self.rows * (self.tile or 36) + math.max(0, self.rows - 1) * (self.gap or 4) + 4
	if self.scrollbar then
		self.scrollbar.max = math.max(0, self.content_h - self.h)
		-- Reveal the selected row on open, filtering and reflow only. Leave
		-- ordinary taps stationary so a second tap hits the same item.
		local row = math.floor(((selected_idx or 1) - 1) / self.cols)
		local top = row * (self.tile + self.gap)
		local offset = self.tile - self.h
		if offset > 0 then offset = math.floor(offset / 2) end
		self.scrollbar.pos = util.bound(top + offset, 0, self.scrollbar.max)
	end
end

local function gridMetrics()
	return math.max(36, math.floor(dp(48))), math.max(4, math.floor(dp(5)))
end

function TalentIconGrid:generate()
	self.mouse:reset()
	self.key:reset()

	self.scrollbar = Slider.new{ size = self.h, max = 0 }
	local sb_w = (self.scrollbar and self.scrollbar.w) or 16
	local desired_tile, spacing = gridMetrics()
	self.gap = spacing
	self.avail_w = math.max(24, self.w - sb_w)
	self.tile = math.min(desired_tile, self.avail_w)
	self.cols = math.max(1, math.floor((self.avail_w + self.gap) / (self.tile + self.gap)))
	self:setItems(self.items, self.selected_idx)

	-- Create/reuse a single Tiles instance once (never per frame)
	if not self.tiles then
		local ok_t, tiles = pcall(Tiles.new, 64, 64, "/data/font/DroidSansMono.ttf", 12, true, true)
		if ok_t and tiles then
			tiles.use_images = true
			tiles.force_back_color = { r = 0, g = 0, b = 0 }
			self.tiles = tiles
		end
	end

	-- Cached small font & text texture cache (zero per-frame allocations)
	self._badge_cache = {}
	self._badge_cache_count = 0
	self:_ensureBadgeFont()

	local zone = self.mouse:registerZone(0, 0, self.w, self.h, function(button, x, y, xrel, yrel, bx, by, event)
		if event == "button" and button == "wheelup" then
			self:touchScroll(self.tile + self.gap)
			return true
		elseif event == "button" and button == "wheeldown" then
			self:touchScroll(-(self.tile + self.gap))
			return true
		elseif event == "button" and button == "left" then
			local lx = bx or x or 0
			local ly = (by or y or 0) + (self.scrollbar and self.scrollbar.pos or 0)
			if lx < 0 or lx >= self.avail_w or ly < 0 then
				if self.on_clear_tap then self.on_clear_tap() end
				return true
			end
			local step = self.tile + self.gap
			local col = math.floor(lx / step)
			local row = math.floor(ly / step)
			if col < 0 or col >= self.cols or row < 0 then
				if self.on_clear_tap then self.on_clear_tap() end
				return true
			end
			-- Reject clicks strictly inside inter-cell gaps and clear two-tap state
			if (lx - col * step) >= self.tile or (ly - row * step) >= self.tile then
				if self.on_clear_tap then self.on_clear_tap() end
				return true
			end
			local idx = row * self.cols + col + 1
			if idx >= 1 and idx <= #self.items then
				if self.on_tap_item then self.on_tap_item(self.items[idx], idx) end
			else
				if self.on_clear_tap then self.on_clear_tap() end
			end
			return true
		end
	end)
	if zone then
		zone.widget = self
		zone.touch_scroll = function(dy) self:touchScroll(dy) end
	end
end

function TalentIconGrid:touchScroll(dy)
	if not dy or dy == 0 or not self.scrollbar then return end
	local old_pos = self.scrollbar.pos or 0
	local new_pos = util.bound(old_pos - dy, 0, self.scrollbar.max or 0)
	self.scrollbar.pos = new_pos
	if new_pos ~= old_pos and self.on_clear_tap then
		self.on_clear_tap()
	end
end

function TalentIconGrid:getVisibleCapacity()
	local step = self.tile + self.gap
	local vis_rows = math.max(1, math.floor((self.h + self.gap) / step))
	return self.cols * vis_rows
end

function TalentIconGrid:_ensureBadgeFont()
	local font_path = resolveDefaultFontPath()
	local sz = math.max(10, math.floor(dp(10)))
	if self._badge_font and self._badge_font_path == font_path and self._badge_font_size == sz then
		return
	end
	self._badge_cache = {}
	self._badge_cache_count = 0
	self._badge_font = nil
	self._badge_font_path = font_path
	self._badge_font_size = sz
	if type(core) == "table" and core.display and core.display.newFont then
		local ok_f, f = pcall(core.display.newFont, font_path, sz)
		if ok_f and f then self._badge_font = f end
	end
	if not self._badge_font then self._badge_font = self.font end
end

function TalentIconGrid:_getCachedText(text)
	self:_ensureBadgeFont()
	if not text or text == "" or not self._badge_font or not self._badge_font.draw then return nil end
	local cached = self._badge_cache[text]
	if cached ~= nil then return cached or nil end
	if self._badge_cache_count >= 128 then
		self._badge_cache = {}
		self._badge_cache_count = 0
	end
	local ok, res = pcall(function()
		local w = self._badge_font:size(text)
		local drawn = self._badge_font:draw(text, math.max(16, w + 4), 255, 255, 255, true)
		return drawn and drawn[1] or nil
	end)
	local tex = (ok and res) or false
	self._badge_cache[text] = tex
	self._badge_cache_count = self._badge_cache_count + 1
	return tex or nil
end

function TalentIconGrid:_drawCachedText(text, x, y, box_w, box_h, r, g, b, a)
	local d = self:_getCachedText(text)
	if not (d and d._tex and d._tex.toScreenFull) then return end
	local dw = math.min(d.w or box_w, box_w)
	local dh = math.min(d.h or box_h, box_h)
	local tx = math.floor(x + (box_w - dw) * 0.5)
	local ty = math.floor(y + (box_h - dh) * 0.5)
	d._tex:toScreenFull(tx, ty, dw, dh, d._tex_w or dw, d._tex_h or dh, r or 1, g or 1, b or 1, a or 1)
end

function TalentIconGrid:_drawWrappedText(text, x, y, box_w, box_h, r, g, b, a)
	self:_ensureBadgeFont()
	if not text or text == "" or not self._badge_font or not self._badge_font.draw then return end
	local clean = tostring(text):gsub("#[^#]*#", "")
	local wrap_w = math.max(16, math.floor(box_w))
	local key = "wrap:" .. tostring(wrap_w) .. ":" .. clean
	local lines = self._badge_cache[key]
	if lines == nil then
		if self._badge_cache_count >= 128 then
			self._badge_cache = {}
			self._badge_cache_count = 0
		end
		local ok, drawn = pcall(self._badge_font.draw, self._badge_font, clean, wrap_w, 255, 255, 255, true)
		lines = (ok and type(drawn) == "table" and #drawn > 0) and drawn or false
		self._badge_cache[key] = lines
		self._badge_cache_count = self._badge_cache_count + 1
	end
	if not lines then return end
	local line_gap = 3
	local total_h = 0
	for i = 1, #lines do
		total_h = total_h + (lines[i].h or 14) + (i > 1 and line_gap or 0)
	end
	local cy = math.floor(y + math.max(0, (box_h - total_h) * 0.5))
	for i = 1, #lines do
		local d = lines[i]
		if d and d._tex and d._tex.toScreenFull then
			local dw = math.min(d.w or wrap_w, wrap_w)
			local dh = d.h or 14
			if cy + dh > y + box_h + 2 then break end
			local tx = math.floor(x + math.max(0, (wrap_w - dw) * 0.5))
			d._tex:toScreenFull(tx, cy, dw, dh, d._tex_w or dw, d._tex_h or dh, r or 1, g or 1, b or 1, a or 1)
			cy = cy + dh + line_gap
		end
	end
end

function TalentIconGrid:display(x, y, nb_keyframes, screen_x, screen_y)
	local dq = type(core) == "table" and core.display and core.display.drawQuad
	local scroll_y = (self.scrollbar and self.scrollbar.pos) or 0
	if type(core) == "table" and core.display and core.display.glScissor then
		core.display.glScissor(true, screen_x or x, screen_y or y, self.w, self.h)
	end

	if #self.items == 0 then
		if dq then
			dq(x, y, self.avail_w, self.h, 14, 18, 26, 180)
		end
		local msg = self.empty_text or mtr("No items in this category.", "当前分类暂无可绑定项。")
		self:_drawWrappedText(msg, x + 6, y + 6, math.max(12, self.avail_w - 12), math.max(16, self.h - 12), 0.72, 0.78, 0.88, 0.95)
		if type(core) == "table" and core.display and core.display.glScissor then
			core.display.glScissor(false)
		end
		return
	end

	local step = self.tile + self.gap
	local start_row = math.max(0, math.floor(scroll_y / step))
	local end_row = math.min(self.rows - 1, math.floor((scroll_y + self.h) / step))
	local pad = 3
	local icon_s = math.max(16, self.tile - pad * 2)

	for r = start_row, end_row do
		for c = 0, self.cols - 1 do
			local idx = r * self.cols + c + 1
			local item = self.items[idx]
			if not item then break end
			local cx = x + c * step
			local cy = y + r * step - scroll_y

			if dq then
				-- Base tile slot
				dq(cx, cy, self.tile, self.tile, 18, 22, 32, 220)
			end

			-- Render native talent/object icon or fallback abbreviation
			local rendered = false
			local ent = item.display_entity or (item.talent and item.talent.display_entity) or item.object
			if ent and type(ent.toScreen) == "function" and self.tiles then
				local ok_r = pcall(ent.toScreen, ent, self.tiles, cx + pad, cy + pad, icon_s, icon_s)
				if ok_r then rendered = true end
			end
			if not rendered then
				if dq then
					dq(cx + pad, cy + pad, icon_s, icon_s, 36, 44, 62, 230)
				end
				local grid_live = true
				if type(self.is_live_fn) == "function" then
					local ok_l, res_l = pcall(self.is_live_fn)
					grid_live = (ok_l and res_l) and true or false
				end
				local fallback_name = grid_live and safeItemDisplayName(item) or staticPlainItemName(item)
				self:_drawCachedText(firstUtf8Char(fallback_name), cx + pad, cy + pad, icon_s, icon_s, 0.92, 0.94, 1.0, 0.95)
			end

			-- Bottom-left mini object thumbnail badge for items activating a talent
			if item.sub_entity and type(item.sub_entity.toScreen) == "function" and self.tiles then
				local cur_badge_h = math.max(12, math.floor(self.tile * 0.28))
				local max_safe_sub = math.max(0, self.tile - cur_badge_h - 6)
				local sub_s
				if self.tile < 32 then
					sub_s = math.min(math.floor(icon_s * 0.36), max_safe_sub)
				else
					sub_s = math.min(math.max(12, math.floor(icon_s * 0.44)), max_safe_sub, math.max(1, icon_s - 2))
				end
				if sub_s >= 10 then
					local bx = cx + pad + 1
					local by = cy + pad + icon_s - sub_s - 1
					if dq then
						dq(bx, by, sub_s, sub_s, 12, 16, 24, 225)
						dq(bx, by, sub_s, 1, 235, 185, 70, 235)
						dq(bx, by + sub_s - 1, sub_s, 1, 235, 185, 70, 235)
						dq(bx, by, 1, sub_s, 235, 185, 70, 235)
						dq(bx + sub_s - 1, by, 1, sub_s, 235, 185, 70, 235)
					end
					local inner_s = math.max(6, sub_s - 2)
					pcall(item.sub_entity.toScreen, item.sub_entity, self.tiles, bx + 1, by + 1, inner_s, inner_s)
				elseif dq then
					local dot = math.max(4, math.floor(self.tile * 0.14))
					local dx = cx + pad + 1
					local dy = cy + pad + icon_s - dot - 1
					dq(dx - 1, dy - 1, dot + 2, dot + 2, 12, 16, 24, 225)
					dq(dx, dy, dot, dot, 235, 185, 70, 240)
				end
			end

			-- Border: gold for selected, green for currently bound to this slot, subtle slate otherwise
			if dq then
				local is_sel = (self.selected_idx == idx)
				if is_sel then
					local bw = 2
					dq(cx, cy, self.tile, bw, 255, 215, 70, 250)
					dq(cx, cy + self.tile - bw, self.tile, bw, 255, 215, 70, 250)
					dq(cx, cy, bw, self.tile, 255, 215, 70, 250)
					dq(cx + self.tile - bw, cy, bw, self.tile, 255, 215, 70, 250)
				elseif item.is_cur_slot then
					local bw = 2
					dq(cx, cy, self.tile, bw, 70, 225, 110, 240)
					dq(cx, cy + self.tile - bw, self.tile, bw, 70, 225, 110, 240)
					dq(cx, cy, bw, self.tile, 70, 225, 110, 240)
					dq(cx + self.tile - bw, cy, bw, self.tile, 70, 225, 110, 240)
				else
					dq(cx, cy, self.tile, 1, 75, 90, 115, 175)
					dq(cx, cy + self.tile - 1, self.tile, 1, 75, 90, 115, 175)
					dq(cx, cy, 1, self.tile, 75, 90, 115, 175)
					dq(cx + self.tile - 1, cy, 1, self.tile, 75, 90, 115, 175)
				end

				-- Corner badge: current slot ("当前"/"Cur") or other bound slot ("1-3")
				if item.is_cur_slot then
					local bw = math.min(self.tile - 4, math.max(22, math.floor(self.tile * 0.56)))
					local bh = math.max(12, math.floor(self.tile * 0.28))
					dq(cx + 2, cy + 2, bw, bh, 22, 95, 45, 230)
					self:_drawCachedText(mtr("Cur", "当前"), cx + 2, cy + 2, bw, bh, 0.92, 1.0, 0.92, 1.0)
				elseif item.bound_slot then
					local lbl = MobileTalentConfig.formatSlotBadge(item.bound_slot, self.player)
					local bw = math.min(self.tile - 4, math.max(22, math.floor(self.tile * 0.56)))
					local bh = math.max(12, math.floor(self.tile * 0.28))
					local bx0 = cx + self.tile - bw - 2
					dq(bx0, cy + 2, bw, bh, 24, 78, 125, 230)
					self:_drawCachedText(lbl, bx0, cy + 2, bw, bh, 0.85, 0.96, 1.0, 1.0)
				end

				-- Live status overlays & corner indicators (active sustain, remaining cooldown, unavailable)
				local status = queryLiveItemStatus(self.player, item, self.is_live_fn)
				local has_br_badge = false
				if status then
					local lbh = math.max(12, math.floor(self.tile * 0.28))
					local lbw = math.min(self.tile - 4, math.max(20, math.floor(self.tile * 0.52)))
					local use_br = (item.sub_entity ~= nil)
					local lbx = use_br and (cx + self.tile - lbw - 2) or (cx + 2)
					local lby = cy + self.tile - lbh - 2

					if status.cooldown then
						dq(cx + pad, cy + pad, icon_s, icon_s, 10, 14, 22, 125)
						if status.is_active then
							local ibw = 1
							dq(cx + 2, cy + 2, self.tile - 4, ibw, 255, 215, 45, 240)
							dq(cx + 2, cy + self.tile - 2 - ibw, self.tile - 4, ibw, 255, 215, 45, 240)
							dq(cx + 2, cy + 2, ibw, self.tile - 4, 255, 215, 45, 240)
							dq(cx + self.tile - 2 - ibw, cy + 2, ibw, self.tile - 4, 255, 215, 45, 240)
						end
						local cd_lbl = (status.cooldown >= 100) and tostring(status.cooldown)
							or mtr("%dt", "%d回"):format(status.cooldown)
						dq(lbx, lby, lbw, lbh, 145, 28, 28, 238)
						self:_drawCachedText(cd_lbl, lbx, lby, lbw, lbh, 1.0, 0.92, 0.92, 1.0)
						has_br_badge = use_br
					elseif status.is_active then
						local ibw = 1
						dq(cx + 2, cy + 2, self.tile - 4, ibw, 255, 215, 45, 240)
						dq(cx + 2, cy + self.tile - 2 - ibw, self.tile - 4, ibw, 255, 215, 45, 240)
						dq(cx + 2, cy + 2, ibw, self.tile - 4, 255, 215, 45, 240)
						dq(cx + self.tile - 2 - ibw, cy + 2, ibw, self.tile - 4, 255, 215, 45, 240)
						dq(lbx, lby, lbw, lbh, 155, 118, 16, 238)
						self:_drawCachedText(mtr("ON", "开"), lbx, lby, lbw, lbh, 1.0, 0.98, 0.78, 1.0)
						has_br_badge = use_br
					elseif status.unavailable then
						dq(cx + pad, cy + pad, icon_s, icon_s, 20, 24, 30, 130)
						dq(lbx, lby, lbw, lbh, 62, 68, 78, 230)
						self:_drawCachedText(mtr("N/A", "不可"), lbx, lby, lbw, lbh, 0.85, 0.88, 0.92, 1.0)
						has_br_badge = use_br
					end
				end

				-- Category indicator dot (bottom-right): yellow for active sustain, green for inactive sustain, amber/gold for usable item
				if not has_br_badge then
					if status and status.is_active then
						local dot = math.max(5, math.floor(self.tile * 0.14))
						dq(cx + self.tile - dot - 3, cy + self.tile - dot - 3, dot, dot, 255, 220, 50, 250)
					elseif item.is_sustained then
						local dot = math.max(5, math.floor(self.tile * 0.14))
						dq(cx + self.tile - dot - 3, cy + self.tile - dot - 3, dot, dot, 65, 235, 120, 245)
					elseif item.kind == "inventory" or item.is_item then
						local dot = math.max(5, math.floor(self.tile * 0.14))
						dq(cx + self.tile - dot - 3, cy + self.tile - dot - 3, dot, dot, 245, 195, 70, 245)
					end
				end
			end
		end
	end

	if type(core) == "table" and core.display and core.display.glScissor then
		core.display.glScissor(false)
	end
	if self.scrollbar and self.content_h > self.h then
		self.scrollbar:display(x + self.w - self.scrollbar.w, y)
	end
end

-- =========================================================================
-- MobileHotkeyPicker Dialog
-- =========================================================================
module(..., package.seeall, class.inherit(Dialog))

function _M:init(opts)
	opts = opts or {}
	self.player = opts.player or (game and game.player)
	local act_ctx = MobileTalentConfig.captureActorContext(self.player)
	self._orig_game_player = act_ctx.orig_game_player
	self._player_was_game_player = act_ctx.was_player
	self._player_was_in_party = act_ctx.was_in_party
	self._party_capture_failed = act_ctx.party_capture_failed
	self.slot = opts.slot or 1
	self.all_items = opts.items or {}
	self.active_filter = opts.initial_filter or "all"
	self.items = {}
	self.has_cur = opts.has_cur and true or false
	self.cur_name = opts.cur_name
	self.cur_kind = opts.cur_kind
	self.cur_id = opts.cur_id
	self.on_bind = opts.on_bind
	self.on_unbind = opts.on_unbind
	self.on_configure = opts.on_configure

	local sw, sh = getMobileSafeSize()
	local pad_x = math.min(math.max(20, math.floor(dp(28))), math.floor(sw * 0.08))
	local pad_y = math.min(math.max(12, math.floor(dp(16))), math.floor(sh * 0.06))
	local dw = math.min(math.max(200, sw - pad_x * 2), math.max(260, math.floor(sw * 0.84)))
	local dh = math.min(math.max(160, sh - pad_y * 2), math.max(200, math.floor(sh * 0.86)))

	local title = MobileTalentConfig.formatPickerTitle(self.slot, self.player, opts.title)
	Dialog.init(self, title, dw, dh)

	-- Pick initial preview selection: currently bound item if present, else first item.
	-- user_tapped_idx stays nil on open so the first tap on pre-selected item never auto-binds!
	self.user_tapped_idx = nil
	self:_rebuildFilteredItems()

	self:_buildLayout()

	self.key:addBinds{
		EXIT = function() game:unregisterDialog(self) end,
	}
	self:setupUI(false, false)
	self._last_layout_iw = self.iw
	self._last_layout_ih = self.ih
	self._last_safe_w, self._last_safe_h = sw, sh
	if self.c_grid then
		self:setFocus(self.c_grid)
	end
end

function _M:_emptyCategoryMessage()
	if self.active_filter == "active" then
		return mtr("No bindable active talents.", "暂无可绑定的主动技能。")
	elseif self.active_filter == "sustained" then
		return mtr("No bindable sustained talents.", "暂无可绑定的持续技能。")
	elseif self.active_filter == "item" then
		return mtr("No usable items in equipment or backpack.", "当前装备与背包中暂无可使用物品。")
	end
	if self.has_cur and self.cur_name then
		return (mtr("Currently bound: #GOLD#%s#LAST#\nNo other bindable talents or items.", "当前绑定：#GOLD#%s#LAST#\n暂无其他可绑定技能或物品。"):format(self.cur_name))
	end
	return mtr("No bindable talents or usable items.", "暂无可绑定技能或物品。")
end

function _M:_rebuildFilteredItems()
	local f = self.active_filter or "all"
	local out = {}
	for i = 1, #self.all_items do
		local it = self.all_items[i]
		if f == "all" or itemCategory(it) == f then
			out[#out + 1] = it
		end
	end
	self.items = out
	self.selected_idx = nil
	if #self.items > 0 then
		self.selected_idx = 1
		for i = 1, #self.items do
			if self.items[i].is_cur_slot then
				self.selected_idx = i
				break
			end
		end
	end
end

function _M:_formatFilterLabel(def, compact)
	local base = mtr(compact and def.en_short or def.en, def.zh)
	if self.active_filter == def.key then
		if self._filter_plain then return "#GOLD#" .. base .. "#LAST#" end
		return "#GOLD#[" .. base .. "]#LAST#"
	end
	return base
end

function _M:_refreshFilterButtonLabels()
	if not self.filter_btns then return end
	local compact = self._filter_compact and true or false
	for i = 1, #FILTER_DEFS do
		local def = FILTER_DEFS[i]
		local b = self.filter_btns[def.key]
		if b then
			b.text = self:_formatFilterLabel(def, compact)
			if b.generate then pcall(b.generate, b) end
		end
	end
end

function _M:setFilter(cat)
	if cat ~= "all" and cat ~= "active" and cat ~= "sustained" and cat ~= "item" then
		cat = "all"
	end
	self.active_filter = cat
	self.user_tapped_idx = nil
	self:_rebuildFilteredItems()
	if self.c_grid then
		self.c_grid:setItems(self.items, self.selected_idx, self:_emptyCategoryMessage())
	end
	local item = self.selected_idx and self.items[self.selected_idx] or nil
	if self.c_desc and self.c_desc.scrollbar then
		self.c_desc.scrollbar.pos = 0
	end
	if self.c_desc and self.c_desc.switchItem then
		self.c_desc:switchItem(item or cat, self:_formatDetailText(item))
	elseif self.c_desc then
		self.c_desc.text = self:_formatDetailText(item)
		if self.c_desc.generate then self.c_desc:generate() end
	end
	if self.b_bind then
		self.b_bind.disabled = (#self.items == 0)
	end
	self:_updateConfigButtonState()
	if self.c_narrow_hdr then
		self.c_narrow_hdr.text = self:_formatNarrowHeader(item)
		if self.c_narrow_hdr.generate then self.c_narrow_hdr:generate() end
	end
	self:_refreshFilterButtonLabels()
end

function _M:reclampToSafeArea()
	if Dialog.reclampToSafeArea then
		Dialog.reclampToSafeArea(self)
	end
	local sw, sh = getMobileSafeSize()
	local ix, iy = self.ix or 0, self.iy or 0
	local overflow = false
	for _, u in ipairs(self.uis or {}) do
		local lx = (u.x ~= nil) and (u.x - ix) or (u.left or 0)
		local ly = (u.y ~= nil) and (u.y - iy) or (u.top or 0)
		local uw, uh = (u.ui and u.ui.w) or 0, (u.ui and u.ui.h) or 0
		if lx < 0 or ly < 0 or lx + uw > self.iw or ly + uh > self.ih then
			overflow = true
			break
		end
	end
	if self.iw ~= self._last_layout_iw or self.ih ~= self._last_layout_ih
		or sw ~= self._last_safe_w or sh ~= self._last_safe_h or self._picker_scale ~= dp(100) or overflow then
		self.user_tapped_idx = nil
		self:_buildLayout()
		self:setupUI(false, false)
		self._last_layout_iw = self.iw
		self._last_layout_ih = self.ih
		self._last_safe_w, self._last_safe_h = sw, sh
		if self.c_grid then
			self:setFocus(self.c_grid)
		end
	end
end

function _M:_getConfigurableTalent(item)
	local p = self.player
	if not (p and type(p.getTalentFromId) == "function") then return nil, nil end
	local tid = nil
	if item then
		local is_inv = (item.kind == "inventory" or item.is_item or item.category == "item")
		if not is_inv then
			tid = item.id or item.tid
		end
	elseif self.cur_kind == "talent" and self.cur_id then
		tid = self.cur_id
	end
	if not tid then return nil, nil end
	local t = p:getTalentFromId(tid)
	if t and t.mode ~= "passive" then
		return tid, t
	end
	return nil, nil
end

function _M:_formatTalentAutoConfirmLine(tid, t)
	return MobileTalentConfig.formatTalentAutoConfirmLine(self.player, tid, t)
end

function _M:_isPlayerLiveForDisplay()
	return MobileTalentConfig.isActorLiveForMutation(self.player, {
		orig_game_player = self._orig_game_player,
		was_player = self._player_was_game_player,
		was_in_party = self._player_was_in_party,
		party_capture_failed = self._party_capture_failed,
	})
end

function _M:_updateConfigButtonState()
	if not self.b_config then return end
	if not self:_isPlayerLiveForDisplay() then
		self.b_config.disabled = true
		return
	end
	local sel_item = self.selected_idx and self.items[self.selected_idx] or nil
	local tid = self:_getConfigurableTalent(sel_item)
	self.b_config.disabled = (tid == nil)
end

function _M:_refreshCurrentDetail()
	local item = self.selected_idx and self.items[self.selected_idx] or nil
	if self.c_desc then
		if self.c_desc.switchItem then
			self.c_desc:switchItem(item or self.active_filter or "all", self:_formatDetailText(item))
		else
			self.c_desc.text = self:_formatDetailText(item)
			if self.c_desc.generate then self.c_desc:generate() end
		end
	end
	if self.c_narrow_hdr then
		self.c_narrow_hdr.text = self:_formatNarrowHeader(item)
		if self.c_narrow_hdr.generate then self.c_narrow_hdr:generate() end
	end
	self:_updateConfigButtonState()
end

function _M:on_recover_focus()
	if Dialog.on_recover_focus then
		Dialog.on_recover_focus(self)
	end
	self:_refreshCurrentDetail()
end

function _M:openTalentConfig()
	local sel_item = self.selected_idx and self.items[self.selected_idx] or nil
	local tid, t = self:_getConfigurableTalent(sel_item)
	if not (tid and t) then return false end
	if type(self.on_configure) == "function" then
		self.on_configure(tid, t)
		self:_refreshCurrentDetail()
		return true
	end

	local p = self.player
	if not p then return false end
	local dlg = MobileTalentConfig.openTalentConfigMenu{
		actor = p,
		talent = t,
		tid = tid,
		item = sel_item,
		hook_host = self,
		was_player = self._player_was_game_player,
		orig_game_player = self._orig_game_player,
		was_in_party = self._player_was_in_party,
		party_capture_failed = self._party_capture_failed,
		on_changed = function()
			self:_refreshCurrentDetail()
		end,
	}
	return dlg ~= nil
end

function _M:_getLiveItemStatus(item)
	return queryLiveItemStatus(self.player, item, function() return self:_isPlayerLiveForDisplay() end)
end

function _M:_formatDetailText(item)
	if not item then
		return self:_emptyCategoryMessage()
	end
	local mobile = mobileUI()
	local is_live = self:_isPlayerLiveForDisplay()
	local obj = (mobile and item.obj) or item.object
	local is_inv = item.kind == "inventory" or item.is_item or item.category == "item" or (mobile and obj ~= nil)
	local mode_lbl
	if is_inv then
		mode_lbl = item.is_equipped and mtr("#GOLD#Equipped Item#LAST#", "#GOLD#已装备物品#LAST#")
			or mtr("#AQUAMARINE#Backpack Item#LAST#", "#AQUAMARINE#背包物品#LAST#")
	elseif item.is_sustained then
		mode_lbl = mtr("#LIGHT_GREEN#Sustained#LAST#", "#LIGHT_GREEN#持续技能#LAST#")
	else
		mode_lbl = mtr("#LIGHT_BLUE#Active#LAST#", "#LIGHT_BLUE#主动技能#LAST#")
	end
	local sep = (util and util.isZhHans and util.isZhHans()) and " · " or " | "
	if not is_live then
		local bind_lbl_static
		if item.is_cur_slot then
			bind_lbl_static = mtr("#LIGHT_GREEN#Bound to this slot#LAST#", "#LIGHT_GREEN#已绑定到此槽位#LAST#")
		elseif item.bound_slot then
			bind_lbl_static = mtr("#AQUAMARINE#Bound to slot %s#LAST#", "#AQUAMARINE#已绑定到 %s 槽位#LAST#"):format(
				MobileTalentConfig.formatSlotBadge(item.bound_slot, nil))
		else
			bind_lbl_static = mtr("#GREY#Not bound#LAST#", "#GREY#未绑定#LAST#")
		end
		return ("#GOLD##{bold}#%s#{normal}##LAST#\n%s%s%s\n"):format(
			staticPlainItemName(item),
			mode_lbl,
			sep,
			bind_lbl_static
		)
	end
	local show_item = is_inv and (not mobile or isObjectIdentifiedSafe(obj))
	local bind_lbl
	if item.is_cur_slot then
		bind_lbl = mtr("#LIGHT_GREEN#Bound to this slot#LAST#", "#LIGHT_GREEN#已绑定到此槽位#LAST#")
	elseif item.bound_slot then
		local _, is_expanded = MobileTalentConfig.getHotbarViewInfo(self.player)
		if is_expanded then
			bind_lbl = mtr("#AQUAMARINE#Bound to %s#LAST#", "#AQUAMARINE#已绑定到 %s#LAST#"):format(
				MobileTalentConfig.formatSlotHeader(item.bound_slot, self.player))
		else
			bind_lbl = mtr("#AQUAMARINE#Bound to slot %s#LAST#", "#AQUAMARINE#已绑定到 %s 槽位#LAST#"):format(
				MobileTalentConfig.formatSlotBadge(item.bound_slot, self.player))
		end
	else
		bind_lbl = mtr("#GREY#Not bound#LAST#", "#GREY#未绑定#LAST#")
	end
	local live_line = ""
	local live_status = self:_getLiveItemStatus(item)
	local live_str = formatLiveStatusDetailLine(live_status)
	if live_str then
		live_line = "\n" .. live_str
	end
	local ut_line = ""
	if show_item and item.use_talent and item.use_talent.name then
		local tname = tostring(item.use_talent.name):gsub("#[^#]*#", "")
		if tname ~= "" then
			ut_line = "\n" .. mtr("Activates: #GOLD#%s#LAST#", "附带技能：#GOLD#%s#LAST#"):format(tname)
		end
	end
	local cfg_line = ""
	local cfg_tid, cfg_t = self:_getConfigurableTalent(item)
	if cfg_tid and cfg_t then
		local status_str = self:_formatTalentAutoConfirmLine(cfg_tid, cfg_t)
		if status_str then cfg_line = "\n" .. status_str end
	end
	local header = ("#GOLD##{bold}#%s#{normal}##LAST#\n%s%s%s%s%s%s\n#GREY#%s#LAST#\n\n"):format(
		safeItemDisplayName(item),
		mode_lbl,
		sep,
		bind_lbl,
		live_line,
		ut_line,
		cfg_line,
		mtr("Tap selected icon again to bind immediately.", "再次点击已选中图标即可立即绑定。")
	)
	local desc = ""
	if mobile and is_inv and not show_item then return header end
	if is_inv and obj then
		if mobile and obj.inscription_talent then
			local compare = require "mod.class.uiset.MobileCompare"
			return header .. tostring(compare.buildStaticInscriptionDetail(self.player, obj, false) or "")
		end
		if type(obj.getDesc) == "function" then
			local ok, full = pcall(obj.getDesc, obj, { do_color = true }, nil, true)
			if not ok or full == nil then
				ok, full = pcall(obj.getDesc, obj)
			end
			if ok and full ~= nil then
				desc = tostring(full)
			end
		end
		if desc == "" and obj.desc ~= nil then
			desc = tostring(obj.desc)
		end
	else
		if self.player and type(self.player.getTalentFullDescription) == "function" and item.talent then
			local ok, full = pcall(self.player.getTalentFullDescription, self.player, item.talent)
			if ok and full ~= nil then
				desc = tostring(full)
			end
		end
		if desc == "" and item.talent and item.talent.info then
			local ok, info = pcall(item.talent.info, self.player, item.talent)
			if ok and info ~= nil then desc = tostring(info) end
		end
	end
	return header .. desc
end

function _M:_formatNarrowHeader(item)
	if not item then
		if self.active_filter and self.active_filter ~= "all" then
			return self:_emptyCategoryMessage()
		end
		return self.has_cur and (mtr("Bound: %s", "当前：%s"):format(tostring(self.cur_name or "")))
			or mtr("No bindable talents or items", "无可绑定技能或物品")
	end
	if not self:_isPlayerLiveForDisplay() then
		local tag_static = item.is_cur_slot and mtr(" [Cur]", " [当前]")
			or (item.bound_slot and (" [" .. MobileTalentConfig.formatSlotBadge(item.bound_slot, nil) .. "]") or "")
		return ("#GOLD#%s#LAST#%s"):format(staticPlainItemName(item), tag_static)
	end
	local tag = item.is_cur_slot and mtr(" [Cur]", " [当前]")
		or (item.bound_slot and (" [" .. MobileTalentConfig.formatSlotBadge(item.bound_slot, self.player) .. "]") or "")
	local live_suffix = ""
	local live_compact = formatLiveStatusCompact(self:_getLiveItemStatus(item))
	if live_compact then
		live_suffix = " " .. live_compact
	end
	local ut_suffix = ""
	local sep = (util and util.isZhHans and util.isZhHans()) and " · " or " | "
	local show_item = item.kind == "inventory" or item.is_item or item.category == "item"
	if mobileUI() then show_item = isObjectIdentifiedSafe(item.obj or item.object) end
	if show_item and item.use_talent and item.use_talent.name then
		local tname = tostring(item.use_talent.name):gsub("#[^#]*#", "")
		if tname ~= "" then
			ut_suffix = sep .. mtr("Activates: %s", "附带：%s"):format(tname)
		end
	end
	local cfg_suffix = ""
	local cfg_tid, cfg_t = self:_getConfigurableTalent(item)
	if cfg_tid and cfg_t then
		local summary = self:_formatTalentAutoConfirmLine(cfg_tid, cfg_t)
		if summary then
			cfg_suffix = "  " .. summary
		end
	end
	return ("#GOLD#%s#LAST#%s%s%s%s"):format(safeItemDisplayName(item), tag, live_suffix, ut_suffix, cfg_suffix)
end

function _M:selectIndex(idx)
	if not idx or idx < 1 or idx > #self.items then return end
	self.selected_idx = idx
	if self.c_grid then self.c_grid.selected_idx = idx end
	local item = self.items[idx]
	if self.c_desc and self.c_desc.scrollbar then
		self.c_desc.scrollbar.pos = 0
	end
	if self.c_desc and self.c_desc.switchItem then
		self.c_desc:switchItem(item, self:_formatDetailText(item))
	elseif self.c_desc then
		self.c_desc.text = self:_formatDetailText(item)
		if self.c_desc.generate then self.c_desc:generate() end
	end
	if self.b_bind then
		self.b_bind.disabled = (#self.items == 0)
	end
	self:_updateConfigButtonState()
	if self.c_narrow_hdr then
		self.c_narrow_hdr.text = self:_formatNarrowHeader(item)
		if self.c_narrow_hdr.generate then self.c_narrow_hdr:generate() end
	end
end

function _M:onTapGridItem(item, idx)
	if not item then return end
	if self.selected_idx == idx and self.user_tapped_idx == idx then
		self:commitBind(item)
		return
	end
	self.user_tapped_idx = idx
	self:selectIndex(idx)
end

function _M:_isPlayerLiveForMutation()
	if type(self.player) ~= "table" or self.player.dead then return false end
	if self._party_capture_failed then return false end
	local cur_gp = (game and game.player) or nil
	if self._player_was_game_player and cur_gp ~= self.player then
		return false
	end
	if self._orig_game_player ~= nil and cur_gp ~= self._orig_game_player then
		return false
	end
	if cur_gp ~= nil and cur_gp ~= self.player then
		return false
	end
	if game and game.party and type(game.party.hasMember) == "function" then
		local ok, has = pcall(game.party.hasMember, game.party, self.player)
		if not ok then return false end
		if (self._player_was_in_party or not self._player_was_game_player) and not has then
			return false
		end
	end
	return true
end

function _M:commitBind(item)
	item = item or (self.selected_idx and self.items[self.selected_idx])
	if not item then return false end
	if not self:_isPlayerLiveForMutation() then
		if game and game.unregisterDialog then game:unregisterDialog(self) end
		return false
	end
	local bind_id = item.id or item.tid
	local bind_kind = item.kind or ((item.is_item or item.category == "item") and "inventory" or "talent")
	if not bind_id then return false end
	if self.on_bind then
		self.on_bind(bind_id, bind_kind, item)
	end
	game:unregisterDialog(self)
	return true
end

function _M:commitUnbind()
	if not self.has_cur then return false end
	if not self:_isPlayerLiveForMutation() then
		if game and game.unregisterDialog then game:unregisterDialog(self) end
		return false
	end
	if self.on_unbind then
		self.on_unbind()
	end
	game:unregisterDialog(self)
	return true
end

function _M:_buildLayout()
	self._picker_scale = dp(100)
	local gap = math.max(4, math.floor(dp(6)))
	local wide = (self.iw >= math.max(360, math.floor(dp(460))))
	local want_footer_h = math.max(42, math.floor(dp(44) + 0.5))
	local want_filter_h = math.max(36, math.floor(dp(38) + 0.5))

	-- M23: Measure real Button chrome (+16px in engine.ui.Button), clamp inner width, or wrap to 2 rows
	local specs = {}
	if #self.all_items > 0 then
		specs[#specs + 1] = { key = "b_bind", text = mtr("Bind", "绑定"), fct = function() self:commitBind() end }
	end
	if not wide and #self.all_items > 0 and mobileUI() then
		local label = mtr("Details", "详情")
		specs[#specs + 1] = { key = "b_details", text = label, fct = function()
			if not self:_isPlayerLiveForMutation() then return end
			local item = self.items[self.selected_idx]
			if item then Dialog:simpleLongPopup(label, self:_formatDetailText(item), self.iw - 10) end
		end }
	end
	if self.player and (#self.all_items > 0 or self.cur_kind == "talent") then
		local cfg_lbl = wide and mtr("Auto/Confirm", "自动/确认") or mtr("Auto", "自动")
		specs[#specs + 1] = { key = "b_config", text = cfg_lbl, fct = function() self:openTalentConfig() end }
	end
	if self.has_cur then
		local unbind_lbl = wide and mtr("Unbind", "解除绑定") or mtr("Clear", "解绑")
		specs[#specs + 1] = { key = "b_unbind", text = unbind_lbl, fct = function() self:commitUnbind() end }
	end
	specs[#specs + 1] = { key = "b_close", text = mtr("Close", "关闭"), fct = function() game:unregisterDialog(self) end }

	local n = #specs
	local total_gap = gap * math.max(0, n - 1)
	local probe_btns = {}
	local total_w = 0
	for i = 1, n do
		local b = Button.new{ text = specs[i].text, fct = specs[i].fct }
		probe_btns[i] = b
		total_w = total_w + (b.w or 60)
	end

	local probe_c = Button.new{ text = "x", width = 10, fct = function() end }
	local chrome_w = math.max(0, (probe_c.w or 26) - 10)
	local min_readable_outer = (n == 5) and math.max(42, chrome_w + 26) or math.max(52, chrome_w + 36)
	local force_wrap = false
	local single_row_widths = nil

	if total_w + total_gap > self.iw then
		local slot_outer_w = math.floor((self.iw - total_gap) / n)
		if n >= 2 and slot_outer_w < min_readable_outer then
			force_wrap = true
		else
			single_row_widths = {}
			local fitted_w = 0
			for i = 1, n do
				local desired_outer = math.min(probe_btns[i].w or slot_outer_w, slot_outer_w)
				local inner_w = math.max(1, desired_outer - chrome_w)
				single_row_widths[i] = inner_w
				fitted_w = fitted_w + inner_w + chrome_w
			end
			if fitted_w + total_gap > self.iw then
				force_wrap = true
			end
		end
	end

	local num_footer_rows = force_wrap and 2 or 1
	local min_body_h = (self.ih >= 140)
		and math.min(math.floor(self.ih * 0.42), math.max(56, math.floor(dp(72))))
		or math.max(20, math.floor(self.ih * 0.28))
	local avail_footer_h = math.max(24 * num_footer_rows, self.ih - gap - min_body_h - gap * (num_footer_rows - 1))
	local footer_btn_h = math.max(24, math.min(want_footer_h, math.floor(avail_footer_h / num_footer_rows)))

	local footer_btns = {}
	local footer_rows
	if not force_wrap then
		for i = 1, n do
			local cfg = { text = specs[i].text, height = footer_btn_h, fct = specs[i].fct }
			if single_row_widths and single_row_widths[i] then
				cfg.width = single_row_widths[i]
			end
			footer_btns[i] = Button.new(cfg)
		end
		local actual_w = 0
		for i = 1, n do actual_w = actual_w + (footer_btns[i].w or 60) end
		if actual_w + total_gap <= self.iw then
			footer_rows = { footer_btns }
		else
			force_wrap = true
		end
	end

	if force_wrap then
		num_footer_rows = 2
		avail_footer_h = math.max(24 * num_footer_rows, self.ih - gap - min_body_h - gap * (num_footer_rows - 1))
		footer_btn_h = math.max(24, math.min(want_footer_h, math.floor(avail_footer_h / num_footer_rows)))
		local split = math.max(1, math.ceil(n / 2))
		local row1, row2 = {}, {}
		local function buildRow(start_idx, end_idx, dest)
			local rn = end_idx - start_idx + 1
			if rn <= 0 then return end
			local rgap = gap * math.max(0, rn - 1)
			local rw = 0
			for idx = start_idx, end_idx do
				local b = Button.new{ text = specs[idx].text, height = footer_btn_h, fct = specs[idx].fct }
				dest[#dest + 1] = b
				footer_btns[idx] = b
				rw = rw + (b.w or 60)
			end
			if rw + rgap > self.iw then
				local per_outer = math.floor((self.iw - rgap) / rn)
				for i = 1, rn do
					local sp = specs[start_idx + i - 1]
					local b = Button.new{
						text = sp.text,
						width = math.max(1, per_outer - chrome_w),
						height = footer_btn_h,
						fct = sp.fct,
					}
					dest[i] = b
					footer_btns[start_idx + i - 1] = b
				end
			end
		end
		buildRow(1, split, row1)
		buildRow(split + 1, n, row2)
		footer_rows = { row1, row2 }
	end

	self.b_bind = nil
	self.b_details = nil
	self.b_config = nil
	self.b_unbind = nil
	self.b_close = nil
	for i = 1, n do
		self[specs[i].key] = footer_btns[i]
	end
	self:_updateConfigButtonState()

	-- Compute exact footer height from actual constructed button heights
	local row_heights = {}
	local actual_footer_h = 0
	for r = 1, #footer_rows do
		local rh = 24
		for i = 1, #footer_rows[r] do
			local bh = footer_rows[r][i].h or 28
			if bh > rh then rh = bh end
		end
		row_heights[r] = rh
		actual_footer_h = actual_footer_h + rh
		if r > 1 then actual_footer_h = actual_footer_h + gap end
	end

	local footer_y = math.max(0, self.ih - actual_footer_h)
	local body_h = math.max(1, footer_y - gap)

	local uis = {}
	local init_item = self.selected_idx and self.items[self.selected_idx] or nil
	local clear_tap_cb = function() self.user_tapped_idx = nil end
	local empty_msg = self:_emptyCategoryMessage()

	-- Build compact single-row category filter bar above grid when vertical space allows
	self.filter_btns = nil
	self._filter_plain = false
	local fgap = math.max(3, math.floor(dp(4)))
	local function labelWidth(compact, brackets)
		local font = probe_c.font
		if not font or not font.size then return 0 end
		local widest = 0
		font:setStyle("bold")
		for _, def in ipairs(FILTER_DEFS) do
			local label = mtr(compact and def.en_short or def.en, def.zh)
			local w = font:size(brackets and "[" .. label .. "]" or label)
			widest = math.max(widest, w + chrome_w)
		end
		font:setStyle("normal")
		return widest
	end
	local function addFilterBar(bar_w, bar_top, max_bar_h)
		local fn = #FILTER_DEFS
		local per_outer = math.floor((bar_w - fgap * (fn - 1)) / fn)
		if per_outer < math.max(32, chrome_w + 16) then return 0 end
		local filter_h = math.max(28, math.min(want_filter_h, max_bar_h or want_filter_h))
		local compact = (per_outer < math.max(66, math.floor(dp(64))))
		if wide then
			compact = compact or per_outer < labelWidth(false, true)
			self._filter_plain = per_outer < labelWidth(compact, true)
		end
		local pending = {}
		local pending_map = {}
		local max_bh = 0
		local fx = 0
		for i = 1, fn do
			local def = FILTER_DEFS[i]
			local inner_w = math.max(1, per_outer - chrome_w)
			local btn = Button.new{
				text = self:_formatFilterLabel(def, compact),
				width = inner_w,
				height = filter_h,
				fct = function() self:setFilter(def.key) end,
			}
			pending_map[def.key] = btn
			pending[#pending + 1] = { left = fx, top = bar_top, ui = btn }
			fx = fx + (btn.w or per_outer) + fgap
			if (btn.h or filter_h) > max_bh then max_bh = (btn.h or filter_h) end
		end
		-- R2-N2: Omit filter bar when realized Button.h exceeds max_bar_h so c_grid keeps usable tile rows
		if max_bar_h and max_bh > max_bar_h then
			return 0
		end
		self._filter_compact = compact
		self.filter_btns = pending_map
		for i = 1, #pending do
			uis[#uis + 1] = pending[i]
		end
		return max_bh
	end

	-- N5: If filter bar is hidden on ultra-narrow/short layouts, reset active_filter to "all" so user cannot get stuck
	local function ensureFilterVisibleOrReset()
		if not self.filter_btns and self.active_filter ~= "all" then
			self.active_filter = "all"
			self.user_tapped_idx = nil
			self:_rebuildFilteredItems()
			init_item = self.selected_idx and self.items[self.selected_idx] or nil
			empty_msg = self:_emptyCategoryMessage()
		end
	end

	if wide then
		-- Separator names the layout axis. Horizontal places a tall divider
		-- between siblings, whereas vertical consumes body_h pixels of width.
		local vsep = Separator.new{ dir = "horizontal", size = body_h }
		-- Separator:display stretches the middle between the skin's end caps.
		if vsep.h ~= body_h or not vsep.top or not vsep.bottom or body_h < vsep.top.h + vsep.bottom.h then
			vsep = nil
		end
		local sep_w = vsep and vsep.w or 0
		local space = self.iw - sep_w - gap * 2
		local tile, spacing = gridMetrics()
		local bar_w = Slider.new{size=body_h, max=0}.w or 16
		local filter_space = 0
		local min_grid_h = math.max(48, math.floor(dp(48)))
		local max_fb_h
		if body_h >= math.max(84, math.floor(dp(32)) + gap + min_grid_h) then
			max_fb_h = math.max(28, body_h - gap - min_grid_h)
		end
		local min_w = tile + bar_w
		if max_fb_h and probe_c.h <= max_fb_h then
			local button_w = math.max(44, math.floor(dp(48)), labelWidth(true, false))
			min_w = math.min(math.floor(space * 0.54), button_w * #FILTER_DEFS + fgap * (#FILTER_DEFS - 1))
			filter_space = math.max(probe_c.h, math.min(want_filter_h, max_fb_h)) + gap
		end
		-- Fit complete columns for the unfiltered inventory. Keep the split
		-- stable across taps and filters, and scroll dense grids vertically.
		local step = tile + spacing
		local rows = math.max(1, math.floor((body_h - filter_space - 4 + spacing) / step))
		local limit = math.floor((space * 0.47 - bar_w + spacing) / step)
		local cols = math.max(1, math.min(limit, math.ceil(#self.all_items / rows)))
		local grid_w = math.max(min_w, bar_w + cols * step - spacing)
		local desc_w = space - grid_w
		local grid_top = 0
		if max_fb_h then
			local fbar_h = addFilterBar(grid_w, 0, max_fb_h)
			if fbar_h > 0 then grid_top = fbar_h + gap end
		end
		ensureFilterVisibleOrReset()
		local grid_h = math.max(1, body_h - grid_top)
		self.c_grid = TalentIconGrid.new{
			player = self.player,
			is_live_fn = function() return self:_isPlayerLiveForDisplay() end,
			width = grid_w,
			height = grid_h,
			items = self.items,
			selected_idx = self.selected_idx,
			empty_text = empty_msg,
			on_tap_item = function(item, idx) self:onTapGridItem(item, idx) end,
			on_clear_tap = clear_tap_cb,
		}
		self.c_desc = Textzone.new{
			width = desc_w,
			height = body_h,
			scrollbar = true,
			text = self:_formatDetailText(init_item),
		}
		self.c_narrow_hdr = nil
		uis[#uis + 1] = { left = 0, top = grid_top, ui = self.c_grid }
		if vsep then uis[#uis + 1] = { left = grid_w + gap, top = 0, ui = vsep } end
		uis[#uis + 1] = { left = grid_w + gap + sep_w + gap, top = 0, ui = self.c_desc }
	else
		if body_h < 36 then
			ensureFilterVisibleOrReset()
			self.c_narrow_hdr = nil
			self.c_grid = TalentIconGrid.new{
				player = self.player,
				is_live_fn = function() return self:_isPlayerLiveForDisplay() end,
				width = self.iw,
				height = body_h,
				items = self.items,
				selected_idx = self.selected_idx,
				empty_text = empty_msg,
				on_tap_item = function(item, idx) self:onTapGridItem(item, idx) end,
				on_clear_tap = clear_tap_cb,
			}
			self.c_desc = nil
			uis[#uis + 1] = { left = 0, top = 0, ui = self.c_grid }
		else
			local top_y = 0
			local min_grid_h = math.max(52, math.floor(dp(52)))
			local hdr_est = math.max(18, math.min(24, self.font_h or 18))
			if body_h >= math.max(96, math.floor(dp(30)) + 4 + hdr_est + 4 + min_grid_h) then
				local max_fb_h = body_h - 4 - hdr_est - 4 - min_grid_h
				if max_fb_h >= 28 then
					local fbar_h = addFilterBar(self.iw, 0, max_fb_h)
					if fbar_h > 0 then top_y = fbar_h + 4 end
				end
			end
			ensureFilterVisibleOrReset()
			local rem_h = math.max(1, body_h - top_y)
			local hdr_h = math.max(16, math.min(24, math.floor(rem_h * 0.24)))
			local grid_h = math.max(1, rem_h - hdr_h - 4)
			self.c_narrow_hdr = Textzone.new{
				width = self.iw,
				height = hdr_h,
				text = self:_formatNarrowHeader(init_item),
			}
			self.c_grid = TalentIconGrid.new{
				player = self.player,
				is_live_fn = function() return self:_isPlayerLiveForDisplay() end,
				width = self.iw,
				height = grid_h,
				items = self.items,
				selected_idx = self.selected_idx,
				empty_text = empty_msg,
				on_tap_item = function(item, idx) self:onTapGridItem(item, idx) end,
				on_clear_tap = clear_tap_cb,
			}
			self.c_desc = nil
			uis[#uis + 1] = { left = 0, top = top_y, ui = self.c_narrow_hdr }
			uis[#uis + 1] = { left = 0, top = top_y + hdr_h + 4, ui = self.c_grid }
		end
	end

	-- Place footer rows strictly within [0, self.iw] x [footer_y, self.ih]
	local cur_y = footer_y
	for r = 1, #footer_rows do
		local row = footer_rows[r]
		local rn = #row
		if r == #footer_rows and rn >= 1 and row[rn] == self.b_close then
			local close_w = self.b_close.w or 60
			local close_x = math.max(0, self.iw - close_w)
			local left_x = 0
			for i = 1, rn - 1 do
				local b = row[i]
				uis[#uis + 1] = { left = left_x, top = cur_y, ui = b }
				left_x = left_x + (b.w or 60) + gap
			end
			if left_x > close_x then close_x = left_x end
			uis[#uis + 1] = { left = close_x, top = cur_y, ui = self.b_close }
		else
			local left_x = 0
			for i = 1, rn do
				local b = row[i]
				uis[#uis + 1] = { left = left_x, top = cur_y, ui = b }
				left_x = left_x + (b.w or 60) + gap
			end
		end
		cur_y = cur_y + row_heights[r] + gap
	end

	self:loadUI(uis)
end
