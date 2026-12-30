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
local List = require "engine.ui.List"
local Image = require "engine.ui.Image"
local Button = require "engine.ui.Button"
local ButtonImage = require "engine.ui.ButtonImage"
local Textzone = require "engine.ui.Textzone"
local Textbox = require "engine.ui.Textbox"
local Checkbox = require "engine.ui.Checkbox"
local Separator = require "engine.ui.Separator"
local KeyBind = require "engine.KeyBind"
local FontPackage = require "engine.FontPackage"
local Module = require "engine.Module"

module(..., package.seeall, class.inherit(Dialog))

local function getLoadGameClass()
	local ok, lg = pcall(require, "mod.dialogs.LoadGame")
	if ok and type(lg) == "table" and lg.findLatestCompatibleSave then return lg end
	ok, lg = pcall(require, "boot.dialogs.LoadGame")
	if ok and type(lg) == "table" and lg.findLatestCompatibleSave then return lg end
	return nil
end

function _M:findLatestSave()
	local LoadGame = getLoadGameClass()
	if not LoadGame then return nil end
	return LoadGame.findLatestCompatibleSave()
end

function _M:refreshContinueEntry(show_notice)
	self.latest_save = self:findLatestSave()
	if self.list then
		if self.list[1] and self.list[1].is_continue then
			table.remove(self.list, 1)
		end
		if self.latest_save then
			table.insert(self.list, 1, {name="#LIGHT_GREEN#".._t"Continue", is_continue=true, fct=function() self:continueLatestSave() end})
		end
		if self.c_list and self.c_list.generate then
			self.c_list.list = self.list
			self.c_list.nb_items = #self.list
			self.c_list:generate()
			if self.is_offline and self._mobileLayout then self:_mobileLayout() end
		end
	end
	if show_notice then
		Dialog:simplePopup(_t"Continue", _t"That savefile is no longer available or compatible.")
	end
end

function _M:continueLatestSave()
	local s = self.latest_save
	local LoadGame = getLoadGameClass()
	if not s or not s.base_name or not LoadGame then
		self:refreshContinueEntry(true)
		return
	end
	local identity = {
		mod_short_name = s.mod_short_name or (s.mod and s.mod.short_name),
		base_name = s.base_name,
		name = s.name,
	}
	local live = LoadGame.findLiveSave(identity, false, { require_compatible = true })
	if not live or not live.mod or not live.base_name then
		self:refreshContinueEntry(true)
		return
	end
	if config.settings.cheat and not live.cheat then
		Dialog:yesnoPopup(_t"Developer Mode", _t"#LIGHT_RED#WARNING: #LAST#Loading a savefile while in developer mode will permanently invalidate it. Proceed?", function(ret)
			if not ret then
				local live2 = LoadGame.findLiveSave(identity, false, { require_compatible = true })
				if not live2 or not live2.mod or not live2.base_name then
					self:refreshContinueEntry(true)
					return
				end
				Module:instanciate(live2.mod, live2.base_name, false)
			end
		end, _t"Cancel", _t"Load anyway", true)
	else
		Module:instanciate(live.mod, live.base_name, false)
	end
end

function _M:refreshBrowserText()
	self.c_version:generate()
	self.c_background:generate()
end

function _M:syncMobileNewsLinkZone()
	if not self.is_mobile or not self.mouse then return end
	if self.mouse.unregisterZone then self.mouse:unregisterZone("news_link") end
	if self.is_offline or not self.news_expanded then return end
	if not (type(game) == "table" and game.news and game.news.link and game.tooltip and game.getNewsTooltipPos) then return end
	local tx, ty = game:getNewsTooltipPos()
	local tw = game.tooltip.w or 380
	local th = game.tooltip.h or 30
	self.mouse:registerZone(tx, ty + math.max(0, th - 30), tw, 30, function(button, x, y, xrel, yrel, bx, by, event)
		if self.is_offline or not self.news_expanded or not (type(game) == "table" and game.mobile_news_expanded) then return false end
		local link = game.news and game.news.link
		if button == "left" and event == "button" and link then
			util.browserOpenUrl(link, {is_external=true})
			return true
		end
		return false
	end, {button=true}, "news_link")
end

function _M:reclampToSafeArea(...)
	Dialog.reclampToSafeArea(self, ...)
	self:syncMobileNewsLinkZone()
end

