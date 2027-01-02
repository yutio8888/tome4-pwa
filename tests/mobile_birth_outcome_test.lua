-- Use the existing headless Birther setup with two adjacent playable leaves.
local f = assert(io.open("tests/mobile_birth_basics_139_test.lua"))
local setup = assert(f:read("*a"):match("^(.-)local d = create%(%)"))
f:close()
local create, tap = assert(loadstring(setup..[[
	return create()
end
return run, tap
]]))()
local d = create(1280, 720, 1, true, "en_US", 100)
game:registerDialog(d)
d:setMobileTab(2)
d:setMobileRaceClassMode("class")
local w = d.c_class
-- Keep descriptor writes and event handling real, omit unrelated content packs.
d.updateDescriptors = function() end
d.updateDesc = function() end
w:setList{
	{name="One", basename=("One"):toTString(), id="One", pid="Warrior"},
	{name="Two", basename=("Two"):toTString(), id="Two", pid="Warrior"},
}
tap(d, w, 5)
assert(d.descriptors_by_type.subclass == "One")
tap(d, w, w.fh - 1, 2)
local keptClass = d.descriptors_by_type.subclass == "One"
tap(d, w, w.fh + 1)
assert(d.descriptors_by_type.subclass == "Two")

d:setMobileRaceClassMode("race")
d.generateClasses = function() end
w = d.c_race
w:setList{
	{name="First", basename=("First"):toTString(), id="First", pid="Human"},
	{name="Second", basename=("Second"):toTString(), id="Second", pid="Human"},
}
tap(d, w, 5)
assert(d.descriptors_by_type.subrace == "First")
tap(d, w, w.fh - 1, 2)
local keptRace = d.descriptors_by_type.subrace == "First"
tap(d, w, w.fh + 1)
assert(d.descriptors_by_type.subrace == "Second")
assert(keptClass and keptRace, ("cross-row tap preserved subclass=%s subrace=%s"):format(tostring(keptClass), tostring(keptRace)))
io.write("Birth selection PASS\n")
