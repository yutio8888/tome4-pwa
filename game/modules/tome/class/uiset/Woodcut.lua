-- Vermilion Woodcut B. Desktop web player panel for ToME 1.7.6 Minimalist.
-- GPL-3.0-or-later, following mod.class.uiset.Minimalist.
-- Install once on the stock class, even if the optional local add-on is also loaded.
return function(M)
	if not core.browser or core.browser.touch or M.woodcutPanel then return end

	local Map = require "engine.Map"
	local ActorResource = require "engine.interface.ActorResource"
	local UI = require "engine.ui.Base"
	local plates = setmetatable({ui=""}, {__index=UI})
	local prefix = "/data/gfx/open_art/"
	local left, top, w, h = 8, 8, 208, 74
	local resourceY, partyX = top+h, left+w
	local FontPackage = require "engine.FontPackage"
	local stockPlayer, resetPlaces = M.displayPlayer, M.resetPlaces
	local tooltip, orientStep = M.showResourceTooltip, M.resourceOrientStep
	local sheetTip = _t"Show character infos"
	local modeTip = _t"Toggle for movement mode.\nDefault: when trying to move onto a creature it will attack if hostile.\nPassive: when trying to move onto a creature it will not attack (use ctrl+direction, or right click to attack manually)"
	local levelTip = _t"Click to assign stats and talents!"
	local art = setmetatable({}, {__index=function(t, id)
		local tex = plates:getUITexture("woodcut_b/"..id..".png")
		rawset(t, id, tex)
		return tex
	end})

	local function printAt(t, x, y)
		UI:textureToScreen(t, left+x, top+y)
	end

	-- Retain the engine's entire resource renderer, including special class
	-- bars, highlighted variants, regen, hidden pools, shields and tooltips.
	-- Adapt a cached UI texture to its expected texture tuple.
	local function bar(id)
		local t = art[id]
		return {t.t, t.tw, t.th, t.tw/t.w, t.th/t.h, t.w, t.h}
	end
	local barKeys = {
		sshat="blank", bshat="back", shat="fill", fshat="plain",
		fshat_life="life", fshat_life_dark="life_low",
		fshat_shield="shield", fshat_shield_dark="shield_low",
		fshat_air="air", fshat_air_dark="air_low",
		fshat_fortress="fortress", fshat_fortress_dark="fortress_low",
		fshat_feedback="feedback", fshat_feedback_dark="feedback_low",
		ammo_shadow_default="ammo_blank", ammo_default="ammo_default",
		ammo_shadow_arrow="ammo_blank", ammo_arrow="ammo_arrow",
		ammo_shadow_shot="ammo_blank", ammo_shot="ammo_shot",
		["ammo_shadow_alchemist-gem"]="ammo_blank", ["ammo_alchemist-gem"]="ammo_gem",
	}
	local poolColors = {
		stamina={.82,.55,.23}, mana={.40,.59,.76}, equilibrium={.47,.65,.35},
		psi={.42,.63,.67}, vim={.73,.32,.46}, hate={.82,.36,.19},
		positive={.86,.61,.22}, negative={.55,.44,.70}, paradox={.34,.63,.58},
		soul={.68,.60,.47}, steam={.72,.49,.27}, insanity={.56,.66,.24},
	}
	local saved, currentSkin, shieldOnly = nil,false,false
	-- engine.class maintains a separate environment for unqualified fields
	-- such as shat. Write through its proxy, as custom resource draw functions
	-- use the same environment via Minimalist:initialize_resources().
	local resources = getfenv(M.displayResources)
	if resources._M ~= M then resources = getfenv(M.initialize_resources) end
	if resources._M ~= M then resources = getfenv(M.computePadding) end
	if resources._M ~= M or resources.shat ~= M.shat then return end
	M.woodcutPanel = true
	-- These three backing plates live in local texture tuples in Minimalist.
	-- Bind only a known, equal-size slot. No replacement of draw functions,
	-- no edits to the shared UI cache. Other layouts retain their own plates.
	local rims = {}
	local function rim(fn,slot,id)
		if UI.ui~="dark" or type(fn)~="function" or not debug or not debug.getupvalue then return end
		local i=1
		while true do
			local key,tuple = debug.getupvalue(fn,i)
			if not key then return end
			if key==slot and type(tuple)=="table" then
				local t = art[id]
				if tuple[6]==t.w and tuple[7]==t.h and tuple[2]==t.tw and tuple[3]==t.th then
					rims[#rims+1]={tuple,tuple[1],t.t}
				end
				return
			end
			i=i+1
		end
	end
	rim(M.displayHotkeys,"hk5","inkstrip")
	rim(M.displayToolbar,"tb_bg","sideframe")
	rim(M.displayMinimap,"mm_bg","chartframe")
	M.woodcutRims = rims
	local function skinBars(self, enable)
		-- Module textures are shared, class resources belong to one UI set.
		for _,r in ipairs(rims) do r[1][1]=enable and r[3] or r[2] end
		if enable and not saved then
			saved = {life_c=M.life_c, neg_life_c=M.neg_life_c, air_c=M.air_c, air_sha=M.air_sha,
			         feedback_c=M.feedback_c, feedback_sha=M.feedback_sha}
			for key,id in pairs(barKeys) do
				saved[key] = M[key]
				resources[key] = bar(id)
			end
			resources.life_c, resources.neg_life_c, resources.air_c = {.95,.23,.12}, {.55,.13,.12}, {.26,.50,.51}
			-- Air's shader carries a colour of its own. Keep the user's
			-- shader setting and the same colour in the unshaded renderer.
			local args = table.clone(M.air_sha.args)
			args.color, args.amp = resources.air_c, .3
			resources.air_sha = require("engine.Shader").new("resources",args)
			resources.feedback_c = {.88,.63,.17}
			args = table.clone(M.feedback_sha.args)
			args.color = resources.feedback_c
			resources.feedback_sha = require("engine.Shader").new("resources",args)
		elseif not enable and saved then
			for k,v in pairs(saved) do resources[k] = v end
			saved, shieldOnly = nil, false
		end
		if enable and not self.woodcutPools then
			local old = self.res_gfx
			local pools = {}
			for id,entry in pairs(old) do
				if poolColors[id] then
					pools[id] = setmetatable({
						front=bar(id), front_dark=bar(id.."_low"), color=poolColors[id],
					}, {__index=entry})
					if (id=="steam" or id=="insanity" or id=="psi") and entry.shader and entry.shader.args
						and entry.shader.args.name=="resources" and not entry.shader.args.display_resource_bar then
						local args = table.clone(entry.shader.args)
						args.color = poolColors[id]
						pools[id].shader = require("engine.Shader").new("resources",args)
					end
				else
					pools[id] = entry
				end
			end
			self.woodcutPools, self.res_gfx = old, pools
		elseif not enable and self.woodcutPools then
			self.res_gfx, self.woodcutPools = self.woodcutPools, nil
			self.res.insanity,self.res.feedback = nil,nil
		end
		currentSkin = enable
	end

	local function overprint(t,x,y)
		t[1]:toScreenFull(x,y+10+(art.fill.h-t[7])/2,t[6],t[7],t[2],t[3])
	end
	local function resetLifeZone()
		game.mouse:unregisterZone("res:life")
		game.mouse:unregisterZone("res:shield")
	end
	-- A shield needs its own line. Only the next step in the original loop
	-- advances by the taller front's height, even if air preceded life.
	function M:showResourceTooltip(x,y,ww,hh,id,desc,first)
		-- The generic talent loop removes "res:air" (air has no talent).
		-- Keep the dedicated breath gauge's hover target across frames.
		if self.woodcut and id == "res:air" then
			if not self.woodcutAir then resetLifeZone() end
			id,first = "woodcut:air",true
			self.woodcutAir = true
		elseif self.woodcutAir then
			first = false
		end
		if self.woodcut and id == "res:shield" and not shieldOnly then
			hh, self.woodcutShield = art.shield.h, true
			-- The old shield wash is composited *over* life. Re-ink the
			-- two already cached glyph runs above it without rasterizing.
			local r,life = self.places.resources,self.res.life
			local lx,ly = (x-r.x)/r.scale,(y-r.y)/r.scale
			overprint(life.cur,lx+64,ly)
			overprint(life.regen,lx+144,ly)
		end
		return tooltip(self,x,y,ww,hh,id,desc,first)
	end
	function M:resourceOrientStep(orient,bx,by,scale,x,y,ww,hh)
		if self.woodcutShield then
			hh, self.woodcutShield = art.shield.h, nil
		end
		return orientStep(self,orient,bx,by,scale,x,y,ww,hh)
	end

	-- Use the original resource definition and the actor's current effect
	-- strength. Cache a shorter label in this UI instance, never in a save,
	-- a talent definition or a shared resource definition.
	local function insanityLine(self,p,def)
		if not p or p._hide_resource_insanity or not p.insanityEffectForce or
		   def.hidden_resource or not p:knowTalent(def.talent) then return end
		local cur = self.res.insanity
		local value,maximum = p[def.getFunction](p),p[def.getMaxFunction](p)
		local minimum,rate = p[def.getMinFunction](p),p[def.regen_prop]
		local locale = config.settings.locale or "en_US"
		local strength = p:insanityEffectForce()
		if cur and cur.vc==value and cur.vm==maximum and cur.vn==minimum and cur.vr==rate
			and cur.strength==strength and cur.locale==locale then return end
		local text
		if locale:sub(1,2)=="zh" then
			text = ("%d%%   混沌度 %d%%"):format(value,strength)
		elseif locale:sub(1,2)=="en" or not def.status_text then
			text = ("%d%%   Chaos %d%%"):format(value,strength)
		else
			text = util.getval(def.status_text,p):format()
		end
		local font = M.sfont_sha
		if font:size(text)>138 or font:lineSkip()>23 then
			local file,size = FontPackage:getFont("resources_small")
			local target = math.max(9,math.floor(size*math.min(138/font:size(text),21/font:lineSkip())))
			if self.woodcut.condensedSize~=target then
				self.woodcut.condensedSize = target
				self.woodcut.condensed = core.display.newFont(file,target,true)
			end
			font = self.woodcut.condensed
		end
		local run = UI:drawFontLine(font,text)
		self.res.insanity = {hidable=def.name,vc=value,vn=minimum,vm=maximum,vr=rate,
			strength=strength,locale=locale,cur={run.t,run.tw,run.th,run.tw/run.w,run.th/run.h,run.w,run.h}}
	end
	local function emptyFeedback(self,p)
		-- The stock gauge negates the decay rate, including 0. Leave its
		-- second column blank at rest, without changing the actual decay.
		local current = self.res.feedback
		if current and current.vc==0 and current.vm==p.psionic_feedback_max and current.vr==0 then return end
		if p:getFeedback()~=0 or p:getFeedbackDecay()~=0 or not p:knowTalent(p.T_FEEDBACK_POOL) then return end
		local max = p:getMaxFeedback()
		local t = UI:drawFontLine(M.font_sha,("0/%d"):format(max))
		self.res.feedback = {hidable=_t"Feedback",vc=0,vm=max,vr=0,
			cur={t.t,t.tw,t.th,t.tw/t.w,t.th/t.h,t.w,t.h},regen=bar("blank")}
	end
	local drawResources = M.displayResources
	function M:displayResources(...)
		if self.woodcut and game.level and game.player then
			local p = game.player
			local def = self.res_gfx.insanity and ActorResource.resources_def.insanity
			if def then insanityLine(self,p,def) end
			if p.psionic_feedback_max and p.psionic_feedback==0 and not p._hide_resource_feedback then
				emptyFeedback(self,p)
			end
		end
		if not self.woodcut or self.locked then return drawResources(self,...) end
		-- In layout mode suppress the stock handle over the digits. The
		-- original callbacks read the live lock state when the pointer moves.
		self.locked = true
		local ok,err = pcall(drawResources,self,...)
		self.locked = false
		if not ok then error(err,0) end
		if game.level and game.player then
			local handle = self.mhandle_pos.resources
			UI:textureToScreen(art.move,handle.x,handle.y)
		end
	end

	local function dock(self,enable,oldY,oldX)
		local a,r,q = self.places.player,self.places.resources,self.places.party
		if a.x ~= 0 or a.y ~= 0 then return end
		if r.x == 0 and r.scale == 1 and r.y == oldY then
			r.y = enable and math.ceil(resourceY*a.scale) or 111
		end
		if q.y == 0 and q.scale == 1 and q.x == oldX then
			q.x = enable and math.ceil(partyX*a.scale) or self.woodcutParty
		end
	end
	local function position(self, enable)
		local handle,grip = self.mhandle_pos.player,self.mhandle_pos.resources
		if not self.woodcutHandle then
			self.woodcutHandle = {x=handle.x,y=handle.y,rx=grip.x,ry=grip.y}
		end
		handle.x = enable and left+172 or self.woodcutHandle.x
		handle.y = enable and top+35 or self.woodcutHandle.y
		grip.x = enable and 13 or self.woodcutHandle.rx
		grip.y = enable and 5 or self.woodcutHandle.ry
		local scale = self.places.player.scale
		if enable then
			dock(self,true,111,self.woodcutParty)
		else
			dock(self,false,math.ceil(resourceY*scale),math.ceil(partyX*scale))
		end
	end
	function M:resetPlaces()
		resetPlaces(self)
		self.woodcutParty = self.places.party.x
		if self.woodcut then position(self, true) end
	end
	-- Store the original anchors for untouched defaults. A save opened
	-- without this skin must not slide the life bar under the original panel.
	M:bindHook("UISet:Minimalist:saveSettings", function(self, data)
		if not self.woodcut then return end
		local r,q,scale = self.places.resources,self.places.party,self.places.player.scale
		if r.x == 0 and r.y == math.ceil(resourceY*scale) and r.scale == 1 then
			data.lines[#data.lines+1] = "tome.uiset_minimalist.places.resources.y = 111"
		end
		if q.x == math.ceil(partyX*scale) and q.y == 0 and q.scale == 1 then
			data.lines[#data.lines+1] = "tome.uiset_minimalist.places.party.x = "..self.woodcutParty
		end
	end)

	local function points(p)
		return (p.unused_stats or 0) > 0 or (p.unused_talents or 0) > 0 or
		       (p.unused_generics or 0) > 0 or (p.unused_talents_types or 0) > 0
	end
	local function input(self, button, mx, my, dx, dy, x, y, event)
		local p, panel = game.player,self.woodcut
		if not panel or not p then return end
		if event == "out" then
			self.mhandle.player, panel.hover = nil,nil
			return
		end
		self.mhandle.player = true
		local action, hint
		if x >= 171 and x < 201 and y >= 34 and y < 64 then
			if not self.locked then
				return self:uiMoveResize("player",button,mx,my,dx,dy,x+left,y+top,event)
			elseif points(p) then
				action,hint = "LEVELUP",levelTip
			end
		elseif x >= 42 and x < 72 and y >= 42 and y < 72 then
			action,hint = "TOGGLE_BUMP_ATTACK",modeTip
		elseif x < 32 and y < 32 and p:attr("encumbered") then
			action,hint = "SHOW_INVENTORY",self.TOOLTIP_ENCUMBERED
		elseif x < 72 or y < 29 then
			action,hint = "SHOW_CHARACTER_SHEET",sheetTip
			if panel.shortened then hint = p.name.."\n"..hint end
		elseif y < 50 then
			hint = ("Gold: #00ff00#%0.2f"):tformat(p.money or 0).."#LAST#\n"..self.TOOLTIP_GOLD
		else
			hint = ("Level / Exp: #00ff00#%s / %2d%%"):tformat(p.level,panel.percent).."#LAST#\n"..self.TOOLTIP_LEVEL
		end
		panel.hover = action
		if hint then
			game.tooltip_x, game.tooltip_y = 1,1
			game:tooltipDisplayAtMap(game.w, game.h, hint)
		end
		if action and event=="button" and button=="left" then game.key:triggerVirtual(action) end
	end

	local function portrait(panel,p)
		-- Possession and other form changes supply a replacement Entity.
		-- Keep the original character sheet and controls while showing its body.
		if type(p.replace_display)=="table" and type(p.replace_display.toScreen)=="function" then
			p = p.replace_display
		end
		local d = p.descriptor or false
		local sex, race = d and d.sex, d and d.subrace
		if panel.actor ~= p or panel.sex ~= sex or panel.race ~= race or panel.image ~= p.image or
			panel.custom ~= p.has_custom_tile or panel.moddable ~= p.moddable_tile or panel.tiles ~= Map.tiles then
			panel.actor,panel.sex,panel.race,panel.image = p,sex,race,p.image
			panel.custom,panel.moddable,panel.tiles = p.has_custom_tile,p.moddable_tile,Map.tiles
			local file = Map.tiles.actorImage and Map.tiles.actorImage(p,true)
			-- A borrowed body may only carry the base player image. Resolve
			-- its own portrait without inheriting the possessor's descriptor.
			if not file and not p.has_custom_tile and not p.moddable_tile and type(p.image)=="string" then
				local stem = p.image:match("^player/([a-z0-9_]+%.png)$")
				if stem and fs.exists(prefix.."portrait/"..stem) then file = "portrait/"..stem end
			end
			panel.face = file and plates:getUITexture("open_art/"..file)
		end
		local t = panel.face
		if t then
			t.t:toScreenPrecise(left+7,top+7,60,60,0,t.w/t.tw,0,t.h/t.th)
		else
			-- Controlled NPCs and custom tiles can lack an ancestry portrait.
			p:toScreen(nil,left+12,top+15,46,46)
		end
	end

	-- Rasterize enlarged labels once per size band. Limit the cache while
	-- dragging the scale handle, and keep using the player's selected font.
	local fonts = {[1]={M.font_sha,M.sfont_sha}}
	local function enlarged(key,density)
		local f,size = FontPackage:getFont(key)
		return core.display.newFont(f,math.ceil(size*density),true)
	end
	local function textScale(panel)
		local density = math.max(1,math.min(2,math.floor(panel.scale*4+.5)/4))
		if not fonts[density] then
			fonts[density] = {enlarged("resources_normal",density),enlarged("resources_small",density)}
		end
		if panel.density ~= density then
			panel.density = density
			panel.vlevel,panel.coins,panel.percent = nil,nil,nil
		end
		return density,fonts[density][1],fonts[density][2]
	end
	-- Crop names on UTF-8 boundaries, preserve full numbers and keep the
	-- ordinary font size at 1x. All text is cached until its value changes.
	local function label(font,density,s,width,r,g,b)
		local t = UI:drawFontLine(font,s,nil,r,g,b)
		local ratio = math.min(1/density,width/t.w,23/t.h)
		t.sw, t.sh = math.floor(t.w*ratio+.5), math.floor(t.h*ratio+.5)
		return t
	end
	local function line(t,x,mid,right)
		x = left+x-(right and t.sw or 0)
		local y = top+mid-math.floor(t.sh/2)
		if t.sw==t.w and t.sh==t.h then
			UI:textureToScreen(t,x,y)
		else
			t.t:toScreenPrecise(x,y,t.sw,t.sh,0,t.w/t.tw,0,t.h/t.th)
		end
	end
	local function nameplate(panel,p,wide)
		local density,normal,small = textScale(panel)
		if panel.vlevel ~= p.level or panel.vname ~= p.name then
			panel.vlevel,panel.vname = p.level,p.name
			panel.level = label(small,density,("Lvl %d"):tformat(p.level),56,237,202,146)
			local s = (p.name or "?"):gsub("[%c]"," ")
			if s == "" then s = "?" end
			local width = 199-76-panel.level.sw-8
			panel.shortened = normal:size(s) > width*density
			if panel.shortened then
				local fit = ""
				for c in s:gmatch("[\1-\127\194-\244][\128-\191]*") do
					if normal:size(fit..c.."…") > width*density then break end
					fit = fit..c
				end
				s = fit.."…"
			end
			panel.name = label(normal,density,s,width,255,239,206)
		end
		local money = math.floor(p.money or 0)
		if panel.coins ~= money or panel.wide ~= wide then
			panel.coins, panel.wide = money, wide
			panel.gold = label(normal,density,tostring(money),wide and 101 or 69,247,207,135)
		end
		local capped = (p.max_level and p.level>=p.max_level) or (p.actors_max_level and p.level>=p.actors_max_level)
		local target = not capped and p:getExpChart(p.level+1)
		local ratio = target and target>0 and math.min(1,math.max(0,(p.exp or 0)/target)) or 1
		local percent = math.floor(ratio*100)
		if panel.percent ~= percent then
			panel.percent = percent
			panel.exp = label(small,density,percent.."%",35,241,217,179)
		end
		line(panel.name,76,16)
		line(panel.level,199,16,true)
		line(panel.gold,97,40)
		line(panel.exp,wide and 199 or 166,59,true)
		if ratio>0 then
			local t = wide and art.xp_wide or art.xp
			t.t:toScreenPrecise(left+77,top+56,t.w*ratio,t.h,0,ratio*t.w/t.tw,0,t.h/t.th)
		end
	end

	local function enabled()
		return Map.tiles and Map.tiles.prefix == prefix and not profile:canMTXN() or false
	end

	-- A dark wash hugs the visible text instead of covering the log's whole
	-- reserved rectangle. The original display owns layout, hover, scroll,
	-- font and fade. No additional glyphs or textures are generated.
	local drawLog = M.displayGameLog
	function M:displayGameLog(scale,bx,by)
		local log = self.logdisplay
		if self.locked and log and log.dlist and enabled() and not log.bg_texture then
			if log.changed then log:display() end
			local now = core.game.getTime()
			local span = log.fading and log.fading*1000
			for i,line in ipairs(log.dlist) do
				local alpha = 1
				if span and span>0 and type(line.date)=="number" and line.date>=0 then
					alpha = math.min(1,2-(now-line.date)/span)
				end
				local width = line.item and (line.item.realw or line.item.w)
				if alpha>.02 and width and width>0 then
					core.display.drawQuad(0,log.h-i*log.fh,math.min(log.w,width+5),log.fh,22,23,19,math.floor(alpha*174))
				end
			end
		end
		return drawLog(self,scale,bx,by)
	end

	-- The native minimap starts at y=30. Fit a single, high-contrast title
	-- entirely above it, without adding a mouse zone over the map.
	local function zoneTitle(self,scale,bx)
		local name = game.old_zone_name
		local density = math.max(1,math.min(2,math.floor(scale*4+.5)/4))
		local leftEdge = math.max(-108,math.ceil((6-bx)/scale))
		local rightEdge = math.min(230,math.floor((game.w-6-bx)/scale))
		local room = rightEdge-leftEdge-32
		if not name or name=="" then return end
		if room<56 then
			-- A user can drag most of the map off-screen. Keep the title
			-- on the visible side without rescaling or moving the map.
			leftEdge = math.ceil((6-bx)/scale)
			rightEdge = math.floor((game.w-6-bx)/scale)
			room = math.min(224,rightEdge-leftEdge-32)
			if room<56 then return end
		end
		local z = self.woodcutMap
		if not z or z.source~=game.zone_name_s or z.density~=density or z.room~=room or z.name~=name then
			local file,size = FontPackage:getFont("zone")
			local font = core.display.newFont(file,math.ceil(math.min(17,math.max(15,size))*density),true)
			local text = name:gsub("[%c]"," ")
			-- Keep the depth suffix together, including reverse floors.
			local limit = room*density
			if font:size(text)>limit then
				local suffix = text:match(" %(%d+%)$") or ""
				local chars = ""
				for c in text:gmatch("[\1-\127\194-\244][\128-\191]*") do
					if font:size(chars..c.."…"..suffix)>limit then break end
					chars = chars..c
				end
				text = chars.."…"..suffix
			end
			local run = label(font,density,text,room,255,244,214)
			z = {source=game.zone_name_s,name=name,text=text,run=run,room=room,density=density}
			self.woodcutMap = z
		end
		local t = z.run
		local width = t.sw+32
		local x = math.max(leftEdge,math.min(rightEdge-width,125-math.floor(width/2)))
		local mid = art.zone_middle
		UI:textureToScreen(art.zone_left,x,2)
		mid.t:toScreenPrecise(x+14,2,width-28,25,0,mid.w/mid.tw,0,mid.h/mid.th)
		UI:textureToScreen(art.zone_right,x+width-14,2)
		t.t:toScreenPrecise(x+16,14-math.floor(t.sh/2),t.sw,t.sh,0,t.w/t.tw,0,t.h/t.th)
	end
	local stockMinimap = M.displayMinimap
	function M:displayMinimap(scale,bx,by)
		if self.no_minimap or not game.zone_name_s or not enabled() or not game.old_zone_name then
			self.woodcutMap = nil
			return stockMinimap(self,scale,bx,by)
		end
		-- Omit just the gold texture during this draw. Leave the stored
		-- geometry, padding, camera controls and other UI sets untouched.
		local original = game.zone_name_s
		game.zone_name_s = nil
		local ok,err = pcall(stockMinimap,self,scale,bx,by)
		game.zone_name_s = original
		if not ok then error(err,0) end
		zoneTitle(self,scale,bx)
	end

	local refreshText = M.refreshBrowserText
	function M:refreshBrowserText(...)
		local t = self.woodcut
		if t then t.vlevel,t.coins,t.percent = nil,nil,nil end
		return refreshText(self,...)
	end
	function M:displayPlayer(scale,bx,by)
		local active = enabled()
		if self.woodcutAir and (not active or not game.player or game.player.air >= game.player.max_air) then
			game.mouse:unregisterZone("woodcut:air")
			resetLifeZone()
			self.woodcutAir = nil
		end
		if currentSkin ~= active or active ~= (self.woodcut ~= nil) then
			skinBars(self,active)
			if active or self.woodcut then position(self,active) end
			game.mouse:unregisterZone("pframe")
			if active then
				self.woodcut = {input=function(...) return input(self,...) end, scale=scale}
			else
				self.woodcut = nil
			end
		end
		if not active then return stockPlayer(self,scale,bx,by) end
		local p, panel = game.player,self.woodcut
		if not p then return end
		if shieldOnly ~= (not not p.hide_lifebar) then
			shieldOnly = not not p.hide_lifebar
			local key = shieldOnly and "shield_only" or "shield"
			resources.fshat_shield, resources.fshat_shield_dark = bar(key),bar(key.."_low")
		end
		if panel.scale ~= scale then
			dock(self,true,math.ceil(resourceY*panel.scale),math.ceil(partyX*panel.scale))
			panel.scale = scale
		end
		local advance = points(p)
		local wide = self.locked and not advance
		printAt(wide and art.card_wide or art.card,0,0)
		portrait(panel,p)
		nameplate(panel,p,wide)
		local passive = (not config.settings.tome.actor_based_movement_mode and game or p).bump_attack_disabled
		local mode = passive and "passive" or "attack"
		if panel.hover=="TOGGLE_BUMP_ATTACK" then mode=mode.."_focus" end
		printAt(art[mode],43,43)
		if p:attr("encumbered") then printAt(art.burden,3,3) end
		if not self.locked then
			printAt(art.move,172,35)
		elseif advance then
			printAt(panel.hover=="LEVELUP" and art.advance_focus or art.advance,172,35)
		end
		local x,y = bx+left*scale,by+top*scale
		if not game.mouse:updateZone("pframe",x,y,w,h,panel.input,scale) then
			game.mouse:registerZone(x,y,w,h,panel.input,nil,"pframe",true,scale)
		end
		self:computePadding("player",x,y,x+w*scale,y+h*scale)
	end
end
