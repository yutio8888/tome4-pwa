-- Exercise the production hotkey display with measured and padded font lines.
local file=assert(io.open("tests/mobile_b158_frames_test.lua"))
local setup=assert(file:read("*a"):match("^(.-)local records, runs, last"))
file:close()
local Base,Icons=assert(loadstring(setup.."return Base,Icons","B158 frame fixture"))()
local function noop() end
Base.makeFrame=function() return {} end
Base.tryDrawFrameGrid=nil
Base.drawFrame=noop
core.display.drawQuadPart=noop
colors.WHITE={r=255,g=255,b=255}
local calls,slot,mode,cd,scale
local draws,cases,failed=0,0,0
local failures={}
local function check(ok,reason)
	if ok then return end
	if not failures[reason] then
		print("FAIL",reason,slot,mode,cd,scale)
		failures[reason]=true
	end
	failed=failed+1
end
local function record(tag,x,y,w,h)
	local q={x=math.floor(x)-7,y=math.floor(y)-9,w=math.floor(w),h=math.floor(h)}
	if util.isMobileUI() then
		check(q.x>=0 and q.y>=0 and q.w>0 and q.h>0 and q.x+q.w<=slot and q.y+q.h<=slot,"outside slot")
	end
	calls[tag]=calls[tag] or {}
	table.insert(calls[tag],q)
	return q
