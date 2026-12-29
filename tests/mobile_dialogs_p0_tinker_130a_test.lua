-- Exercise production widgets with the headless display and real input routing.
local reset, viewport = assert(loadfile("tests/mobile_dialogs_qol_86_test.lua"))("popup_fixture")
reset(800, 480, 1.5, true)
core.display.getBreakTextAllCharacter = function() return false end
function string:split()
	local tokens = {}
	for token in self:gmatch("%S+%s*") do tokens[#tokens+1] = token end
	return tokens
end

-- Full game classes in isolated module environments. Leave ActorTalents out of
-- the inheritance chain to simulate a stock addon without callTalentFirst.
do
	local function noop() end
	local actor = {attr=noop}
	local env = setmetatable({
		class={inherit=noop}, module=noop, engine={interface={}, DamageType={}}, mod={class={interface={}}},
		require=function() return {} end, print=noop, game={player=actor},
		_t=function(s) return s end,
	}, {__index=_G})
	local function loadClass(name, methods)
		methods._M = methods
		setmetatable(methods, {__index=env})
		setfenv(assert(loadfile("game/modules/tome/class/"..name..".lua")), methods)("mod.class."..name)
		return methods
	end
	local Actor = loadClass("Actor", {clone_nodes={}, _no_save_fields={}, temporary_values_conf={}, staticInitActorAI=noop})
	local event, state, result = "callbackOnTakeDamage", {}, {}
	local a = setmetatable({sustain_talents={T_TEST=state}, __project_source=actor}, {__index=Actor})
	a:registerCallbacks({[event]=noop}, "T_TEST", "talent")
	local calls = 0
	function a:callTalent(id, name, ...)
		assert(self == a and id == "T_TEST" and name == event and self.__project_source == state)
		assert(select("#", ...) == 3 and (...) == actor and select(2, ...) == 42 and select(3, ...) == nil)
		calls = calls + 1
		return result, "ignored"
	end
	assert(a.callTalentFirst == nil)
	for i = 1, 20 do
		assert(a:fireTalentCheck(event, actor, 42, nil) == result)
		assert(calls == i and a.__project_source == actor)
	end
	function a:callTalentFirst() return false end
	assert(a:fireTalentCheck(event) == false and calls == 20)

	local Object = loadClass("Object", {triggerHook=noop, isIdentified=function() return true end})
	local obj = setmetatable({is_tinker=true, type="tinker", subtype="steam", desc="Example",
		getName=function() return "Example" end, getRequirementDesc=noop}, {__index=Object})
	local function verify(slot, kind, subtype, line)
		obj.on_slot, obj.on_type, obj.on_subtype = slot, kind, subtype
		for _, desc in ipairs{obj:getTextualDesc(), obj:getDesc({force_compare=true})} do
			local text = desc:toString()
			assert(text:find("\n"..line.."\n", 1, true), text)
		end
	end
	verify("HEAD", nil, nil, "Attach on item worn on slot '#ORANGE#head#LAST#'")
	verify(nil, "weapon", nil, "Attach on item of type '#ORANGE#weapon#LAST#'")
	verify(nil, "weapon", "longsword", "Attach on item of type '#ORANGE#weapon / longsword#LAST#'")

	-- Look up the actual Simplified Chinese formats in the base locale.
	-- HEAD belongs to the expansion locale. Keep the fixture independent
	-- of installed expansions and use escaped UTF-8 for exact assertions.
	local zh = {["entity on slot"]={HEAD="\229\164\180\233\131\168"}, ["entity type"]={}, ["entity subtype"]={}, tformat={}}
	for line in io.lines("game/modules/tome/data/locales/zh_hans.lua") do
		local key, val, ctx = line:match('^t%("([^"]+)", "([^"]+)", "([^"]+)"%)')
		if key and zh[ctx] and (key == "weapon" or key == "longsword" or key:find("^Attach on item")) then
			zh[ctx][key] = val
		end
	end
	local tformat = string.tformat
	function env._t(s, ctx) return zh[ctx] and zh[ctx][s] or s end
	function string:tformat(...) return env._t(self, "tformat"):format(...) end
	local slot = "\229\174\137\232\163\133\229\156\168\232\175\165\230\167\189\228\189\141\231\137\169\229\147\129\228\184\138 "
	local kind = "\229\174\137\232\163\133\229\156\168\232\175\165\231\177\187\229\158\139\231\137\169\229\147\129\228\184\138 "
	verify("HEAD", nil, nil, slot.."'#ORANGE#\229\164\180\233\131\168#LAST#'")
	verify(nil, "weapon", nil, kind.."'#ORANGE#\230\173\166\229\153\168#LAST#'")
	verify(nil, "weapon", "longsword", kind.."'#ORANGE#\230\173\166\229\153\168/\233\149\191\229\137\145#LAST#'")
	string.tformat = tformat
end

local function noop() end
for _, name in ipairs{"engine.NameGenerator", "engine.NameGenerator2", "engine.Savefile", "engine.Module",
	"engine.CharacterVaultSave", "mod.class.Object", "mod.dialogs.OptionTree", "engine.Entity"} do
	package.loaded[name] = {}
end
package.loaded["engine.Birther"] = {birth_descriptor_def={subclass={}}}
package.loaded["engine.Tiles"] = {loadImage=function() return core.display.newSurface(64,64) end}
fs.mkdir, fs.iterate, fs.getRealPath = noop, function() return noop end, function() return "tiles" end
local Birther = require "mod.dialogs.Birther"
local Dialog = require "engine.ui.Dialog"
local List = require "engine.ui.List"
local ListColumns = require "engine.ui.ListColumns"
local Textzone = require "engine.ui.Textzone"
local Pane = require "engine.ui.TextzoneList"
local Button = require "engine.ui.Button"
local TreeList = require "engine.ui.TreeList"
local Touch = require "engine.TouchManager"
local Menu = require "engine.dialogs.GameMenu"
local ShowText = require "engine.dialogs.ShowText"

local now, taps = 1000, 0
local function tap(d, w, x, y, drag, blank)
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
	Touch:onTouch(d.mouse, 1, x, y, 0, 0, 0, true, false, 1, now + 60)
	now, taps = now + 500, taps + 1
end

local function inside(d, w)
	local u = d.ui_by_ui[w]
	assert(u.x >= d.ix and u.y >= d.iy and u.x+w.w <= d.ix+d.iw and u.y+w.h <= d.iy+d.ih,
		("%s %s (%d,%d) %dx%d outside %dx%d"):format(d.__CLASSNAME,w.__CLASSNAME,u.x-d.ix,u.y-d.iy,w.w,w.h,d.iw,d.ih))
	return u
end

local function probe(d, w, check, h, y, width)
	inside(d,w)
	h, width = h or w.h, width or w.w
	for _, point in ipairs{{width/2,h/2},{3,3},{width-4,3},{3,h-4},{width-4,h-4}} do
		tap(d,w,point[1],(y or 0)+point[2])
		check()
	end
end

local function clicks(d, w, get)
	local n = get()
	probe(d,w,function() n=n+1 assert(get()==n, d.__CLASSNAME.." missed "..w.__CLASSNAME) end)
end

local function initialClamp(d)
	local w, h = d.w, d.h
	d:reclampToSafeArea()
	assert(d.w-w==0 and d.h-h==0, d.__CLASSNAME.." changed size on registration")
end

local function tilePicker(mobile)
	local defaults, help, chosen = 0, 0, 0
	local owner = {triggerHook=noop, isDonator=function() return true end,
		simpleLongPopup=function() help=help+1 end,
		setTile=function(_,file) if file then chosen=chosen+1 else defaults=defaults+1 end end}
	Birther.selectTile(owner)
	local d = game.dialogs[1]
	local grid, remove, custom = d.uis[1].ui, d.uis[2].ui, d.uis[3].ui
	if not mobile then
		assert(d.w==519 and d.h==581 and grid.h==500 and d.uis[3].left==250)
		return
	end
	assert((grid.nb_h+1)*74==grid.h and grid.h < d.uis[2].y-d.iy and grid.scrollbar)
	assert(d.uis[2].x+remove.w < d.uis[3].x)
	clicks(d, custom, function() return help end)
	clicks(d, remove, function() return defaults end)
	probe(d, grid, function() assert(chosen>0) end)
	assert(chosen==5 and defaults==5 and help==5)
	grid:touchScroll(-10000)
	assert(grid.scroll+grid.nb_h==#grid.dlist)
	return d
end

local function engineDialogs(mobile)
	local actions, used, closed = {}, 0, 0
	for i=1,20 do actions[i]={"Action "..i,function() used=used+1 end} end
	local m = Menu.new(actions)
	initialClamp(m)
	local list = m.c_list
	for _, item in ipairs(list.list) do item.fct = actions[1][2] end
	local loader = loadfile
	loadfile = function() return function() return string.rep("Story line\n",100) end end
	local s = ShowText.new("Story","book",{},nil,nil,function() closed=closed+1 end)
	loadfile = loader
	initialClamp(s)
	if not mobile then
		assert(m.w==300 and m.h==489 and list.h==440 and not s.b_close and s.c_desc.h==1616)
		list.mouse:receiveMouse("left",10,10,true)
		assert(used==1)
		return
	end
	assert(list.h%list.fh==0 and list.scrollbar)
	assert(list.max > list.max_display)
	local content = list.w-list.scrollbar.w
	local expected = 0
	probe(m,list,function()
		expected = expected+1
		assert(used==expected)
	end,list.h,0,content)
	local sel = list.sel
	for _,x in ipairs{content,list.w-1} do
		for _,y in ipairs{3,list.h-4} do
			tap(m,list,x,y)
			assert(used==5 and list.sel==sel)
		end
	end
	assert(s.c_desc.scrollbar and s.c_desc.h+8+s.b_close.h<=s.ih)
	probe(s,s.c_desc,noop)
	tap(s,s.c_desc,nil,nil,-100)
	assert(s.c_desc.scrollbar.pos>0)
	clicks(s,s.b_close,function() return closed end)
	return m, s
end

-- Reproduce the expansion widgets and their late EXIT binding without
-- requiring expansion data in the source tree.
local function dialog(name,w,h,skin)
	local cls = {_NAME="mod.dialogs."..name}
	class.inherit(Dialog)(cls)
	return cls.new(skin and "" or "Translated title",w,h,nil,nil,nil,nil,nil,skin)
end

local function finish(d, entries)
	d:loadUI(entries)
	d:setupUI()
	d.key:addBind("EXIT",noop)
	initialClamp(d)
end

local function makeTinker()
	local d = dialog("CreateTinker",game.w*.8,game.h*.8)
	local w = math.floor(d.iw/2-10)
	d.c_search = require("engine.ui.Textbox").new{title="Search: ",text="",chars=30,fct=noop}
	local cols = {}
	for i,n in ipairs{24,45,15,20,20} do
		cols[i] = {name="Col",width=i==1 and {n,"fixed"} or n,display_prop="name"}
	end
	d.c_list = ListColumns.new{width=w,height=d.ih-d.c_search.h-20,columns=cols,scrollbar=true,list={{name="A"}},fct=noop}
	d.c_cur_desc = Pane.new{width=w,height=d.ih-200,scrollbar=true}
	d.c_cur_name = Pane.new{width=w,height=64,scrollbar=true}
	d.c_create = Button.new{text="Create",fct=noop}
	d.c_entity = require("engine.ui.EntityDisplay").new{width=64,height=64}
	local entries = {{left=0,top=0,ui=d.c_list},{left=0,bottom=0,ui=d.c_search},
		{right=5,top=0,ui=d.c_entity},{right=5,top=0,ui=d.c_cur_name},
		{right=5,top=64,ui=d.c_cur_desc},{right=5,bottom=5,ui=d.c_create}}
	local nextWidget = d.c_create
	for i=5,1,-1 do
		local tier = require("engine.ui.Checkbox").new{title="Tier "..i}
		d["c_cur_tier"..i] = tier
		entries[#entries+1] = {right=nextWidget,bottom=5,ui=tier,hidden=true}
		nextWidget = tier
	end
	finish(d, entries)
	return d
end

local function tinker(mobile)
	local d = makeTinker()
	local search, create = d.c_search, d.c_create
	if not mobile then
		assert(d.w==1536 and d.h==864 and search.w==376 and d.c_cur_desc.h==629)
		return
	end
	local controls = {create}
	local function layout()
		local left = d.c_list.w
		assert(search.w<=left and inside(d,search).x==d.ix)
		local desc = inside(d,d.c_cur_desc)
		assert(d.c_cur_desc.sep.w==d.c_cur_desc.w and d.c_cur_name.sep.w==d.c_cur_name.w)
		assert(d.c_cur_desc.dest_area.h==d.c_cur_desc.h and d.c_cur_desc.h>0)
		for i,a in ipairs(controls) do
			local u = inside(d,a)
			assert(u.x >= d.ix+d.iw-left and u.y > desc.y+d.c_cur_desc.h)
			for j=1,i-1 do
				local b = controls[j]
				local v = inside(d,b)
				assert(u.x+a.w<v.x or v.x+b.w<u.x or u.y+a.h<v.y or v.y+b.h<u.y)
			end
		end
	end
	local count = 0
	local function hit() count=count+1 end
	local function total() return count end
	search.openMobileInputBar = hit
	create.fct = hit
	d.ui_by_ui[create].hidden = false
	for i=1,5 do
		local tier = d["c_cur_tier"..i]
		controls[#controls+1] = tier
		d.ui_by_ui[tier].hidden = false
		tier.on_change = hit
	end
	layout()
	clicks(d,search,total)
	for _,widget in ipairs(controls) do clicks(d,widget,total) end
	local w,h = game.w, game.h
	local x = d.ui_by_ui[d.c_cur_tier1].x
	d.ui_by_ui[d.c_cur_tier5].hidden = true
	local rows = {}
	for i=1,20 do
		rows[i] = {name="Recipe "..i,slot="Head",base_category="Tools",status="Ready",tdef={display_entity={toScreen=noop}}}
	end
	d.c_list:setList(rows)
	d.c_list:touchScroll(-120)
	assert(d.c_list.scrollbar.pos==120)
	d.current_item = {name="Item"}
	d.c_cur_desc:switchItem("Details","Details")
	viewport(800,480)
	d:reclampToSafeArea()
	layout()
	assert(d.c_list.scrollbar.pos==120)
	clicks(d,d.c_cur_tier1,total)
	viewport(w,h)
	d:reclampToSafeArea()
	layout()
	assert(d.c_list.scrollbar.pos==120)
	assert(d.ui_by_ui[d.c_cur_tier1].x==x and d.c_cur_desc.cur_item=="Details")
end

local function makePossession(bodies)
	local d = dialog(bodies and "AssumeForm" or "AssumeFormSelectTalents",680,500)
	d.c_ok = Button.new{text="Possess Body",fct=noop}
	local other = Button.new{text=bodies and "Discard Body" or "Cancel",fct=noop}
	if bodies then d.c_destroy=other else d.c_cancel=other end
	d.c_list = List.new{width=300,height=d.ih-5-(bodies and 0 or d.c_ok.h),scrollbar=true,
		list={{name="One"},{name="Two"}},fct=noop}
	local help = Textzone.new{width=350,auto_height=true,text=string.rep("Help ",24)}
	local entries = {{left=0,top=0,ui=d.c_list},{right=0,top=0,ui=help}}
	local above = help
	if bodies then
		d.actorframe = require("engine.ui.ActorFrame").new{w=64,h=64,actor={},tiles={}}
		above = d.actorframe
		entries[#entries+1] = {right=143,top=help.h+40,ui=above}
	end
	d.c_desc = Pane.new{width=350,height=d.ih-help.h-40-other.h-(bodies and 64 or 0),scrollbar=true}
	entries[#entries+1] = {right=0,top=above,ui=d.c_desc}
	entries[#entries+1] = {left=0,bottom=0,ui=d.c_ok}
	entries[#entries+1] = {right=0,bottom=0,ui=other}
	finish(d,entries)
	return d
end

local function possession(mobile,bodies)
	local d = makePossession(bodies)
	local list, ok, other = d.c_list,d.c_ok,d.c_destroy or d.c_cancel
	local uses, confirms, cancels, preview = 0,0,0
	list.on_select = function(item) preview=item end
	list.fct = function() uses=uses+1 end
	ok.fct = function() confirms=confirms+1 end
	other.fct = function() cancels=cancels+1 end
	if not mobile then
		assert(list.h==(bodies and 460 or 428) and not list.mobile_preview_select)
		list.mouse:receiveMouse("left",5,5,true)
		assert(uses==1)
		return
	end
	local bottom = math.min(inside(d,ok).y,inside(d,other).y)
	assert(inside(d,list).y+list.h<bottom and inside(d,d.c_desc).y+d.c_desc.h<bottom)
	clicks(d,ok,function() return confirms end)
	clicks(d,other,function() return cancels end)
	assert(uses==0 and list.mobile_preview_select==bodies)
	local n = 0
	probe(d,list,function()
		n=n+1
		assert(preview==list.list[2] and uses==(bodies and n-1 or n))
		if bodies then tap(d,list,8,list.fh+5) assert(uses==n) end
	end,list.fh,list.fh)
	if not bodies then return end
	local function first()
		tap(d,list,8,5)
		assert(uses==5 and preview==list.list[1])
	end
	first()
	list.key:triggerVirtual("MOVE_DOWN")
	list.key:triggerVirtual("MOVE_UP")
	first()
	list:setList(list.list)
	first()
	list.list[1] = {name="Replaced"}
	first()
	tap(d,list,8,2*list.fh+2,nil,true)
	assert(list.sel==1 and uses==5)
	first()
	list.key:triggerVirtual("ACCEPT")
	assert(uses==6)
end
local function makeBook(short, scale)
	local d = dialog("ForbiddenTome",600,400,scale and "invisible")
	local frame = require("engine.ui.Image").new{file="book",width=d.iw,height=d.ih}
	local font = scale and {"book",math.floor(20*scale/100)}
	local left = Textzone.new{font=font,width=250,height=300,text="Opening"}
	local right = Textzone.new{font=font,width=250,height=270,text=string.rep("Page\n",short and 1 or 80).."Can only be read 2 times."}
	local read = Button.new{font=font,text="Read the book",fct=function() d:readTome() end}
	finish(d,{{left=0,top=0,ui=frame},{left=40,top=20,ui=left},{left=315,top=20,ui=right},{right=40,bottom=20,ui=read}})
	return d
end

local function book(mobile)
	local d = makeBook()
	local right, read = d.uis[3].ui,d.uis[4].ui
	local count = 0
	d.readTome = function() count=count+1 end
	assert(d.w==600 and d.h==400 and not d.uis[2].ui.scrollbar)
	if not mobile then
		assert(not right.scrollbar and right.h==270)
		read.fct()
		assert(count==1)
		return
	end
	assert(right.scrollbar and right.max_display>right.h and d.uis[3].y+right.h<d.uis[4].y)
	probe(d,right,noop)
	tap(d,right,nil,nil,-100)
	assert(right.scrollbar.pos>0 and count==0)
	right:touchScroll(-10000)
	assert(right.scrollbar.pos==right.max_display-right.h and right.text:find("2"))
	clicks(d,read,function() return count end)
end

local function makeProphecy(name)
	local d = dialog(name,game.w*.6,game.h*.8)
	d.use = noop
	local sep = require("engine.ui.Separator").new{dir="horizontal",size=d.ih-10}
	local w = math.floor((d.iw-sep.w)/2)
	d.c_tut = Textzone.new{width=w,auto_height=true,text=string.rep("Choose a prophecy ",7)}
	d.c_desc = Pane.new{width=w,height=d.ih-d.c_tut.h-20,scrollbar=true}
	d.c_list = TreeList.new{width=w,height=d.ih-10,scrollbar=true,all_clicks=true,
		columns={{name="Key",width={40,"fixed"},display_prop="char"},{name="Talent",width=80,display_prop="name"}},
		tree={{name="Group",char="",shown=true,nodes={{name="Leaf",char="a",talent=42,desc=string.rep("Detail ",200)}}}},
		select=function(item) d.cur_item=item d.c_desc:switchItem(item,item.desc) end,fct=function(item) d:use(item) end}
	finish(d,{{left=0,top=0,ui=d.c_list},{right=0,top=d.c_tut.h+20,ui=d.c_desc},
		{right=0,top=0,ui=d.c_tut},{hcenter=0,top=5,ui=sep}})
	return d
end

local function prophecy(mobile,name)
	local d = makeProphecy(name)
	local tree = d.c_list
	local count = 0
	d.use = function(_,item) assert(item==tree.list[2]) count=count+1 end
	if not mobile then
		assert(d.w==1152 and d.h==864 and #d.uis==4 and not tree.mobile_preview_select)
		tree.mouse:receiveMouse("left",80,tree.fh+4,true)
		assert(count==1)
		return
	end
	local w,h = d:getMobileOutsideCloseSize(game.w*.9,game.h*.9)
	assert(d.w==w and d.h==h and tree.mobile_preview_select)
	local button = d.uis[5].ui
	assert(inside(d,tree).y+tree.h<inside(d,button).y)
	tap(d,button)
	assert(count==0)
	probe(d,tree,function() assert(count==0 and tree.sel==2 and d.cur_item==tree.list[2]) end,
		tree.fh,tree.fh,tree.w-tree.scrollbar.w)
	clicks(d,button,function() return count end)
	tree.key:triggerVirtual("ACCEPT")
	assert(count==6)
end

local function run(w,h,scale,mode)
	local mobile = mode ~= "desktop"
	reset(w,h,scale,mobile)
	config.settings.mobile_edge_mode = mode
	game.level = {map={tiles={}}}
	function game:registerDialog(d)
		initialClamp(d)
		self.dialogs[1] = d
	end
	-- Keep dialogs alive to probe all five points on each action.
	game.unregisterDialog = noop
	tilePicker(mobile)
	engineDialogs(mobile)
	tinker(mobile)
	possession(mobile,true)
	possession(mobile,false)
	book(mobile)
	for _,name in ipairs{"ProphecyGrandOration","ProphecyRevelation","ProphecyTwofoldCurse"} do prophecy(mobile,name) end
	print(mode,w,h,taps)
end

for _,mode in ipairs{"cutout","safe"} do
	run(2400,1080,2.625,mode)
	run(1280,720,2.5,mode)
	run(960,540,2,mode)
	run(800,480,1.5,mode)
end
run(1920,1080,1,"desktop")

local function listRouting()
	reset(800,480,1.5,true)
	local used, pressed = 0, 0
	local d = Dialog.new("Actions",400,300)
	local list = List.new{list={{name="Row"}},width=250,height=180,scrollbar=true,mobile_preview_select=1,
		fct=function(_,i) used=i end}
	local button = Button.new{text="Apply",fct=function() pressed=pressed+1 end}
	finish(d,{{left=0,top=0,ui=list},{left=0,top=100,ui=button}})
	assert(list.mobile_preview_select==false)
	clicks(d,button,function() return pressed end)
	assert(used==0)
	tap(d,list,list.w-3,110,nil,true)
	assert(used==0 and pressed==5)
	list.mobile_preview_select=1
	tap(d,list,8,8)
	assert(used==1)
	local rows = {}
	for i=1,10 do rows[i]={name="Item "..i} end
	list.mobile_preview_select=false
	list:setList(rows)
	used=0
	list:touchScroll(-3*list.fh)
	assert(list.scroll==4 and list.sel==1)
	list.key:triggerVirtual("ACCEPT")
	assert(used==1)
	list.mobile_preview_select=true
	list:setList(rows)
	used=0
	tap(d,list,10,5)
	local entry=d.ui_by_ui[list]
	d.mouse:receiveMouseMotion("none",d.display_x+entry.x+10,d.display_y+entry.y+list.fh+5,0,list.fh)
	tap(d,list,10,5)
	assert(used==0)
	tap(d,list,10,5)
	assert(used==1)
end
listRouting()

local Base = require "engine.ui.Base"
Base.ui_conf.metal.title_bar = {x=0,y=-18,w=4,h=25}
Base.ui_conf.invisible = {frame_ox1=0,frame_ox2=0,frame_oy1=0,frame_oy2=0,frame_alpha=0,particles={}}
for _,size in ipairs{{800,480},{640,360}} do
	reset(size[1],size[2],1,true,"en_US",140)
	config.settings.mobile_edge_mode="safe"
	local d=Dialog.new("Small",200,20)
	d.key:addBind("EXIT",noop)
	local w,h,iw,ih=d:getMobileOutsideCloseSize()
	assert(d.frame.title_y==-18)
	d:resize(w,h,true)
	assert(d.frame.title_y > -18 and d.iw==iw and d.ih==ih)
	engineDialogs(true)
end

local safeArea, displayScale = core.display.getSafeArea, core.display.getDisplayScale
local function checkBook(d, short)
	assert(d.ui=="invisible" and d.title=="")
	local frame,left,right,read=d.uis[1].ui,d.uis[2].ui,d.uis[3].ui,d.uis[4].ui
	assert(frame.w==d.iw and frame.h==d.ih)
	assert(inside(d,left).x+left.w < inside(d,right).x)
	local u=inside(d,read)
	for _,page in ipairs{left,right} do
		assert(inside(d,page).y+page.h+4<=u.y and page.dest_area.h==page.h)
	end
	assert((not right.scrollbar)==short)
	if not short then assert(right.scrollbar.max==right.max_display-right.h) end
	local reads=0
	d.readTome=function() reads=reads+1 end
	assert(d:findTouchTarget(u.x+read.w/2,u.y).widget==read)
	tap(d,read,nil,0)
	assert(reads==1)
end

local function liveResize(scale,mode,insets)
	reset(1280,720,2.5,true,"en_US",scale)
	config.settings.mobile_edge_mode=mode
	game.unregisterDialog=noop
	function game:registerDialog(d) initialClamp(d) self.dialogs[1]=d end
	local tile=tilePicker(true)
	local grid=tile.uis[1].ui
	grid.sel_i,grid.sel_j=3,2
	local selected=grid.dlist[grid.sel_j][grid.sel_i].f
	local menu, story=engineDialogs(true)
	local craft=makeTinker()
	local forms={makePossession(true),makePossession(false)}
	local books={makeBook(true,scale),makeBook(false,scale)}
	local trees={}
	for _,name in ipairs{"ProphecyGrandOration","ProphecyRevelation","ProphecyTwofoldCurse"} do
		local d=makeProphecy(name)
		d.use=noop
		tap(d,d.c_list,70,d.c_list.fh+5)
		trees[#trees+1]=d
	end
	for _,d in ipairs(forms) do
		d.c_list:select(2)
		d.c_desc:switchItem("Details","Details")
	end
	checkBook(books[1],true)
	checkBook(books[2],false)
	viewport(800,480)
	core.display.getDisplayScale=function() return 1.5 end
	if insets then
		core.display.getSafeArea=function() return 72,24,648,376,72,24,80,80,48,18,700,414 end
	end
	for _,d in ipairs{tile,menu,story,craft,forms[1],forms[2],books[1],books[2],trees[1],trees[2],trees[3]} do
		d:reclampToSafeArea()
		for _,u in ipairs(d.uis) do inside(d,u.ui) end
		initialClamp(d)
	end
	assert(grid.dlist[grid.sel_j][grid.sel_i].f==selected)
	assert(grid.h>=74 and (grid.nb_h+1)*74==grid.h and grid.h<tile.uis[2].y-tile.iy)
	assert(grid.scrollbar.max==#grid.dlist-grid.nb_h and grid.scroll<=grid.scrollbar.max)
	tap(tile,tile.uis[2].ui)
	local list=menu.c_list
	assert(list.fh==54 and list.h%list.fh==0 and list.scrollbar.max==#list.list-list.max_display)
	tap(menu,list)
	assert(story.c_desc.h+8+story.b_close.h<=story.ih and story.c_desc.dest_area.h==story.c_desc.h)
	assert(story.c_desc.scrollbar.max==story.c_desc.max_display-story.c_desc.h)
	tap(story,story.b_close)
	assert(craft.c_search.w<=craft.c_list.w and craft.c_list.row_height==54)
	for i=1,5 do
		local tier=craft["c_cur_tier"..i]
		local u=inside(craft,tier)
		assert(u.x>craft.ix+craft.c_list.w and u.y>inside(craft,craft.c_cur_desc).y+craft.c_cur_desc.h)
		u.hidden=false
		tap(craft,tier)
	end
	for _,d in ipairs(forms) do
		assert(d.c_list.sel==2 and d.c_list.fh==54 and d.c_desc.cur_item=="Details")
		assert(d.c_list.w+d.c_desc.w<d.iw and d.c_list.h<d.ih-d.c_ok.h)
		assert(inside(d,d.c_desc).y+d.c_desc.h<inside(d,d.c_ok).y)
		tap(d,d.c_ok)
	end
	checkBook(books[1],true)
	checkBook(books[2],false)
	checkBook(makeBook(true,scale),true)
	for _,d in ipairs(trees) do
		local tree=d.c_list
		assert(tree.sel==2 and tree.fh==54 and tree.mobile_preview_select==true)
		assert(tree.w+d.c_desc.w<d.iw and tree.columns[2].width<tree.w)
		assert(d.c_desc.cur_item==tree.list[2] and d.c_desc.scrollbar.max==d.c_desc.max_h-d.c_desc.h)
		assert(inside(d,d.c_desc).y>=d.iy+d.c_tut.h)
		local chosen
		d.use=function(_,item) chosen=item end
		tap(d,tree,64,tree.fh+2)
		assert(not chosen)
		tap(d,d.uis[5].ui)
		assert(chosen==tree.list[2])
	end
	core.display.getSafeArea,core.display.getDisplayScale=safeArea,displayScale
	viewport(800,145)
	tile:reclampToSafeArea()
	assert(grid.h>=74 and grid.nb_h>=0)
end
for _,mode in ipairs{"safe","cutout"} do
	liveResize(140,mode,false)
	for _,scale in ipairs{140,175} do liveResize(scale,mode,true) end
end
print("Mobile reflow and touch routing passed",taps)
