-- Exercise save import through the production boot menu, game menu and mobile options.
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
local function press(d, key)
	d.key:receiveKey(assert(d.key[key]), false, false, false, false)
end

-- The shared fixture wraps at unscaled widths. Measure each UTF-8 line
-- with the scaled font used by the dialog and preserve explicit blank lines.
local function scaleWrapping(font)
	local draw = font.draw
	function font:draw(text, width, ...)
		if not width or width <= 0 then return draw(self, text, width, ...) end
		local rows, widest = {}, 0
		local function append(line)
			local row = draw(self, line, nil)[1]
			row.w = self:size(line)
			row._tex_w = math.max(1, row.w)
			row._tex.w, row._tex.tw = row._tex_w, row._tex_w
			widest = math.max(widest, row.w)
			rows[#rows+1] = row
		end
		for raw in (tostring(text).."\n"):gmatch("([^\n]*)\n") do
			local line = ""
			for ch in raw:gmatch("[^\128-\191][\128-\191]*") do
				if line ~= "" and self:size(line..ch) > width then
					append(line)
					line = ""
				end
				line = line..ch
			end
			append(line)
		end
		return rows, #rows, widest
	end
end
engine.version = {1,7,6}
local Touch = require "engine.TouchManager"
local Main = require "boot.dialogs.MainMenu"
local Menu = require "engine.dialogs.GameMenu"
local I18N = require "engine.I18N"
package.loaded["mod.dialogs.LoadGame"] = {findLatestCompatibleSave=function() end}
package.loaded["mod.dialogs.GraphicMode"] = {}
package.loaded["mod.dialogs.FontSelect"] = {}
assert(loadfile("game/modules/tome/dialogs/GameOptions.lua"))("mod.dialogs.GameOptions")
local Options = package.loaded["mod.dialogs.GameOptions"]
local function top() return game.dialogs[#game.dialogs] end
local function find(d, field, value)
	for _, item in ipairs(d.list) do if item[field] == value then return item end end
end

local now = 1000
local function touch(d, u, dy)
	local x,y = d.display_x+u.x+math.floor(u.ui.w/2), d.display_y+u.y+math.floor(u.ui.h/2)
	assert(d.mouse:getZone("dialog_body").touch_resolver(x,y).widget == u.ui)
	Touch:onMouseHandlerChanged(d.mouse)
	Touch:onTouch(d.mouse, 1,x,y,0,0,1,false,false,1,now)
	if dy then
		y = y+dy
		Touch:onTouchMotion(d.mouse, 1,x,y,0,dy,1,1,now+50)
	end
	Touch:onTouch(d.mouse, 1,x,y,0,0,0,true,false,1,now+100)
	now = now+500
end

util.isAndroid = function() return true end
util.isMobileOffline = function() return true end
require("engine.FontPackage").forceId = function() end
fs.exists = function(path) return path:find("/data/locales/engine/",1,true) ~= nil end
util.loadfilemods = function(path,env)
	return setfenv(assert(loadfile("game/engines/default"..path)),env)
end
local calls, waits = 0, 0
local function picker() calls = calls+1 return true end
core.game.importSavesArchive = picker
savefile_pipe = {forceWait=function() waits=waits+1 end}
for _, locale in ipairs{"zh_hans","zh_hant","en_US"} do
	reset(800,440,1,true,locale,170)
	scaleWrapping(require("engine.ui.Base").font)
	if locale ~= "en_US" then I18N:loadLocale("/data/locales/engine/"..locale..".lua") end
	I18N:setLocale(locale)
	game.__mod_info = {short_name="boot"}
	local main = Main.new()
	game:registerDialog(main)
	assert(find(main,"name",_t"Options")).fct()
	local menu = top()
	local function open(item)
		local before = #game.dialogs
		item.fct()
		local d = top()
		assert(#game.dialogs == before+1 and d.no_outside_close)
		local back, choose = d.uis[2].ui, d.uis[3].ui
		assert(d:getFocus()==back and back.text==_t"Cancel" and choose.text==_t"Choose File")
		local text = d.uis[1].ui.text
		assert(text:find("ZIP") and text:match(".+\n\n.+\n\n.+"))
		assert((choose.text=="Choose File") == (locale=="en_US"))
		assert((text:find("Example",1,true) ~= nil) == (locale=="en_US"))
		for _,word in ipairs{"trusted","Characters","progress","backup"} do
			assert((text:find(word,1,true) ~= nil) == (locale=="en_US"))
		end
		return d
	end
	local boot = assert(find(menu,"_key","import_saves"))
	local d = open(boot)
	press(d,"_RETURN")
	assert(top()==menu)
	d = open(boot)
	press(d,"_TAB")
	assert(d:getFocus()==d.uis[3].ui)
	press(d,"_ESCAPE")
	d.uis[3].ui.fct()
	assert(top()==menu)
	d = open(boot)
	local u = d.uis[3]
	d.mouse:receiveMouseMotion(nil,d.display_x+u.x+10,d.display_y+u.y+10,1,1)
	assert(d._last_mouse_ui==u and d:getFocus()==d.uis[2].ui)
	press(d,"_RETURN")
	assert(top()==menu and calls==0 and waits==0)
	d=open(boot)
	press(d,"_RIGHT")
	assert(d:getFocus()==d.uis[3].ui)
	press(d,"_LEFT")
	assert(d:getFocus()==d.uis[2].ui)
	press(d,"_RETURN")
	assert(top()==menu and calls==0 and waits==0)
	d=open(boot)
	touch(d,d.uis[2])
	assert(top()==menu and calls==0 and waits==0)
	d = open(boot)
	for _,size in ipairs{{360,640},{800,440},{320,240}} do
		resize(unpack(size))
		d:reclampToSafeArea()
		local body, back, choose = unpack(d.uis)
		assert(d.display_y>=0 and d.display_y+d.h<=game.h and d.display_x>=0 and d.display_x+d.w<=game.w)
		assert(d.title_tex.w<=d.iw)
		assert(body.ui.h%body.ui.font_h==0 and body.ui.h>=body.ui.font_h)
		for _,b in ipairs{back,choose} do
			assert(b.y>=body.y+body.ui.h and b.y+b.ui.h<=d.h and b.x>=0 and b.x+b.ui.w<=d.w)
		end
		assert(back.x+back.ui.w<=choose.x or back.y+back.ui.h<=choose.y)
		choose.ui.key:triggerVirtual("ACCEPT")
		assert(top()==d and calls==0)
	end
	local shrunk = d.uis[1].ui
	assert(shrunk.scrollbar and shrunk.scrollbar.max>0)
	assert(shrunk.font_h==27)
	for _,row in ipairs(shrunk.list) do
		assert(row.w==shrunk.font:size(row.text) and row.w<=shrunk.w-shrunk.scrollbar.w)
	end
	touch(d,d.uis[1],-shrunk.max_display)
	assert(shrunk.scrollbar.pos+shrunk.h==shrunk.max_display)
	local last = shrunk.list[shrunk.max]
	assert(last.text~="" and shrunk.text:sub(-#last.text)==last.text)
	assert(d.uis[1].y+shrunk.h<=math.min(d.uis[2].y,d.uis[3].y))
	d:setFocus(d.uis[3].ui)
	press(d,"_RETURN")
	assert(top()==menu and calls==0 and waits==0)
	d=open(boot)
	local body = d.uis[1].ui
	assert(body.scrollbar and body.scrollbar.max>0)
	touch(d,d.uis[1],-body.max_display)
	assert(body.scrollbar.pos+body.h==body.max_display)
	touch(d,d.uis[3],-60)
	assert(top()==d and calls==0 and waits==0)
	touch(d,d.uis[3])
	d.uis[3].ui.fct()
	assert(top()==main and calls==1 and waits==1)
	resize(800,440)
	game.__mod_info.short_name="tome"
	local gm = Menu.new({"resume","save"})
	game:registerDialog(gm)
	local action = assert(find(gm,"_key","import_saves"))
	savefile_pipe.saving=true
	d=open(action)
	touch(d,d.uis[3])
	assert(top()~=gm and top()~=d and calls==1 and waits==2)
	game:unregisterDialog(top())
	assert(top()==gm)
	savefile_pipe.saving=false
	d=open(action)
	touch(d,d.uis[3])
	assert(top()==main and calls==2 and waits==3)
	local go=setmetatable({c_desc={w=300,h=200}}, {__index=Options})
	go:generateListMobile()
	local settings=assert(find(go,"id","mobile_import_saves"))
	core.game.importSavesArchive=nil
	d=open(settings)
	touch(d,d.uis[3])
	assert(top()~=main and top()~=d and calls==2 and waits==4)
	game:unregisterDialog(top())
	core.game.importSavesArchive=picker
	d=open(settings)
	touch(d,d.uis[3])
	assert(top()==main and calls==3 and waits==5)
	core.game.importSavesArchive=function() calls=calls+1 return false end
	d=open(settings)
	touch(d,d.uis[3])
	assert(top()~=main and top()~=d and calls==4 and waits==6)
	game:unregisterDialog(top())
	assert(top()==main)
	core.game.importSavesArchive=picker
	for _,busy in ipairs{true,false} do
		savefile_pipe.saving=busy
		d=open(settings)
		press(d,busy and "_RIGHT" or "_TAB")
		assert(d:getFocus()==d.uis[3].ui)
		if not busy then
			resize(320,240)
			d:reclampToSafeArea()
			assert(d:getFocus()==d.uis[3].ui)
		end
		press(d,"_RETURN")
		press(d,"_RETURN")
		if busy then
			assert(top()~=main and top()~=d and calls==4 and waits==7)
			game:unregisterDialog(top())
		else
			assert(top()==main and calls==5 and waits==8)
		end
	end
	calls,waits=0,0
end
reset(1024,768,1,false)
util.isAndroid=function() return false end
util.isMobileOffline=function() return false end
assert(not find(Menu.new({"resume","import_saves"}),"_key","import_saves"))
local legacy=require("engine.ui.Dialog"):yesnoPopup("Test","Test",function() end)
assert(legacy:getFocus().text==_t"Yes")
print("Batch 147 import warning passed")
