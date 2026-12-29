-- Disposable add-on. Create a predictable adjacent target in a new game,
-- then observe the regular touch handlers without resuming any coroutine.
local class = require "engine.class"
class:bindHook("ToME:load", function()
	local Player = require "mod.class.Player"
	local NPC = require "mod.class.NPC"
	local Mobile = require "mod.class.uiset.Mobile"
	local Sheet = require "mod.dialogs.CharacterSheet"
	local details = require "mod.class.uiset.MobileMonsterInfo"
	local dummy
	local wait = Player.waitTurn
	function Player:waitTurn(...)
		if self ~= game.player then return wait(self, ...) end
		local tid = self.T_STUNNING_BLOW_ASSAULT
		if dummy or self.mobile_autofight_talent then
			assert(self.mobile_autofight_mode == "talent" and self.mobile_autofight_talent == tid)
			local cd = self:isTalentCoolingDown(tid)
			assert(cd and cd > 0, "missing cooldown after confirmation")
			print(dummy and "QA hook cooldown" or "QA hook resumed cooldown", cd)
			return
		end
		local map = game.level.map
		local skipped = 0
		for z = 0, map.zdepth - 1 do
			if not map._z_cb_active[z] then skipped = skipped + 1 end
		end
		assert(skipped > 0, "empty layers all active in the campaign")
		local x, y = util.findFreeGrid(self.x, self.y, 1, true, {[map.ACTOR]=true, [map.TRAP]=true})
		assert(x and y, "no space for a dummy")
		dummy = NPC.new{
			name="Practice", type="training", subtype="dummy", faction="enemies",
			display="T", color=colors.GREY, image="npc/lure.png", desc="Practice",
			level_range={1, 1}, max_life=10000, life_rating=0, never_move=1,
		}
		dummy:resolve()
		dummy:resolve(nil, true)
		game.zone:addEntity(game.level, dummy, "actor", x, y)
		dummy.energy.value = -100000
		assert(self:reactionToward(dummy) < 0)
		local t = dummy:getTalentFromId(dummy.T_FEARLESS_CLEAVE)
		dummy.talents[t.id] = 5
		dummy:setTalentTypeMastery(t.type[1], 1.3)
		for id, expected in pairs{
			T_STUNNING_BLOW_ASSAULT="震慑目标 8 回合",
			T_PRECISE_STRIKES="仅凭公开的技能信息无法显示",
		} do
			local talent = dummy:getTalentFromId(id)
			local body = details.sheetTalentDetails(dummy,
				{id=id, talent=talent, name=talent.name, raw_level=5, eff_level=6.5}, false)
			assert(body:find(expected, 1, true), id.." "..body)
		end
		-- Auto-accepting a lone melee target would skip the aiming gesture.
		config.settings.tome.immediate_melee_keys = false
		self.mobile_autofight_mode = "talent"
		self.mobile_autofight_talent = tid
		assert(self:knowTalent(tid))
		self:playerFOV()
		self:setTarget(dummy)
		game.uiset._autofight_hostile_cache = nil
		game:registerDialog(Sheet.new(dummy, nil, {tx=x, ty=y}))
		print("QA hook dummy ready")
	end
	local tooltip = Sheet.showMobileTooltip
	function Sheet:showMobileTooltip(...)
		local res = tooltip(self, ...)
		if self.actor == dummy then
			local text = self._mobile_tooltip_dialog._tooltip_text
			assert(text:find("Lv.6.5", 1, true) and text:find("×1.30", 1, true)
				and text:find("145% 武器伤害", 1, true), text)
			print("QA hook public tooltip PASS")
		end
		return res
	end
	local fight = Mobile.performAutoFight
	function Mobile:performAutoFight(...)
		local used = fight(self, ...)
		if self._af_aim and self._af_aim.co == game.target_co then
			print("QA hook own aim", self._af_aim.tid)
		end
		return used
	end
	local post = Player.postUseTalent
	function Player:postUseTalent(t, ok, ...)
		if self == game.player and ok and t.id == self.T_STUNNING_BLOW_ASSAULT then
			print("QA hook confirmed", t.id)
		end
		return post(self, t, ok, ...)
	end
end)
