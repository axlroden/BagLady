<p align="center"><img src="media/logo.png" width="128" alt="Bag Lady logo"></p>

# Bag Lady

A summoning-service desk for the **Cozy Sleeping Bag** quest chain on **WoW Forever**. You park
warlocks at the four stops of the chain; customers whisper a keyword, get invited, and each
warlock summons them to its stop with one click. Bag Lady keeps the customer list, works out
which stop everybody needs next, tracks who paid what, reminds you when an advertisement is due
and keeps all of that in step between your warlock accounts.

## Features

- **Customer window** (`/bl`) - one row per customer: name, five squares for the start and the four stops,
  status (waiting 3m, invited, pending / accepted / declined, at Stonetalon, done), what they paid
  and owe, and where the step is known from. A tab per stop with counts. Header with your stop,
  soul shards, earnings and where your other warlocks are.
- **Click to summon** - left-click a row to cast Ritual of Summoning on that customer,
  right-click to target them, middle-click to remove, Shift + left-click to whisper "what to
  click here" again. *Summon next* takes the first customer in your group who needs your stop
  (also as `/click BagLadySummonNext` for a macro or key binding).
- **Requests** - keywords in whispers (and, if you like, party, raid, say, yell, guild or
  channels) make a customer: "bag", "sleeping bag", "inv", "summon", "123". "bag 3" or a later
  "3" tells you the stop they need. "-bag" leaves the queue. Requests can be answered with a
  whisper and an invite automatically.
- **Step tracking** - from the game's quest check on group members, NaowhForever's shared quest
  progress, Questie, an Attune survey, the numbers customers whisper and your own summons.
- **Payments** - gold received in a trade is credited to that customer when the trade
  completes; every delivery is charged at your price (per summon, once for the chain, or tips
  only). Rows of customers who still owe are marked, and you are warned before summoning them.
- **Advertising** - a message per channel on its own timer, in two sets of three variants. The
  *Advertise* button lights up when something is due; one click sends one line per due channel.
- **Messages** - every whisper and announcement is a template with tokens (`{name}`, `{zone}`,
  `{object}`, `{price}`, `{owed}`, ...) and a live preview with a byte counter.
- **Blacklist and history** - blocked players are never invited or answered; removed customers
  go to a searchable history.
- **Sync** - customers, payments, the blacklist and "who stands at which stop" are shared
  between your warlocks through addon messages.
- **Profiles** for settings; customer data is shared by the whole account.

## Quick start

1. Install the folder as `Interface\AddOns\BagLady` on every warlock account and log in.
2. `/baglady` or `/bl` opens the customer window, `/bl options` the settings (also: the gear in
   the window, or right-click the minimap button).
3. *Options -> Service*: your prices, and the stop you serve - "Auto" takes it from the zone you
   stand in, or fix it to the start or 1-4.
4. *Options -> Sync*: list your other warlocks (first name and surname) - on every one of them.
5. Stand at your stop with soul shards and two helpers for the portal, open `/bl`, press
   *Start*, and click *Advertise* when it lights up.

Bag Lady stays quiet until you press *Start*: no auto-replies or invites when someone says
"summon", no whispers or "need clicks" lines when you cast a Ritual for a friend, no ads, and
trades aren't counted. *Stop* (or `/bl stop`) makes it quiet again. It keeps running through a
`/reload` and is stopped again after a fresh login.

## Adding customers

- **Automatically from your group**: everyone in your party or raid who does not run Bag Lady is
  listed a few seconds after joining, at the stop you serve. Your other warlocks and helpers run
  the addon, so they are skipped; helpers without it go in *Options, Service, Portal clickers*.
  If someone turns out to run the addon after being listed, they are taken off again.
- **By request**: a whisper (or group chat line) with one of your keywords.
- **By hand**: the *Add* button in the customer window (name, target, whole group, one member),
  the right-click menu of any player ("Bag Lady: add as customer"), `/bl add <name> [start|1-4]`,
  `/bl add` for your target, or `/bl addgroup`.

