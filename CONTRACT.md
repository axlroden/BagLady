# Bag Lady - module contract

Everything a module may rely on: the foundation (`UI.lua`, `Core.lua`, `Data.lua`) and the
module APIs in section 7, as implemented. Keep this file in step when an API changes.

Load order (toc): `embeds.xml`, `UI.lua`, `Core.lua`, `Data.lua`, `Customers.lua`,
`Quests.lua`, `Sync.lua`, `Requests.lua`, `Payments.lua`, `Summon.lua`, `Ads.lua`,
`MainWindow.lua`, `Options.lua`.

Every file starts with `local ADDON, ns = ...`. Lua 5.1. Tabs for indentation. Style as in
PytteLock (short comment above each function saying what it is for, no banners beyond the
`--====` section rules).

---

## 1. Hard rules

1. **Secure frames and combat.** Never `Show`, `Hide`, `SetPoint`, `SetSize`, `SetScale`,
   `SetParent`, `SetAttribute` or create/scroll secure frames (or frames that hold them) while
   `InCombatLockdown()`. Set a dirty flag and redo the work on `PLAYER_REGEN_ENABLED`, or use
   `ns.AfterCombat(key, fn)`. `UI.ScrollList` and `UI.Window{combatLocked=true}` already follow
   this; text and colour changes on rows are fine in combat.
2. **Secret values.** Chat text, senders, spell ids and unit names from events can be secret
   in combat. Check `ns.Readable(a, b, ...)` before comparing, concatenating or indexing with
   them; drop the event when it is false. Use `ns.IsSecret(v)` for single values.
3. **Quest lookups on others** go through `ns.UnitOnQuest(unit, questID)` (pcall + secret
   guard inside). It returns `true`, `false` or `nil` (= unknown). Never call
   `C_QuestLog.IsUnitOnQuest` directly.
4. **Chat out** only through `ns.Send`, `ns.Whisper`, `ns.Announce`. Public lines (CHANNEL,
   and SAY/YELL outdoors) are only ever sent from the operator's click: either
   `ns.Send(msg, type, target, true)` inside an `OnClick`, or queued by `ns.Send` and released
   by `ns.FlushPending()` inside an `OnClick`. Never call `SendChatMessage` yourself. Advertising
   (any channel, GUILD included) is sent by click only. The automatic whispers of Requests
   (`messages.reply`, `queue`, `invite`, `blacklisted`) only go to people who **whispered us
   first this session** - a request seen in say, yell, group or guild chat gets none - at most
   one per sender per `requests.replyCooldown` and five per sender per hour.
5. **No Blizzard options panel.** Settings live in the addon's own window (`Options.lua`).
6. **Settings** are read with `ns.Get(path)` and written with `ns.Set(path, value)` only
   (window positions are the one exception: write `ns.db.profile.pos` / `optionsPos` directly,
   as the `setPos` callbacks do). Do not cache setting values across calls.
7. **Customer data lives in `ns.db.global`** and is written only by its owning module (see
   section 3.2). Other modules go through the owner's API.
8. **Timestamps** that are saved or synced use `ns.Now()` (server time, the same on every
   account). `GetTime()` is only for timers inside one session.
9. **Module calls.** Public module functions are plain functions called with a dot:
   `ns.modules.Customers.Get(key)`. Only the lifecycle hooks are methods (`M:Init()`,
   `M:Enable()`, `M:Apply()`). Do not call other modules while your file loads; resolve
   `ns.modules.X` when you need it (in `Init`, `Enable` or later), and guard calls into modules
   that load after you or that a test may leave out: `local S = ns.modules.Summon; if S then ... end`
   or `ns.Call("Summon", "Shards")`.
10. **Names.** Store and compare players by `ns.NameKey(name)`; show `entry.name`
    ("First Surname"); whisper through `ns.Whisper(entry.name, ...)`.
11. No comments or metadata that mention how the code was written.

---

## 2. Core (`ns`)

### 2.1 Fields

| Field | Meaning |
|---|---|
| `ns.BL` | The AceAddon object ("BagLady") with AceConsole, AceEvent, AceComm, AceSerializer mixed in. Sync uses `ns.BL:RegisterComm`, `:SendCommMessage`, `:Serialize`, `:Deserialize`. Do not call `ns.BL:RegisterEvent` - use `ns.On`. |
| `ns.ADDON` | `"BagLady"` |
| `ns.db` | AceDB object (`BagLadyDB`): `ns.db.profile`, `ns.db.global`, `ns.db.char`. Available from `M:Init()` on, not at file load. |
| `ns.UI` | The UI kit (section 5). |
| `ns.Data` | Chain data (section 4). |
| `ns.modules` | `ns.modules.<Name>` = module table. `ns.moduleList` = the same in load order. |
| `ns.defaults` | AceDB defaults (section 3). |
| `ns.TAG` | Coloured "Bag Lady" for prints. |
| `ns.COMM_PREFIX` | `"BagLady1"` (AceComm prefix). |
| `ns.CHAT_LIMIT` | `255` (bytes per chat line). |
| `ns.RITUAL_OF_SUMMONING` | `698` |
| `ns.SOUL_SHARD` | `6265` |
| `ns.RefreshOptions` | Set by Options.lua (`= Options.Refresh`); called by `ns.Apply()`. |

### 2.2 Modules and lifecycle

```lua
local M = ns.Module("Customers")   -- registers ns.modules.Customers, returns the table
function M:Init() end     -- OnInitialize: ns.db exists; build frames here
function M:Enable() end   -- OnEnable (PLAYER_LOGIN): events are live
function M:Apply() end    -- after every ns.Set, profile change and at login: re-read settings
```

Module names are exactly: `Customers`, `Quests`, `Sync`, `Requests`, `Payments`, `Summon`,
`Ads`, `MainWindow`, `Options`.

`ns.Apply()` runs: minimap icon, `ns.UpdateStation()`, `UI.RepaintAll()`, every `M:Apply()`,
`ns.RefreshOptions()`. `M:Apply()` must be cheap and must respect rule 1.

`ns.Call(module, fn, ...)` -> `found, result`: calls `ns.modules[module][fn](...)` if it exists.

### 2.3 Settings

```lua
ns.Get("requests.keywords")            -- value at a dotted profile path; nil if absent
ns.Get("messages.ads.A.1")             -- all-digit segments are number keys
ns.Set("scale", 1.25)                  -- validate, store, fire SETTING_CHANGED, ns.Apply(); false if refused
```

Validation happens inside `ns.Set` (clamping numbers, trimming text, refusing unknown enum
values; booleans are coerced). Setting a message template strips line breaks. `ns.Set` returns
`false` and changes nothing when the value is refused - a field should then `:Refresh()`.

### 2.4 Events and the callback bus

```lua
ns.On("CHAT_MSG_WHISPER", function(text, sender, ...) end)   -- game events; args without the event name
ns.OnUnit("UNIT_SPELLCAST_START", "player", function(unit, ...) end)   -- a unit event for one unit only
ns.Listen("CUSTOMER_CHANGED", function(key, entry, origin) end)
ns.Fire("CUSTOMER_CHANGED", key, entry, "local")
```

`ns.On` and `ns.OnUnit` may be called at file load. `ns.OnUnit` registers with the client's
`RegisterUnitEvent`, so the handler is not woken for other units (nameplates, party, target);
use it for every `UNIT_*` event about one unit. A failing bus listener is reported to the error handler
and does not stop the others. Core already listens to `GROUP_ROSTER_UPDATE`,
`PLAYER_ENTERING_WORLD`, `ZONE_CHANGED_NEW_AREA`.

Bus events (who fires them; `origin` is `"local"` or `"sync"`):