end
function core.display.newFont(_,size)
	local big=size==40
	local cw=big and 24*scale or 14*scale
	local h=math.ceil((big and 47 or 24)*scale)
	return {lineSkip=function() return h end,setStyle=noop,
		size=function(_,text) return math.ceil(#text*cw),h end,
		draw=function(self,text,width)
			draws=draws+1
			local tw,th=width+8,h+16
			if util.isMobileUI() then check(width>=self:size(text),"clipped raster") end
			return {{w=width,h=h,_tex_w=tw,_tex_h=th,_tex={
				toScreenFull=function(_,x,y,w,dh,rw,rh)
					record(big and "cd" or text,x,y,w,dh)
					if util.isMobileUI() then
						check(math.abs(math.floor(w)/rw-width/tw)<1e-8,"horizontal UV")
						check(math.abs(math.floor(dh)/rh-h/th)<1e-8,"vertical UV")
					end
				end}}}
		end}
end
local function quad(x,y,w,h,r,g,b)
	local tag=({[10]="auto",[62]="confirm",[12]="source",[14]="br",[6]="timer",
		[103]="digits",[115]="A",[235]="gold"})[r]
	if r==255 then tag=g==210 and "?" or "count" end
	if tag then record(tag,x,y,w,h) end
end
core.display.drawQuad=quad
local glyphs={
	["0"]={"111","101","101","101","111"}, ["4"]={"101","101","111","001","001"},
	["5"]={"111","100","111","001","111"}, ["6"]={"111","100","111","101","111"},
	["7"]={"111","001","010","010","010"}, ["8"]={"111","101","111","101","111"},
	["1"]={"010","110","010","010","111"}, ["2"]={"111","001","111","100","111"},
	["3"]={"111","001","111","001","111"}, ["9"]={"111","101","111","001","111"},
	["A"]={"010","101","111","101","101"}, ["?"]={"111","001","011","000","010"},
}
local function verifyInk(tag,label)
	local ink,x,y={},slot,slot
	for _,q in ipairs(calls[tag]) do
		x,y=math.min(x,q.x),math.min(y,q.y)
		for j=q.y,q.y+q.h-1 do for i=q.x,q.x+q.w-1 do ink[j*slot+i]=true end end
	end
	for row=0,4 do
		for i=1,#label do
			local bits=glyphs[label:sub(i,i)][row+1]
			for col=0,2 do
				local pos=(y+row)*slot+x+(i-1)*4+col
				assert((ink[pos] or false)==(bits:sub(col+1,col+1)=="1"),label)
				ink[pos]=nil
			end
		end
	end
	assert(not next(ink),"extra strokes")
end
local function disjoint(a,b)
	return a.x+a.w<=b.x or b.x+b.w<=a.x or a.y+a.h<=b.y or b.y+b.h<=a.y
end
local function yes() return true end
local talent={id="T",display_entity={toScreen=noop},
	iconOverlay=function() if mode=="overlay" then return "#RED#7#LAST#" end end}
local obj={getNumber=function() return mode=="stack" and 99 or 2 end,
	use_power={},power=1,max_power=200,getObjectCooldown=function() return cd end,
	isIdentified=yes,toScreen=function(_,_,x,y,w,h)
		if mode=="thumb" and slot>=32 then record("thumb",x,y,w,h) end
	end}
local actor={hotkey_page=1,hotkey={},talents_cd={},changed=true,findInAllInventories=function() return obj end,
	getTalentFromId=function() return talent end,isTalentAuto=function() return mode~="plain" end,
	isTalentConfirmable=function() return mode~="plain" end,preUseTalent=yes,
	isTalentCoolingDown=function() return cd end,getTalentCooldown=function() return 200 end}
local function run(d)
	local skill=mode=="marks" or mode=="overlay" or mode=="plain"
	obj.use_talent=mode=="thumb" and {id="T"} or nil
	actor.hotkey[1]={skill and "talent" or "inventory","T"}
	actor.talents_cd.T=cd
	calls={}
	d:toScreen()
	local item=d.items[1]
	assert(#d.items==1 and item.frame=="cooldown" and item.gtxt)
	check(item.gtxt.w>=item.gtxt.fw,"short cached line")
	if calls.digits then verifyInk("digits",tostring(cd)) else assert(calls.cd and #calls.cd==2) end
	local zones={calls.timer or calls.cd}
	if skill and mode~="plain" then
		assert(calls.A and calls["?"] and calls.auto and calls.confirm)
		if #calls.A>2 then verifyInk("A","A") end
		if #calls["?"]>2 then verifyInk("?","?") end
		table.insert(zones,calls.auto)
		table.insert(zones,calls.confirm)
	elseif not skill then
		assert(calls.source and calls.gold)
		if mode=="thumb" and slot>=32 then assert(calls.thumb) end
		table.insert(zones,calls.source)
	end
	if not skill or mode=="overlay" then
		local label=skill and "7" or mode=="stack" and "x99" or "x2"
		assert(item.badge_br_txt==label and calls.br)
		if calls.count then verifyInk("count",skill and label or label:sub(2)) else assert(calls[label]) end
		table.insert(zones,calls.br)
	end
	for i,a in ipairs(zones) do for j=1,i-1 do
		for _,p in ipairs(a) do for _,q in ipairs(zones[j]) do
			check(disjoint(p,q),j==1 and "cooldown overlap" or "badge overlap")
		end end
	end end
	local before=draws
	calls={}
	d:toScreen()
	assert(draws==before,"text cache miss")
	cases=cases+1
end
for _,ratio in ipairs{1,0.7} do
	scale=ratio
	for _,n in ipairs{16,20,24,25,26,27,28,29,30,31,32,36,40,48,53,56,59,60,64,71,72} do
		slot=n
		local d=Icons.new(actor,7,9,n,n,nil,nil,20,n-8,n-8)
		d:enableShadow(.6)
		for _,kind in ipairs{"plain","marks","overlay","stack","pair","thumb"} do
			mode=kind
			for _,value in ipairs{6,12,123} do cd=value; run(d) end
		end
	end
end
-- In the browser the frame pass runs separately, even with only one
-- occupied slot. Every label still needs the slot's absolute coordinates.
do
	local browser, batch = util.isBrowser, Base.drawFrameBatch
	local batches = 0
	util.isBrowser=yes
	Base.drawFrameBatch=function(_,_,cells,n)
		assert(n==1 and cells[1].x==7 and cells[1].y==9)
		batches=batches+1
	end
	actor.hotkey[1]={"talent","T"}
	scale,mode,cd=0.7,"marks",12
	actor.talents_cd.T=cd
	for _,n in ipairs{16,20,24,28,32,36,48,64} do
		slot=n
		local d=Icons.new(actor,7,9,n*2,n,nil,nil,20,n-8,n-8)
		d:enableShadow(.6)
		calls={}
		d:toScreen()
		assert(calls.auto and calls.confirm and (calls.cd or calls.digits))
		local cached=d.items
		game._tick_time_sliced=true
		calls={}
		d:toScreen()
		game._tick_time_sliced=nil
		assert(d.items==cached and calls.confirm and (calls.cd or calls.digits))
	end
	assert(batches==16)
	util.isBrowser,Base.drawFrameBatch=browser,batch
end
-- Open Art's borrowed-slot number occupies the top centre of the mask.
-- Both corners and the cooldown must leave it legible in the batched pass.
do
	local tiles=require "engine.Tiles"
	local browser, batch, old=util.isBrowser, Base.drawFrameBatch, core.browser
	local prefix, open=tiles.prefix, tiles.OPEN_ART_PREFIX
	util.isBrowser,Base.drawFrameBatch,core.browser=yes,noop,{}
	tiles.OPEN_ART_PREFIX="open_art/"
	talent.display_entity.image="talents/possession_talent_6.png"
	for _,n in ipairs{20,24,28,32,36,48,64} do
		slot=n
		local d=Icons.new(actor,7,9,n*2,n,nil,nil,20,n-8,n-8)
		d:enableShadow(.6)
		tiles.prefix=tiles.OPEN_ART_PREFIX
		calls={}
		d:toScreen()
		assert(d.items[1].numbered_mask)
		local inset=4+math.floor((n-8)*0.25)
		local brow={x=inset,y=4,w=n-inset*2,h=math.ceil((n-8)*0.45)}
		for _,group in ipairs{calls.auto,calls.confirm,calls.A,calls["?"],calls.timer or calls.cd} do
			for _,draw in ipairs(group) do check(disjoint(draw,brow),"covered mask "..n) end
		end
		tiles.prefix="original/"
		calls={}
		d:toScreen()
		assert(not d.items[1].numbered_mask)
	end
	talent.display_entity.image=nil
	tiles.prefix,tiles.OPEN_ART_PREFIX=prefix,open
	util.isBrowser,Base.drawFrameBatch,core.browser=browser,batch,old
end
-- Compare the actual badge strokes with the two later HUD highlight passes.
do
	local Mobile=require "class.uiset.Mobile"
	for _,preset in ipairs{"compact","dense"} do
		local hk=Mobile.computeLayout({x=0,y=0,w=298,h=240},{
			hud_layout="floating",hotbar_layout=preset,dp=function(v) return v end,
		}).hotkeys
		assert(hk.slot_s==16 and hk.icon_s==8, preset.." fallback "..hk.slot_s)
	end
	local zone={}
	local oldPlayer,oldMouse=game.player,game.mouse
	local frames,passes=0,0
	local ui=setmetatable({sizes={},layout={},_frames={btn_sel={}},
		_ensureAssets=noop,_syncPanContext=noop,updateLowHpGuard=noop,updateSustainWatch=noop,
		_drawPlayerCard=noop,_drawButton=noop,_syncOffscreenIndicatorZones=noop,
		_getOffscreenIndicators=function() return {} end,_placeContextPills=function() return {} end,
		_drawSustainDroppedToast=noop,isTargeting=yes}, {__index=Mobile})
	Base.drawFrame=function(_,frame)
		if frame==ui._frames.btn_sel then frames=frames+1 end
	end
	game.player=actor
	actor.isTalentActive=function() return false end
	game.mouse={getZone=function() return zone end}
	scale=1
	for _,n in ipairs{16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31,32,40,56,100} do
		slot=n
		ui.layout.hotkeys={x=7,y=9,w=n,h=n,cols=1,rows=1,slot_s=n}
		local d=Icons.new(actor,7,9,n,n,nil,nil,20,n-8,n-8)
		d:enableShadow(.6)
		for _,kind in ipairs{"marks","overlay","stack"} do
			mode=kind
			for _,value in ipairs{false,12} do
				cd=value or nil
				actor.hotkey[1]={kind=="stack" and "inventory" or "talent","T"}
				actor.talents_cd.T=cd
				actor.changed=true
				calls={}
				d:toScreen()
				if kind~="stack" then
					assert(calls.A and calls["?"])
					if #calls.A>2 then verifyInk("A","A") end
					if #calls["?"]>2 then verifyInk("?","?") end
				end
				if kind~="marks" then
					if calls.count then verifyInk("count",kind=="stack" and "99" or "7")
					else assert(calls[kind=="stack" and "x99" or "7"]) end
				end
				local ink=calls
				for _,pass in ipairs{"press","aim"} do
					calls={}
					core.display.drawQuad=function(x,y,w,h,r,g,b,a)
						if r==255 and ((g==220 and a==240) or (g==215 and a==245)) then
							record(g==220 and "press" or "aim",x,y,w,h)
						end
					end
					if pass=="press" then
						frames=0
						ui:displayHotkeys(1,0,0)
						zone.on_press(true,7+n/2,9+n/2)
						assert(ui._hk_pressed_slot==1)
						ui:displayHotkeys(1,0,0)
						zone.on_press(false)
						check(frames==(n>=24 and 1 or 0),"selection frame "..n)
					else
						ui._targeting_hotkey_slot=1
						ui:drawMobileOverlay()
					end
					core.display.drawQuad=quad
					passes=passes+1
					local border=assert(calls[pass])
					local bw=n<24 and 1 or 2
					local covered={}
					for _,q in ipairs(border) do
						for _,tag in ipairs{"A","?","count","digits","gold","7","x99"} do
							for _,stroke in ipairs(ink[tag] or {}) do
								check(disjoint(q,stroke),pass.." covers "..kind.." "..tag.." at "..n)
							end
						end
						for y=q.y,q.y+q.h-1 do for x=q.x,q.x+q.w-1 do covered[y*n+x]=true end end
					end
					for y=0,n-1 do for x=0,n-1 do
						local side=x<bw or x>=n-bw
						local edge=y<bw or y>=n-bw
						local cap=edge and (n>=20 or x<2 or x>=n-2)
						check((covered[y*n+x] or false)==(side or cap),pass.." border "..n)
					end end
				end
			end
		end
	end
	print("Highlight passes",passes)
	Base.drawFrame=noop
	game.player,game.mouse=oldPlayer,oldMouse
	actor.isTalentActive=nil
	scale=0.7
end
-- Missing quad support must still render the complete font lines.
slot,mode,cd=16,"overlay",123
local small=Icons.new(actor,7,9,16,16,nil,nil,20,8,8)
actor.hotkey[1]={"talent","T"}
actor.talents_cd.T=cd
core.display.drawQuad=nil
calls={}
small:toScreen()
assert(calls.A and calls["?"] and calls["7"] and calls.cd and small.items[1].gtxt.w>=small.items[1].gtxt.fw)
core.display.drawQuad=quad
-- Non-numeric overlays stay as text, including when the talent is ready.
talent.iconOverlay=function() return "3/4" end
actor.isTalentActive=function() return false end
cd=nil
calls={}
small:toScreen()
assert(calls["3/4"] and disjoint(calls.br[1],calls.confirm[1]) and not small.items[1].gtxt)
cd=123
actor.talents_cd.T=cd
actor.hotkey[1]={"inventory","T"}
util.isMobileUI=function() return false end
colors.ANTIQUE_WHITE=colors.WHITE
game.key={findBoundKeys=function() return "1" end,formatKeyString=function() return "1" end}
local desktop=Icons.new(actor,7,9,32,32,nil,nil,20,24,24)
desktop.surface.erase=noop
calls={}
desktop:toScreen()
local first=desktop.items[1]
assert(first.key and first.gtxt.w==32 and not first.badge_br and not first.sub_entity)
assert(calls.cd[1].w==32)
print("Mobile badge cases",cases,"failed checks",failed)
assert(failed==0)
