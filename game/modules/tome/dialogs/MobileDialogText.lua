-- ToME - Tales of Maj'Eyal
-- Copyright (C) 2009 - 2019 Nicolas Casalini
--
-- This program is free software: you can redistribute it and/or modify
-- it under the terms of the GNU General Public License as published by
-- the Free Software Foundation, either version 3 of the License, or
-- (at your option) any later version.
--
-- This program is distributed in the hope that it will be useful,
-- but WITHOUT ANY WARRANTY; without even the implied warranty of
-- MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
-- GNU General Public License for more details.
--
-- You should have received a copy of the GNU General Public License
-- along with this program.  If not, see <http://www.gnu.org/licenses/>.
--
-- Nicolas Casalini "DarkGod"
-- darkgod@te4.org

local Text = {}

function Text.fit(font, text, width)
	if font:size(text) <= width then return text end
	text = text:gsub("#[^#]+#", "")
	if font:size(text) <= width then return text end
	local prefix = ""
	for glyph in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
		if font:size(prefix .. glyph .. "...") > width then break end
		prefix = prefix .. glyph
	end
	return prefix .. "..."
end

-- In word-wrapping locales the native font renderer clips a single word
-- wider than its surface. Break only those words, at UTF-8 boundaries.
function Text.wrapWords(font, text, width)
	if core.display.getBreakTextAllCharacter and core.display.getBreakTextAllCharacter() then return text end
	return (text:gsub("%S+", function(word)
		if font:size(word) <= width then return word end
		local lines, line, at = {}, "", 1
		while at <= #word do
			-- Color and UID directives must survive intact across line breaks.
			local glyph = word:match("^#[^#]+#", at) or word:match("^.[\128-\191]*", at)
			at = at + #glyph
			if line ~= "" and font:size(line .. glyph) > width then
				lines[#lines+1], line = line, ""
			end
			line = line .. glyph
		end
		lines[#lines+1] = line
		return table.concat(lines, "\n")
	end))
end

return Text