| Event | Arguments | Fired by |
|---|---|---|
| `SETTING_CHANGED` | `path, value` | Core (`ns.Set`) |
| `PROFILE_CHANGED` | - | Core |
| `ROSTER_CHANGED` | - | Core, after the group roster was rebuilt |
| `STATION_CHANGED` | `station, oldStation` (0-4 or nil) | Core |
| `PENDING_CHANGED` | `count` (lines waiting for a click) | Core |
| `RUNNING_CHANGED` | `on` (the service was started / stopped) | Core (`ns.SetRunning`, and a fresh login) |
| `CUSTOMER_ADDED` | `key, entry, origin` | Customers, once when an entry is created (before `CUSTOMER_CHANGED`) |
| `CUSTOMER_CHANGED` | `key, entry, origin` | Customers, after any change to an entry |
| `CUSTOMER_DELIVERED` | `key, station, entry, repeated` | Customers (`MarkDelivered`, local only; `repeated` = that stop was delivered before) |
| `CUSTOMER_REMOVED` | `key, origin, entry, reason` | Customers (entry = the removed table; after `Wipe` once with `key = nil`) |
| `BLACKLIST_CHANGED` | `key, origin` | Customers (after `Wipe` once with `key = nil`) |
| `PAYMENT` | `key, copper, entry` | Payments, after gold was credited |
| `SUMMON_STARTED` | `key, entry` | Summon, when Ritual of Summoning was cast on a customer |
| `SHARDS_CHANGED` | `count` | Summon |
| `ADS_DUE` | `count` | Ads, when the number of due messages changes |
| `PEERS_CHANGED` | - | Sync (peer seen, presence changed, peer list edited) |
| `SYNCED` | `peerKey` | Sync, after a full sync with a peer |

### 2.5 Helpers

Text and money

| Function | Returns |
|---|---|
| `ns.Print(msg)` | prints with the addon tag |
| `ns.Version()` | toc version string |
| `ns.Now()` | wall-clock seconds for saved/synced timestamps |
| `ns.Trim(s)` | trimmed string (`""` for nil) |
| `ns.SplitList(text, lower)` | `"a, b"` -> `{ "a", "b" }` (trimmed, empties dropped, optionally lower-cased) |
| `ns.Format(template, tokens)` | replaces `{token}` (case-insensitive) with `tostring(tokens.token)`; unknown tokens stay |
| `ns.Tokens(entry, extra)` | the standard token table (below); `entry` may be nil |
| `ns.Message(key, entry, extra)` | `messages.<key>` expanded with `ns.Tokens`; `""` when the template is empty |
| `ns.FitsChat(msg)` | `ok, bytes, reason` - reason `"empty"`, `"long"` (> 255 bytes) or `"newline"` |
| `ns.Truncate(msg, limit)` | cut to `limit` bytes (default 255) on a UTF-8 boundary |
| `ns.Money(copper)` | plain text for chat: `"12g 50s"`, `"0g"` |
| `ns.MoneyColored(copper)` | the same with coin colours, for UI |
| `ns.ParseMoney(text)` | copper from `"12g 50s"`, `"75s"` or a bare gold number `"12.5"`; nil if unreadable |
| `ns.FormatTime(seconds)` | `"45s"`, `"3m"`, `"2h"` |
| `ns.Hash(text)` | 8 hex digits, a plain fingerprint |
| `ns.Seal(secret, text)` | 16 hex digits, a keyed fingerprint (the sync pass phrase proof); not cryptography |
| `ns.Alert(kind)` | plays an alert sound if `sounds` is on: `"request"`, `"due"`, `"payment"`, `"warn"` |

Standard tokens (`ns.Tokens`): `{me}` your first name, `{station}` your station number,
`{zone}` your station's zone, `{place}` the spot there, `{object}` what to click there,
`{instructions}` how to find it, `{next}` the zone of the station after yours, `{price}` price
per summon (or "tips"), `{chain}` price for the chain, `{keyword}` first request keyword,
`{queue}` number of waiting customers; with an entry also `{name}` first name, `{fullname}`,
`{step}` the station the customer needs next, `{stepzone}` its zone, `{pos}` queue position,
`{paid}`, `{owed}`. Options shows this list as the token legend.

Names, units, group

| Function | Returns |
|---|---|
| `ns.NameKey(name)` | lower-case key; hyphens and repeated spaces normalized |
| `ns.DisplayName(name)` | cleaned "First Surname" |
| `ns.FirstName(name)` | first word |
| `ns.FullName(name)` | "First Surname" for a chat sender / unit name (group members resolved by unit); nil for unreadable input |
| `ns.UnitFullName(unit)` | "First Surname" of a unit; nil if unknown |
| `ns.UnitFor(name)` | unit token of a group member (`"party2"`, `"raid7"`, `"player"`) or nil |
| `ns.Roster()` | `{ nameKey = unit }` of the current group (read only) |
| `ns.PlayerName()`, `ns.PlayerKey()`, `ns.IsMe(name)` | yourself |
| `ns.Faction(unit)` | `"Alliance"` / `"Horde"` / nil (default unit: player) |
| `ns.UnitClass(unit)` | class file name (`"MAGE"`) or nil |
| `ns.ClassColor(class)` | `{ r, g, b }` (theme text colour when unknown) |
| `ns.GroupChannel()` | `"RAID"`, `"PARTY"` or nil |
| `ns.Readable(...)` | false if any value is nil or secret |
| `ns.IsSecret(v)` | true for a secret value |
| `ns.UnitOnQuest(unit, questID)` | `true` / `false` / `nil` (unknown) |
| `ns.SpellName(id)`, `ns.SpellIcon(id)` | localized name (nil if missing), icon |
| `ns.ItemCount({ id, ... })` | total in bags |
| `ns.MyStation()` | the station you serve (0-4, 0 = the start) or nil: `service.station` if fixed (-1 = the start, 1-4), else from your zone |
| `ns.UpdateStation()` | re-reads it (Core does this on zone change and in `ns.Apply`) |
| `ns.AfterCombat(key, fn)` | runs `fn` now, or once when combat ends (latest `fn` per key wins) |
| `ns.ResetPositions()` | clears both window positions |

Chat

```lua
ns.Send(msg, chatType, target, fromClick)  -- "sent" | "queued" | nil, reason
ns.Whisper(name, msg)                      -- same; empty msg sends nothing
ns.Announce(msg)                           -- raid, else party; nil, "nogroup" when alone
ns.NeedsClick(chatType)                    -- true for CHANNEL, and SAY/YELL outside instances
ns.ChannelId(nameOrNumber)                 -- id, fullName or nil ("General" matches "General - Zone")
ns.FlushPending(count)                     -- send queued lines (all, or at most count); returns number sent
ns.PendingCount()                          -- lines waiting for a click
ns.ClearPending()
ns.Running()                               -- true while the service is started
ns.SetRunning(on)                          -- Start / Stop (prints, clears queued lines on stop)
```

While the service is stopped (`ns.Running()` false) nothing talks on its own: `Requests.Handle`
ignores chat (no reply, invite or listing), group members are not listed automatically, a Ritual
whispers and announces nothing (and starts no summon), a completed trade is not counted or
thanked, and `Ads.Due` / `SendDue` give 0 (`NextIn` nil). Clicks in the window still act. It is
started per character, kept through a /reload and stopped by a fresh login.

`chatType`: `SAY`, `YELL`, `PARTY`, `RAID`, `GUILD`, `WHISPER`, `CHANNEL`, or `GROUP` (raid, else
party). `target`: whisper name, or channel name/number. `ns.Send` trims, strips line breaks,
doubles `|` and truncates to 255 bytes. Lines needing a click are queued (max 12, each kept 5
minutes) unless `fromClick` is true. Reasons: `"empty"`, `"secret"`, `"nogroup"`, `"notarget"`,
`"self"`, `"nochannel"`. Automatic lines go through ChatThrottleLib, so they may leave a
moment later.

Slash commands (`/baglady`, `/bl`), already wired to the module APIs in section 7: no
argument = `MainWindow.Toggle()`, `options [tab]` = `Options.Toggle(tab)`, `ads` =
`Ads.SendDue()` + `ns.FlushPending()`, `sync` = `Sync.SyncNow()`, `add <name> [start|1-4]` =
`Customers.Upsert(name, { station = n }, "manual")`, `remove <name>` = `Customers.Remove(key)`,
`invite` = `Requests.InviteAll()`, `station <start|1-4|auto>`, `lock`/`unlock`, `profile <name>`,
`resetpos`, `help`. Minimap button: left = `MainWindow.Toggle()`, right = `Options.Toggle()`;
its tooltip calls `Customers.Count({ status = "waiting" })` and `Ads.Due()`. With
`openOnLogin` Core calls `MainWindow.Show()`.

