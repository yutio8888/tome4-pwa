-- Production save entry points with synthetic Activity snapshots and no filesystem saves.
local reset, resize = assert(loadfile("tests/mobile_dialogs_qol_86_test.lua"))("popup_fixture")
package.path = "game/engines/default/modules/?.lua;" .. package.path
core.display.getBreakTextAllCharacter = function() return false end
function string:split()
	local words = {}
	for token in self:gmatch("%S+%s*") do words[#words+1] = token end
	return words
end
local KeyBind = require "engine.KeyBind"
KeyBind.binds_loaded.chat = true
KeyBind:defineAction{type="ACCEPT", name="Accept", default={"sym:_RETURN:false:false:false:false"}}
KeyBind:defineAction{type="EXIT", name="Exit", default={"sym:_ESCAPE:false:false:false:false"}}
engine.version = {1,7,6}
local Main = require "boot.dialogs.MainMenu"
local Menu = require "engine.dialogs.GameMenu"
local I18N = require "engine.I18N"
package.loaded["mod.dialogs.LoadGame"] = {findLatestCompatibleSave=function() end}
package.loaded["mod.dialogs.GraphicMode"] = {}
package.loaded["mod.dialogs.FontSelect"] = {}
assert(loadfile("game/modules/tome/dialogs/GameOptions.lua"))("mod.dialogs.GameOptions")
local Options = package.loaded["mod.dialogs.GameOptions"]
-- Tabs initially selects the unrelated graphics page before the mobile tab.
Options.generateListUi = function(self) self.list = {} end
local function top() return game.dialogs[#game.dialogs] end
local function find(d, field, value)
	for _, item in ipairs(d.list) do if item[field] == value then return item end end
end

util.isAndroid = function() return true end
util.isMobileOffline = function() return true end
require("engine.FontPackage").forceId = function() end
fs.exists = function(path) return path:find("/data/locales/engine/",1,true) ~= nil end
util.loadfilemods = function(path,env)
	return setfenv(assert(loadfile("game/engines/default"..path)),env)
end
function string:capitalize() return self:sub(1,1):upper()..self:sub(2) end
local loadSettings = dofile
function dofile(path)
	if path ~= "/mod/settings.lua" then return loadSettings(path) end
end
local state, accepted, backup = false, true, true
local now, reads, reviews, imports, rolls = 100, 0, 0, 0, 0
local api = core.game
api.getTime = function() return now end
api.hasImportBackup = function() return backup end
api.hasPendingSaveImport = function()
	reads = reads + 1
	if state == "error" then return nil end
	return state == "import" or state == "rollback"
end
api.hasPendingSaveRollback = function() return state == "rollback" end
api.hasSaveImportPreview = function() return state == "preview" end
api.requestReviewSaveImport = function() reviews = reviews+1 return accepted end
api.importSavesArchive = function() imports = imports+1 return true end
api.rollbackSavesImport = function() rolls = rolls+1 return true end
savefile_pipe = {}
local function open(kind)
	if kind == "boot" then
		game.__mod_info = {short_name="boot"}
		local main = Main.new()
		game:registerDialog(main)
		assert(find(main,"name",_t"Options")).fct()
		return top()
	end
	game.__mod_info = {short_name="tome"}
	local d = kind == "settings" and Options.new("mobile") or Menu.new({"resume","save","quit","exit"},true)
	game:registerDialog(d)
	return d
end
local function use(d,item)
	if item.id then
		for i,row in ipairs(d.c_list.list) do
			if row == item then
				d.c_list.sel = i
				d.c_list:onSelect(true)
				return d.c_list:onUse()
			end
		end
		error("Missing settings row")
	end
	d:use(item)
end
local function tick(d)
	now = now+501
	d:innerDisplayBack(0,0,1)
end
for _,locale in ipairs{"zh_hans","zh_hant","en_US"} do
	reset(320,240,1,true,locale,170)
	if locale ~= "en_US" then I18N:loadLocale("/data/locales/engine/"..locale..".lua") end
	I18N:setLocale(locale)
	for _,key in ipairs{"Import pending","Rollback pending","Review preview","Import on restart","Rollback on restart","On restart","Review","Preview","Rollback"} do
		assert((_t(key) == key) == (locale=="en_US"),key)
	end
	for _,kind in ipairs{"boot","game","settings"} do
		state = "import"
		local d = open(kind)
		local settings = kind == "settings"
		local item = assert(find(d,"_key","import_saves") or find(d,"id","mobile_import_saves"))
		local rollback = assert(find(d,"_key","rollback_saves") or find(d,"id","mobile_rollback_saves"))
		local list, count = d.c_list, #d.list
		if settings then
			assert(item.status()==_t"On restart" and item.zone.text:toString()==_t"Import on restart")
		else
			assert(d.title:find(_t"Import pending",1,true) and item.name==_t"Import on restart")
			assert(d.title_tex.w<=d.iw and item._tex.w<=list.fw-list.frame_sel.b4.w-(list.scrollbar and list.scrollbar.w or 0))
		end
		local before, tex = reads, item.cols or item._tex
		for i=1,60 do d:innerDisplayBack(0,0,1) end
		assert(reads==before)
		tick(d)
		assert(reads==before+1 and tex==(item.cols or item._tex))
		local n = reviews
		use(d,item)
		assert(top()==d and reviews==n+1)
		state = "error"
		tick(d)
		assert(tex==(item.cols or item._tex))
		state = "rollback"
		d:on_recover_focus()
		if settings then
			assert(item.zone.text:toString()==_t"Rollback on restart")
			assert(d.c_desc.cur_item==item and d.c_desc.items[item])
		else
			assert(d.title:find(_t"Rollback pending",1,true) and item.name==_t"Rollback on restart")
		end
		use(d,rollback)
		assert(reviews==n+2 and top()==d)
		state = "preview"
		tick(d)
		if settings then
			assert(item.status()==_t"Review" and item.zone.text:toString()==_t"Review preview")
		else
			assert(d.title==_t"Game Menu" and item.name==_t"Review preview")
		end
		local stale = item.fct
		state,accepted = false,false
		use(d,item)
		assert(reviews==n+3 and top()~=d and item.fct==stale)
		game:unregisterDialog(top())
		accepted = true
		tick(d)
		assert(list==d.c_list and #d.list==count and top()==d)
		if settings then assert(item.status()==_t"Import" and item.zone.text:toString():find("ZIP"))
		else assert(item.name==_t"Import Saves (.zip)") end
		stale()
		assert(reviews==n+4 and top()==d)
		state = "preview"
		use(d,item)
		assert(reviews==n+5 and top()==d and imports==0 and rolls==0)
		state = false
		use(d,item)
		assert(top().uis[3].ui.text==_t"Choose File" and top():getFocus()==top().uis[2].ui)
		game:unregisterDialog(top())
		game:unregisterDialog(d)
	end
end

-- Exercise release-time hit testing, including the navigation guard installed
-- by the offline EXIT command after constructing the game menu.
local Touch = require "engine.TouchManager"
local navigation = require "mod.dialogs.MobileNavigationList"
local function contact(d, x, y, during)
	Touch:onMouseHandlerChanged(d.mouse)
	now = now+520
	Touch:onTouch(d.mouse,1,x,y,0,0,1,false,false,1,now)
	now = now+50
	if during then during() end
	Touch:onTouch(d.mouse,1,x,y,0,0,0,true,false,1,now)
end

local function rowPoint(d, row, left)
	local list = d.c_list
	local x = d.display_x+list.mouse.delegate_offset_x
	local y = d.display_y+list.mouse.delegate_offset_y
	local index
	for i,item in ipairs(list.list) do if item == row then index = i end end
	assert(index)
	while index >= list.scroll+list.max_display or index < list.scroll do
		local old = list.scroll
		d.mouse:receiveMouse(index < old and "wheelup" or "wheeldown",x+12,y+12,true)
		assert(old~=list.scroll,"Row did not scroll into view")
	end
	local split = list.getMobileSplitX and list:getMobileSplitX()
	x = x+math.floor(split and (left and split/2 or (split+list.w-list.scrollbar.w)/2) or list.w/2)
	y = y+math.floor((index-list.scroll+0.5)*list.fh)
	assert(d.mouse:getZone("dialog_body").touch_resolver(x,y).widget==list)
	return x,y
end

local function touchRow(d, row, left, during)
	local x,y = rowPoint(d,row,left)
	contact(d,x,y,during)
end

local function cancelWarning(d)
	local warning = top()
	assert(warning~=d and warning.uis[3].ui.text==_t"Choose File")
	local cancel = warning.uis[2]
	assert(warning:getFocus()==cancel.ui and cancel.ui.text==_t"Cancel")
	contact(warning,warning.display_x+cancel.x+cancel.ui.w/2,warning.display_y+cancel.y+cancel.ui.h/2)
	assert(top()==d)
end

for _,kind in ipairs{"game","settings","boot"} do
	reset(800,440,1,true,"zh_hans",170)
	I18N:setLocale("zh_hans")
	state = "import"
	local d = open(kind)
	if kind=="game" then navigation(d.c_list,d.mouse) end
	resize(320,240)
	d:reclampToSafeArea()
	local primary = assert(find(d,"_key","import_saves") or find(d,"id","mobile_import_saves"))
	local backupRow = assert(find(d,"_key","rollback_saves") or find(d,"id","mobile_rollback_saves"))
	local before = reviews
	local function change(row, nextState)
		touchRow(d,row,false,function()
			state = nextState
			d:innerDisplayBack(0,0,1)
		end)
		assert(top()==d and reviews==before and rolls==0 and imports==0,kind.." activated a changed action")
	end
	local list = d.c_list
	local x = d.display_x+list.mouse.delegate_offset_x+12
	local y = d.display_y+list.mouse.delegate_offset_y+list.max_display*list.fh-5
	Touch:onMouseHandlerChanged(d.mouse)
	Touch:onTouch(d.mouse,1,x,y,0,0,1,false,false,1,now)
	Touch:onTouchMotion(d.mouse,1,x,y-list.fh,0,-list.fh,1,1,now+50)
	now = now+240
	Touch:onTouch(d.mouse,1,x,y-list.fh,0,0,0,true,false,1,now)
	assert(list.scroll>1 and top()==d and reviews==before,kind)
	change(backupRow,false)
	change(primary,"preview")
	change(primary,"rollback")
	change(primary,false)
	touchRow(d,primary,false)
	cancelWarning(d)
	state = "preview"
	tick(d)
	-- An expired snapshot that has not yet refreshed can only request review.
	touchRow(d,primary,false,function() state=false end)
	before = before+1
	assert(top()==d and reviews==before and rolls==0 and imports==0)
	tick(d)
	state = "import"
	tick(d)
	if kind=="settings" then
		touchRow(d,backupRow,true)
		state = false
		tick(d)
		touchRow(d,backupRow,true)
		assert(top()==d and rolls==0 and reviews==before,"Stale rollback selection")
		state = "import"
		tick(d)
		touchRow(d,primary,true)
		assert(d.c_desc.cur_item==primary and top()==d and reviews==before)
		state = false
		tick(d)
		touchRow(d,primary,true)
		assert(top()==d and reviews==before,"The old left-column selection was still armed")
		touchRow(d,primary,true)
		cancelWarning(d)
		state = "import"
		tick(d)
	end
	touchRow(d,primary,false,function() d:innerDisplayBack(0,0,1) end)
	assert(top()==d and reviews==before+1 and rolls==0 and imports==0)
end
-- A physical mouse sends separate down/up events through the dialog.
-- A refreshed row keeps its identity even when its action changes.
for _,kind in ipairs{"game","settings","boot"} do
	reset(800,440,1,true,"zh_hans",170)
	state = "import"
	local d = open(kind)
	if kind=="game" then navigation(d.c_list,d.mouse) end
	local function entry(rollback)
		local key = rollback and "rollback_saves" or "import_saves"
		return assert(find(d,"_key",key) or find(d,"id","mobile_"..key))
	end
	local function click(row, during, left)
		local x,y = rowPoint(d,row,left)
		d.mouse:receiveMouse("left",x,y,false)
		if during then during(x,y) end
		d.mouse:receiveMouse("left",x,y,true)
	end
	local before = reviews
	local function unchanged()
		assert(top()==d and reviews==before and rolls==0 and imports==0,kind.." used a stale mouse press")
		assert(not d.mouse.status.left and not d.c_list.mouse.status.left,kind.." retained a mouse press")
	end
	local function set(value)
		state = value
		tick(d)
	end
	click(entry(),function() set(false) end)
	unchanged()
	click(entry())
	cancelWarning(d)
	set("import")
	click(entry(true),function() set(false) end)
	unchanged()
	click(entry(),function() set("preview") end)
	unchanged()
	click(entry(),function() set("rollback") end)
	unchanged()
	click(entry(),function() set(false) set("rollback") end)
	unchanged()
	click(entry(),function() tick(d) end)
	before = before+1
	unchanged()
	-- Reflow replaces the dialog body, and settings also replaces the list.
	local dispatch = d.mouseEvent
	local px,py = rowPoint(d,entry())
	d.mouse:receiveMouse("left",px,py,false)
	resize(320,240)
	d:reclampToSafeArea()
	px,py = rowPoint(d,entry())
	d.mouse:receiveMouse("left",px,py,true)
	unchanged()
	assert(dispatch==d.mouseEvent)
	click(entry(),function() set(false) end)
	unchanged()
	click(entry())
	cancelWarning(d)
	set("preview")
	if kind=="settings" then
		local lx,ly = rowPoint(d,entry(),true)
		local rx,ry = rowPoint(d,entry(),false)
		d.mouse:receiveMouse("left",lx,ly,false)
		d.mouse:receiveMouse("left",rx,ry,true)
		unchanged()
		click(entry(),function() set(false) end,true)
		click(entry(),nil,true)
		unchanged()
		click(entry(),nil,true)
		cancelWarning(d)
		set("preview")
		click(entry(),function(x,y)
			d:switchTo("ui")
			d:switchTo("mobile")
			local nx,ny = rowPoint(d,entry())
			assert(x==nx and y==ny and dispatch==d.mouseEvent)
		end)
		unchanged()
	elseif kind=="game" then
		click(entry(),function(x,y)
			d.mouse:receiveMouseMotion("left",0,y,-x,0)
			d.mouse:receiveMouseMotion("left",x,y,x,0)
		end)
		unchanged()
	end
	click(entry())
	before = before+1
	unchanged()
	if kind=="game" then
		click(find(d,"_key","resume"),function() set(false) end)
		assert(not game:hasDialog(d),"Unrelated action lost its press")
	elseif kind=="settings" then
		local export = assert(find(d,"id","mobile_export_saves"))
		click(export,function() set(false) end,true)
		assert(d.c_desc.cur_item==export and top()==d,"Unrelated selection lost its press")
	end
end
I18N:setLocale("en_US")

-- The same active task survives a tab rebuild and a safe-area change.
reset(800,440,1,true,"en_US",170)
state = "rollback"
local settings = open("settings")
settings:switchTo("ui")
local oldReads = reads
tick(settings)
assert(reads==oldReads)
state = "error"
settings:switchTo("mobile")
resize(320,240)
settings:reclampToSafeArea()
local item = assert(find(settings,"id","mobile_import_saves"))
assert(item.zone.text:toString()==_t"Rollback on restart")
assert(not item.autoscroll, "Static status must not rebuild textures every frame")
state = "rollback"
resize(800,440)
local menu = open("game")
local active = assert(find(menu,"_key","import_saves"))
local n = reviews
savefile_pipe.saving = true
use(menu,active)
assert(top()~=menu and reviews==n and imports==0)
game:unregisterDialog(top())
savefile_pipe.saving = false
accepted = false
use(menu,active)
assert(top()~=menu and reviews==n+1 and imports==0)
game:unregisterDialog(top())
accepted = true
tick(menu)
assert(active.name==_t"Rollback on restart")
resize(200,240)
menu:reclampToSafeArea()
assert(active._tex.w<=menu.c_list.fw-menu.c_list.frame_sel.b4.w-menu.c_list.scrollbar.w)
resize(320,240)
assert(menu.title_tex.w<=menu.iw)
state = false
for _,kind in ipairs{"game","settings"} do
	local d = open(kind)
	local row = assert(find(d,"_key","rollback_saves") or find(d,"id","mobile_rollback_saves"))
	local n = rolls
	savefile_pipe.saving = true
	use(d,row)
	assert(rolls==n and top()~=d)
	game:unregisterDialog(top())
	assert(top()==d)
	savefile_pipe.saving = false
	use(d,row)
	assert(rolls==n+1 and (kind=="settings" and top()==d or not game:hasDialog(d)))
end

-- A task arriving while the warning is visible takes precedence over a picker.
local d = open("game")
use(d,find(d,"_key","import_saves"))
n = reviews
state = "preview"
top().uis[3].ui.fct()
assert(top()==d and reviews==n+1 and imports==0)
state = false
tick(d)
use(d,find(d,"_key","import_saves"))
savefile_pipe.saving = true
top().uis[3].ui.fct()
assert(imports==0 and top()~=d)
game:unregisterDialog(top())
savefile_pipe.saving = false
use(d,find(d,"_key","import_saves"))
top().uis[3].ui.fct()
assert(imports==1 and not game:hasDialog(d))

backup = false
state = "import"
assert(not find(open("game"),"_key","rollback_saves"))
assert(not find(open("settings"),"id","mobile_rollback_saves"))
backup = true
local review = api.requestReviewSaveImport
api.requestReviewSaveImport = nil
local partial = open("game")
local blocked = assert(find(partial,"_key","import_saves"))
assert(blocked.name==_t"Import on restart")
use(partial,blocked)
assert(top()~=partial and not top().uis[3] and imports==1)
game:unregisterDialog(top())
local pending, rollback, preview = api.hasPendingSaveImport, api.hasPendingSaveRollback, api.hasSaveImportPreview
api.hasPendingSaveImport, api.hasPendingSaveRollback, api.hasSaveImportPreview = nil,nil,nil
for _,kind in ipairs{"boot","game","settings"} do
	local old = open(kind)
	assert(not old._refreshSaveImport)
	local count = rolls
	use(old,find(old,"_key","rollback_saves") or find(old,"id","mobile_rollback_saves"))
	assert(top()~=old and top().uis[3].ui.text==_t"No" and rolls==count)
	top().uis[3].ui.fct()
	assert(top()==old and rolls==count)
	use(old,find(old,"_key","import_saves") or find(old,"id","mobile_import_saves"))
	assert(top().uis[3].ui.text==_t"Choose File")
	top().uis[2].ui.fct()
	assert(top()==old and imports==1)
end
api.requestReviewSaveImport = review
api.hasPendingSaveImport, api.hasPendingSaveRollback, api.hasSaveImportPreview = pending,rollback,preview
-- A legacy superload owns tab generation, localizes hook rows and installs
-- a desktop TreeList without ever calling the original switchTo.
local function legacyOptions()
	local switch, hook = Options.switchTo, Options.triggerHook
	local generated, hooks, actions = 0,0,0
	function Options:triggerHook(event)
		if event[1]=="GameOptions:generateList" and event.kind=="mobile" then
			hooks=hooks+1
			table.insert(event.list,{id="extension",name=("Extension"):toTString(),
				status=function() return "Original" end, fct=function() actions=actions+1 end})
		end
		return hook(self,event)
	end
	local generate=Options.generateListMobile
	function Options:generateListMobile()
		generated=generated+1
		return generate(self)
	end
	local TreeList=require "engine.ui.TreeList"
	function Options:switchTo(tab)
		self["generateList"..tab:capitalize()](self)
		self:triggerHook{"GameOptions:generateList",kind=tab,list=self.list}
		local extension=find(self,"id","extension")
		if extension then extension.status=function() return "Localized" end end
		self.c_list=TreeList.new{tree=self.list,scrollbar=true,width=math.floor(self.iw/2),height=self.ih-10,
			columns={{width=60,display_prop="name"},{width=40,display_prop="status"}},
			select=function(row) self:select(row) end,fct=function() end}
		if self.uis and self.uis[2] then self:replaceUI(self.uis[2].ui,self.c_list) end
	end
	local function rows(d)
		assert(d.current_tab=="mobile" and d.c_list.mobile_split_col==2,"Legacy list bypassed mobile layout")
		assert(d.uis[2].ui==d.c_list and d.c_list.w==d._mobile_list_w and d.c_list.h==d._mobile_body_h)
		assert(generated==hooks and find(d,"id","extension").status()=="Localized")
		return assert(find(d,"id","mobile_import_saves")),assert(find(d,"id","mobile_rollback_saves"))
	end
	for _,locale in ipairs{"zh_hans","en_US"} do
		reset(960,540,1,true,locale,140)
		I18N:setLocale(locale)
		state="rollback"
		local before, files, restores = reviews, imports, rolls
		local initial=hooks
		local d=open("settings")
		assert(hooks==initial+1)
		local primary,backupRow=rows(d)
		assert(d._refreshSaveImport and primary.zone.text:toString()==_t"Rollback on restart")
		touchRow(d,backupRow,true)
		assert(d.c_desc.cur_item==backupRow and top()==d and reviews==before and rolls==restores)
		touchRow(d,backupRow,true)
		assert(reviews==before+1 and rolls==restores)
		state="preview"
		tick(d)
		assert(primary.status()==_t"Review")
		touchRow(d,primary,false)
		assert(reviews==before+2)
		state="import"
		d:on_recover_focus()
		assert(primary.zone.text:toString()==_t"Import on restart")
		resize(740,400)
		d:reclampToSafeArea()
		primary,backupRow=rows(d)
		assert(primary.status()==_t"On restart")
		touchRow(d,primary,false)
		assert(reviews==before+3 and top()==d)
		d:selectTab("ui")
		assert(d.current_tab=="ui" and not d._refreshSaveImport)
		local count=hooks
		d:selectTab("mobile")
		assert(hooks==count+1)
		primary,backupRow=rows(d)
		touchRow(d,primary,false,function() state=false tick(d) end)
		assert(top()==d and reviews==before+3 and primary.status()==_t"Import")
		state="rollback"
		tick(d)
		local x,y=rowPoint(d,backupRow,false)
		d.mouse:receiveMouse("left",x,y,false)
		state=false
		tick(d)
		d.mouse:receiveMouse("left",x,y,true)
		assert(top()==d and rolls==restores and reviews==before+3)
		touchRow(d,primary,false)
		cancelWarning(d)
		savefile_pipe.saving=true
		touchRow(d,primary,false)
		top().uis[3].ui.fct()
		assert(top()~=d and imports==files)
		game:unregisterDialog(top())
		touchRow(d,backupRow,false)
		assert(top()~=d and rolls==restores)
		game:unregisterDialog(top())
		savefile_pipe.saving=false
		touchRow(d,backupRow,false)
		assert(rolls==restores+1 and imports==files)
		local previous=actions
		touchRow(d,find(d,"id","extension"),false)
		assert(actions==previous+1)
		touchRow(d,primary,false)
		top().uis[3].ui.fct()
		assert(top()==d and imports==files+1)
	end
	api.hasPendingSaveImport,api.hasPendingSaveRollback,api.hasSaveImportPreview,api.requestReviewSaveImport=nil,nil,nil,nil
	local old=open("settings")
	local primary,backupRow=rows(old)
	assert(not old._refreshSaveImport)
	touchRow(old,primary,true)
	assert(top()==old)
	touchRow(old,primary,false)
	cancelWarning(old)
	touchRow(old,backupRow,false)
	assert(top()~=old and top().uis[3].ui.text==_t"No")
	top().uis[3].ui.fct()
	api.hasPendingSaveImport,api.hasPendingSaveRollback,api.hasSaveImportPreview,api.requestReviewSaveImport=pending,rollback,preview,review
	reset(1024,768,1,false)
	local desktop=Options.new()
	assert(not desktop.c_list.mobile_split_col and not desktop.current_tab)
	-- A cooperative superload must keep its own final widget and return values.
	reset(800,440,1,true)
	function Options:switchTo(kind)
		switch(self,kind)
		self.extensionList=self.c_list
		return self.c_list, kind
	end
	state="preview"
	local cooperative=open("settings")
	local list,tab=cooperative:switchTo("mobile")
	assert(list==cooperative.c_list and list==cooperative.extensionList and tab=="mobile")
	assert(cooperative._refreshSaveImport and find(cooperative,"id","mobile_import_saves").status()==_t"Review")
	Options.switchTo, Options.triggerHook, Options.generateListMobile=switch,hook,generate
end
legacyOptions()

reset(1024,768,1,false)
util.isAndroid = function() return false end
util.isMobileOffline = function() return false end
oldReads = reads
local desktop = Menu.new({"resume","import_saves","rollback_saves"})
assert(not find(desktop,"_key","import_saves") and not desktop._refreshSaveImport and reads==oldReads)

local function source(path)
	local f = assert(io.open(path,"r"))
	local data = f:read("*a")
	f:close()
	return data
end
local java = source("android/app/src/main/java/org/te4/tome4/TE4Activity.java")
local c = source("src/core_lua.c")
local methods = assert(c:match("save_flow_methods%[%] = {([^}]+)}"))
for _,name in ipairs{"hasPendingSaveImport","hasPendingSaveRollback","hasSaveImportPreview","requestReviewSaveImport"} do
	assert(methods:find('"'..name..'"',1,true) and java:find("public boolean "..name.."()",1,true))
end
assert(c:find("lua_setfield(L, -2, save_flow_methods[i])",1,true))
assert(java:find("requestReviewSaveImport() { return beginSaveFlow(Step.REVIEW, false);",1,true))
print("Batch 149b save import status and review passed")
