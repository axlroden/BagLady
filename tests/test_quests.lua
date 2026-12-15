local ADDON, ns, T = ...
local S = WoW.state
local C, Q, D = ns.modules.Customers, ns.modules.Quests, ns.Data
local g = ns.db.global

-- Stubs this file needs on top of wowstub.lua: real-looking player GUIDs, the
-- raid roster's zone column, and a record of the addon messages sent.
local GUIDS = { player = "Player-1-0000000A", party1 = "Player-1-00ABCDEF", party2 = "Player-1-00000C0D", raid1 = "Player-1-00ABCDEF" }
function UnitGUID(unit) return S.units[unit] and GUIDS[unit] or nil end
local raidZones = {}
function GetRaidRosterInfo(i)
	local u = S.units["raid" .. i]
	if not u then return nil end
	return u.name, 0, 1, u.level or 60, u.class, u.class, raidZones[i], true
end
local out = {}
ns.BL.SendCommMessage = function(_, prefix, text, channel, target)
	out[#out + 1] = { prefix = prefix, text = text, channel = channel, target = target }
end
local function Sent(prefix)
	local list = {}
	for _, m in ipairs(out) do if m.prefix == prefix then list[#list + 1] = m end end
	return list
end

local BOB = { name = "Bob", surname = "Builder", class = "MAGE", faction = "Alliance", level = 20 }
local SOLO = { name = "Solo", class = "PRIEST", faction = "Alliance", level = 15 }

local function Sources(on)
	for _, key in ipairs({ "unitQuest", "naowh", "questie", "attune" }) do ns.Set("quests." .. key, on[key] or false) end
end

-- A party with Bob (a customer) and Solo (not one), everything else clean.
local function Setup(on)
	wipe(g.customers); wipe(g.removed); wipe(g.blacklist)
	ns.Set("service.priceMode", "TIP")
	ns.Set("requests.autoAddGroup", false)
	Sources(on or {})
	for unit in pairs(S.units) do if unit ~= "player" then S.units[unit] = nil end end
	wipe(S.unitQuests)
	S.inRaid, S.inGroup = false, false
	WoW.Fire("GROUP_ROSTER_UPDATE")
	S.inGroup = true
	S.units.party1, S.units.party2 = BOB, SOLO
	_G.QuestieLoader = nil
	local entry = C.Upsert("Bob Builder", {}, "whisper")
	WoW.Fire("GROUP_ROSTER_UPDATE")
	WoW.Advance(2)
	wipe(out)
	return entry
end

-- An addon message as the game delivers it. Unreadable payloads go straight
-- to the addon's own handler: the AceComm library listening on the same event
-- is not what is being tested.
local function Addon(prefix, text, channel, sender)
	if ns.Readable(prefix, text, channel, sender) then
		WoW.Fire("CHAT_MSG_ADDON", prefix, text, channel, sender)
	else
		ns.BL:Dispatch("CHAT_MSG_ADDON", prefix, text, channel, sender)
	end
end

T.test("ScanUnit: the held quest gives the station", function()
	local entry = Setup({ unitQuest = true })
	local want = { [79008] = 1, [79192] = 2, [79980] = 2, [79974] = 3, [79975] = 4, [79976] = 4 }
	for quest, station in pairs(want) do
		C.SetStation(entry.key, 1, "manual"); C.SetStation(entry.key, 1, "whisper")
		entry.source = "whisper"
		S.unitQuests.party1 = { [quest] = true }
		T.eq({ Q.ScanUnit("party1") }, { station, "unitquest" }, "quest " .. quest)
		T.eq(entry.station, station); T.eq(entry.quest, quest)
		if station > 1 then T.eq(entry.source, "unitquest") end
	end
	-- two quests held: the furthest counts
	S.unitQuests.party1 = { [79192] = true, [79974] = true }
	T.eq((Q.ScanUnit("party1")), 3)
	-- the other faction's first step isn't looked at for an Alliance unit
	S.unitQuests.party1 = { [79007] = true }
	T.eq(Q.ScanUnit("party1"), nil)
	-- holding nothing says nothing
	S.unitQuests.party1 = {}
	T.eq(Q.ScanUnit("party1"), nil)
	T.eq(entry.station, 3, "and changes nothing")
end)

T.test("ScanUnit: secrets, errors, strangers and the switch", function()
	local entry = Setup({ unitQuest = true })
	S.unitQuests.party1 = WoW.SECRET
	T.eq(Q.ScanUnit("party1"), nil)
	S.unitQuests.party1 = "error"
	T.eq(Q.ScanUnit("party1"), nil)
	T.eq(Q.ScanUnit(WoW.SECRET), nil); T.eq(Q.ScanUnit(nil), nil); T.eq(Q.ScanUnit("party4"), nil)
	T.eq(entry.station, 1)
	local had = C_QuestLog.IsUnitOnQuest
	C_QuestLog.IsUnitOnQuest = nil
	T.eq(Q.ScanUnit("party1"), nil, "no such API: nothing")
	C_QuestLog.IsUnitOnQuest = had

	-- a group member who isn't a customer is read but never added
	S.unitQuests.party2 = { [79974] = true }
	T.eq((Q.ScanUnit("party2")), 3)
	T.eq(C.Count(), 1)

	S.unitQuests.party1 = { [79974] = true }
	ns.Set("quests.unitQuest", false)
	T.eq(Q.ScanUnit("party1"), nil)
	T.eq(Q.Scan(), 0); T.eq(entry.station, 1)
	ns.Set("quests.unitQuest", true)
	T.eq(Q.Scan(), 1); T.eq(entry.station, 3)
	T.eq(Q.Scan(), 0, "nothing new the second time")
end)

T.test("unitquest outranks addon data but not the operator or a summon", function()
	local entry = Setup({ unitQuest = true })
	C.SetStation(entry.key, 4, "manual")
	S.unitQuests.party1 = { [79192] = true }
	Q.Scan()
	T.eq(entry.station, 4); T.eq(entry.source, "manual")
	T.eq(entry.quest, 79192, "the quest seen is still noted")
end)

T.test("the scan runs on its ticker, on roster changes and on quest log changes", function()
	local entry = Setup({ unitQuest = true })
	ns.Set("quests.interval", 10)
	S.unitQuests.party1 = { [79192] = true }
	WoW.Advance(11)
	T.eq(entry.station, 2)

	S.unitQuests.party1 = { [79974] = true }
	WoW.Fire("UNIT_QUEST_LOG_CHANGED", "party1")
	WoW.Fire("UNIT_QUEST_LOG_CHANGED", WoW.SECRET)
	WoW.Fire("UNIT_QUEST_LOG_CHANGED", "player")
	WoW.Advance(1)
	T.eq(entry.station, 3)

	S.unitQuests.party1 = { [79975] = true }
	WoW.Fire("GROUP_ROSTER_UPDATE")
	WoW.Advance(2)
	T.eq(entry.station, 4)

	-- a shorter interval takes effect
	ns.Set("quests.interval", 2)
	C.SetStation(entry.key, 1, "manual"); entry.source = "whisper"
	WoW.Advance(3)
	T.eq(entry.station, 4)
	ns.Set("quests.interval", 10)
end)

T.test("ParseNaowh", function()
	local guid, quests = Q.ParseNaowh("1 Player-1-00ABCDEF 79975:;123:o1/5,i0/3;79192:-")
	T.eq(guid, "Player-1-00ABCDEF")
	T.eq(quests, { [79975] = true, [123] = true, [79192] = false })
	guid, quests = Q.ParseNaowh("1 Player-1-00ABCDEF ")
	T.eq(guid, "Player-1-00ABCDEF"); T.eq(quests, {})
	T.eq(Q.ParseNaowh("1 ? Player-1-00ABCDEF"), nil, "a request, not a log")
	T.eq(Q.ParseNaowh("2 Player-1-00ABCDEF 79975:"), nil, "another version")
	T.eq(Q.ParseNaowh("1 Bob 79975:"), nil)
	T.eq(Q.ParseNaowh("1 Player-1-00ABCDEF"), nil)
	T.eq(Q.ParseNaowh(""), nil); T.eq(Q.ParseNaowh(nil), nil); T.eq(Q.ParseNaowh(WoW.SECRET), nil); T.eq(Q.ParseNaowh(42), nil)
	local many = {}
	for i = 1, 80 do many[i] = i .. ":" end
	T.eq(Q.ParseNaowh("1 Player-1-00ABCDEF " .. table.concat(many, ";")), nil, "too many quests")
end)

T.test("NaowhQuests messages move the sender's station", function()
	local entry = Setup({ naowh = true })
	Addon("NaowhQuests", "1 Player-1-00ABCDEF 79980:;555:o1/5", "PARTY", "Bob-Builder")
	T.eq(entry.station, 2); T.eq(entry.source, "addon"); T.eq(entry.quest, 79980)
	-- later messages only carry what changed
	Addon("NaowhQuests", "1 Player-1-00ABCDEF 79980:-;79974:", "PARTY", "Bob Builder")
	T.eq(entry.station, 3); T.eq(entry.quest, 79974)
	-- a quest handed in says nothing by itself
	Addon("NaowhQuests", "1 Player-1-00ABCDEF 79974:-", "PARTY", "Bob-Builder")
	T.eq(entry.station, 3)
	T.eq(Q.Scan(), 0)

	-- someone else's GUID, a stranger's GUID, the wrong channel, unreadable payloads
	Addon("NaowhQuests", "1 Player-1-00ABCDEF 79975:", "PARTY", "Solo")
	Addon("NaowhQuests", "1 Player-1-0BADBAD0 79975:", "PARTY", "Bob-Builder")
	Addon("NaowhQuests", "1 Player-1-00ABCDEF 79975:", "WHISPER", "Bob-Builder")
	Addon("NaowhQuests", "1 Player-1-00ABCDEF 79975:", "GUILD", "Bob-Builder")
	Addon("NaowhQuests", WoW.SECRET, "PARTY", "Bob-Builder")
	Addon("NaowhQuests", "1 Player-1-00ABCDEF 79975:", "PARTY", WoW.SECRET)
	Addon(WoW.SECRET, "1 Player-1-00ABCDEF 79975:", "PARTY", "Bob-Builder")
	Addon("NaowhQuests", "garbage", "PARTY", "Bob-Builder")
	T.eq(entry.station, 3)

	-- the log is kept for the next scan, and dropped when they leave
	C.SetStation(entry.key, 1, "manual"); entry.source = "whisper"
	Addon("NaowhQuests", "1 Player-1-00ABCDEF 79975:", "PARTY", "Bob-Builder")
	T.eq(entry.station, 4)
	C.SetStation(entry.key, 1, "manual"); entry.source = "whisper"
	T.eq(Q.Scan(), 1); T.eq(entry.station, 4)
	S.units.party1 = nil
	WoW.Fire("GROUP_ROSTER_UPDATE"); WoW.Advance(2)
	S.units.party1 = BOB
	WoW.Fire("GROUP_ROSTER_UPDATE"); WoW.Advance(2)
	C.SetStation(entry.key, 1, "manual"); entry.source = "whisper"
	T.eq(Q.Scan(), 0); T.eq(entry.station, 1)

	ns.Set("quests.naowh", false)
	Addon("NaowhQuests", "1 Player-1-00ABCDEF 79975:", "PARTY", "Bob-Builder")
	T.eq(entry.station, 1)
end)

-- The ask: no FPS drops from unthrottled handlers. In a raid other addons send
-- many addon messages a second; Bag Lady's handlers leave on the prefix alone.
T.test("other addons' messages leave on the prefix", function()
	Setup({ naowh = true, attune = true })
	local reads, Readable = 0, ns.Readable
	ns.Readable = function(...) reads = reads + 1; return Readable(...) end
	WoW.Fire("CHAT_MSG_ADDON", "BigWigs", "V^1^390", "RAID", "Bob-Builder")
	WoW.Fire("CHAT_MSG_ADDON", "D5", "Bob-Builder\t1\tH", "RAID", "Bob-Builder")
	ns.Readable = Readable
	T.eq(reads, 0)
end)

T.test("a customer joining the party is asked for their quests once", function()
	Setup({})
	T.eq(#Sent("NaowhQuests"), 0, "switched off: no question")
	ns.Set("quests.naowh", true)
	WoW.Advance(40)
	Q.Scan(); Q.Scan()
	local asks = Sent("NaowhQuests")
	T.eq(#asks, 1)
	T.eq(asks[1].text, "1 ? Player-1-0000000A"); T.eq(asks[1].channel, "PARTY")
	WoW.Advance(60)
	Q.Scan()
	T.eq(#Sent("NaowhQuests"), 1, "not again for the same people")
	-- NaowhQuests doesn't talk in raids
	Setup({ naowh = true })
	wipe(out)
	S.inRaid = true
	S.units.raid1, S.units.party1, S.units.party2 = BOB, nil, nil
	WoW.Fire("GROUP_ROSTER_UPDATE"); WoW.Advance(40)
	Q.Scan()
	T.eq(#Sent("NaowhQuests"), 0)
	S.inRaid = false
end)

T.test("Questie's remote quest logs", function()
	local entry = Setup({ questie = true })
	local logs = { [79980] = { ["Bob Builder"] = {} }, [79975] = { ["Somebody Else"] = {} } }
	local asked = {}
	_G.QuestieLoader = { ImportModule = function(_, name) asked[#asked + 1] = name; return { remoteQuestLogs = logs } end }
	T.eq(Q.Scan(), 1)
	T.eq(entry.station, 2); T.eq(entry.source, "addon"); T.eq(entry.quest, 79980)
	T.eq(asked[1], "QuestieComms")
	-- the table is fetched again every time (Questie replaces it)
	logs = { [79974] = { ["Bob Builder-Forever"] = {} } }
	T.eq(Q.Scan(), 1); T.eq(entry.station, 3)

	-- anything odd about Questie is survived
	C.SetStation(entry.key, 1, "manual"); entry.source = "whisper"
	_G.QuestieLoader = { ImportModule = function() error("Questie broke") end }
	T.eq(Q.Scan(), 0)
	_G.QuestieLoader = { ImportModule = function() return { remoteQuestLogs = "nope" } end }
	T.eq(Q.Scan(), 0)
	_G.QuestieLoader = { ImportModule = function() return { remoteQuestLogs = { [79974] = "x", [79975] = { [5] = true } } } end }
	T.eq(Q.Scan(), 0)
	_G.QuestieLoader = "junk"
	T.eq(Q.Scan(), 0)
	T.eq(entry.station, 1)

	_G.QuestieLoader = { ImportModule = function() return { remoteQuestLogs = { [79975] = { ["Bob Builder"] = {} } } } end }
	ns.Set("quests.questie", false)
	T.eq(Q.Scan(), 0)
	_G.QuestieLoader = nil
end)

T.test("ParseAttune", function()
	T.eq({ Q.ParseAttune("Bob Builder|DONE|95-50") }, { "Bob Builder", "DONE", "95-50" })
	T.eq({ Q.ParseAttune("Bob Builder|OVER") }, { "Bob Builder", "OVER", "" })
	T.eq({ Q.ParseAttune("Bob Builder|OVER|") }, { "Bob Builder", "OVER", "" })
	local name, tag, rest = Q.ParseAttune("Bob Builder|TOON|male|MAGE|Human|20|0||1.2|None|None")
	T.eq(name, "Bob Builder"); T.eq(tag, "TOON"); T.eq(rest, "male|MAGE|Human|20|0||1.2|None|None")
	T.eq(Q.ParseAttune("SILENTSURVEY"), nil)
	T.eq(Q.ParseAttune("|DONE|95-50"), nil)
	T.eq(Q.ParseAttune(""), nil); T.eq(Q.ParseAttune(nil), nil); T.eq(Q.ParseAttune(WoW.SECRET), nil)
end)

T.test("Attune survey: request, reply and the station it gives", function()
	local entry = Setup({})
	entry.faction, entry.class, entry.level = nil, nil, nil
	T.eq(Q.Survey("Bob-Builder"), true)
	T.eq(Sent("Attune_Channel"), { { prefix = "Attune_Channel", text = "SILENTSURVEY", channel = "WHISPER", target = "Bob Builder" } })
	Addon("Attune_Channel", "Bob Builder|TOON|male|MAGE|Human|20|0||1.2|None|None", "WHISPER", "Bob-Builder")
	for _, key in ipairs({ "95-10", "95-20", "95-30", "95-40", "95-50", "95-60", "95-70", "12-30", "90-130" }) do
		Addon("Attune_Channel", "Bob Builder|DONE|" .. key, "WHISPER", "Bob-Builder")
	end
	T.eq(entry.station, 1, "nothing until the reply is complete")
	Addon("Attune_Channel", "Bob Builder|OVER", "WHISPER", "Bob-Builder")
	T.eq(entry.station, 3, "Scramble handed in: Wet Job is next")
	T.eq(entry.source, "addon"); T.eq(entry.faction, "Alliance"); T.eq(entry.class, "MAGE"); T.eq(entry.level, 20)

	-- the whole chain done
	Q.Survey("Bob Builder")
	Addon("Attune_Channel", "Bob Builder|DONE|95-130", "WHISPER", "Bob-Builder")
	Addon("Attune_Channel", "Bob Builder|OVER", "WHISPER", "Bob-Builder")
	T.eq(entry.station, 5); T.eq(entry.status, "finished")
end)

T.test("Attune survey: every step maps to the right station", function()
	local entry = Setup({})
	local want = { [20] = 1, [30] = 2, [40] = 2, [50] = 2, [60] = 2, [70] = 3, [80] = 3, [90] = 4, [100] = 4, [110] = 4, [120] = 4, [130] = 5, [140] = 5 }
	for step, station in pairs(want) do
		C.SetStation(entry.key, 1, "manual"); entry.source = "whisper"
		Q.Survey("Bob Builder")
		Addon("Attune_Channel", "Bob Builder|DONE|" .. D.AttuneKey("Alliance", step), "WHISPER", "Bob-Builder")
		Addon("Attune_Channel", "Bob Builder|OVER", "WHISPER", "Bob-Builder")
		T.eq(entry.station, station, "step " .. step)
	end
end)

T.test("Attune survey: only answers to our question count", function()
	local entry = Setup({})
	-- someone who was never asked
	local solo = C.Upsert("Solo", {}, "whisper")
	Addon("Attune_Channel", "Solo|DONE|95-110", "WHISPER", "Solo")
	Addon("Attune_Channel", "Solo|OVER", "WHISPER", "Solo")
	T.eq(solo.station, 1)
	Q.Survey("Bob Builder")
	-- someone else answering in Bob's name, Bob naming someone else, other channels, secrets
	Addon("Attune_Channel", "Bob Builder|DONE|95-110", "WHISPER", "Solo")
	Addon("Attune_Channel", "Solo|DONE|95-110", "WHISPER", "Bob-Builder")
	Addon("Attune_Channel", "Bob Builder|DONE|95-110", "GUILD", "Bob-Builder")
	Addon("Attune_Channel", WoW.SECRET, "WHISPER", "Bob-Builder")
	Addon("Attune_Channel", "Bob Builder|DONE|95-110", "WHISPER", WoW.SECRET)
	Addon("Attune_Channel", "SILENTSURVEY", "WHISPER", "Bob-Builder")
	Addon("Attune_Channel", "Bob Builder|OVER", "WHISPER", "Bob-Builder")
	T.eq(entry.station, 1)

	-- a reply whose end never arrives is used after a while
	Q.Survey("Bob Builder")
	Addon("Attune_Channel", "Bob Builder|DONE|95-90", "WHISPER", "Bob-Builder")
	T.eq(entry.station, 1)
	WoW.Advance(11)
	T.eq(entry.station, 4)

	-- steps of other attunements say nothing
	C.SetStation(entry.key, 2, "manual")
	Q.Survey("Bob Builder")
	Addon("Attune_Channel", "Bob Builder|DONE|12-30", "WHISPER", "Bob-Builder")
	Addon("Attune_Channel", "Bob Builder|OVER", "WHISPER", "Bob-Builder")
	T.eq(entry.station, 2)

	T.eq(Q.Survey(WoW.SECRET), false); T.eq(Q.Survey(""), false); T.eq(Q.Survey("Pytte Soulreaper"), false)
end)

T.test("a customer is surveyed once per session by the scan", function()
	Setup({})
	S.units.party3 = { name = "Fresh", surname = "Face", class = "ROGUE", faction = "Alliance", level = 14 }
	C.Upsert("Fresh Face", {}, "whisper")
	WoW.Fire("GROUP_ROSTER_UPDATE"); WoW.Advance(2)
	T.eq(#Sent("Attune_Channel"), 0, "switched off: no survey")
	ns.Set("quests.attune", true)
	Q.Scan(); Q.Scan()
	WoW.Advance(25)
	local surveys = Sent("Attune_Channel")
	T.eq(#surveys, 1); T.eq(surveys[1].target, "Fresh Face"); T.eq(surveys[1].text, "SILENTSURVEY")
	-- asking by hand still works
	Q.Survey("Fresh Face")
	T.eq(#Sent("Attune_Channel"), 2)
	ns.Set("quests.attune", false)
end)

T.test("Attune survey: someone without a quest stays at the start", function()
	local entry = Setup({})
	for step, station in pairs({ [10] = 0, [20] = 1 }) do
		C.SetStation(entry.key, 0, "manual"); entry.source = "whisper"
		Q.Survey("Bob Builder")
		Addon("Attune_Channel", "Bob Builder|DONE|" .. D.AttuneKey("Alliance", step), "WHISPER", "Bob-Builder")
		Addon("Attune_Channel", "Bob Builder|OVER", "WHISPER", "Bob-Builder")
		T.eq(entry.station, station, "step " .. step)
	end
end)

T.test("zone hint: where a grouped customer stands, without changing them", function()
	local entry = Setup({})
	S.inRaid = true
	S.units.party1, S.units.party2, S.units.raid1 = nil, nil, BOB
	WoW.Fire("GROUP_ROSTER_UPDATE"); WoW.Advance(2)
	raidZones[1] = "Loch Modan"
	T.eq({ Q.ZoneHint("Bob Builder") }, { 3, "Loch Modan" })
	raidZones[1] = "Hillsbrad Foothills"
	T.eq((Q.ZoneHint("Bob Builder")), 4)
	raidZones[1] = "The Barrens"
	T.eq((Q.ZoneHint("Bob Builder")), 1)
	raidZones[1] = "Westfall"
	S.mapID = 1
	T.eq((Q.ZoneHint("Bob Builder")), 0, "Westfall is where Alliance starts")
	raidZones[1] = WoW.SECRET
	T.eq(Q.ZoneHint("Bob Builder"), nil)
	raidZones[1] = "Stormwind City"
	T.eq(Q.ZoneHint("Bob Builder"), nil)
	T.eq(Q.ZoneHint("Nobody Here"), nil); T.eq(Q.ZoneHint(WoW.SECRET), nil); T.eq(Q.ZoneHint("Pytte Soulreaper"), nil)
	T.eq(entry.station, 1)
	S.inRaid, S.mapID = false, 1442
end)

T.test("Sources and AddonStatus for the options page", function()
	Setup({ unitQuest = true })
	local keys, byKey = {}, {}
	for i, s in ipairs(Q.Sources()) do keys[i] = s.key; byKey[s.key] = s end
	T.eq(keys, { "unitQuest", "naowh", "questie", "attune", "whisper", "summonAdvance" })
	T.eq(byKey.unitQuest.path, "quests.unitQuest"); T.eq(byKey.unitQuest.enabled, true); T.eq(byKey.unitQuest.available, true)
	T.eq(byKey.naowh.enabled, false); T.eq(byKey.questie.available, false)
	T.eq(byKey.whisper.enabled, ns.Get("quests.whisper"))
	for _, s in ipairs(Q.Sources()) do T.eq(type(s.label), "string") end

	local status = {}
	for _, a in ipairs(Q.AddonStatus()) do
		status[a.name] = a
		T.eq(type(a.text), "string")
	end
	T.eq(status.RestedXP.state, "na"); T.ok(status.RestedXP.text:find("not available on Forever", 1, true))
	T.eq(status.IsUnitOnQuest.state, "ok")
	T.eq(status.Questie.state, "off"); T.eq(status.Attune.state, "off"); T.eq(status.NaowhForever_Discovery.state, "off")
	Sources({ unitQuest = true, naowh = true, questie = true, attune = true })
	wipe(out)
	status = {}
	for _, a in ipairs(Q.AddonStatus()) do status[a.name] = a end
	T.eq(status.Questie.state, "missing"); T.eq(status.Attune.state, "missing")
	T.eq(status.NaowhForever_Discovery.state, "missing")
	WoW.loaded.Attune, WoW.loaded.NaowhForever_Discovery = true, true
	_G.QuestieLoader = { ImportModule = function() return { remoteQuestLogs = { [1] = {}, [2] = {}, [3] = {} } } end }
	status = {}
	for _, a in ipairs(Q.AddonStatus()) do status[a.name] = a end
	T.eq(status.Questie.state, "ok"); T.eq(status.Questie.text, "loaded, 3 remote logs")
	T.eq(status.Attune.state, "ok"); T.eq(status.NaowhForever_Discovery.state, "ok")
	local had = C_QuestLog.IsUnitOnQuest
	C_QuestLog.IsUnitOnQuest = nil
	T.eq(Q.AddonStatus()[1].state, "missing")
	C_QuestLog.IsUnitOnQuest = had
	_G.QuestieLoader, WoW.loaded.Attune, WoW.loaded.NaowhForever_Discovery = nil, nil, nil
	Sources({ unitQuest = true, naowh = true, questie = true, attune = true })
	ns.Set("service.priceMode", "SUMMON")
end)
