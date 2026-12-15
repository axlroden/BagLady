local ADDON, ns, T = ...
local UI = ns.UI
local parent = CreateFrame("Frame", nil, UIParent)

T.test("kit basics", function()
	local theme = UI.Theme()
	for _, key in ipairs({ "bg", "panel", "line", "fg", "muted", "accent" }) do T.ok(theme[key] and theme[key].r, key) end
	T.eq(UI.Hex({ r = 1, g = 0, b = 0.5 }), "|cffff0080")
	local clicked
	local b = UI.Button(parent, "Go", 80, 24, function(_, button) clicked = button end, true, "tip")
	b:Click("LeftButton")
	T.eq(clicked, "LeftButton")
	b:SetDisabled(true); clicked = nil; b:Click()
	T.eq(clicked, nil)
	local a, c = UI.ButtonRow(parent, 0, 0, 200, 24, { { "A" }, { "B" } })
	T.ok(a and c)
	local value = true
	local toggle = UI.Toggle(parent, "On", function() return value end, function(v) value = v end)
	toggle:Click()
	T.eq(value, false)
	local card = UI.Card(parent, "Title", -10, 100)
	T.ok(card.note)
	T.ok(UI.Dropdown(parent, 120, 24, { { 1, "One" } }, function() return 1 end, function() end))
	T.ok(UI.Box(parent))
end)

T.test("theme follows NaowhForever live", function()
	local painted
	UI.Paint(function(theme) painted = theme end)
	T.eq(painted, UI.Theme())
	local own = { bg = { r = 0, g = 0, b = 0 }, panel = { r = 0, g = 0, b = 0 }, line = { r = 0, g = 0, b = 0 },
		fg = { r = 1, g = 1, b = 1 }, muted = { r = 0.5, g = 0.5, b = 0.5 }, accent = { r = 1, g = 0, b = 0 } }
	NaowhForever = { THEME = own, UIFontPath = function() return "Fonts\\Naowh.ttf" end }
	UI.RepaintAll()
	T.eq(painted, own)
	T.eq(UI.FontPath(false), "Fonts\\Naowh.ttf")
	NaowhForever = nil
	UI.RepaintAll()
	T.ok(painted ~= own)
end)

T.test("Field commits on focus loss", function()
	local saved, stored = nil, "start"
	local box = UI.Field(parent, 100, 24, function(_, text) saved = text end, function() return stored end)
	box:Refresh(); T.eq(box:GetText(), "start")
	box:SetFocus(); box:SetText("typed"); box:ClearFocus()
	T.eq(saved, "typed")
end)

T.test("Slider", function()
	local value, sets = 100, 0
	local s = UI.Slider(parent, 240, { min = 50, max = 200, step = 5, get = function() return value end,
		set = function(v) value = v; sets = sets + 1 end, format = function(v) return v .. "%" end })
	T.eq(s.box:GetText(), "100%")
	value = 150; s:Refresh(); T.eq(s.box:GetText(), "150%")
	-- typing a value: snapped to the step and clamped
	s.box:SetFocus(); s.box:SetText("123%"); s.box:ClearFocus()
	T.eq(value, 125); T.eq(s.box:GetText(), "125%")
	s.box:SetFocus(); s.box:SetText("999"); s.box:ClearFocus()
	T.eq(value, 200)
	s.box:SetFocus(); s.box:SetText("abc"); s.box:ClearFocus()
	T.eq(value, 200); T.eq(s.box:GetText(), "200%")
	-- mouse wheel
	s.track:Run("OnMouseWheel", -1); T.eq(value, 195)
	s.track:Run("OnMouseWheel", 1); s.track:Run("OnMouseWheel", 1); T.eq(value, 200)
	-- dragging: the stub's track starts at x = 0 and is 240 - 54 - 10 wide
	WoW.state.cursorX, WoW.state.mouseDown = 88, true
	s.track:Run("OnMouseDown"); T.eq(value, 125)
	-- the box follows the cursor at once; set() waits until 0.1 s after the press
	WoW.state.cursorX = 0; s.track:Run("OnUpdate"); T.eq(s.box:GetText(), "50%"); T.eq(value, 125)
	WoW.Advance(0.1); T.eq(value, 50)
	WoW.state.mouseDown = false; s.track:Run("OnUpdate")
	T.eq(s.track:GetScript("OnUpdate"), nil)
	-- live = false: set() only on release
	value, sets = 100, 0
	local lazy = UI.Slider(parent, 240, { min = 50, max = 200, step = 5, live = false, get = function() return value end,
		set = function(v) value = v; sets = sets + 1 end })
	WoW.state.cursorX, WoW.state.mouseDown = 176, true
	lazy.track:Run("OnMouseDown"); T.eq(value, 100); T.eq(lazy.box:GetText(), "200")
	WoW.state.mouseDown = false; lazy.track:Run("OnMouseUp")
	T.eq(value, 200); T.eq(sets, 1)
	lazy:SetRange(0, 10, 1); lazy:SetDisabled(true)
	lazy.track:Run("OnMouseWheel", -1); T.eq(value, 200)
	-- fractional steps don't pick up float noise
	local f = 1
	local frac = UI.Slider(parent, 240, { min = 0.5, max = 2, step = 0.05, get = function() return f end, set = function(v) f = v end })
	frac.track:Run("OnMouseWheel", 1); T.eq(f, 1.05)
	frac.track:Run("OnMouseWheel", 1); T.eq(f, 1.1)
end)

