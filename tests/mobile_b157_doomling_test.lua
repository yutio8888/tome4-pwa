-- Real descriptor assembly, creation gate and overwrite check. Never create a save.
local reset = assert(loadfile("tests/mobile_dialogs_qol_86_test.lua"))("popup_fixture")
reset(800,480,1.5,true,"en_US",100)
package.loaded["engine.Map"] = {zdepth=4}
for _,name in ipairs{"engine.Tiles","engine.NameGenerator","engine.NameGenerator2","engine.Savefile",
	"engine.Module","engine.CharacterVaultSave","mod.class.Object","mod.dialogs.OptionTree","engine.Shader"} do
	package.loaded[name] = {}
end
_G.__uids = {}
require "engine.Entity"
table.serialize = function() return "" end
require("engine.Birther").birth_descriptor_def.subclass = {}
local Birther = require "mod.dialogs.Birther"
local Dialog = require "engine.ui.Dialog"
local addon = {short_name="race-doomling",addon_version={1,1,1}}
game.__mod_info = {addons={["race-doomling"]=addon}}
local selected = {base="Base",world="Maj'Eyal",difficulty="Normal",permadeath="Adventure",
	sex="Male",race="Halfling",subrace="Doomling",class="Warrior",subclass="Berserker"}
local defs = {}
local function define(kind,name,copy)
	defs[kind] = defs[kind] or {}
	defs[kind][name] = {type=kind,name=name,copy=copy}
end
for k,v in pairs(selected) do define(k,v) end
defs.world["Maj'Eyal"].game_state = {campaign_name="maj-eyal"}
defs.race.Halfling.copy = {starting_zone="trollmire"}
local zone = "ashes-urhrok+searing-halls"
local start = {starting_zone=zone,_forbid_start_override=true,subtype="doomling"}
define("subrace","Doomling",start)
define("subrace","Other",{starting_zone=zone})
define("difficulty","Tutorial")
for _,world in ipairs{"Infinite","Arena","Custom"} do define("world",world) end
local button = {}
local d = Birther.castAs{is_mobile=true,_can_play=true,c_name={text="Same Name"},c_ok=button,c_options={},
	ui_by_ui={[button]={}},actor_base={},actor={},descriptors_by_type=selected,birth_descriptor_def=defs}
local present, probes, confirm, warning, cancelled
local path = "/data-ashes-urhrok/zones/searing-halls/zone.lua"
function fs.exists(file)
	if file == path then probes = probes+1 return present end
	assert(file == "/save/Same_Name/game.teag",file)
	return true
end
function Dialog:yesnoPopup(title)
	assert(title == "Overwrite character?")
	confirm = confirm+1
end
function Dialog:simplePopup(title,text)
	assert(not warning and title ~= "")
	warning = text
end
local function attempt(block,probe,mode)
	d:updateDescriptors()
	local choices,cosmetics = d.descriptors_by_type,{}
	d.selected_cosmetic_options = cosmetics
	probes,confirm,warning,cancelled = 0,0,nil,0
	d:atEnd(mode or "created",function() cancelled = cancelled+1 end)
	assert(confirm == (block and 0 or 1),"unexpected overwrite prompt")
	assert(cancelled == (block and 1 or 0))
	assert(probes == (probe and 1 or 0))
	assert(d.c_name.text=="Same Name" and d.descriptors_by_type==choices and d.selected_cosmetic_options==cosmetics)
	assert(d.actor ~= d.actor_base and d._can_play)
	if block then assert(warning:find("Ashes of Urh'Rok",1,true)) else assert(not warning) end
end
present = false
attempt(true,true)
assert(warning:find("install") and warning:find("enable") and warning:find("another race"))
util.isZhHans = function() return true end
attempt(true,true)
assert(warning:find("安装") and warning:find("启用") and warning:find("种族"))
present = true
attempt(false,true)
present = false
attempt(false,false,"loaded")
d.is_mobile = false
attempt(false,false)
d.is_mobile = true
for _,world in ipairs{"Infinite","Arena","Custom"} do selected.world=world attempt(false,false) end
selected.world = "Maj'Eyal"
selected.difficulty = "Tutorial"
attempt(false,false)
selected.difficulty = "Normal"
selected.subrace = "Other"
attempt(false,false)
selected.subrace = "Doomling"
start.starting_zone = "custom"
attempt(false,false)
start.starting_zone = zone
local function unknown() error("must not simulate startup") end
for _,override in ipairs{{starting_zone="elsewhere"},{before_starting_zone=unknown},{class_start_check=unknown},
	{_forbid_start_override=false}} do
	defs.subclass.Berserker.copy = override
	attempt(false,false)
end
defs.subclass.Berserker.copy = nil
defs.world["Maj'Eyal"].game_state.campaign_name = "custom"
attempt(false,false)
defs.world["Maj'Eyal"].game_state.campaign_name = "maj-eyal"
d.actor_base.before_starting_zone = unknown
attempt(false,false)
d.actor_base.before_starting_zone = nil
-- A stock class callback respects the override lock. A replacement with the
-- same descriptor name has unknown behavior. Neither callback may run here.
local stock = assert(loadstring('error("unexpected startup")',"@/data/birth/classes/mage.lua"))
define("subclass","Archmage",{class_start_check=stock})
selected.subclass = "Archmage"
attempt(true,true)
defs.subclass.Archmage.copy.class_start_check = unknown
attempt(false,false)
selected.subclass = "Berserker"
addon.addon_version = {1,1,2}
attempt(false,false)
game.__mod_info.addons = {}
attempt(false,false)
print("PASS mobile Doomling creation gate")
