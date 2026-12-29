-- Keep the game save, quickbirth template and boot menu in agreement.
package.path = "game/engines/default/?.lua;" .. package.path
_G.class = require "engine.class"
package.loaded["engine.ui.Dialog"] = {}
_G.fs = {mkdir = function(path) assert(path == "/vault") end}

local Savefile = require "engine.Savefile"
local Vault = require "engine.CharacterVaultSave"
local function check(name, slot, template)
	local game = Savefile.new(name)
	local vault = Vault.new(name)
	assert(game.save_dir == "/save/"..slot.."/", game.save_dir)
	assert(vault.save_dir == "/vault/"..template.."/", vault.save_dir)
	assert(Savefile.shortName(game.short_name) == slot)
	assert(Savefile.shortName(vault.short_name, true) == template)
	return vault
end

-- Native save names, including ASCII case in the vault, are unchanged.
_G.util = {}
assert(not check("Rowan Oak", "rowan_oak", "Rowan_Oak").character_name)
_G.util.isBrowser = function() return false end
check("夏", "___", "___")

_G.util.isBrowser = function() return true end
check("Rowan Oak", "rowan_oak", "Rowan_Oak")
check("夏", "u_e5a48f", "u_e5a48f")
check("冬", "u_e586ac", "u_e586ac")
check(".", "u_2e", "u_2e")
check("..", "u_2e2e", "u_2e2e")
local name = ("🌲"):rep(25)
local id = "u_" .. ("f09f8cb2"):rep(25)
assert(check(name, id, id).character_name == name)
print("Campaign and vault save names passed")