-- The ask: no FPS drops. Each set() saves a setting and repaints every open
-- window, which a drag must not do on every frame.
T.test("a live slider drag sets at most ten times a second and ends on the cursor", function()
	local value, sets = 100, 0
	-- the stub's track is 240 - 54 - 10 = 176 wide: the value is the cursor's x
	local s = UI.Slider(parent, 240, { min = 0, max = 176, step = 1, get = function() return value end,
		set = function(v) value = v; sets = sets + 1 end })
	WoW.state.cursorX, WoW.state.mouseDown = 0, true
	s.track:Run("OnMouseDown")
	local pressed, pressSets = value, sets
	for frame = 1, 60 do                       -- one second at 60 frames a second
		WoW.state.cursorX = frame * 2
		WoW.Advance(1 / 60)
	end
	local shown, dragSets = s.box:GetText(), sets
	WoW.Advance(0.2)                           -- held still: the last value lands
	local held, heldSets = value, sets
	WoW.state.mouseDown = false; WoW.Advance(0.1)
	T.eq({ pressed, pressSets }, { 0, 1 }, "the press applies at once")
	T.eq(shown, "120")
	T.ok(dragSets <= 11, "set " .. dragSets .. " times in one second")
	T.eq(held, 120)
	T.eq(s.track:GetScript("OnUpdate"), nil)
	T.eq(sets, heldSets, "release: nothing left to set")
end)

