-- Production loader, Dialog layout and touch dispatch with a local overload fixture.
local reset, resize = assert(loadfile("tests/mobile_dialogs_qol_86_test.lua"))("popup_fixture")
local Dialog = require "engine.ui.Dialog"
local Button = require "engine.ui.Button"
local Checkbox = require "engine.ui.Checkbox"
local Numberbox = require "engine.ui.Numberbox"
local Textzone = require "engine.ui.Textzone"
local Pane = require "engine.ui.TextzoneList"
local List = require "engine.ui.ListColumns"
local Touch = require "engine.TouchManager"
core.display.FBOActive = function() return false end
core.display.getBreakTextAllCharacter = function() return false end
local name = "mod.dialogs.PointPlanDialog"
local function init(self, actor, existing)
	self.actor = actor
	Dialog.init(self, "Talent Point Planner", 800, math.floor(game.h*.8))
	local ui = {}
	local function place(widget, props)
		props.ui = widget
		ui[#ui+1] = props
		return widget
	end
	local function pane(h) return Pane.new{width=self.iw,height=h} end
	self.c_tut = place(Textzone.new{width=self.iw,auto_height=true,text=string.rep("Help ",140)}, {left=0,top=0})
	self.c_subtitle = place(pane(self.font_h), {top=self.c_tut,left=0})
	local sub = self.c_subtitle
	sub:createItem("known","Known")
	sub:createItem("all","All")
	sub:switchItem(existing and "all" or "known")
	self:generateSourcesList(existing)
	self.c_show_all = Checkbox.new{title="Show all sources", fct=function() end,on_change=function()
		sub:switchItem(self.c_show_all.checked and "all" or "known")
		self:generateSourcesList(self.c_show_all.checked)
	end}
	self.c_clone_lev = Numberbox.new{chars=4,title="Planner clone level:",number=70,min=1,max=999,fct=function() end}
	self.c_vault_desc = pane(self.font_h*2)
	local prev = 0
	local function button(key,text)
		local b = Button.new{text=text,height=43,fct=function() self.action=key end}
		self[key] = place(b,{left=prev,bottom=0,hidden=key=="c_load_vault"})
		prev = b
		return b
	end
	if existing then
		self.c_ok = button("c_ok_mod","Modify existing plan")
		button("c_restart","Start a new plan")
	else
		self.c_ok = button("c_ok_new","Create a new plan")
		button("c_sel_vault","Choose a saved plan").fct = function()
			self.onChosen = function(plan)
				self:describeVaultPlan()
				self.c_show_all.checked = plan.all
				local rows, hole, marker = self:generateSourcesList(plan.all)
				assert(rows == self.rows and hole == nil and marker == "rebuilt")
				self:toggleDisplay(self.c_load_vault,true)
			end
		end
		button("c_load_vault","Load a plan")
	end
	button("c_mark","Mark source as seen")
	button("c_cancel","Cancel")
	place(self.c_show_all,{bottom=0,right=0})
	place(self.c_clone_lev,{bottom=self.c_show_all,right=0})
	self.c_sources = place(List.new{width=self.iw,height=188,hide_columns=true,scrollbar=true,item_height=27,
		all_clicks=true,list=self.rows,columns={{name="",width={27,"fixed"},direct_draw=function() return 0,0,0,0,0,0 end},
		{name="",width=100,display_prop="name"}},fct=function(item,sel,button,event)
			assert(button=="left" and event=="button")
			item.selected = not item.selected
		end},{left=0,top=self.c_subtitle})
	if not existing then place(self.c_vault_desc,{left=0,top=self.c_sources}) end
	self:loadUI(ui)
	self:setupUI()
	self:setFocus(self.c_sources)
	self.key:addBinds{EXIT=function() self.action="exit" end}
end

local function loadPlanner(id, digest, selector)
	local name = selector and "mod.dialogs.VaultPlanSelector" or name
	local f = assert(io.open("game/loader/init.lua"))
	local code = f:read("*a"):match("(__addons_superload_order = {}.-)table.insert%(package.loaders")
	f:close()
	local env = setmetatable({__load_module="tome",package={loaded={}},fs={
		exists=function(path) return path=="/"..name:gsub("%.","/")..".lua" end,
		open=function() return {read=function() return "fixture" end,close=function() end} end},
		require=function(n) if n=="md5" then return {sumhexa=function() return digest end} end return require(n) end,
	}, {__index=_G})
	env.loadfile=function()
		return function()
			local c = {_NAME=name,init=selector or init}
			class.inherit(Dialog)(c)
			function c:generateSourcesList(show)
				self.rebuilds = (self.rebuilds or 0)+1
				local old = self.rows or {}
				self.rows = {}
				for i=1,show and 21 or 20 do self.rows[i]=old[i] or {name="Entry "..i} end
				if self.c_sources then self.c_sources:setList(self.rows,true) end
				return self.rows,nil,"rebuilt"
			end
			function c:describeVaultPlan() self.c_vault_desc:switchItem("selected",string.rep("Saved ",60),true) end
			env.package.loaded[name]=c
			return nil,"tail"
		end
	end
	local loader = setfenv(assert(loadstring(code.."return te4_loader")),env)()
	env.__addons_superload_order={id}
	local first,tail = loader(name)(name)
	assert(first==nil and tail=="tail")
	return env.package.loaded[name]
end

local now=1
local function touch(d,b,dx,dy)
	local u=assert(d.ui_by_ui[b])
	local x,y=d.display_x+u.x+math.floor(dx or b.w/2),d.display_y+u.y+math.floor(dy or b.h/2)
	Touch:onMouseHandlerChanged(d.mouse)
	assert(Touch:_resolveTarget(d.mouse,x,y).widget==b, "wrong target for "..tostring(b.text or b.title))
	Touch:onTouch(d.mouse,1,x,y,0,0,1,false,false,1,now)
	Touch:onTouch(d.mouse,1,x,y,0,0,0,true,false,1,now+80)
	now=now+1000
end
local function tap(d,b,dx,dy)
	local u=assert(d.ui_by_ui[b])
	touch(d,b,dx,dy)
	assert(d._last_mouse_ui==u, "misrouted "..tostring(b.title or b.text))
end
local function geometry(d)
	d:toScreen(d.display_x,d.display_y,1)
	for i,u in ipairs(d.uis) do
		local b=u.ui
		if not u.hidden then
			assert(u.x>=d.ix and u.y>=d.iy and u.x+b.w<=d.ix+d.iw and u.y+b.h<=d.iy+d.ih,"outside "..i)
			for j=1,i-1 do
				local v=d.uis[j]
				assert(v.hidden or v.x+v.ui.w<=u.x or u.x+b.w<=v.x or v.y+v.ui.h<=u.y or u.y+b.h<=v.y,"overlap "..i..","..j)
			end
		end
	end
	if d.c_plans then
		local zh=util.isZhHans()
		local risk=zh and "可能不兼容" or "may not work"
		assert(d.title:find(risk,1,true), "missing saved-plan compatibility warning")
		assert(d.font_bold:size(d.title)<=d.w-16 and d.title_tex.w<=d.w-16 and not d.title:find("\n"))
		if d.w>=1200 then
			assert(d.title:find(zh and "旧版" or "older",1,true))
			assert(d.title:find(zh and "种族" or "race",1,true))
			assert(d.title:find(zh and "职业" or "class",1,true))
		end
		assert(d.c_desc.text==string.rep("Compatibility warning ",14))
		local list=d.c_plans
		assert(list.h>=list.max_h_columns+list.row_height and list.dest_area.h==list.h)
		assert(list.scrollbar.h==list.h-list.max_h_columns)
		return
	end
	local l=d.c_sources
	assert(l.h>=l.row_height and l.dest_area.h==l.h and l.columns[1].width>=l.row_height and l.scrollbar.h==l.h)
end
for _,id in ipairs{"zomnibus_lite","zomnibus"} do
	reset(1454,818,2.38,true,"zh_hans",140)
	local meta={short_name=id,addon_version={17,9,7},superload=true,overload=true}
	game.__mod_info={addons={[id]=meta}}
	local digest="a0b2e4d8022dd7c61bccf7f01347529d"
	assert(loadPlanner(id,"other").init==init)
	local c=loadPlanner(id,digest)
	local safe={x=110,y=115,w=1273,h=626}
	util.getSafeArea=function() return safe end
	util.getHudSafeArea=function() return {x=0,y=0,w=game.w,h=game.h} end
	local actor={}
	local d=c.new(actor,false)
	game:registerDialog(d)
	d:reclampToSafeArea()
	d:toScreen(d.display_x,d.display_y,1)
	tap(d,d.c_show_all,(d.c_show_all.w+d.c_show_all.check.w)/2)
	assert(d.c_show_all.checked and d.c_subtitle.cur_item=="all" and not d.action)
	assert(d.actor==actor and d.display_x>=safe.x and d.display_x+d.w<=safe.x+safe.w
		and d.display_y>=safe.y and d.display_y+d.h<=safe.y+safe.h)
	geometry(d)
	local l=d.c_sources
	tap(d,l,60,l.row_height*1.5)
	assert(d.rows[2].selected and l.sel==2)
	l:touchScroll(-l.row_height)
	d:toScreen(d.display_x,d.display_y,1)
	tap(d,l,60,l.row_height/2)
	assert(not d.rows[2].selected and l.sel==2)
	tap(d,l,60,l.row_height/2)
	assert(d.rows[2].selected and l.sel==2)
	assert(d.ui_by_ui[d.c_load_vault].hidden)
	local function choose(all)
		tap(d,d.c_sel_vault)
		local before = d.rebuilds
		d.onChosen{all=all}
		assert(d.rebuilds==before+1 and #l.list==(all and 21 or 20))
		local sub, key = d.c_subtitle, all and "all" or "known"
		assert(d.c_show_all.checked==all and sub.cur_item==key and sub.list==sub.items[key].list, "stale source subtitle")
	end
	choose(false)
	for _,size in ipairs{{640,360},{320,240},{1280,720}} do
		resize(unpack(size))
		safe={x=0,y=0,w=game.w,h=game.h}
		d:reclampToSafeArea()
		geometry(d)
		if size[1]==320 then choose(true) end
		if size[1]==1280 then assert(d.c_subtitle.cur_item=="all") end
		assert(l.sel==2 and l.list[2].selected and d.c_clone_lev.number==70 and d.c_vault_desc.cur_item=="selected")
		for _,key in ipairs{"c_mark","c_cancel","c_load_vault","c_ok_new"} do
			tap(d,d[key])
			assert(d.action==key)
		end
	end
	assert(d.c_vault_desc.scrollbar.max > 0)
	local other=c.new(actor,true)
	geometry(other)
	assert(other.c_show_all.checked)
	tap(other,other.c_restart)
	assert(other.action=="c_restart")
	other.key:triggerVirtual("EXIT")
	assert(other.action=="exit")
	config.settings.mobile_ui=false
	assert(loadPlanner(id,digest).init==init)
	config.settings.mobile_ui=true
	meta.addon_version[3]=8
	assert(not c.new(actor,false)._mobileLayout)
	meta.addon_version[3]=7
	reset(320,240,1,true,"en_US",170)
	game.__mod_info={addons={[id]=meta}}
	safe={x=0,y=0,w=320,h=240}
	local tiny=c.new(actor,false)
	game:registerDialog(tiny)
	geometry(tiny)
	tap(tiny,tiny.c_ok)
	assert(tiny.action=="c_ok_new")
	tap(tiny,tiny.c_cancel)
	assert(tiny.action=="c_cancel")
end

-- Local definitions only. Model a selector which rebuilds rows on filtering,
-- keeps the chosen plan separate from cursor focus and auto-sizes after loadUI.
local function selector(self, defs, callback)
	Dialog.init(self,"Saved plans",1,1)
	local function selected()
		for _,r in ipairs(self.list or {}) do if r.selected then return r end end
	end
	self.getSelected=selected
	function self:finish(accept)
		game:unregisterDialog(self)
		if accept and selected() then callback(selected().def) end
	end
	local function filter()
		local prior=selected()
		self.list={}
		for _,def in ipairs(defs) do
			if (not def.old or self.c_ok_old.checked) and (not def.other or self.c_ok_wrong_rc.checked) then
				table.insert(self.list,{def=def,displayname=def.name,version=def.old and "1.6.7" or "1.7.6",
					selected=prior and prior.def.name==def.name})
			end
		end
		if self.c_plans then
			self.c_plans:setList(self.list,true)
			self:toggleDisplay(self.c_ok,selected())
		end
	end
	self.c_desc=Textzone.new{width=600,auto_height=true,text=string.rep("Compatibility warning ",14)}
	self.c_ok_wrong_rc=Checkbox.new{title="Include other races and classes",on_change=filter}
	self.c_ok_old=Checkbox.new{title="Include previous versions",on_change=filter}
	self.c_ok=Button.new{text="OK",fct=function() self:finish(true) end}
	self.c_cancel=Button.new{text="Cancel",fct=function() self:finish(false) end}
	filter()
	self.c_plans=List.new{width=600,nb_items=10,list=self.list,scrollbar=true,
		columns={{name="Name",width=100,display_prop="displayname"},{name="Version",width={75,"fixed"},display_prop="version"}},
		fct=function(row)
			local prior=selected()
			if prior and prior~=row then prior.selected=false end
			row.selected=not row.selected
			self.c_plans:generateRow(row,true)
			self:toggleDisplay(self.c_ok,selected())
		end}
	local entries,prev={},0
	for _,b in ipairs{self.c_desc,self.c_plans,self.c_ok_wrong_rc,self.c_ok_old} do
		table.insert(entries,{ui=b,left=0,top=prev})
		prev=b
	end
	table.insert(entries,{ui=self.c_ok,left=0,bottom=0,hidden=true})
	table.insert(entries,{ui=self.c_cancel,left=self.c_ok,bottom=0})
	self:loadUI(entries)
	self:setFocus(self.c_plans)
	self:setupUI(true,true)
end

for _,id in ipairs{"zomnibus","zomnibus_lite"} do
	reset(1454,818,2.38,true,"zh_hans",140)
	local safe={x=110,y=115,w=1273,h=626}
	util.getSafeArea=function() return safe end
	local meta={short_name=id,addon_version={17,9,7},superload=true,overload=true}
	game.__mod_info={addons={[id]=meta}}
	local digest="b809b4baf863f2a2d41912d098a49ad9"
	assert(loadPlanner(id,"wrong",selector).init==selector)
	local c=loadPlanner(id,digest,selector)
	local calls={}
	local function open(defs)
		local d=c.new(defs,function(def) calls[#calls+1]=def end)
		game:registerDialog(d)
		d:reclampToSafeArea()
		d:toScreen(d.display_x,d.display_y,1)
		assert(d.ui_by_ui[d.c_ok].hidden)
		return d,d.c_plans
	end
	local function row(d,i)
		local l=d.c_plans
		d:toScreen(d.display_x,d.display_y,1)
		tap(d,l,50,l.max_h_columns+(i-.5)*l.row_height-l.scrollbar.pos)
	end
	local defs={{name="First"}}
	local d,l=open(defs)
	geometry(d)
	row(d,1)
	assert(d:getSelected().def==defs[1] and not d.ui_by_ui[d.c_ok].hidden)
	touch(d,d.c_cancel)
	assert(not game:hasDialog(d) and #calls==0)
	d,l=open(defs)
	row(d,1)
	touch(d,d.c_ok)
	assert(not game:hasDialog(d) and #calls==1 and calls[1]==defs[1])
	calls={}
	d,l=open({})
	geometry(d)
	assert(#l.list==0)
	d.key:triggerVirtual("EXIT")
	assert(not game:hasDialog(d) and #calls==0)
	defs={{name="Old",old=true},{name="Other",other=true}}
	for i=3,25 do defs[i]={name="Hero "..i} end
	d,l=open(defs)
	geometry(d)
	assert(d.display_x>=safe.x and d.display_y>=safe.y and d.display_x+d.w<=safe.x+safe.w and d.display_y+d.h<=safe.y+safe.h)
	tap(d,d.c_ok_old)
	row(d,1)
	assert(d:getSelected().def==defs[1])
	tap(d,d.c_ok_old)
	assert(not d:getSelected() and d.ui_by_ui[d.c_ok].hidden)
	tap(d,d.c_ok_wrong_rc)
	row(d,1)
	assert(d:getSelected().def==defs[2])
	row(d,1)
	assert(not d:getSelected() and d.ui_by_ui[d.c_ok].hidden)
	local u=d.ui_by_ui[l]
	local x,y=d.display_x+u.x+40,d.display_y+u.y+l.h-10
	local dy=-2*l.row_height
	Touch:onTouch(d.mouse,1,x,y,0,0,1,false,false,1,now)
	Touch:onTouchMotion(d.mouse,1,x,y+dy,0,dy,1,1,now+250)
	Touch:onTouch(d.mouse,1,x,y+dy,0,0,0,true,false,1,now+500)
	now=now+1000
	assert(l.scrollbar.pos==-dy and not d:getSelected())
	row(d,3)
	local chosen=d:getSelected()
	assert(chosen.def==defs[4])
	for _,s in ipairs{{640,360},{320,240},{1280,720}} do
		resize(unpack(s))
		safe={x=0,y=0,w=game.w,h=game.h}
		d:reclampToSafeArea()
		geometry(d)
		assert(d:getSelected()==chosen and l.list[l.sel]==chosen and d.c_ok_wrong_rc.checked)
	end
	touch(d,d.c_ok)
	assert(not game:hasDialog(d) and #calls==1 and calls[1]==defs[4])
	reset(320,240,1,true,"en_US",170)
	game.__mod_info={addons={[id]=meta}}
	safe={x=0,y=0,w=320,h=240}
	d,l=open(defs)
	geometry(d)
	assert(d.ui_by_ui[d.c_desc].hidden)
	for _,s in ipairs{{1454,818},{320,240}} do
		resize(unpack(s))
		safe={x=0,y=0,w=game.w,h=game.h}
		d:reclampToSafeArea()
		geometry(d)
	end
	tap(d,d.c_ok_wrong_rc)
	tap(d,d.c_ok_old)
	assert(#l.list==#defs)
	row(d,1)
	touch(d,d.c_cancel)
	assert(not game:hasDialog(d) and #calls==1)
	meta.addon_version[3]=8
	assert(not c.new({},function() end)._mobileLayout)
	config.settings.mobile_ui=false
	assert(loadPlanner(id,digest,selector).init==selector)
end
print("B157 planner sources and local plan selector passed")