---

## 3. Saved data

### 3.1 `ns.db.profile` (per profile; use `ns.Get` / `ns.Set`)

| Path | Default | Meaning / validation |
|---|---|---|
| `scale` | `1` | main window scale, 0.5-2 |
| `optionsScale` | `1` | options window scale, 0.5-2 |
| `locked` | `false` | main window can't be dragged (Shift + drag still moves it) |
| `compact` | `false` | main window without the summary card (tabs, rows and buttons stay) |
| `opacity` | `0.97` | main window backdrop alpha, 0.3-1 |
| `minimap.hide` | `false` | hide the minimap button |
| `clickSound` | `true` | UI click sounds |
| `sounds` | `true` | alert sounds (`ns.Alert`) |
| `openOnLogin` | `false` | show the main window at login |
| `rows` | `10` | visible customer rows, 4-25 |
| `escClose` | `true` | Esc closes the main window (out of combat) |
| `loginMessage` | `true` | print the loaded line |
| `pos`, `optionsPos` | `nil` | `{ point, relPoint, x, y }` (written directly) |
| `optionsTab` | `"General"` | options tab shown last |
| `filter` | `"ALL"` | main window tab: `"ALL"`, `"1"`-`"4"`, `"DONE"` |
| `service.station` | `0` | 0 = from zone, -1 = the start, 1-4 = fixed |
| `service.priceMode` | `"SUMMON"` | `"SUMMON"` (per summon), `"CHAIN"` (once), `"TIP"` (no price) |
| `service.priceSummon` | `50000` | copper per summon |
| `service.priceChain` | `150000` | copper for the whole chain |
| `service.faction` | `"MINE"` | `"MINE"` = only your faction's customers, `"ANY"` |
| `service.expiry` | `120` | minutes without activity before a customer is dropped; 0 = never |
| `service.unpaidWarning` | `true` | warn before summoning someone who owes |
| `service.autoRaid` | `true` | convert to raid when the party is full |
| `service.clickers` | `""` | helper names, comma separated: always invited, never customers |
| `service.lowShards` | `3` | soul shards at or below this are "low" (warning colour, one chat line), 0-10; 0 = off |
| `requests.enabled` | `true` | listen for requests |
| `requests.keywords` | `"bag, sleeping bag, inv, invite, summon, 123"` | comma separated; not empty |
| `requests.exact` | `false` | message must equal a keyword (else: contain it as whole words) |
| `requests.listen.<CH>` | WHISPER, PARTY, RAID `true`; SAY, YELL, GUILD, CHANNEL `false` | channels listened to |
| `requests.stepNumbers` | `true` | "bag 3" / "3" sets the station asked for |
| `requests.autoInvite` | `true` | invite on request |
| `requests.autoReply` | `true` | whisper `messages.reply` on request (to people who whispered first) |
| `requests.replyCooldown` | `60` | seconds per sender, 5-3600 |
| `requests.blacklist` | `"IGNORE"` | `"IGNORE"` or `"REPLY"` (send `messages.blacklisted` once per cooldown) |
| `messages.ads.A`, `messages.ads.B` | 3 strings each | ad variants of set A / B; `""` = unused slot |
| `messages.reply` | text | auto-reply to a request |
| `messages.invite` | text | after the invite was sent |
| `messages.queue` | text | queue position |
| `messages.incoming` | text | whisper when the Ritual starts |
| `messages.step` | text | whisper after arrival: what to click |
| `messages.clickers` | text | group announcement asking for portal clicks |
| `messages.unpaid` | text | reminder to someone who owes |
| `messages.thanks` | text | after a payment |
| `messages.finished` | text | after station 4 |
| `messages.blacklisted` | `""` | reply to a blacklisted sender |
| `ads.enabled` | `true` | advertising timers run |
| `ads.glow` | `true` | Advertise button lights up when due |
| `ads.sound` | `false` | sound when a message becomes due |
| `ads.channels.<KEY>.enabled` | GENERAL `true`, others `false` | KEY in `GENERAL`, `TRADE`, `LFG`, `CUSTOM`, `SAY`, `YELL`, `GUILD` |
| `ads.channels.<KEY>.interval` | 300 (SAY 180, GUILD 900) | seconds, 30-7200 |
| `ads.channels.<KEY>.set` | `"A"` | variant set `"A"` or `"B"` |
| `ads.channels.<KEY>.name` | `"General"`, `"Trade"`, `"LookingForGroup"`, `""` (CUSTOM) | channel name for `ns.ChannelId`; nil for SAY/YELL/GUILD |
| `quests.unitQuest` | `true` | source: `ns.UnitOnQuest` on group members (Quests) |
| `quests.naowh` | `true` | source: NaowhQuests addon messages (Quests) |
| `quests.questie` | `true` | source: Questie remote quest logs (Quests) |
| `quests.attune` | `true` | source: Attune silent survey (Quests) |
| `quests.whisper` | `true` | source: step numbers in whispers (honoured by Requests) |
| `quests.summonAdvance` | `true` | a finished Ritual at station N marks N delivered (honoured by Summon) |
| `quests.interval` | `10` | seconds between group scans, 2-120 |
| `sync.enabled` | `true` | sync on |
| `sync.peers` | `""` | your other characters, comma separated |
| `sync.key` | `""` | optional shared pass phrase; a character proving it is trusted without being listed (empty = off) |
| `sync.presence` | `true` | share station presence |
| `customers.historyLimit` | `500` | history entries kept, 0-5000 |
| `customers.keepFinished` | `10` | minutes a finished customer stays listed |

Options adds no settings of its own; if a module needs a new setting it must be added to
`ns.defaults` in Core.lua (ask the integrator) - do not invent paths.

### 3.2 `ns.db.global` (per account, all profiles) and owners

| Store | Shape | Written by |
|---|---|---|
| `customers` | `{ [key] = entry }` (section 6) | Customers |
| `removed` | `{ [key] = time }` tombstones so sync doesn't bring removed customers back | Customers |
| `blacklist` | `{ [key] = { name, reason, at, by, removed } }` (`removed = true` is a tombstone) | Customers |
| `history` | array, newest last: `{ key, name, faction, class, paid, done, at, reason }` | Customers |
| `earnings` | `{ total, payments, summons, customers }` lifetime, this account | Payments |
| `peers` | `{ [key] = { name, station, zone, seen, version, shards } }` | Sync |
| `lastSync` | `{ [key] = time }` | Sync |

### 3.3 `ns.db.char`

| Store | Shape | Written by |
|---|---|---|
| `session` | `{ started, earned, payments, summons, customers }` | Payments (`started` is set by Core on first load) |
| `station` | last station (0-4 or nil) | Core |
| `adLast` | `{ [channelKey] = ns.Now() of the last ad }` | Ads |
| `adVariant` | `{ [channelKey] = index of the variant sent last }` | Ads |
| `running` | the service is started (bool) | Core (`ns.SetRunning`; false after a fresh login) |

---

## 4. Data (`ns.Data`)