A customer added without a stop number is placed at the stop you serve as a guess; quest tracking
or a click on the squares corrects it.

## A typical service run

The start and the four stops, in the order a customer needs them:

| Stop | Alliance customers | Horde customers | They click |
|---|---|---|---|
| Start | Westfall, Alexston Farmstead | The Barrens, burnt tower south of Camp Taurajo | Burned-Out Remains |
| 1 | The Barrens, burnt tower south of Camp Taurajo | Westfall, Alexston Farmstead | Burned-Out Remains |
| 2 | Stonetalon Mountains, camp north-east of Sun Rock Retreat | same | Pocket Litter, then the Mound of Dirt |
| 3 | Loch Modan, Stonewrought Dam | same | Carved Figurine |
| 4 | Arathi Highlands, Thoradin's Wall | same | Messenger Bag, then the Satchel |

The start is where the first quest is picked up. Serve it by standing there (or *Options ->
Service -> Stop you serve*), or leave it out: customers who travel there themselves begin at stop 1.
While you serve it, people who ask without naming a stop are put at the start; they can also
whisper "bag start". Warlocks on an older version don't see customers waiting for the start.

1. One warlock per stop, all in one raid together with the portal clickers. Make the warlocks
   raid assistants: only the leader and assistants can invite.
2. A customer whispers one of your warlocks "bag". They appear in the list on every warlock,
   get the auto-reply and an invite.
3. Once they are in the raid, the warlock whose stop they need sees them on top (and on
   *Summon next*). One click casts the Ritual; the addon whispers the customer and asks the raid
   for portal clicks.
4. When they accept the summon, the stop is marked delivered, the price is charged, and they are
   whispered what to click. Their row moves to the next stop's tab on every warlock.
5. They click the object, the next warlock summons them, and so on. After stop 4 they are
   "done" and leave the list after a few minutes.
6. They pay by trading gold to any of your warlocks, at any time; "owes" disappears everywhere.

Portal clickers listed under *Options -> Service -> Portal clickers* and your own synced
warlocks are invited when they ask but never become customers.

## Step tracking, and its limits

A customer's *station* is always "the stop they must be summoned to next". It is set by the
most trusted source that has spoken; a weaker source may move a customer forward but never
back:

| Source | What it knows |
|---|---|
| By hand (the squares on the row: click = needs this stop, right-click = this stop is done) | whatever you say - always wins |
| Your own summon | the stop you just delivered them to |
| Quest log of group members (the game client) | which chain quest they hold right now |
| NaowhForever "Share Quest Progress", Questie, Attune | the same from their addons, if they run one; Attune also knows completed steps |
| Chat ("bag 3", "3") | what the customer says |

Limits you should know:

- Nothing can read another player's *completed* quests except Attune, and only if they run it.
  A customer between two quests (turned one in, not yet picked up the next) is invisible to the
  quest check; the last known stop stays.
- The quest check only works on people in your group, and whether Forever answers it for quests
  you don't hold yourself has to be confirmed in game (see the checklist).
- NaowhForever only shares quest progress inside a party, not a raid.
- **RestedXP has no Sleeping Bag guide on Forever**, so there is nothing to read from it.
- When in doubt, ask the customer for the number or click the square.

## Game rules and other limits

- **Public advertising always needs your click.** The game only sends messages to channels
  (General, Trade, custom channels) and to say / yell outdoors from a mouse click or key press.
  Bag Lady's timers only tell you a message is due; the *Advertise* button or `/bl ads` sends it.
  An ad longer than 255 bytes after its tokens are filled in is not sent at all (you get one
  warning naming it) - shorten it on the Messages tab.
- **Blizzard's addon policy forbids advertising services through addons.** Use the advertising
  part at your own discretion and your own risk; long intervals and the channels meant for
  services are the least you can do. Everything else works without it (*Options ->
  Advertising -> Run the advertising timers*).
- **Automatic whispers only answer whispers.** Someone asking in say, yell, party, raid or guild
  chat is listed and invited, but is not whispered until they whisper you. One person gets at
  most one automatic whisper per cooldown and five an hour.