function _M:toggleNews()
	if self.is_offline then
		self.news_expanded = false
		if type(game) == "table" then game.mobile_news_expanded = false end
		self:syncMobileNewsLinkZone()
		return
	end
	self.news_expanded = not self.news_expanded
	if type(game) == "table" then
		game.mobile_news_expanded = self.news_expanded
		if game.updateNews and game.news then
			game:updateNews()
		end
	end
	if self.c_news_btn then
		self.c_news_btn.text = self.news_expanded and _t"Hide News" or _t"News"
		if self.c_news_btn.generate then self.c_news_btn:generate() end
	end
	if self.c_tooltip then
		self:toggleDisplay(self.c_tooltip, self.news_expanded)
	end
	self:syncMobileNewsLinkZone()
end

function _M:openOnlineProfileDialog()
	local dp_fn = (util and util.dp) or function(v) return v end
	local btn_h = math.max(44, math.floor(dp_fn(44)))
	local gap = 8
	local d = Dialog.new(_t"Online Profile", math.max(300, math.floor(dp_fn(300))), 220)
	d.key:addBind("EXIT", function() game:unregisterDialog(d) end)
	if d.resize then d:resize(d.w, d.h, true, true) end
	local iw = math.max(200, (d.iw or 280) - 12)
	local req_w = math.max(120, iw - 16)
	local uis = {}
	if profile.auth then
		local url = "https://te4.org/users/" .. tostring(profile.auth.page or "")
		self.logged_url = url
		local status = Textzone.new{width=iw, auto_height=true, text=("#LIGHT_GREEN#%s#LAST#\n#LIGHT_BLUE##{underline}#%s#LAST##{normal}#"):tformat(_t"Signed in", url), fct=function() util.browserOpenUrl(url, {is_external=true}) end}
		local b_logout = Button.new{text=_t"Logout", width=req_w, height=btn_h, fct=function()
			game:unregisterDialog(d)
			self:logout()
		end}
		uis[#uis+1] = {left=6, top=6, ui=status}
		uis[#uis+1] = {left=6, top=6 + status.h + gap * 2, ui=b_logout}
	elseif core.steam then
		local status = Textzone.new{width=iw, auto_height=true, text=_t"Not signed in."}
		local b_steam = Button.new{text=_t"Login with Steam", width=req_w, height=btn_h, fct=function()
			game:unregisterDialog(d)
			self:loginSteam()
		end}
		uis[#uis+1] = {left=6, top=6, ui=status}
		uis[#uis+1] = {left=6, top=6 + status.h + gap * 2, ui=b_steam}
	else
		local status = Textzone.new{width=iw, auto_height=true, text=_t"Sign in or create a free te4.org online profile."}
		local b_login = Button.new{text=_t"Login", width=req_w, height=btn_h, fct=function()
			game:unregisterDialog(d)
			local dialogdef = {
				fct = function(login) game:setPlayerLogin(login) end,
				name = "login",
				justlogin = true,
			}
			game:registerDialog(require("mod.dialogs.ProfileLogin").new(dialogdef, game.profile_help_text))
		end}
		local b_reg = Button.new{text=_t"Register", width=req_w, height=btn_h, fct=function()
			game:unregisterDialog(d)
			self:register()
		end}
		uis[#uis+1] = {left=6, top=6, ui=status}
		uis[#uis+1] = {left=6, top=6 + status.h + gap * 2, ui=b_login}
		uis[#uis+1] = {left=6, top=6 + status.h + gap * 3 + btn_h, ui=b_reg}
	end
	d:loadUI(uis)
	d:setupUI(false, true)
	game:registerDialog(d)
end

function _M:confirmExitGame(use_long)
	if self._exit_confirm_open then return end
	self._exit_confirm_open = true
	local on_choice = function(ok)
		self._exit_confirm_open = false
		if ok then
			if type(core) == "table" and core.game and core.game.exit_engine then
				core.game.exit_engine()
			elseif game and game.onQuit then
				game:onQuit()
			end
		end
	end
	if use_long and Dialog.yesnoLongPopup then
		local safe = (util and util.getHudSafeArea and util.getHudSafeArea())
			or (util and util.getSafeArea and util.getSafeArea())
		local sw = (type(safe) == "table" and safe.w and safe.w > 0) and safe.w
			or (type(game) == "table" and game.w and game.w > 0 and game.w)
			or 800
		local popup_w = math.min(400, math.max(220, math.floor(sw) - 48))
		Dialog:yesnoLongPopup(
			_t"Exit Game",
			_t"Really exit T-Engine/ToME?\n\nPress Quit to close the app, or Cancel to stay on the main menu.",
			popup_w,
			on_choice,
			_t"Quit",
			_t"Cancel",
			false,
			false
		)
	else
		Dialog:yesnoPopup(_t"Exit Game", _t"Really exit T-Engine/ToME?", on_choice, _t"Quit", _t"Cancel", false, false)
	end
end

function _M:init()
	local mobile = util.isMobileUI()
	local offline = util.isOfflineBuild()
	self.is_mobile = mobile
	self.is_offline = offline
	self.news_expanded = false
	if mobile and type(game) == "table" then
		game.mobile_news_expanded = false
	end
	local dp_fn = (util and util.dp) or function(v) return v end
	local mobile_item_h = mobile and math.max(44, math.floor(dp_fn(44))) or nil
	if mobile then
		local safe = (util.getHudSafeArea and util.getHudSafeArea()) or util.getSafeArea()
		local sw = (safe.w and safe.w > 0) and safe.w or 800
		local sh = (safe.h and safe.h > 0) and safe.h or 480
		local is_tablet_safe = (sw >= math.floor(dp_fn(900)) and sh >= math.floor(dp_fn(600)))
		local max_w = math.min(sw, math.max(200, math.floor(sw - 32)))
		local cap_w = is_tablet_safe and math.floor(dp_fn(360)) or math.floor(dp_fn(300))
		local target_w = util.bound(math.floor(dp_fn(is_tablet_safe and 340 or 280)), math.floor(dp_fn(260)), cap_w)
		local mm_w = math.min(max_w, math.max(260, target_w))
		Dialog.init(self, _t"Main Menu", mm_w, 400, nil, nil)
	elseif util.isBrowser() then
		-- Leave room for the desktop fullscreen controls at the top edge.
		Dialog.init(self, _t"Main Menu", 250, 400, nil, 82)
	else
		Dialog.init(self, _t"Main Menu", 250, 400, 450, 50)
	end
	self.__showup = false
	self.__main_menu = true
	self.absolute = true

	local l = {}
	self.list = l
	if mobile or util.isBrowser() then
		self.latest_save = self:findLatestSave()
		if self.latest_save then
			l[#l+1] = {name="#LIGHT_GREEN#".._t"Continue", is_continue=true, fct=function() self:continueLatestSave() end}
		end
	end
	l[#l+1] = {name=_t"New Game", fct=function() game:registerDialog(require("mod.dialogs.NewGame").new()) end}
	l[#l+1] = {name=_t"Load Game", fct=function() game:registerDialog(require("mod.dialogs.LoadGame").new()) end}
	if not util.isBrowser() then
		l[#l+1] = {name=_t"Addons", fct=function() game:registerDialog(require("mod.dialogs.Addons").new()) end}
	end
	local browser = util.isBrowser() and core.browser and core.browser.webSetting
	local options_title = browser and (util.isZhHans() and "设置与管理" or "Settings & Tools") or _t"Options"
	l[#l+1] = {name=options_title, fct=function()
		local menu
		local list = {
			"resume",
			"keybinds_all",
			{_t"Game Options", function(initial_tab)
				-- OMFG this is such a nasty hack, I'm nearly pround of it !
				local mod = Module:listModules().tome
				if not mod then return end

				local allmounts = fs.getSearchPath(true)
				local ok_opt, d_or_err = pcall(function()
					if not mod.team then
						fs.mount(fs.getRealPath(mod.dir), "/mod", false)
						if core and core.game and core.game.mountPatchOverlay then
							core.game.mountPatchOverlay("game/modules/tome/", "/mod")
						end
					else
						fs.mount(fs.getRealPath(mod.team), "/", false)
					end
					return require("mod.dialogs.GameOptions").new(initial_tab)
				end)
				if not ok_opt then
					fs.reset()
					fs.mountAll(allmounts)
					error(d_or_err, 0)
				end
				local d = d_or_err
				function d:unload()
					fs.reset()
					fs.mountAll(allmounts)
				end
				if browser then game:unregisterDialog(menu) end
				game:registerDialog(d)
			end, key=browser and "game_options" or nil},
			"language",
			"video",
			"sound",
			"steam",
			"cheatmode",
		}
		if mobile then
			table.insert(list, #list, {
				game.stopped and _t"Enable animated background" or _t"Disable animated background",
				function() self:switchBackground() end,
			})
		end
		menu = require("engine.dialogs.GameMenu").new(list)
		game:registerDialog(menu)
	end}
	l[#l+1] = {name=_t"Credits", fct=function() game:registerDialog(require("mod.dialogs.Credits").new()) end}
	if mobile and config.settings.cheat then l[#l+1] = {name=_t"Reboot", fct=function() util.showMainMenu() end} end
	if mobile then
		l[#l+1] = {name=_t"Exit Game", fct=function()
			self:confirmExitGame(false)
		end}
	else
		l[#l+1] = {name=_t"Exit", fct=function() game:onQuit() end}
	end
	if not mobile and config.settings.cheat then l[#l+1] = {name=_t"Reboot", fct=function() util.showMainMenu() end} end
	-- if config.settings.cheat then l[#l+1] = {name="webtest", fct=function() util.browserOpenUrl("http://google.com") end} end
--	if config.settings.cheat then l[#l+1] = {name="webtest", fct=function() util.browserOpenUrl("asset://te4/html/test.html") end} end

	self.c_background = Checkbox.new{title=_t"Disable animated background", default=config.settings.boot_menu_background and true or false, on_change=function() self:switchBackground() end}
	-- self.c_background = Button.new{text=game.stopped and "Enable background" or "Disable background", fct=function() self:switchBackground() end}
	self.c_version = Textzone.new{font={FontPackage:getFont("default"), 10}, auto_width=true, auto_height=true, text=("#{bold}##B9E100#T-Engine4 version: %d.%d.%d"):tformat(engine.version[1], engine.version[2], engine.version[3])}

	self.c_list = List.new{width=self.iw, nb_items=#self.list, item_height=mobile_item_h, list=self.list, fct=function(item) end, font={FontPackage:getFont("default")}}

	self.c_discord = ButtonImage.new{no_decoration=true, alpha_unfocus=0.5, file="discord.png", fct=function() util.browserOpenUrl("https://discord.gg/tales-of-majeyal", {is_external=true}) end}
	self.c_facebook = ButtonImage.new{no_decoration=true, alpha_unfocus=0.5, file="facebook.png", fct=function() util.browserOpenUrl("https://www.facebook.com/tales.of.maj.eyal", {is_external=true}) end}
	self.c_twitter = ButtonImage.new{no_decoration=true, alpha_unfocus=0.5, file="twitter.png", fct=function() util.browserOpenUrl("https://twitter.com/TalesOfMajEyal", {is_external=true}) end}
	self.c_forums = ButtonImage.new{no_decoration=true, alpha_unfocus=0.5, file="forums.png", fct=function() util.browserOpenUrl("http://forums.te4.org/", {is_external=true}) end}

	local safe_l, safe_r, safe_t, safe_b = 0, 0, 0, 0
	if mobile then
		local safe = (util.getHudSafeArea and util.getHudSafeArea()) or util.getSafeArea()
		safe_l = math.floor((safe.left or 0) + 4)
		safe_r = math.floor((safe.right or 0) + 4)
		safe_t = math.floor((safe.top or 0) + 4)
		safe_b = math.floor((safe.bottom or 0) + 4)
		if not offline then
			self.c_news_btn = Button.new{text=_t"News", height=math.max(40, math.floor(dp_fn(40))), fct=function() self:toggleNews() end}
		end
	elseif util.isBrowser() then
		safe_r, safe_t, safe_b = 12, 8, 10
	end
	self.base_uis = {
		{left=0, top=0, ui=self.c_list},
		{right=safe_r, top=safe_t, absolute=true, ui=self.c_version},
	}
	if not offline then
		table.insert(self.base_uis, {right=safe_r, bottom=safe_b + self.c_facebook.h+self.c_twitter.h+self.c_forums.h, absolute=true, ui=self.c_discord})
		table.insert(self.base_uis, {right=safe_r, bottom=safe_b + self.c_facebook.h+self.c_twitter.h, absolute=true, ui=self.c_forums})
		table.insert(self.base_uis, {right=safe_r, bottom=safe_b + self.c_twitter.h, absolute=true, ui=self.c_facebook})
		table.insert(self.base_uis, {right=safe_r, bottom=safe_b, absolute=true, ui=self.c_twitter})
	end
	if mobile then
		if self.c_news_btn then
			table.insert(self.base_uis, {left=safe_l, top=safe_t, absolute=true, ui=self.c_news_btn})
		end
	else
		table.insert(self.base_uis, {right=safe_r + self.c_facebook.w, bottom=safe_b, absolute=true, ui=self.c_background})
	end
	if not offline then
		self:setupDLCButtons()
	end

	self:enableWebtooltip()

	if not offline and game.__mod_info.publisher_logo then
		local c_pub = ButtonImage.new{no_decoration=true, alpha_unfocus=1, file="background/"..game.__mod_info.publisher_logo..".png", fct=function()
			if game.__mod_info.publisher_url then util.browserOpenUrl(game.__mod_info.publisher_url, {is_external=true}) end
		end}
		if game.w - 450 - 250 - c_pub.w - 20 > 0 then
			table.insert(self.base_uis, 1, {right=0, top=0, absolute=true, ui=c_pub})
		end
	end

	self:updateUI()	
end

function _M:setupDLCButtons()
	if util.isOfflineBuild() then return end
	local has_ashes, has_embers, has_cults = false, false, false

	local function checker(file)
		if file == "ashes-urhrok.teaac" then has_ashes = true end
		if file == "orcs.teaac" then has_embers = true end
		if file == "cults.teaac" then has_cults = true end
	end
	for file in fs.iterate("/addons/") do checker(file) end
	for file in fs.iterate("/dlcs/") do checker(file) end

	self.c_dlc_ashes = ButtonImage.new{no_decoration=true, alpha_unfocus=1, file="dlcs-icons/"..(has_ashes and "" or "no-").."ashes.png", fct=function() util.browserOpenUrl("https://te4.org/dlc/ashes-urhrok") end}
	self.c_dlc_embers = ButtonImage.new{no_decoration=true, alpha_unfocus=1, file="dlcs-icons/"..(has_embers and "" or "no-").."embers.png", fct=function() util.browserOpenUrl("https://te4.org/dlc/orcs") end}
	self.c_dlc_cults = ButtonImage.new{no_decoration=true, alpha_unfocus=1, file="dlcs-icons/"..(has_cults and "" or "no-").."cults.png", fct=function() util.browserOpenUrl("https://te4.org/dlc/cults") end}
	self.c_dlc_ashes.on_focus_change = function(self, v)
		if v then game:floatingTooltip(self.last_display_x, self.last_display_y, "top", {
			Image.new{file="dlcs-icons/ashes-banner.png", width=467, height=181},
_t[[#{bold}##GOLD#Ashes of Urh'Rok - Expansion#LAST##{normal}#
#{italic}##ANTIQUE_WHITE#Many in Maj'Eyal have heard of "demons", sadistic creatures who appear seemingly from nowhere, leaving a trail of suffering and destruction wherever they go.#{normal}##LAST#

#{bold}#Features#{normal}#:
#LIGHT_UMBER#New class:#WHITE# Doombringers. These avatars of demonic destruction charge into battle with massive two-handed weapons, cutting swaths of firey devastation through hordes of opponents. Armed with flame magic and demonic strength, they delight in fighting against overwhelming odds
#LIGHT_UMBER#New class:#WHITE# Demonologists. Bearing a shield and the magic of the Spellblaze itself, these melee-fighting casters can grow demonic seeds from their fallen enemies. Imbue these seeds onto your items to gain a wide array of new talents and passive benefits, and summon the demons within them to fight!
#LIGHT_UMBER#New race:#WHITE# Doomelves. Shalore who've taken to the demonic alterations especially well, corrupting their typical abilities into a darker form.
#LIGHT_UMBER#New artifacts, lore, zones, events...#WHITE# For your demonic delight!

]]..(has_ashes and _t"#LIGHT_GREEN#Installed" or _t"#YELLOW#Not installed - Click to download / purchase")})
		else game:floatingTooltip(nil)
		end
	end
	self.c_dlc_embers.on_focus_change = function(self, v)
		if v then game:floatingTooltip(self.last_display_x, self.last_display_y, "top", {
			Image.new{file="dlcs-icons/embers-banner.png", width=467, height=181},
_t[[#{bold}##GOLD#Embers of Rage - Expansion#LAST##{normal}#
#{italic}##ANTIQUE_WHITE#One year has passed since the one the Orcs call the "Scourge from the West" came and single-handedly crushed the Orc Prides of Grushnak, Vor, Gorbat, and Rak'Shor.  The Allied Kingdoms, now linked by farportal to their distant, long-lost Sunwall allies, have helped them conquer most of Var'Eyal.  The few remnants of the ravaged Prides are caged...  but one Pride remains.#{normal}##LAST#

#{bold}#Features#{normal}#:
#LIGHT_UMBER#A whole new campaign:#WHITE# Set one year after the events of the main game, the final destiny of the Orc Prides is up to you. Discover the Far East like you never knew it. 
#LIGHT_UMBER#New classes:#WHITE# Sawbutchers, Gunslingers, Psyshots, Annihilators and Technomanchers. Harness the power of steam to power deadly contraptions to lay waste to all those that oppose the Pride!  
#LIGHT_UMBER#New races:#WHITE# Orcs, Yetis, Whitehooves. Discover the orcs and their unlikely 'allies' as you try to save your Pride from the disasters caused by the one you call 'The Scourge from the West'.
#LIGHT_UMBER#Tinker system:#WHITE# Augment your items with powerful crafted tinkers. Attach rockets to your boots, gripping systems to your gloves and many more.
#LIGHT_UMBER#Salves:#WHITE# Bound to the tinker system, create powerful medical salves to inject into your skin, replacing the infusions§runes system.
#LIGHT_UMBER#A ton#WHITE# of artifacts, lore, zones, events... 

]]..(has_embers and _t"#LIGHT_GREEN#Installed" or _t"#YELLOW#Not installed - Click to download / purchase")})
		else game:floatingTooltip(nil)
		end
	end
	self.c_dlc_cults.on_focus_change = function(self, v)
		if v then game:floatingTooltip(self.last_display_x, self.last_display_y, "top", {
			Image.new{file="dlcs-icons/cults-banner.png", width=467, height=181},
_t[[#{bold}##GOLD#Forgotten Cults - Expansion#LAST##{normal}#
#{italic}##ANTIQUE_WHITE#Not all adventurers seek fortune, not all that defend the world have good deeds in mind. Lately the number of sightings of horrors have grown tremendously. People wander off the beaten paths only to be found years later, horribly mutated and partly insane, if they are found at all. It is becoming evident something is stirring deep below Maj'Eyal. That something is you.#{normal}##LAST#

#{bold}#Features#{normal}#:
#LIGHT_UMBER#New class:#WHITE# Writhing Ones. Give in to the corrupting forces and turn yourself gradually into an horror, summon horrors to do your bidding, shed your skin and melt your face to assault your foes. With your arm already turned into a tentacle, what creature can stop you?
#LIGHT_UMBER#New class:#WHITE# Cultists of Entropy. Using its insanity and control of entropic forces to unravel the normal laws of physic this caster class can turn healing into attacks and call upon the forces of the void to reduce its foes to dust.
#LIGHT_UMBER#New race:#WHITE# Drems. A corrupt subrace of dwarves, that somehow managed to keep a shred of sanity to not fully devolve into mindless horrors. They can enter a frenzy and even learn to summon horrors.
#LIGHT_UMBER#New race:#WHITE# Krogs. Ogres transformed by the very thing that should kill them. Their powerful attacks can stun their foes and they are so strong they can dual wield any one handed weapons.
#LIGHT_UMBER#Many new zones:#WHITE# Explore the Scourge Pits, fight your way out of a giant worm (don't ask how you get *in*), discover the wonders of the Occult Egress and many more strange and tentacle-filled zones!
#LIGHT_UMBER#New horrors:#WHITE# You liked radiant horrors? You'll love searing horrors! And Nethergames. And Entropic Shards. And ... more
#LIGHT_UMBER#Sick of your own head:#WHITE#  Replace it with a nice cozy horror!
#LIGHT_UMBER#A ton#WHITE# of artifacts, lore, events... 

]]..(has_cults and _t"#LIGHT_GREEN#Installed" or _t"#YELLOW#Not installed - Click to download / purchase")})
		else game:floatingTooltip(nil)
		end
	end

	local safe_l, safe_b = 0, 0
	if util.isMobileUI() then
		local safe = (util.getHudSafeArea and util.getHudSafeArea()) or util.getSafeArea()
		safe_l = math.floor((safe.left or 0) + 4)
		safe_b = math.floor((safe.bottom or 0) + 4)
	end
	table.insert(self.base_uis, {left=safe_l, bottom=safe_b, absolute=true, ui=self.c_dlc_ashes})
	table.insert(self.base_uis, {left=safe_l + self.c_dlc_ashes.w, bottom=safe_b, absolute=true, ui=self.c_dlc_embers})
	table.insert(self.base_uis, {left=safe_l + self.c_dlc_ashes.w+self.c_dlc_embers.w, bottom=safe_b, absolute=true, ui=self.c_dlc_cults})
end

function _M:enableWebtooltip()
	if self.is_offline then return end
	if core.webview and game.webtooltip and not self.c_tooltip then
		self.c_tooltip = game.webtooltip
		self.base_uis[#self.base_uis+1] = {left=9, top=9, absolute=true, ui=self.c_tooltip, hidden=self.is_mobile and not self.news_expanded or nil}
	end
end

function _M:updateUI()
	local uis = table.clone(self.base_uis)

	if not config.settings.disable_all_connectivity and not self.is_offline then
		if util.isMobileUI() then
			local dp_fn = (util and util.dp) or function(v) return v end
			local label = profile.auth and (_t"Online: %s"):tformat(profile.auth.name or profile.auth.page or _t"Connected") or _t"Online Profile (Offline)"
			self.c_profile_btn = Button.new{
				text = label,
				width = math.max(120, (self.iw or 240) - 24),
				height = math.max(40, math.floor(dp_fn(40))),
				fct = function() self:openOnlineProfileDialog() end,
			}
			uis[#uis+1] = {hcenter=0, bottom=0, ui=self.c_profile_btn}
		elseif profile.auth then
			self:uiStats(uis)
		else
			self:uiLogin(uis)
		end
	end

	if self.is_mobile and self.is_offline then
		self.key:addBind("EXIT", function() self:confirmExitGame(true) end)
		-- Fit complete rows to the final inner frame, including the outside-tap
		-- margins applied on registration. Keep scrolling for smaller viewports.
		self._mobileLayout = function(d)
			local list = d.c_list
			list.item_height = math.max(44, math.ceil(util.dp(44)))
			local h = list:mobileRowHeight() * #d.list
			local visible = list.sel >= list.scroll and list.sel < list.scroll + list.max_display
			list:resizeMobile(d.iw, math.min(h, d.ih), h > d.ih)
			if visible and list.scrollbar then
				list.scroll = util.scroll(list.sel, list.scroll, list.max_display)
				list.scrollbar.pos = list.scroll - 1
			end
		end
	elseif util.isMobileUI() then
		local safe = (util.getHudSafeArea and util.getHudSafeArea()) or util.getSafeArea()
		local sh = math.max(200, math.floor(((safe.h and safe.h > 0) and safe.h or 600) - 16))
		local bottom_reserved = 0
		for i = 1, #uis do
			local u = uis[i]
			if not u.absolute and u.bottom and u.ui and u.ui.h then
				bottom_reserved = math.max(bottom_reserved, u.bottom + u.ui.h)
			end
		end
		local chrome_h = (self.iy or 38) + 28
		local max_list_h = math.max((self.c_list.fh or 48) * 2, sh - chrome_h - bottom_reserved - 8)
		if self.c_list.h > max_list_h then
			local old_list = self.c_list
			local dp_fn = (util and util.dp) or function(v) return v end
			self.c_list = List.new{width=self.iw, height=max_list_h, item_height=math.max(44, math.floor(dp_fn(44))), scrollbar=true, list=self.list, fct=function(item) end, font={FontPackage:getFont("default")}}
			for i = 1, #self.base_uis do
				if self.base_uis[i].ui == old_list then
					self.base_uis[i] = {left=0, top=0, ui=self.c_list}
					break
				end
			end
			for i = 1, #uis do
				if uis[i].ui == old_list then
					uis[i] = {left=0, top=0, ui=self.c_list}
					break
				end
			end
		end
	end

	self:loadUI(uis)
	self:setupUI(false, true)
	self.key:addBind("LUA_CONSOLE", function()
		if config.settings.cheat then
			game:registerDialog(require("engine.DebugConsole").new())
		end
	end)
	self.key:addBind("SCREENSHOT", function() game:saveScreenshot() end)
	if util.isMobileUI() and not self.is_offline then
		self.key:addBind("EXIT", function() self:confirmExitGame(true) end)
	end
	KeyBind:load("chat")
	self.key:bindKeys() -- Make sure it updates
	if not self.is_offline then self.key:addBind("USERCHAT_TALK", function() profile.chat:talkBox(nil, true) end) end

	self:setFocus(self.c_list)
	self:syncMobileNewsLinkZone()
end

function _M:uiLogin(uis)
	if core.steam then return self:uiLoginSteam(uis) end

	local str = Textzone.new{auto_width=true, auto_height=true, text=_t"#GOLD#Online Profile"}
	local bt = Button.new{text=_t"Login", width=not util.isMobileUI() and 50 or nil, fct=function() self:login() end}
	local btr = Button.new{text=_t"Register", fct=function() self:register() end}
	self.c_login = Textbox.new{title=_t"Username: ", text="", chars=16, max_len=200, input_type="username", fct=function(text) self:login() end}
	self.c_pass = Textbox.new{title=_t"Password: ", size_title=self.c_login.title, text="", chars=16, max_len=200, hide=true, input_type="password", fct=function(text) self:login() end}

	uis[#uis+1] = {left=10, bottom=bt.h + self.c_login.h + self.c_pass.h + str.h, ui=Separator.new{dir="vertical", size=self.iw - 20}}
	uis[#uis+1] = {hcenter=0, bottom=bt.h + self.c_login.h + self.c_pass.h, ui=str}
	uis[#uis+1] = {left=0, bottom=bt.h + self.c_pass.h, ui=self.c_login}
	uis[#uis+1] = {left=0, bottom=bt.h, ui=self.c_pass}
	uis[#uis+1] = {left=0, bottom=0, ui=bt}
	uis[#uis+1] = {right=0, bottom=0, ui=btr}
end

function _M:uiLoginSteam(uis)
	local str = Textzone.new{auto_width=true, auto_height=true, text=_t"#GOLD#Online Profile"}
	local bt = Button.new{text=_t"Login with Steam", fct=function() self:loginSteam() end}

	uis[#uis+1] = {left=10, bottom=bt.h + str.h, ui=Separator.new{dir="vertical", size=self.iw - 20}}
	uis[#uis+1] = {hcenter=0, bottom=bt.h, ui=str}
	uis[#uis+1] = {hcenter=0, bottom=0, ui=bt}
end

function _M:uiStats(uis)
	self.logged_url = "https://te4.org/users/"..profile.auth.page
	local str1 = Textzone.new{auto_width=true, auto_height=true, text=_t"#GOLD#Online Profile#WHITE#"}
	local str2 = Textzone.new{auto_width=true, auto_height=true, text=("#LIGHT_BLUE##{underline}#%s#LAST##{normal}#"):tformat(self.logged_url), fct=function() util.browserOpenUrl(self.logged_url, {is_external=true}) end}

	local logoff = Textzone.new{text=_t"#LIGHT_BLUE##{underline}#Logout", auto_height=true, width=50, fct=function() self:logout() end}

	uis[#uis+1] = {left=10, bottom=logoff.h + str2.h + str1.h, ui=Separator.new{dir="vertical", size=self.iw - 20}}
	uis[#uis+1] = {hcenter=0, bottom=logoff.h + str2.h, ui=str1}
	uis[#uis+1] = {left=0, bottom=logoff.h, ui=str2}
	uis[#uis+1] = {right=0, bottom=0, ui=logoff}
end

function _M:login()
	if self.c_login.text:len() < 2 then
		Dialog:simplePopup(_t"Username", _t"Your username is too short")
		return
	end
	if self.c_pass.text:len() < 4 then
		Dialog:simplePopup(_t"Password", _t"Your password is too short")
		return
	end
	game:createProfile({create=false, login=self.c_login.text, pass=self.c_pass.text})
end

function _M:loginSteam()
	local d = self:simpleWaiter(_t"Login...", _t"Logging in your account, please wait...") core.display.forceRedraw()
	d:timeout(10, function() Dialog:simplePopup("Steam", _t"Steam client not found.")	end)
	core.steam.sessionTicket(function(ticket)
		if not ticket then
			Dialog:simplePopup("Steam", _t"Steam client not found.")
			d:done()
			return
		end
		profile:performloginSteam((ticket:toHex()))
		profile:waitFirstAuth()
		d:done()
		if not profile.auth and profile.auth_last_error then
			if profile.auth_last_error == "auth error" then
				game:newSteamAccount()
			end
		end
	end)
end

function _M:register()
	local dialogdef = {}
	dialogdef.fct = function(login) game:setPlayerLogin(login) end
	dialogdef.name = "creation"
	dialogdef.justlogin = false
	game:registerDialog(require('mod.dialogs.ProfileLogin').new(dialogdef, game.profile_help_text))
end

function _M:logout()
	profile:logOut()
	self:on_recover_focus()
end

function _M:switchBackground()
	game.stopped = not game.stopped
	game:saveSettings("boot_menu_background", ("boot_menu_background = %s\n"):format(tostring(game.stopped)))

	if game.stopped then
		core.game.setRealtime(0)
	else
		core.game.setRealtime(8)
	end
end

function _M:on_recover_focus()
	if util.isMobileUI() and type(game) == "table" and game._closing_mobile_input_bar then return end
	game:unregisterDialog(self)
	local d = new()
	game:registerDialog(d)
end
