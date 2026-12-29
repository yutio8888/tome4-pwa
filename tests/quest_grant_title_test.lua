-- Dynamic quests like escort-duty assign their title in on_grant on the
-- live engine.Quest instance. The original definition still has name="".
package.path = "game/engines/default/?.lua;game/modules/tome/?.lua;" .. package.path
_G.class = require "engine.class"
_G._t = function(text) return text end
local mobile = false
_G.util = {isMobileUI=function() return mobile end}

local actor = require "class.interface.ActorPartyQuest"
local popup = require "class.interface.PlayerQuestPopup"
local player = {hasQuest=actor.hasQuest, questPopup=popup.questPopup, on_quest_grant=popup.on_quest_grant}
function player:check(hook, quest) return self[hook](self, quest) end

local log, news, pending, message
_G.game = {
	turn = 10, player = player, party = {findMember = function() return player end},
	logPlayer = function(_, text, title) log, message = title, text end,
	bignews = {saySimple = function(_, _, _, title) news = title end},
	onTickEndGet = function() return pending end,
	onTickEnd = function(_, f) pending = f end,
}
_G.config = {settings={tome={quest_popup=false}}}
local title = "Escort: injured seer (level 3 of Trollmire)"
local template = {id="escort-duty-trollmire-3", name="", desc="Escort",
	on_grant=function(self) self.name = title end}
actor.grantQuest(player, template)
assert(template.name == "")
assert(player:hasQuest(template.id).name == title)
assert(log == title, "the log did not use the initialized quest title")
assert(message:find("Press 'j'", 1, true))
assert(news == title and not pending, "compact notification did not use the title")

config.settings.tome.quest_popup = true
mobile = true
news = nil
actor.grantQuest(player, {id="static", name="A fixed title", desc="quest"})
assert(log == "A fixed title" and not news and pending)
assert(message:find("Menu → Quest Log", 1, true))
print("Quest title, compact notification and popup passed")
