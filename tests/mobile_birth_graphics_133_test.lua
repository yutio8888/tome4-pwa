-- Use the shared headless display, real UI classes and the production input path.
local reset, resize = assert(loadfile("tests/mobile_dialogs_qol_86_test.lua"))("popup_fixture")
core.display.getBreakTextAllCharacter = function() return false end
function string:split()
	local words = {}
	for token in self:gmatch("%S+%s*") do words[#words+1] = token end
	return words
end

-- The fixture has no game map, save system, talent registry or tile renderer.
package.loaded["engine.Map"] = {zdepth=4}
package.loaded["engine.Tiles"] = {}
for _, name in ipairs{"engine.NameGenerator", "engine.NameGenerator2", "engine.Savefile", "engine.Module",
	"engine.CharacterVaultSave", "mod.class.Object", "mod.dialogs.OptionTree", "engine.Shader"} do
	package.loaded[name] = {}
end
package.loaded["engine.Birther"] = {birth_descriptor_def={subclass={}}}
_G.__uids = {}
local Entity = require "engine.Entity"
local Birther = require "mod.dialogs.Birther"
local Graphic = require "mod.dialogs.GraphicMode"
local Dialog = require "engine.ui.Dialog"
local Touch = require "engine.TouchManager"
local function open(d)
	assert(d:isClassName(Dialog._NAME))
	if util.isMobileUI() then
		Touch:cancelAll("dialog_change")
		local iw, ih, w, h = d.iw, d.ih, d.w, d.h
		d:reclampToSafeArea()
		assert(d.w == w and d.h == h and d.iw == iw and d.ih == ih, d.title .. " changed on registration")
		assert(d:canMobileTapOutsideClose())
		local safe = util.getHudSafeArea()
		assert(d.display_x >= safe.x and d.display_y >= safe.y)
		assert(d.display_x + w <= safe.x + safe.w and d.display_y + h <= safe.y + safe.h)
		for i, u in ipairs(d.uis) do
			local x, y = u.x - d.ix, u.y - d.iy
			local r, b = x + u.ui.w, y + u.ui.h
			assert(x >= 0 and y >= 0 and r <= iw and b <= ih and x < r and y < b,
				("%s #%d (%d,%d)-(%d,%d) outside %dx%d"):format(d.title,i,x,y,r,b,iw,ih))
			for j = 1, i-1 do
				local v = d.uis[j]
				assert(u.x >= v.x + v.ui.w or v.x >= u.x + u.ui.w or
					u.y >= v.y + v.ui.h or v.y >= u.y + u.ui.h,
					("%s overlap #%d and #%d"):format(d.title,i,j))
			end
		end
	end
	if not game:hasDialog(d) then game:registerDialog(d) end
	d:toScreen(d.display_x, d.display_y, 1)
	if util.isMobileUI() then assert(d.mouse:getZone("dialog_body").touch_resolver) end
	return d
end

local function widget(d, i) return d.uis[i].ui end
local function top() return open(game.dialogs[#game.dialogs]) end
local now, taps = 1000, 0
local function tap(d, w, x, y, drag, blank, hold)
	local u = assert(d.ui_by_ui[w])
	x, y = u.x + math.floor(x or w.w/2), u.y + math.floor(y or w.h/2)
	local hit = d:findTouchTarget(x,y)
	if blank then assert(not hit.widget) else assert(hit.widget == w, d.__CLASSNAME.." intercepted "..w.__CLASSNAME) end
	x, y = x + d.display_x, y + d.display_y
	Touch:onMouseHandlerChanged(d.mouse)
	Touch:onTouch(d.mouse, 1, x, y, 0, 0, 1, false, false, 1, now)
	if drag then
		y = y + drag
		Touch:onTouchMotion(d.mouse, 1, x, y, 0, drag, 1, 1, now + 30)
	end
	if hold then
		now = now + Touch:getLongPressMs() + 1
		Touch:update(now)
		local _,finger=next(Touch.fingers)
		assert(finger and finger.state=="CONSUMED")
	end
	Touch:onTouch(d.mouse, 1, x, y, 0, 0, 0, true, false, 1, now + 60)
	now, taps = now + 500, taps + 1
end

local long = string.rep("Decorative tiles / ", 12) .. string.rep(string.char(231,147,166), 40)
local function shrink(d)
	resize(800,480)
	d:reclampToSafeArea()
	open(d)
end

local function birth(mobile)
	local owner = {setDescriptor=function(self,k,v) self[k]=v end, randomName=function() end,
		atEnd=function(self,result) self.result=result end}
	Birther.tutorial(owner)
	local d = top()
	if mobile then tap(d, widget(d,2)) else d.key:triggerVirtual("EXIT") end
	assert(not owner.result and not game:hasDialog(d))
	Birther.tutorial(owner)
	d = top()
	if mobile then
		assert(widget(d,1).h>=util.dp(40) and widget(d,2).h>=util.dp(40))
		local w,h=game.w,game.h
		shrink(d)
		tap(d,widget(d,1))
		resize(w,h)
	else
		widget(d,1).key:triggerVirtual("ACCEPT")
	end
	assert(owner.result == "created" and owner.subrace == "Tutorial Basic" and not game:hasDialog(d))

	local nodes, preview, calls, exits = {}, {}, 0, 0
	for i=1,40 do nodes[i]={name=i==40 and long or "Hair "..i,kind="hairs",file="hair"..i} end
	local features={{kind="facial_features",name="A",file="a"},{kind="facial_features",name="B",file="b"}}
	owner.cosmetic_options = {{name="Face",nodes=features},{name="Hair",nodes=nodes}}
	owner.cosmetic_options_flat = table.clone(nodes)
	for _,item in ipairs(features) do table.insert(owner.cosmetic_options_flat,item) end
	owner.cosmetic_options_config = Birther.cosmetic_options_config
	owner.isDonator = function() return true end
	owner.to_reset_cosmetic, owner.selected_cosmetic_options, owner.descriptors_by_type = {}, {}, {}
	owner.applyCosmeticActor, owner.setTile = Birther.applyCosmeticActor, Birther.setTile
	owner.resetAttachementSpots, owner.fakeEquip = Birther.resetAttachementSpots, function() end
	owner.tiles = {use_images=true, get=function(_,char,r,g,b,br,bg,bb,image)
		return {},1,1,64,image=="tall.png" and 128 or 64
	end}
	owner.actor = setmetatable({__particles={},updateModdableTile=function() end},{__index=Entity})
	owner:setTile("tall.png",64,128,true)
	local forced=owner.actor.add_mos
	assert(forced[1].display_y==-1 and forced[1].display_h==2)
	owner:setTile("normal.png",64,64,true)
	setmetatable(preview,{__index=Entity})
	preview.__particles = {}
	function preview:updateModdableTile()
		calls=calls+1
		self.image, self.auto_tall = "normal.png",nil
		if self.moddable_tile_hair=="hair40" then
			self.add_mos={{image="tall.png",auto_tall=true,display_x=-1,display_w=3}}
		elseif self.moddable_tile_hair=="hair39" then
			self.image, self.add_mos, self.auto_tall = "tall.png",nil,true
		else
			self.add_mos = self.moddable_tile_facial_features and forced or nil
		end
	end
	-- Keep Entity:toScreen and makeMapObject real. Capture the native chain
	-- and check the mapObjectsToScreen transform for every layer.
	local function noop() end
	core.shader={active=function() return false end}
	core.map={newObject=function(uid,n,seen,remember,unknown,x,y,w,h)
		return {x=x,y=y,w=w,h=h,tint=noop,texture=noop,displayCallback=noop,invalidate=noop,
			isValid=function() return true end,chain=function(self,next) self.next=next end}
	end}
	function core.map.mapObjectsToScreen(x,y,w,h,a,cb,shader,mo)
		preview.width=w
		if not mobile then return end
		local dialog = game.dialogs[#game.dialogs]
		local pane = dialog.uis[3]
		x, y = x + math.floor(dialog.w/2), y + math.floor(dialog.h/2)
		local size=pane.y-dialog.iy-8
		if not mo.next and not preview.auto_tall then assert(w==size) end
		if mo.next or preview.auto_tall then
			local tall=mo.next or mo
			assert(tall.y==-1 and tall.h==2 and w==math.floor(size/2))
		end
		while mo do
			local dx,dy=x+mo.x*w,y+mo.y*h
			assert(dx>=pane.x and dx+w*mo.w<=pane.x+pane.ui.w)
			assert(dy>=dialog.iy and dy+h*mo.h<=dialog.iy+size)
			mo=mo.next
		end
	end
	Birther.customizeOptions(owner, preview, function(a) assert(a==preview) exits=exits+1 end)
	d = top()
	local tree = widget(d,1)
	assert(calls==1 and preview.width)
	if mobile then
		local function row(i,hold)
			tap(d,tree,30,(i-0.5)*tree.fh,nil,nil,hold)
		end
		local function draw() d:toScreen(d.display_x,d.display_y,1) end
		tap(d,tree,20,2*tree.fh+3,nil,true)
		assert(tree.max==2)
		row(1)
		row(2,true)
		assert(calls==1 and not preview.moddable_tile_facial_features)
		row(2)
		draw()
		row(3)
		assert(table.concat(preview.moddable_tile_facial_features)=="ab")
		row(2)
		assert(table.concat(preview.moddable_tile_facial_features)=="b")
		row(3)
		assert(not preview.moddable_tile_facial_features)
		row(1)
		row(2)
		assert(tree.max==42)
		local before=calls
		tap(d,tree,20,tree.max_display*tree.fh-10,-tree.fh*2)
		assert(tree.scroll>1 and calls==before)
		tree:touchScroll(-10000)
		assert(tree.scroll+tree.max_display-1==42)
		row(tree.max_display-1)
		draw()
		assert(preview.moddable_tile_hair=="hair39")
		row(tree.max_display)
		draw()
		assert(not nodes[39].selected and nodes[40].selected and widget(d,3).text==long)
		assert(preview.moddable_tile_hair=="hair40")
		row(tree.max_display)
		assert(not preview.moddable_tile_hair)
		row(tree.max_display)
		before=calls
		shrink(d)
		assert(tree.list[tree.sel]==nodes[40] and tree.scroll+tree.max_display-1==42)
		assert(owner.selected_cosmetic_options.hairs==nodes[40] and calls==before)
		local u=d.ui_by_ui[tree]
		local x,y=d.display_x+u.x+30,d.display_y+u.y+(tree.max_display-0.5)*tree.fh
		d.mouse:receiveMouse("right",x,y,false)
		d.mouse:receiveMouse("right",x,y,true)
		assert(tree.max==2 and tree.scroll==1 and widget(d,3).text=="Hair")
		assert(not owner.actor.moddable_tile_hair)
		tap(d,widget(d,2))
		assert(owner.actor.moddable_tile_hair=="hair40")
	else
		assert(tree.w==450 and tree.h==400)
		d.key:triggerVirtual("EXIT")
	end
	assert(exits==1 and not game:hasDialog(d))
end

local function graphics(mobile)
	local gfx, applied = {tiles="ascii",size="64x64"}, 0
	config.settings.tome = {gfx=gfx}
	game.__mod_info = {short_name="tome"}
	function game:setupDisplayMode(force) assert(force) applied=applied+1 end
	local d = open(Graphic.new())
	local list = d.c_list
	if not mobile then
		assert(list.nb_items==7 and #d.uis==1)
		list.key:triggerVirtual("ACCEPT")
		assert(d.cur_sel=="tiles")
		d:doCustomTiles()
		local form = top()
		widget(form,6).key:triggerVirtual("ACCEPT")
		d.key:triggerVirtual("EXIT")
		assert(applied==0)
		return
	end
	local function choose(i)
		list:touchScroll(10000)
		if i>list.max_display then list:touchScroll(-10000) end
		local menu = d.cur_sel
		tap(d,list,20,(i-list.scroll+0.5)*list.fh)
		assert(d.cur_sel==menu)
		assert(list.sel==i and widget(d,4).text:gsub("\n","")==list.list[i].name)
		tap(d,widget(d,2))
	end
	assert(widget(d,4).text:gsub("\n",""):find(long,1,true))
	tap(d,list,list.w-2,10,nil,not not list.scrollbar)
	if list.h>2*list.fh then tap(d,list,10,2*list.fh+1,nil,true) end
	choose(2)
	assert(d.cur_sel=="size")
	tap(d,widget(d,3))
	assert(d.cur_sel=="main")
	choose(1)
	choose(#list.list)
	local form=top()
	tap(form,widget(form,4))
	tap(form,widget(form,6))
	assert(not d.changed and d.cur_sel=="tiles" and gfx.tiles=="ascii")
	choose(#list.list)
	form=top()
	local help,dir,mod,adv=widget(form,1),widget(form,2),widget(form,3),widget(form,4)
	tap(form,dir)
	local bar = assert(require("engine.ui.MobileInputBar").getActive())
	assert(bar.source==dir)
	bar.c_input:setText("test-folder")
	assert(bar:commit())
	assert(game:hasDialog(form) and not d.changed)
	tap(form,mod)
	tap(form,adv)
	shrink(form)
	assert(dir.text=="test-folder" and mod.checked and adv.checked)
	if adv.title:find(long,1,true) then
		assert(help.text:find(adv.title,1,true) and help.scrollbar.max>0)
	end
	help:touchScroll(-100000)
	assert(help.scrollbar.pos==help.scrollbar.max and help.h>=help.font_h)
	tap(form,widget(form,5))
	assert(gfx.tiles=="customtiles" and gfx.tiles_custom_dir==dir.text and gfx.tiles_custom_moddable and gfx.tiles_custom_adv)
	assert(d.cur_sel=="main" and applied==0)
	shrink(d)
	choose(2)
	choose(4)
	assert(gfx.size=="16x16" and applied==0)
	tap(d,widget(d,3))
	assert(applied==1 and not game:hasDialog(d))

	-- Non-ToME hosts persist the settings on EXIT, including from a submenu.
	local saved
	game.__mod_info.short_name="boot"
	function game:saveSettings(k,v) assert(k=="tome.gfx" and not saved) saved=v end
	d=open(Graphic.new())
	list=d.c_list
	list.key:triggerVirtual("ACCEPT")
	d:doCustomTiles()
	top().key:triggerVirtual("EXIT")
	assert(not d.changed and not saved and game:hasDialog(d))
	list.key:triggerVirtual("ACCEPT")
	assert(d.changed and not saved and gfx.tiles=="shockbolt")
	list.key:triggerVirtual("ACCEPT")
	d.key:triggerVirtual("EXIT")
	assert(saved:find('tiles="shockbolt"',1,true) and applied==1)
end

local translate = _t
local function run(screen, mode, font)
	local w,h,scale=unpack(screen)
	local mobile=scale~=1
	for _,test in ipairs{birth,graphics} do
		reset(w,h,scale,mobile,"en_US",font)
		config.settings.mobile_edge_mode=mode
		_t = function(s, ...)
			if mobile and font==150 and (s:find("^Use advanced tiles") or s:find("^You can configure")) then
				return s .. " " .. long
			end
			return translate(s,...)
		end
		Graphic.tiles_packs.ascii.name=mobile and long or "ASCII"
		test(mobile)
		assert(#game.dialogs==0)
	end
end

core.display.getSafeArea=function()
	local w,h=core.display.size()
	return 56,12,w-74,h-36,56,12,18,24,48,6,w-60,h-12
end
for _,screen in ipairs{{800,480,1.5},{960,540,2},{1280,720,2.5},{2400,1080,2.625}} do
	run(screen,"cutout",150)
	run(screen,"safe",100)
end
run({1920,1080,1},"desktop",100)
print("PASS birth and graphics",taps)