- **Cross-faction.** A warlock can only group with and summon its own faction, so by default
  only your faction is accepted. Stop 1 is in the *other* faction's territory for each side
  (Alliance customers finish step 1 in the Barrens, Horde customers in Westfall); stops 2-4 are
  the same for both. Serving both factions needs warlocks of both.
- **The Ritual needs two more people.** Ritual of Summoning costs a soul shard and needs two
  group members besides the warlock to click the portal, standing at the stop.
- **Combat.** The customer rows are secure buttons: the window can't be opened, closed, resized
  or re-sorted in combat. Texts keep updating; everything else catches up when combat ends.
  Chat that the client hides from addons in combat is ignored, so a request whispered at that
  moment may be missed.
- A second summon to a stop a customer was already delivered to is counted but not charged.

## Sync between your warlocks

- On every warlock: *Options -> Sync -> Your other warlocks* - add the others by first name and
  surname. Listed names are trusted because the game itself tells the addon who sent a message.
- They find each other when they log in, when one joins the other's group, or with *Sync now* /
  `/bl sync`. After the first hello they exchange everything once, then only changes.
- What travels: customers (station, status, notes), money, removals, the blacklist, and each
  warlock's stop, zone and shard count. Messages go by addon whisper, or once over the raid
  when you share one. Both characters must be online.
- Money is kept per warlock inside each customer and summed up, so two warlocks recording
  payments for the same customer at the same moment never lose one. Every delivery is charged
  once, by the warlock that made it.
- For everything else the newest change wins. Two warlocks editing the same customer within
  the same second or two can overwrite each other's station or note; payments and delivered
  stops are safe from that.
- The **pass phrase** is optional: a character that proves it is trusted without being listed.
  Only a fingerprint tied to the sender and the time is sent, but it is not real encryption -
  somebody in your group could capture it and guess a short phrase. Prefer the list; if you use
  a phrase, make it long.
- Anyone who is neither listed nor proves the phrase is ignored completely.

## Commands

| Command | |
|---|---|
| `/bl` (or `/baglady`) | Show / hide the customer window |
| `/bl start` / `/bl stop` | Start or stop the service (stopped: Bag Lady says nothing on its own) |
| `/bl options [tab]` | Open the settings (General, Service, Requests, Messages, Advertising, Quests, Sync, Customers, Profiles) |
| `/bl ads` | Send the advertising messages that are due |
| `/bl sync` | Sync with your other warlocks now |
| `/bl add <name> [start\|1-4]` | Add a customer by hand (at that stop) |
| `/bl remove <name>` | Remove a customer |
| `/bl invite` | Invite everyone who is waiting |
| `/bl station <start\|1-4\|auto>` | Set the stop you serve |
| `/bl lock` / `/bl unlock` | Lock or unlock the window position (Shift + drag always moves it) |
| `/bl profile <name>` | Switch to (or create) a profile |
| `/bl resetpos` | Put the windows back in the middle of the screen |
| `/click BagLadySummonNext` | In a macro: the *Summon next* button |

## In-game test checklist

The addon has an offline test suite, but these things only a live client can confirm. Go through
them once before relying on it.

Start / Stop
- [ ] After logging in the window shows *Start*; whisper yourself "bag" from another character:
      no reply. Press *Start*: the next "bag" gets the reply and an invite. `/reload`: still running.

Names
- [ ] `/dump UnitName("party1")` - is the second value the surname? The addon builds
      "First Surname" from it.
- [ ] The sender of a whisper (`CHAT_MSG_WHISPER`): "First Surname", "First-Surname" or the
      first name only? A customer who whispers and then joins the group must stay one row, turn
      "invited" and get their class colour.
- [ ] The sender in `CHAT_MSG_ADDON`: the same question for sync. With two listed warlocks
      online, both must show each other as online on the Sync tab. If the sender arrives as a
      first name only, a stranger sharing that first name could pass for your warlock - check
      this before trusting sync on a busy realm.
