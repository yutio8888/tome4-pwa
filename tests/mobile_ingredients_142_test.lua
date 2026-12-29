-- Observe the real TextzoneList draw input before the headless font wraps it.
local reset, resize = assert(loadfile("tests/mobile_dialogs_qol_86_test.lua"))("popup_fixture")
local Ingredients = require "mod.dialogs.ShowIngredients"
local Base = require "engine.ui.Base"
local I18N = require "engine.I18N"
local first = "驱动骨巨人的魔法消散后，它的遗骸便化作了尘土。"
local second = "也许只是你的错觉，但这些尘土偶尔似乎还会自己动弹。"
local body = first .. second
local party = {ingredients={1}}
function party:getIngredient()
	return {name="Ash", type="Organ", desc=body,
		display_entity={getDisplayString=function() return tstring{{"uid",71}} end}}
end

reset(1280,720,2.5,true,"zh_hans",140)
I18N:setLocale("zh_hans")
local native = true
core.display.getBreakTextAllCharacter = function() return native end
local font = Base.font
local draw, size = font.draw, font.size
local rendered, width, draws, measures = nil, nil, 0, 0
function font:draw(text, w, ...)
	local paragraph = text:match("\n\n#ANTIQUE_WHITE#(.*)")
	if paragraph then rendered, width, draws = paragraph, w, draws+1 end
	return draw(self,text,w,...)
end
function font:size(text)
	measures = measures+1
	return size(self,text)
end

local d = Ingredients.new(party)
game:registerDialog(d)
local t, row = d.c_desc, d.c_list.list[1]
assert(t.cur_item == row and width == t.fw-t.scrollbar.w)
assert(rendered == first.."\n"..second and font:size(first)<width and font:size(second)<width)
local count, calls = draws, measures
d:select(row)
assert(draws == count and measures == calls)

local function check(input, expected)
	local item = setmetatable({desc=input}, {__index=row})
	local before = draws
	d:select(item)
	assert(draws == before+1 and rendered == (expected or input), rendered)
	assert(item.desc == input)
end
local a, b = "當操縱骨巨人的魔法力量消散後，塵歸塵，土歸土！", "也許是你的幻覺，但是它似乎偶爾會自行移動起來。"
config.settings.locale = "zh_hant"
check(a..b, a.."\n"..b)
check("「"..a.."」"..b, "「"..a.."」\n"..b)
config.settings.locale = "zh_hans"
check(first:gsub("。","？")..second, first:gsub("。","？").."\n"..second)
check(first)
check(first.."\n"..second)
check("#GREEN#"..body.."#LAST#")
check(tstring{body}, body)
check(first.."English"..second)
check(("English words "):rep(8))
check(body:rep(4))
check(first.."，"..second)
check("短。"..second..second, "短。"..second.."\n"..second)
check("短。"..("长"):rep(38).."。")
check(("长"):rep(38).."。短。")
check((body:gsub("。","，")))
native = false
local Text = require "mod.dialogs.MobileDialogText"
check(body, Text.wrapWords(font, body, width-font:size(" ")))
native = true
config.settings.locale = "en_US"
check(body)
config.settings.locale = "zh_hans"

-- The full line can use the last pixel. A proposed split needs headroom
-- on both sides, even when the scrollbar would otherwise hide the overflow.
local measured = font.size
local widths = {[body]=width, [first]=width-1, [second]=width-1}
function font:size(text)
	if widths[text] then return widths[text], self:height() end
	return measured(self,text)
end
check(body)
widths[body], widths[first] = width+10, width
check(body)
widths[first], widths[second] = width-1, width+1
check(body)
widths[second] = width-1
check(body, first.."\n"..second)
font.size = measured
count, calls = draws, measures
d:select(row)
assert(draws == count and measures == calls)
resize(800,480)
d:reclampToSafeArea()
assert(t.cur_item == row and draws > count and font:size(second)>width and rendered == body)
game:unregisterDialog(d)
print("Mobile ingredients 142 passed")