Stations: 0 = the start, where step 1 is picked up (Alliance: Westfall, Horde: The Barrens; shown
as "Start", never as a number), 1 = end of step 1 (Alliance: The Barrens, Horde: Westfall), 2 = Stonetalon
Mountains, 3 = Loch Modan, 4 = Arathi Highlands (Thoradin's Wall). `D.DONE = 5` is the
"station" of a finished customer. A customer's `station` is always "the station they need
to be summoned to next".

| Member | Meaning |
|---|---|
| `D.ITEM` | `211527` Cozy Sleeping Bag |
| `D.LEVEL` | `14` |
| `D.STATIONS`, `D.DONE` | `4`, `5` |
| `D.STEP1` | `{ Alliance = 79008, Horde = 79007 }` |
| `D.QUEST_NAMES` | `{ [questID] = name }` |
| `D.OPTIONAL` | the optional Rekindle quest (80001) |
| `D.STATION[faction][n]` | station table (below) |
| `D.START[faction]` | where the customer accepts step 1 on their own (same shape, `id = 0`) |
| `D.Faction(x)` | `"Alliance"` / `"Horde"` from `"A"`, `"horde"`, ...; nil otherwise |
| `D.Station(n, faction)` | station table for 0-4 (nil otherwise; 0 = `D.FIRST` = `D.START`); faction only matters for 0 and 1 (nil = Alliance's) |
| `D.StationName(n, faction)` | short name, `"Done"` for 5 |
| `D.QuestIDs(faction)` | ordered quest ids (6; without faction 7, both step-1 ids first) |
| `D.Chain(faction)` | `{ { quest, station }, ... }` - station = where the quest is turned in |
| `D.StationForQuest(questID, faction)` | station needed by someone holding that quest: 79008/79007 -> 1, 79192 -> 2, 79980 -> 2, 79974 -> 3, 79975 -> 4, 79976 -> 4; nil otherwise |
| `D.StationFromCompleted(set, faction)` | from `{ [questID] = true }` of completed quests: nothing -> 1, step 1 -> 2, 79192 -> 2, 79980 -> 3, 79974 -> 4, 79975 -> 4, 79976 -> 5 |
| `D.StationFromQuests(active, completed, faction)` | furthest of both; nil when neither says anything |
| `D.StationForZone(zoneNameOrMapID, faction)` | 0-4 or nil (0 only with a faction); Hillsbrad Foothills also counts as 4 |
| `D.PipStates(station, done)` | `{ "done" | "current" | "pending", x5 }`, pip i = stop i - 1, for `UI.Pips:Set` |
| `D.ATTUNE` | `{ Horde = "90", Alliance = "95" }` |
| `D.ATTUNE_STEPS` | `{ [stepId] = { kind = "level"|"accept"|"turnin"|"end", quest } }` (20/30 = step 1 with `quest = false`, 40/50 = 79192, 60/70 = 79980, 80/90 = 79974, 100/110 = 79975, 120/130 = 79976, 140 = end) |
| `D.AttuneKey(faction, step)` | `"95-50"` |
| `D.AttuneStep(key)` | `faction, step, info` or nil |
| `D.StationFromAttune(doneKeys, faction)` | `station, faction, known` (false = no quest picked up yet) from Attune's done keys (set or array); nil if none belong to the chain |

Station table: `{ id, name, zone, uiMapID, x, y, place, objects = { { name, uiMapID, x, y }, ... },
objectText, instructions, altZones }`. Station 2 has two objects (Pocket Litter, Mound of
Dirt), station 4 two (Messenger Bag, Hastily Rolled-Up Satchel).

---

## 5. UI kit (`ns.UI`)

All widgets repaint through `UI.Paint`, so NaowhForever theme and font changes apply live
(`UI.RepaintAll()` is called by `ns.Apply()`). Colours are `{ r, g, b }` tables.

Constants: `UI.HEADER` 52, `UI.PAD` 12, `UI.FOOTER` 20, `UI.CARD_PAD` 10, `UI.CARD_GAP` 8,
`UI.CARD_TITLE` 30, `UI.ICON` (bag icon), `UI.GOOD`, `UI.BAD`, `UI.WARN`, `UI.SHADOW`.

| Function | Notes |
|---|---|
| `UI.Theme()` | `{ bg, panel, line, fg, muted, accent, accentSoft }` - live theme; never cache |
| `UI.FontPath(heading)` | font file |
| `UI.Px(region)` | one physical pixel in the region's units |
| `UI.Hex(c)` | `"|cffrrggbb"` |
| `UI.SetRGB(fontString, c)` | |
| `UI.Paint(fn)` | registers `fn(theme)` and runs it once; re-run by `UI.RepaintAll()` |
| `UI.RepaintAll()` | |
| `UI.AfterCombat(key, fn)` | same as `ns.AfterCombat` |
| `UI.Border(frame, layer)` | 1px border object: `border:SetColor(r, g, b, a)`, `border.Fit()` |
| `UI.Text(parent, size, colorKey, heading, justify)` | FontString; `colorKey` = theme key or nil (you colour it) |
| `UI.Icon(parent, name, size)` | NaowhForever media icon (`"chevron"`, `"cog"`) with fallback |
| `UI.Click()` | click sound if enabled |
| `UI.Tip(frame, textOrFn, anchor)` | tooltip on hover; `fn(frame)` may return nil |
| `UI.Button(parent, text, w, h, onClick, primary, tip, template)` | `onClick(btn, mouseButton)`. Fields `btn.label`, `btn.bg`, `btn.border`, `btn.primary`, `btn.disabled`, `btn.tip`. Methods `btn:SetText(t)`, `btn:SetDisabled(bool)`. With a `template` (secure) no OnClick is set - use attributes and `HookScript("PostClick", ...)` |
| `UI.HudButton(btn)` | dark see-through variant |
| `UI.ButtonRow(parent, x, y, w, h, specs)` | specs `{ { text, onClick, primary, tip }, ... }`; returns the buttons |
| `UI.Field(parent, w, h, onCommit, get)` | single-line edit box; `onCommit(box, text)` on Enter/focus loss; `box:Refresh()`, `box:SetDisabled(bool)` |
| `UI.Dropdown(parent, w, h, options, getValue, setValue)` | options `{ { value, text }, ... }` or a function returning that; `dd:Refresh()`, `dd:SetDisabled(bool)` |
| `UI.Toggle(parent, text, get, set, width)` | checkbox; `t:Refresh()` |
| `UI.Card(parent, title, below, height)` | titled section; `below` = frame to sit under, y offset, or nil; `card.note` (right-aligned muted text) |
| `UI.FieldLabel(parent, text, x, y, size, color)` | muted label at TOPLEFT x, y |
| `UI.Box(parent)` | plain HUD box |
| `UI.Movable(f, getPos, setPos, place, unlocked)` | drag + remembered position; adds `f:Place()` |
| `UI.DragVia(child, f)` | a drag on `child` moves `f` |
| `UI.JustDragged(f)` | true right after a drag (ignore that mouse-up) |
| `UI.Arm(btn, armedText, restText, onConfirm)` | call from the button's onClick: second click within 3s confirms |

### UI.Window(name, w, h, o)

```lua
local win = UI.Window("BagLadyMain", w, h, {
	title = { "Bag", "Lady" },             -- second word in the accent colour
	icon = UI.ICON,                        -- optional
	getPos = function() return ns.db.profile.pos end,
	setPos = function(p) ns.db.profile.pos = p end,
	place = function(f) f:SetPoint("CENTER") end,          -- default position
	unlocked = function() return not ns.Get("locked") end, -- plain drag allowed (Shift + drag always is)
	onCog = function() ns.modules.Options.Toggle() end,     -- optional gear button
	combatLocked = true,                   -- holds secure buttons: no close/scale/Esc in combat
	scale = function() return ns.Get("scale") end,          -- applied on every repaint
	alpha = function() return ns.Get("opacity") end,        -- backdrop alpha, optional
	escClose = function() return ns.Get("escClose") end,    -- true, or a function
})
```

Returns the frame, hidden. Fields: `win.subtitle`, `win.footLeft`, `win.footRight`
(FontStrings), `win.close`, `win.cog`, `win.title`. Method `win:Place()`. Content starts at
`-UI.HEADER`; leave `UI.FOOTER` at the bottom. Scale, opacity and Esc-closing follow their
getters on every `UI.RepaintAll()` (so `ns.Set("scale", x)` just works). For a
`combatLocked` window the scale is applied only out of combat (and re-applied when combat
ends) and Esc-closing is suspended during combat. Showing/hiding a `combatLocked` window is
still the caller's job to guard: `if InCombatLockdown() then ns.Print(...) return end`.

### UI.Slider(parent, width, o) -> slider

`o = { min, max, step, get, set, format, live, boxWidth }`. `get()` returns the current value,
`set(v)` receives a value snapped to `step` and clamped. `format(v)` returns the text for the
value box (e.g. `function(v) return v .. "%" end`); typed text is parsed by stripping
everything but digits, `.` and `-`. `live = false` calls `set` only when the mouse is
released - **use it for the scale sliders**, since the track moves under the cursor when the
window rescales. A live slider being dragged calls `set` at most every 0.1 s and once more on
release (each `set` saves a setting and repaints every window); the thumb and value box follow
the cursor every frame. Height 22. Methods: `s:Refresh()`, `s:SetRange(min, max, step)`,
`s:SetDisabled(bool)`. Fields: `s.track`, `s.box`, `s.thumb`. Mouse wheel steps by `step`.

### UI.Tabs(parent, tabs, onSelect, o) -> strip

`tabs = { { key, text, tip }, ... }`, `onSelect(key)` runs when the selection changes by click
or `:Select`. `o = { width, height (26), tabWidth, gap (4) }`: with `width` the tabs share it
evenly, otherwise each is as wide as its text. The first tab starts selected (no callback).
Methods: `strip:Select(key, silent)` -> bool, `strip:Selected()`, `strip:SetText(key, text)`
(e.g. counts), `strip:SetTabDisabled(key, bool)`. Fields: `strip.buttons[key]`, `strip.order`.
The strip sizes itself; anchor it with one `SetPoint`.

### UI.ScrollList(parent, rowHeight, o) -> list

```lua
local list = UI.ScrollList(win, 26, {
	template = "SecureActionButtonTemplate",   -- optional; rows become Buttons registered for AnyUp + AnyDown
	build = function(row, i) end,              -- create the row's children once
	gap = 2, stripes = true, highlight = true, step = nil,
	refresh = function(list) end,              -- optional: called after combat instead of replaying the last Update
})
list:SetPoint(...); list:SetPoint(...)        -- caller anchors / sizes the list
list:SetEmptyText("Nobody waiting.")
list:Update(items, function(row, item, i, inCombat) ... end)   -- true, or false when it must wait for combat to end
```

`list` is the ScrollFrame. Fields: `list.child`, `list.rows` (pool), `list.count`,
`list.secure`, `list.dirty`, `list.empty` (FontString), `list.items`. Each row has
`row.index`, `row.item`, `row.stripe`, `row.highlight`. Other methods: `list:Row(i)`,
`list:SetCount(n)`, `list:ScrollTo(y)`, `list.Locked()`.

**Combat rule for secure lists** (`template` contains "Secure"): in combat no row is created,
shown, hidden, re-anchored or scrolled. `list:Update` then calls `paint(row, row.item, i, true)`
only for rows already on screen - with the item each row had before combat - sets
`list.dirty` and returns false; when combat ends it re-fills itself (via `o.refresh(list)`
if given, else by replaying the last `Update`). **When `inCombat` is true, `paint` may only
change texts, colours and non-secure children** - no `SetAttribute`, no `Summon.BindRow`.
Row buttons are registered for both up and down clicks: in `PostClick(self, button, down)`
act on `not down` only. Non-secure lists have no restrictions.

### UI.Pips(parent, count, size, o) -> pips

A row of `count` squares (`size` px, default 8; `o.gap` default 3). `o = { gap, onClick, tip }`.
`pips:Set(states)` with an array of `"done"` (green), `"current"` (accent), `"pending"` (line),
`"bad"` (red) - or a number n meaning "station needed next" (pips below n done, n current).
Use `pips:Set(ns.Data.PipStates(entry.station, entry.done))` for customers.
`pips:OnClick(function(i, mouseButton, pips) end)` and `pips:SetTip(textOrFn)` with
`fn(i, state, pips)` returning the tooltip. Pips only take the mouse when they have an
`onClick` or a `tip`; otherwise clicks fall through to the row beneath. Pips are plain
(non-secure) buttons and may sit on secure rows. Fields: `pips.pips[i]`, `pips.states`.

### UI.MultiLineField(parent, w, h, onCommit, get, o) -> field

Wrapping edit box for message templates. Enter commits (chat lines can't contain line
breaks; pasted breaks become spaces), Esc reverts, focus loss commits: `onCommit(field, text)`.
`o = { counter, limit (255), count, onChange, maxLetters (500) }`: `counter = true` shows
"n / limit" (red when over); `count(text)` returns n (default: bytes of the raw text - pass a
function that expands the template and returns the preview's byte count); `onChange(text)`
fires while typing (live preview). Methods: `field:Refresh()`, `field:GetText()`,
`field:SetText(text)`, `field:SetDisabled(bool)`, `field.UpdateCounter()`. Fields:
`field.edit` (the EditBox), `field.counter`.

---

## 6. Customer entry

`ns.db.global.customers[key]`. Treat entries returned by the Customers API as **read-only**;
change them through the API so events fire and `updated` moves.

| Field | Type | Meaning |
|---|---|---|
| `key` | string | `ns.NameKey(name)` |
| `name` | string | "First Surname" |
| `faction` | `"Alliance"` / `"Horde"` / nil | |
| `class` | class file name / nil | |
| `level` | number / nil | |
| `station` | 1-5 | station needed next (`ns.Data.DONE` = 5 = finished) |
| `done` | `{ [n] = true }` | stations we delivered them to |
| `status` | string | see below |
| `source` | string | where `station` came from: `manual`, `summon`, `unitquest`, `addon`, `whisper` |
| `quest` | number / nil | chain quest last seen in their log |
| `money` | `{ [warlockKey] = { paid, charged, at } }` | what each warlock recorded (name key of the recording character; amounts may be negative for refunds; `at` = `ns.Now()` of its last change). Each warlock only writes its own record |
| `paid` | copper | received from them in total = sum over `money`, never below 0 |
| `charged` | copper | charged so far = sum over `money`, never below 0 |
| `owed` | copper | `max(0, charged - paid)`, kept by Customers |
| `summons` | number | summons done for them |
| `notes` | string | operator note |
| `firstSeen`, `lastSeen` | time | `ns.Now()` |
| `requestedAt` | time | when they (last) asked; queue order |
| `by` | string | name key of the warlock that changed the entry last |
| `updated` | time | `ns.Now()` of the last change - sync keeps the newer entry |

Statuses: `waiting` (wants a summon to `station`) -> `invited` (invite sent / in the group)
-> `summoning` (Ritual cast) -> `delivered` (arrived at `station - 1`, clicking there; they
are summonable to `station` whenever its warlock picks them) -> ... -> `finished` (after
station 4; `station == 5`). `MarkDelivered(key, n)` sets `done[n]`, `station = n + 1`,
`status = "delivered"` (or `"finished"` for n = 4), `summons + 1`. It never moves a customer
back: a summon to a stop below the one they need only counts the summon. A new request from a
`delivered` customer sets `waiting` again. Sort order of statuses in lists: `summoning`,
`invited`, `waiting`, `delivered`, `finished`.

Source confidence: `manual` (5) > `summon` (4) > `unitquest` (3) > `addon` (2) > `whisper` (1).
`SetStation(key, station, source)` applies when the new source ranks at least as high as
`entry.source`, **or** when it moves the station forward; otherwise it is ignored. (`manual`
therefore always wins, and a weaker source can advance a customer but never move them back.)

---

## 7. Module APIs (planned - implement exactly these)

`origin` parameters default to `"local"`; Sync passes `"sync"` and ignores bus events whose
origin is `"sync"`.

### 7.1 Customers (`ns.modules.Customers`) - Customers.lua

| Function | Behaviour |
|---|---|
| `Get(key)` | entry or nil |
| `Find(name)` | entry for a player name (uses `ns.NameKey(ns.FullName(name) or name)`) or nil |
| `Upsert(name, fields, source, origin)` -> `entry, created` | creates or updates. `fields` may hold `faction`, `class`, `level`, `station`, `status`, `notes`, `quest`, `requestedAt`; `station` goes through the `SetStation` rule with `source`. New entries: `station = fields.station or 1`, `status = "waiting"`, `paid = charged = owed = summons = 0`, `done = {}`, times = now. Returns `nil, reason` for yourself (`"self"`) or a blacklisted name unless `source == "manual"` (`"blacklisted"`). Clears the `removed` tombstone. Fires `CUSTOMER_ADDED` (new) then `CUSTOMER_CHANGED`. |
| `SetStation(key, station, source, origin)` -> bool | rule in section 6; station 1-5; setting 5 also sets `finished`; moving a finished customer back sets `waiting` |
| `MarkDelivered(key, station, origin)` | see section 6; fires `CUSTOMER_DELIVERED(key, station, entry, repeated)` (local only) then `CUSTOMER_CHANGED` |
| `SetStatus(key, status, origin)` -> bool | false for an unknown status/key; no event when unchanged |
| `SetNote(key, text)` | |
| `Touch(key)` | `lastSeen = now` (no event, no `updated` change) |
| `AddPayment(key, copper, origin)` | adds to this warlock's `money[me].paid` (negative = refund, the total stops at 0), recomputes `paid` / `owed`; fires `CUSTOMER_CHANGED` |
| `AddCharge(key, copper, origin)` | the same for `charged` |
| `Remove(key, reason, origin)` -> bool | deletes, writes `global.removed[key] = now`, appends to history (`reason`: `"manual"` default, `"expired"`, `"finished"`, `"blacklist"`); fires `CUSTOMER_REMOVED` |
| `List(filter)` -> array | `filter = { station = 1-5, status = "waiting" or { waiting = true, ... }, inGroup = bool, search = "text", unpaid = bool }` (all optional, nil = everyone). Sorted by status order (section 6), then `requestedAt`, then name. A fresh array of live entries. |
| `Count(filter)` -> number | same filter |
| `Position(key)` -> number or nil | 1-based place among `waiting` + `invited` customers for the same `station` |
| `Next(station)` -> entry or nil | the customer to summon next at `station`: first in `List` order that is in the group (`ns.UnitFor(entry.name)`), has that `station` and is not `summoning`/`finished` |
| `IsBlacklisted(name)` -> `bool, record` | |
| `Blacklist(name, reason, origin)` | adds `{ name, reason, at = now, by }`, removes the customer (`"blacklist"`); fires `BLACKLIST_CHANGED` |
| `Unblacklist(name, origin)` | turns the record into a tombstone (`removed = true, at = now`); fires `BLACKLIST_CHANGED` |
| `BlacklistList()` -> array | live records sorted by name: `{ key, name, reason, at, by }` |
| `History(search)` -> array | newest first, optional name filter |
| `Wipe(what)` | `"customers"`, `"history"`, `"blacklist"` or `"all"`; fires the matching events once |
| `Merge(entry)` -> bool | sync: take a foreign entry if its `updated` is newer than ours and newer than `removed[key]` (ours is overwritten in place, same table). Whichever copy is newer, the `money` records are merged warlock by warlock (newer `at` wins per warlock, totals recomputed) and `done` flags are united - so payments recorded on two warlocks at once are both kept and a delivered stop stays delivered. An entry with plain `paid`/`charged` and no `money` is filed under `"?"`. Fires `CUSTOMER_ADDED`/`CUSTOMER_CHANGED` with origin `"sync"`; true when anything changed |
| `Housekeeping()` | the clean-up below, run now |
| `MergeRemoved(key, at)` -> bool | sync: remove ours if `at` is newer than its `updated` (origin `"sync"`) |
| `MergeBlacklist(key, record)` -> bool | sync: newer `at` wins (tombstones included) |
| `Export()` -> `{ customers, removed, blacklist }` | sync: the three tables (live references) for a full sync |
| `STATUSES` | `{ "waiting", "invited", "summoning", "delivered", "finished" }` |
| `SOURCE_RANK` | `{ manual = 5, summon = 4, unitquest = 3, addon = 2, whisper = 1 }` |

Housekeeping (own ticker, about once a minute, out of combat): entries with
`now - lastSeen > service.expiry * 60` that are not in the group are removed (`"expired"`);
finished ones after `customers.keepFinished` minutes (`"finished"`); history trimmed to
`customers.historyLimit`; `removed` tombstones older than 7 days dropped. On `ROSTER_CHANGED`
it fills `class`/`faction`/`level` for customers in the group, sets `invited` for `waiting`
customers who joined, and `Touch`es them.

### 7.2 Quests (`ns.modules.Quests`) - Quests.lua

| Function | Behaviour |
|---|---|
| `Scan()` -> number | checks every customer in the group with every enabled source; returns how many stations changed. Also runs on its own ticker (`quests.interval`), on `ROSTER_CHANGED`, and never in a way that errors on secret values. |
| `ScanUnit(unit)` -> `station, source` or nil | one unit: for each chain quest `ns.UnitOnQuest(unit, id)`, then `ns.Data.StationForQuest`; result goes to `Customers.SetStation(key, station, "unitquest")` and `Upsert(..., { quest = id })` |
| `Survey(name)` | asks one customer's Attune for completed steps (Attune `SILENTSURVEY` whisper); answers feed `ns.Data.StationFromAttune` -> `SetStation(key, station, "addon")` |
| `ZoneHint(name)` -> `station, zone` or nil | the chain zone a grouped customer stands in; a hint for the row tooltip, never applied |
| `Sources()` -> array | `{ { key = "unitQuest", label, path = "quests.unitQuest", enabled, available }, ... }` for the options page; keys `unitQuest`, `naowh`, `questie`, `attune`, `whisper`, `summonAdvance` |
| `AddonStatus()` -> array | `{ { name = "Questie", state = "ok" | "missing" | "off" | "na", text = "loaded, 3 remote logs" }, ... }` for NaowhForever_Discovery, Questie, Attune, the `IsUnitOnQuest` API and RestedXP (`"na"`, "not available on Forever") |

Sources and their `source` tag: `IsUnitOnQuest` -> `"unitquest"`; NaowhQuests messages,
Questie remote logs, Attune -> `"addon"`. `quests.whisper` is honoured by Requests
(`"whisper"`), `quests.summonAdvance` by Summon (`"summon"`). All foreign addon access is
wrapped in `pcall` and must do nothing when the addon is missing.

### 7.3 Sync (`ns.modules.Sync`) - Sync.lua

AceComm prefix `ns.COMM_PREFIX`; payloads `ns.BL:Serialize({ v = 1, kind = kind, from = ns.PlayerKey(), data = payload })`.

| Function | Behaviour |
|---|---|
| `Broadcast(kind, payload)` -> number | sends to every trusted peer that is online (WHISPER) - and once over RAID/PARTY instead when a trusted peer is in the group; returns the number of sends. No-op when `sync.enabled` is off. |
| `SyncNow()` | sends `HELLO` to all listed peers and a `FULL` to those that answer |
| `Peers()` -> array | `{ { key, name, station, zone, seen, version, shards, online, trusted, lastSync }, ... }` sorted by name: everyone in `sync.peers` plus key-trusted ones |
| `IsPeer(name)` -> bool | trusted peer? |
| `AddPeer(name)`, `RemovePeer(name)` | edit `sync.peers` through `ns.Set`; fire `PEERS_CHANGED` |
| `PeerAt(station)` -> array of peer records | who covers a station (for the main window header) |
| `LastSync()` -> time or nil | newest entry of `global.lastSync` |
| `Hush(name)` | a "no player named ..." system line for that name is expected for a few seconds and kept out of chat (used before addon whispers) |

Kinds and payloads:

| Kind | Payload | Meaning |
|---|---|---|
| `HELLO` | `{ name, version, station, zone, shards, at, auth, reply, full }` | login / SyncNow / a peer joined the group; `at = ns.Now()`, `auth = ns.Seal(sync.key, senderKey .. ":" .. at)` when a key is set; `reply = true` asks for a HELLO back, `full = true` for a full sync as well |
| `HERE` | `{ station, zone, shards }` | presence (on `STATION_CHANGED`, `SHARDS_CHANGED`, and every few minutes) when `sync.presence` |
| `CUST` | entry | one customer (on `CUSTOMER_CHANGED` with origin `"local"`, batched ~1s per key) |
| `DEL` | `{ key, at }` | on `CUSTOMER_REMOVED` (local) |
| `BL` | `{ key, record }` | on `BLACKLIST_CHANGED` (local) |
| `FULL` | `Customers.Export()` | after a HELLO from a trusted peer; receiver merges entry by entry |

Trust: a sender is accepted only if its name key is in `sync.peers` (the sender name comes
from the server), or its HELLO carried the right `auth` for our non-empty `sync.key` with an
`at` no more than 5 minutes off and not older than the last one taken from that sender (an
older one is a replay: that HELLO is ignored, the trust it had stays; a wrong `auth` ends it).
Everything else is dropped silently: no data applied, nothing stored, no reply. The proof is
a 64-bit keyed fingerprint, not cryptography - whoever sees a HELLO (group members' addons do)
can try pass phrases offline, so a short phrase is guessable; the peer list is the safe way.
Incoming
data goes through `Customers.Merge` / `MergeRemoved` / `MergeBlacklist` - newest `updated` /
`at` wins. Presence is stored in `global.peers`; a peer is `online` when seen in the last 10
minutes. Whispers to offline characters produce a system error line, so only whisper peers
that answered a HELLO this session (the login HELLO itself may filter that one error message).

### 7.4 Requests (`ns.modules.Requests`) - Requests.lua

| Function | Behaviour |
|---|---|
| `Classify(text)` -> `kind, station` | `"request"` when the text matches a keyword (`requests.exact`: the whole message; otherwise the keyword as whole words anywhere in it - "bag" matches "a bag pls", not "garbage"), with the station 1-4 if a lone digit follows or precedes it and `requests.stepNumbers` is on; `"step", n` when the whole message is just a digit 1-4 (or "step 2", "#2"); `"leave"` for "-keyword"; nil otherwise. Pure - no side effects. |
| `Handle(sender, text, channel)` -> entry or nil | the full flow for one chat line (`channel` = `WHISPER`, `SAY`, `YELL`, `PARTY`, `RAID`, `GUILD`, `CHANNEL`): readable check, listen toggle, clicker check, blacklist, faction filter, `Customers.Upsert(sender, { station = n }, "whisper")` (station only when `quests.whisper`), auto-reply (only if the sender whispered us this session), auto-invite. A `"step"` message only counts from an existing customer; `"leave"` removes them. |
| `Invite(key)` -> bool | invites one customer (out of combat irrelevant; not if already grouped); sets `invited`; whispers `messages.invite`; converts to raid first when the party is full and `service.autoRaid` |
| `InviteAll()` -> number | invites every `waiting` customer not in the group |
| `Reply(key, messageKey)` -> bool | whispers `ns.Message(messageKey, entry)` - only to someone who whispered us this session, respecting the per-sender cooldown and the cap of 5 automatic whispers per sender per hour |
| `ReplyWait(key)` -> seconds | until the cooldown allows the next automatic whisper |
| `IsClicker(name)` -> bool | in `service.clickers` or a trusted sync peer |
| `Keywords()` -> array | lower-cased keyword list |

Clickers and sync peers are invited on request but never become customers and are never
whispered. Auto-invites react to a request in any listened channel; automatic whispers need
a whisper from that person first (any text). The hourly cap is what ends an exchange with
somebody else's auto-responder.

Adding by hand and from the group (0.2.0):

- `Add(name, station?, quiet?) -> entry, created | nil, reason` - with a station the source is
  `manual`; without one the station is `ns.MyStation()` with source `whisper` (a guess).
  Reasons: `self`, `invalid`, `clicker`, `blacklisted`, `unavailable`.
- `AddUnit(unit, station?, quiet?)`, `AddGroup() -> n`, `GroupCandidates() -> { {name, unit, class} }`.
- `HasAddon(name) -> bool` - said "hi" on addon prefix `BagLadyHi` this session (independent of sync).
- `SweepGroup()` - lists group members now; runs by itself `HI_WAIT` (6 s) after someone joins
  when `requests.autoAddGroup` is on. A member is listed at most once per stay in the group.
- `HookUnitMenus()` / `ExtendUnitMenu(owner, root, context)` - `Menu.ModifyMenu` entry, gated by
  `requests.unitMenu`.
- Settings: `requests.autoAddGroup` (true), `requests.unitMenu` (true).

### 7.5 Payments (`ns.modules.Payments`) - Payments.lua

| Function | Behaviour |
|---|---|
| `PriceFor(entry)` -> copper | price of the next summon: `SUMMON` -> `service.priceSummon`; `CHAIN` -> `service.priceChain` if nothing was charged yet, else 0; `TIP` -> 0 |
| `Owed(key)` -> copper or nil | `entry.owed`; nil for a key that is not on the list (so `ns.Tokens` falls back to the entry it was given) |
| `IsUnpaid(entry)` -> bool | `service.unpaidWarning` and `owed > 0` |
| `Credit(name, copper, note)` -> entry or nil | records a payment: `Customers.AddPayment`, session + lifetime totals, `PAYMENT` event, `messages.thanks` whisper, `ns.Alert("payment")`. Used by the trade tracking and by a manual "paid" action. |
| `Session()` -> `{ started, earned, payments, summons, customers }` | `db.char.session` |
| `Lifetime()` -> `{ total, payments, summons, customers }` | `db.global.earnings` |
| `ResetSession()` | zeroes the session, `started = ns.Now()` |
| `Refund(name, copper)` -> entry or nil | gold handed back: off their paid total and the earnings (at most what they paid) |
| `Remind(key)` -> bool | whispers `messages.unpaid` to a customer who owes |
| `Trade()` | the trade being watched (`partner`, `received`, `given`) or nil |

Trade tracking: `TRADE_SHOW` (remember the partner's name), `TRADE_MONEY_CHANGED` /
`TRADE_ACCEPT_UPDATE` (remember `GetTargetTradeMoney()`), `UI_INFO_MESSAGE` with
`ERR_TRADE_COMPLETE` -> `Credit(partner, received - given)` if the partner is a customer and the
net is positive (`Refund` when it is negative).
On `CUSTOMER_DELIVERED` it counts `summons` and calls `Customers.AddCharge(key, PriceFor(entry))`
(price taken before the charge) - unless `repeated` is true: a second summon to a stop that was
delivered before is free. The event is local only, so a delivery is charged exactly once, by the
warlock that made it; the charge reaches the others inside the entry's `money`. On
`CUSTOMER_ADDED` (local) it counts `customers`.

### 7.6 Summon (`ns.modules.Summon`) - Summon.lua

| Function | Behaviour |
|---|---|
| `SetupRow(button)` | once per secure row (call it from the list's `build`): hooks `PostClick` for the non-secure actions and remembers which entry was clicked |
| `BindRow(button, entry)` -> bool | points the row at a customer (or clears it with `nil`); sets secure attributes; **returns false and does nothing in combat**. Sets `button.entry`. |
| `NextButton(parent)` -> button | the secure "Summon next" button (`UI.Button` with `SecureActionButtonTemplate`, primary); created on the first call, re-parented never - call it once. It rebinds itself to `Customers.Next(ns.MyStation())` after `CUSTOMER_CHANGED`, `CUSTOMER_REMOVED`, `ROSTER_CHANGED`, `STATION_CHANGED` (once per frame, out of combat; after combat otherwise). Caller sets size and position. Also reachable as `/click BagLadySummonNext`. |
| `Next()` -> entry or nil | who that button would summon |
| `Shards()` -> number | soul shards in bags |
| `MyStation()` -> 0-4 or nil | `ns.MyStation()` |
| `CanSummon(entry)` -> `ok, reason` | reasons: `"nogroup"` (not in your group), `"nostation"`, `"noshards"`, `"wrongstation"` (entry.station ~= yours), `"unpaid"` (warning only - still summonable) |
| `StatusText(entry)` -> `text, color` | row status for the main window: "waiting 3m", "invited", "summoning...", "pending"/"accepted"/"declined" from `C_IncomingSummon`, "at Stonetalon", "done" |

Row clicks: **left** = Ritual of Summoning on the customer (`type1 = "spell"`, `unit1`), **right**
= target them, **middle** = `Customers.Remove(key)`, **shift + left** = whisper
`messages.step` again (no cast). The secure action runs on the press or on the release
depending on the client's cast-on-key-down setting, so `PostClick` notes a left click on both;
remove and the step whisper act on the release. On `UNIT_SPELLCAST_SUCCEEDED` (player only, via `ns.OnUnit`; spell 698, readable
args) for the clicked/targeted customer: `SetStatus(key, "summoning")`, fire `SUMMON_STARTED`,
whisper `messages.incoming`, announce `messages.clickers`. When the customer arrives (the
summon was accepted / they are in range at your station) and `quests.summonAdvance` is on:
`Customers.MarkDelivered(key, station)`, whisper `messages.step` (or `messages.finished`
after station 4). A second "succeeded" for the same customer within a few seconds is the same
Ritual and is ignored. Counts the shards once on the frame after a burst of `BAG_UPDATE` (one per bag), fires
`SHARDS_CHANGED` when the count changed, prints one
line when it drops to `service.lowShards` or below, and warns (`ns.Alert("warn")`) when it reaches 0.

### 7.7 Ads (`ns.modules.Ads`) - Ads.lua

| Function | Behaviour |
|---|---|
| `Channels()` -> array | `{ { key = "GENERAL", label = "General", chatType = "CHANNEL", named = true }, ... }` in the order GENERAL, TRADE, LFG, CUSTOM, SAY, YELL, GUILD |
| `Due()` -> number | enabled channels whose interval has passed (and whose channel is joined, and that have a non-empty variant) |
| `SendDue(max)` -> number | **only from a click / key press**: sends one message for each due channel (at most `max`, default all) with `ns.Send(msg, chatType, target, true)`, stamps `db.char.adLast[key] = ns.Now()`, rotates the variant; returns the number sent. A variant over 255 bytes is never sent: it is skipped with a one-time printed warning naming channel, set and variant, another variant of the set that fits is sent instead, and when none fits the channel waits out its interval |
| `NextIn()` -> seconds or nil | time until the next channel becomes due (0 when one is due, nil when none is enabled) |
| `Preview(channelKey, variant)` -> `text, ok, bytes` | the expanded message that would be sent next there (or a given variant index); `bytes` as sent (a `|` counts twice), `ok` = it fits a chat line |
| `WaitFor(channelKey)` -> seconds or nil | time until that channel is due |
| `Reset(channelKey)` | makes a channel due now (nil = all) |

Variants: the non-empty strings of `messages.ads[set]`; picked at random but never the same
twice in a row when there are several (`db.char.adVariant`). Tokens: `ns.Tokens()`. Messages
over 255 bytes are not sent (see `SendDue`); Options shows the counter in red. A ticker
(1s) fires `ADS_DUE(count)` when the count changes and plays `ns.Alert("due")` if `ads.sound`.
Nothing is ever sent from the ticker.

### 7.8 MainWindow (`ns.modules.MainWindow`) - MainWindow.lua

| Function | Behaviour |
|---|---|
| `Toggle()`, `Show()`, `Hide()` | refuse in combat with a printed line (the window holds secure rows) |
| `IsShown()` -> bool | |
| `Refresh()` | repaint header, tabs and rows (safe in combat: texts only) |

Frame name `BagLadyMain` (`combatLocked = true`, `scale`/`alpha`/`escClose`/`unlocked` wired to
`scale`/`opacity`/`escClose`/`locked`). Header: your station (and peers from `Sync.PeerAt`),
`Summon.Shards()` (warning colour at or below `service.lowShards`, red at 0),
`Payments.Session().earned`. `UI.Tabs` for the `filter` setting
(All / start / 1-4 / Done, with counts). `UI.ScrollList` with `SecureActionButtonTemplate` rows:
class-coloured name, `UI.Pips` (click = `Customers.SetStation(key, i, "manual")`), status
(`Summon.StatusText`), paid/owed, source; `build` calls `Summon.SetupRow(row)`, `paint` calls
`Summon.BindRow(row, entry)` only when `not inCombat`. Footer: Start / Stop (`ns.SetRunning`;
lit while stopped, and Advertise and Invite all are disabled until started), Advertise (glows on `ADS_DUE`,
click = `Ads.SendDue()` + `ns.FlushPending()`), `Summon.NextButton(win)`, Invite all
(`Requests.InviteAll()`), Options. Compact mode hides the summary card only (its facts move to
the subtitle); the four buttons stay. Refreshes on
`CUSTOMER_CHANGED`, `CUSTOMER_REMOVED`, `ROSTER_CHANGED`, `STATION_CHANGED`, `PAYMENT`,
`ADS_DUE`, `PENDING_CHANGED`, `SHARDS_CHANGED`, `PEERS_CHANGED`, `RUNNING_CHANGED` (coalesced to one refresh per
frame) and once a second while shown, when only each row's status and wait cells are repainted.

### 7.9 Options (`ns.modules.Options`) - Options.lua

| Function | Behaviour |
|---|---|
| `Toggle(tab)`, `Show(tab)`, `Hide()` | `tab` optional (key below, case-insensitive) |
| `Refresh()` | re-reads every control; also assigned to `ns.RefreshOptions` |

Frame name `BagLadyOptions` (not combat locked; `scale = optionsScale`, `escClose = true`,
position `optionsPos`). Tab keys: `General`, `Service`, `Requests`, `Messages`, `Advertising`,
`Quests`, `Sync`, `Customers`, `Profiles` (remembered in `optionsTab`). Every control reads
with `ns.Get` and writes with `ns.Set`; prices are edited as gold text via `ns.ParseMoney` /
`ns.Money`; message templates use `UI.MultiLineField` with `counter = true` and a `count`
that measures the expanded preview (`ns.Format(text, ns.Tokens(sampleEntry))`). Reads from
other modules: `Quests.Sources()`, `Quests.AddonStatus()`, `Sync.Peers()`, `Sync.LastSync()`,
`Ads.Channels()`, `Ads.Preview()`, `Customers.BlacklistList()`, `Customers.History()`,
`Payments.Session()`, `Payments.Lifetime()`. Destructive buttons use `UI.Arm`.

---

## 8. Tests

```
pip install lupa
python tests/harness.py            # everything
python tests/harness.py core -v    # files matching a word, listing each test
```

The harness loads the toc's files in order (skipping ones that don't exist) into LuaJIT with
the real Ace3 libs and `tests/wowstub.lua`, then runs each `tests/test_*.lua` in a fresh
state. A test file:

```lua
local ADDON, ns, T = ...
T.test("what it checks", function()
	T.eq(ns.Data.StationForQuest(79974), 3)
end)
```

Assertions: `T.eq(got, want, msg)` (deep), `T.ok(v, msg)`, `T.no(v, msg)`, `T.near(got, want, eps)`,
`T.raises(fn)`. A test also fails when the error handler was called during it. Steering the
stub: `WoW.state` (`combat`, `inGroup`, `inRaid`, `inInstance`, `zone`, `mapID`,
`units[unit] = { name, surname, class, faction, level }`, `channels`, `items[id]`,
`unitQuests[unit] = { [questID] = true }`, `money`), `WoW.SetCombat(bool)`, `WoW.Fire(event, ...)` (returns
how many frames it woke; a `RegisterUnitEvent` frame only when the first argument is its unit),
`WoW.Advance(seconds)` (timers and OnUpdate), `WoW.sent` (chat lines: `{ msg, chatType, target }`),
`WoW.addonMessages`, `WoW.printed`, `WoW.invited`, `WoW.SECRET` (a value that errors when
used), `frame:Click(button, down)` and `frame:Run("OnEvent", ...)` on stub frames. The stub's
`SetAttribute` raises on secure frames in combat, so rule 1 violations fail tests. Add API
stubs you need to `tests/wowstub.lua` (append; don't change existing behaviour). Each module
should come with `tests/test_<module>.lua`. `tests/customers_stub.lua` is a stand-in for the
customer list used by the Requests, Payments, Summon and Ads tests; `tests/test_integration.lua`
runs those modules against the real list - a change to the Customers API needs both updated.