- [ ] Whispering "First Surname" works (auto-reply arrives), and the "No player named ..." line
      after a hello to an offline warlock stays out of chat.
- [ ] `C_PartyInfo.InviteUnit("First Surname")` invites the right player.

Quest tracking
- [ ] `/dump C_QuestLog.IsUnitOnQuest("party1", 79192)` on a customer who holds Stepping Stones
      while you don't. `true` means the quest check works; `false` or an error means it only
      answers for quests you share, and the "Quest log of group members" source is useless.
- [ ] The quest ids on Forever: 79008 / 79007 (step 1), 79192, 79980, 79974, 79975, 79976.
- [ ] A customer running NaowhForever (party, "Share Quest Progress" on), Questie or Attune
      moves to the right stop; *Options -> Quest tracking -> Helper addons* shows what was heard.
- [ ] Auto station: in each chain zone the header shows the right stop (map ids 1413, 1436,
      1442, 1432, 1417, and 1424 for the Hillsbrad side of Thoradin's Wall).

Summoning
- [ ] Left-click on a row casts Ritual of Summoning on that customer without you targeting them
      first. If the client insists on a target, the unit binding has to become a target macro.
- [ ] The click casts exactly once with "cast on key down" both on and off.
- [ ] Shift + left-click whispers the step and does **not** cast (`shift-type1 = "none"`).
- [ ] Right-click targets; middle-click removes.
- [ ] After the cast the customer's row says "summoning...", then "pending" and "accepted"
      (`C_IncomingSummon`), then "at <zone>"; the customer is whispered once per Ritual (the
      "cast succeeded" event should not arrive twice for cast and channel).
- [ ] A declined or ignored summon puts them back to "invited" after the time-out.
- [ ] The shard count follows your bags, soul bag included.
- [ ] `/click BagLadySummonNext` from a macro.

Combat and taint
- [ ] With the window open, enter combat: no "interface action failed because of an addon", the
      rows keep their customers, Esc does not try to close the window, and after combat the list
      refreshes by itself.
- [ ] The squares and the "..." button sit on secure rows: clicking them in and out of combat
      must not break the row's own click or raise a taint error.
- [ ] The scale slider, compact mode and the row count while in combat apply after combat.

Menus and windows
- [ ] The "..." menu opens, and its *Whisper* submenu lists the messages (`MenuUtil` submenus).
- [ ] Dropdowns on the settings pages open and select.
- [ ] Dragging the opacity or visible rows slider: the thumb follows the mouse smoothly, the window
      follows a moment later and ends on the value where the mouse was released.
- [ ] Minimap button: left = window, right = settings.

Trades and payments
- [ ] Take gold from a customer in a trade: "X paid ..." is printed once, when the trade
      completes, for the right person (`UnitName("NPC")` is the trade partner), and not when the
      trade is cancelled.
- [ ] A trade with somebody who is not a customer credits nobody.

Chat
- [ ] *Advertise* sends to General / Trade / LookingForGroup (channel names as on Forever) and
      to say / yell from the click, and `/bl ads` typed in chat does the same.
- [ ] A request in say or party chat makes a customer and an invite but no whisper.
- [ ] Converting a full party to a raid and inviting right after works.

Sync
- [ ] Two warlocks on two accounts: a customer added on one appears on the other; a payment on
      each for the same customer adds up on both; a removal and a blacklist entry travel.
- [ ] A character that is not listed (and has no pass phrase) changes nothing and gets no
      answer.
- [ ] With a pass phrase on both and no list: they find each other in a group.

- Adding from the group: a second account with Bag Lady joins and is NOT listed; a player without
  it is listed after about six seconds. Check the sender name format of the `BagLadyHi` addon
  message if your own warlocks show up as customers.
- The "Bag Lady: add as customer" entry appears in the right-click menu of raid frames, party
  frames, the target frame and chat names (`Menu.ModifyMenu` on Forever).

## Development

`CONTRACT.md` describes the core, the UI kit and every module's API. The tests run without the
game:

```
pip install lupa
python tests/harness.py
```

## License

MIT - see `LICENSE`.