T.test("Tabs", function()
	local picked = {}
	local tabs = UI.Tabs(parent, { { "ALL", "All" }, { "1", "Barrens" }, { "DONE", "Done" } }, function(key) picked[#picked + 1] = key end)
	T.eq(tabs:Selected(), "ALL")
	T.ok(tabs.buttons.ALL.primary); T.no(tabs.buttons["1"].primary)
	T.ok(tabs:Select("1"))
	T.eq(picked, { "1" }); T.ok(tabs.buttons["1"].primary); T.no(tabs.buttons.ALL.primary)
	tabs:Select("1"); T.eq(#picked, 1, "selecting the same tab again doesn't fire")
	tabs:Select("DONE", true); T.eq(#picked, 1, "silent"); T.eq(tabs:Selected(), "DONE")
	T.no(tabs:Select("nope")); T.eq(tabs:Selected(), "DONE")
	tabs.buttons.ALL:Click(); T.eq(picked, { "1", "ALL" })
	tabs:SetText("1", "Barrens (3)"); T.eq(tabs.buttons["1"].label:GetText(), "Barrens (3)")
	T.ok(tabs:GetWidth() > 0)
	local even = UI.Tabs(parent, { { "a", "A" }, { "b", "B" }, { "c", "C" } }, nil, { width = 300 })
	T.eq(even:GetWidth(), 300)
	T.eq(even.buttons.a:GetWidth() + even.buttons.b:GetWidth() + even.buttons.c:GetWidth() + 8, 300)
end)

T.test("ScrollList pools rows", function()
	local built = 0
	local list = UI.ScrollList(parent, 20, { build = function(row) built = built + 1; row.text = UI.Text(row, 12, "fg") end })
	list:SetSize(200, 60)
	list:SetEmptyText("Nobody here")
	local function Paint(row, item) row.text:SetText(item) end
	T.ok(list:Update({ "a", "b", "c", "d", "e" }, Paint))
	T.eq(built, 5); T.eq(list.count, 5); T.eq(list.child:GetHeight(), 100)
	T.eq(list.rows[3].text:GetText(), "c"); T.ok(list.rows[5]:IsShown()); T.no(list.empty:IsShown())
	T.ok(list:Update({ "x", "y" }, Paint))
	T.eq(built, 5, "rows are reused"); T.eq(list.rows[1].text:GetText(), "x")
	T.ok(list.rows[2]:IsShown()); T.no(list.rows[3]:IsShown()); T.eq(list.rows[3].item, nil)
	list:Update({}, Paint); T.ok(list.empty:IsShown())
	-- wheel scrolling stays inside the content
	list:Update({ "a", "b", "c", "d", "e" }, Paint)
	list:Run("OnMouseWheel", -1); T.eq(list:GetVerticalScroll(), 40)
	list:Run("OnMouseWheel", -1); T.eq(list:GetVerticalScroll(), 40)
	list:Run("OnMouseWheel", 1); list:Run("OnMouseWheel", 1); T.eq(list:GetVerticalScroll(), 0)
	list:Update({ "a" }, Paint); T.eq(list:GetVerticalScroll(), 0)
end)

T.test("ScrollList with secure rows waits for combat to end", function()
	local list = UI.ScrollList(parent, 24, { template = "SecureActionButtonTemplate", build = function(row) row.text = UI.Text(row, 12, "fg") end })
	list:SetSize(200, 48)
	T.ok(list.secure)
	local bob, ann, cid = { name = "Bob" }, { name = "Ann" }, { name = "Cid" }
	local function Paint(row, item, _, inCombat)
		row.text:SetText(item.name)
		if not inCombat then row:SetAttribute("unit", item.name) end
	end
	T.ok(list:Update({ bob, ann }, Paint))
	T.eq(list.rows[1]:GetAttribute("unit"), "Bob")

	WoW.SetCombat(true)
	bob.name = "Bob!"
	T.no(list:Update({ cid, bob, ann }, Paint), "can't re-fill in combat")
	T.ok(list.dirty)
	T.eq(#list.rows, 2, "no rows created in combat")
	T.eq(list.rows[1].text:GetText(), "Bob!", "rows on screen repaint with the item they had")
	T.eq(list.rows[1]:GetAttribute("unit"), "Bob", "attributes untouched")
	T.eq(list:Row(3), nil)
	T.no(list:SetCount(1)); T.ok(list.rows[2]:IsShown())
	T.no(list:ScrollTo(10))
	list:Run("OnMouseWheel", -1); T.eq(list:GetVerticalScroll(), 0)

	WoW.SetCombat(false)
	T.no(list.dirty)
	T.eq(#list.rows, 3); T.eq(list.rows[1]:GetAttribute("unit"), "Cid"); T.eq(list.rows[2].text:GetText(), "Bob!")
	T.ok(list.rows[3]:IsShown())

	-- with o.refresh the owner re-fills instead
	local refreshed = 0
	local own = UI.ScrollList(parent, 24, { template = "SecureActionButtonTemplate", refresh = function() refreshed = refreshed + 1 end })
	own:Update({ bob }, function() end)
	WoW.SetCombat(true)
	own:Update({ bob, ann }, function() end); own:Update({ ann }, function() end)
	WoW.SetCombat(false)
	T.eq(refreshed, 1)
end)

T.test("AfterCombat", function()
	local ran = {}
	T.eq(UI.AfterCombat("now", function() ran[#ran + 1] = "now"; return "result" end), "result")
	WoW.SetCombat(true)
	UI.AfterCombat("job", function() ran[#ran + 1] = "first" end)
	UI.AfterCombat("job", function() ran[#ran + 1] = "second" end)
	ns.AfterCombat("other", function() ran[#ran + 1] = "other" end)
	T.eq(ran, { "now" })
	WoW.SetCombat(false)
	T.eq(ran, { "now", "second", "other" })
	WoW.SetCombat(true); WoW.SetCombat(false)
	T.eq(#ran, 3, "jobs run once")
end)

T.test("Pips", function()
	local pips = UI.Pips(parent, 4, 8)
	T.eq(#pips.pips, 4); T.eq(pips:GetWidth(), 4 * 8 + 3 * 3)
	pips:Set(3)
	T.eq(pips.states, { "done", "done", "current", "pending" })
	pips:Set(5); T.eq(pips.states, { "done", "done", "done", "done" })
	pips:Set({ "done", "bad", "pending", "pending" }); T.eq(pips.states[2], "bad")
	pips:Set(2); T.eq(pips.states, { "done", "current", "pending", "pending" })
	local clicks = {}
	pips:OnClick(function(i, button) clicks[#clicks + 1] = i .. button end)
	pips.pips[3]:Click("LeftButton"); pips.pips[1]:Click("RightButton")
	T.eq(clicks, { "3LeftButton", "1RightButton" })
	local asked
	pips:SetTip(function(i, state) asked = i .. state; return "Station " .. i end)
	pips.pips[2]:Run("OnEnter"); T.eq(asked, "2current"); pips.pips[2]:Run("OnLeave")
	local made = UI.Pips(parent, 4, 10, { onClick = function(i) clicks[#clicks + 1] = "o" .. i end, tip = "plain" })
	made.pips[4]:Click(); T.eq(clicks[#clicks], "o4")
	made.pips[4]:Run("OnEnter"); made.pips[4]:Run("OnLeave")
end)

T.test("MultiLineField", function()
	local stored, changes = "Hello {name}", {}
	local field = UI.MultiLineField(parent, 300, 60, function(_, text) stored = text end, function() return stored end,
		{ counter = true, limit = 20, onChange = function(text) changes[#changes + 1] = text end })
	T.eq(field:GetText(), "Hello {name}"); T.eq(field.counter:GetText(), "12 / 20")
	field.edit:SetFocus()
	field.edit:SetText("one\ntwo")
	T.eq(field:GetText(), "one two", "line breaks become spaces")
	field.edit:SetText(string.rep("x", 25)); T.eq(field.counter:GetText(), "25 / 20")
	field.edit:Run("OnTextChanged", true); T.eq(changes, { string.rep("x", 25) })
	field.edit:Run("OnEnterPressed")
	T.eq(stored, string.rep("x", 25)); T.no(field.edit:HasFocus())
	-- Esc reverts
	field.edit:SetFocus(); field.edit:SetText("discard me"); field.edit:Run("OnEscapePressed")
	T.eq(stored, string.rep("x", 25)); T.eq(field:GetText(), string.rep("x", 25))
	-- a custom counter (e.g. the expanded preview's bytes)
	local counted = UI.MultiLineField(parent, 300, 60, function() end, function() return "abc" end,
		{ counter = true, count = function(text) return #text + 100 end })
	T.eq(counted.counter:GetText(), "103 / 255")
	counted:SetText("abcd"); T.eq(counted.counter:GetText(), "104 / 255")
	counted:SetDisabled(true); T.ok(counted.disabled)
	T.ok(UI.MultiLineField(parent, 100, 40, function() end))
end)

T.test("Window: scale, opacity and Esc follow their getters", function()
	local scale, esc, pos = 1.5, true, nil
	local win = UI.Window("BagLadyTestWindow", 300, 200, {
		title = { "Bag", "Lady" }, getPos = function() return pos end, setPos = function(p) pos = p end,
		place = function(f) f:SetPoint("CENTER") end, unlocked = function() return true end,
		combatLocked = true, scale = function() return scale end, escClose = function() return esc end,
		alpha = function() return 0.8 end, onCog = function() end,
	})
	T.eq(win:GetScale(), 1.5); T.ok(tContains(UISpecialFrames, "BagLadyTestWindow"))
	T.ok(win.subtitle and win.footLeft and win.footRight and win.close and win.cog and win.title)
	T.ok(win.secureKids)
	scale = 0.8; UI.RepaintAll(); T.eq(win:GetScale(), 0.8)
	scale = 99; UI.RepaintAll(); T.eq(win:GetScale(), 3)

	WoW.SetCombat(true)
	T.no(tContains(UISpecialFrames, "BagLadyTestWindow"), "Esc can't close a secure window in combat")
	scale = 1.2; UI.RepaintAll()
	T.eq(win:GetScale(), 3, "not rescaled in combat"); T.ok(UI.repaintPending)
	win:Show(); win.close:Click(); T.ok(win:IsShown(), "can't be closed in combat")
	WoW.SetCombat(false)
	T.eq(win:GetScale(), 1.2); T.no(UI.repaintPending)
	T.ok(tContains(UISpecialFrames, "BagLadyTestWindow"))
	win.close:Click(); T.no(win:IsShown())

	esc = false; UI.RepaintAll(); T.no(tContains(UISpecialFrames, "BagLadyTestWindow"))
	esc = true; UI.RepaintAll(); UI.RepaintAll()
	local n = 0
	for _, name in ipairs(UISpecialFrames) do if name == "BagLadyTestWindow" then n = n + 1 end end
	T.eq(n, 1)

	-- a plain window scales in combat too
	local free = UI.Window("BagLadyTestOptions", 300, 200, {
		title = { "Bag Lady", "Settings" }, getPos = function() end, setPos = function() end,
		place = function(f) f:SetPoint("CENTER") end, unlocked = function() return true end,
		scale = function() return scale end, escClose = true,
	})
	WoW.SetCombat(true); scale = 0.6; UI.RepaintAll(); T.eq(free:GetScale(), 0.6)
	T.ok(tContains(UISpecialFrames, "BagLadyTestOptions"))
	WoW.SetCombat(false)
end)

T.test("Arm needs two clicks", function()
	local fired = 0
	local btn = UI.Button(parent, "Wipe", 80, 24)
	UI.Arm(btn, "Sure?", "Wipe", function() fired = fired + 1 end)
	T.eq(fired, 0); T.eq(btn.label:GetText(), "Sure?")
	UI.Arm(btn, "Sure?", "Wipe", function() fired = fired + 1 end)
	T.eq(fired, 1)
	UI.Arm(btn, "Sure?", "Wipe", function() fired = fired + 1 end)
	WoW.Advance(4)
	T.eq(btn.label:GetText(), "Wipe"); T.no(btn.armed)
end)
