-- Run in the actual game's new-character dialog with a fresh browser profile.
-- Inspect the existing unlocks without granting any in the test add-on.
local class = require "engine.class"
class:bindHook("ToME:extraBirthOptions", function(self)
	local Birther = require "mod.dialogs.Birther"
	local build = profile.mod.allow_build
	assert(util.isBrowser() and not util.isAndroid())
	assert(not profile.auth and not profile:canMTXN())
	local count, total = self:countBirthUnlocks()
	assert(count > 0 and count == total, ("Unlocked %d/%d"):format(count, total))
	for _, key in ipairs{"campaign_infinite_dungeon", "campaign_arena", "difficulty_madness",
		"mage", "undead_skeleton", "adventurer", "wanderer", "rogue_poisons",
		"birth_transmo_chest", "birth_zigur_sacrifice", "cosmetic_race_human_redhead"} do
		assert(build[key] and self:isAllowedBuild(key), key)
		assert(rawget(build, key) == nil, "Unexpected stored unlock: "..key)
	end
	-- Unlock events must not write a record or open a redundant dialog.
	assert(not self:setAllowedBuild("mage", true))
	assert(rawget(build, "mage") == nil)
	local open, hidden = 0, 0
	for _, d in ipairs(Birther.birth_descriptor_def) do
		if d.locked then
			local lock = Birther:getLock(d)
			if d.name == "Construct" or d.name == "Runic Golem" then
				assert(lock == "hide", d.name)
				hidden = hidden + 1
			else
				assert(lock == false, "Still locked: "..d.type.." / "..d.name)
				open = open + 1
			end
		end
	end
	assert(open > 0 and hidden == 2)
	assert(not Birther:getLock(assert(Birther:getBirthDescriptor("permadeath", "Exploration"))))
	print("QA hook unlocks PASS", count, total, open, hidden)
end)
