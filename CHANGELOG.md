# Bag Lady

## 0.4.1

- **Smoother frame rate.** Bag Lady does less work in the moments that used to cost frames:
  - Ritual of Summoning tracking listens to your own casts only, not to every cast of nameplates
    and raid members.
  - Looting or sorting your bags counts soul shards once, not once per bag.
  - Dragging a slider in the options applies the setting up to ten times a second instead of
    every frame; the slider itself still follows the mouse.
  - With the customer window open, the once-a-second update redraws only the wait times and
    statuses.
  - Chat Bag Lady doesn't listen to (trade, say, yell) and other addons' messages are passed over
    before any work.
- Nothing you see or set changes.

## 0.4.0

- **The start is a stop now:** The Barrens for Horde, Westfall for Alliance, where customers pick up
  the first quest. Stand there and the window says "Start"; it has its own tab and its own (first)
  square on every row. After the summon the customer moves on to stop 1 as usual, and is charged
  like for any other stop.
- While you serve the start, people who ask without naming a stop are put there. They can also
  whisper "bag start". Anyone who already has the quest goes straight to stop 1.
- Fix it with *Options, Service, Stop you serve* or `/bl station start`; `/bl add <name> start` adds
  someone there. Stops 1-4 keep their numbers.
- Update all your warlocks: older versions don't see customers who are waiting for the start.

## 0.3.0

- **Start / Stop:** Bag Lady only talks while the service is started. Press *Start* in the
  customer window (or `/bl start`). Stopped, it doesn't answer or invite when someone says one of
  your keywords, doesn't list group members, whispers and announces nothing when you cast a Ritual
  of Summoning, doesn't count trades and calls for no ads (Advertise and Invite all are greyed
  out). What you click yourself still works. It keeps running through a /reload and is stopped
  after a fresh login. The minimap tooltip shows which it is.

## 0.2.0

- Group members are listed automatically: everyone who joins your party or raid becomes a
  customer a few seconds later, at the stop you serve. Players running Bag Lady (your warlocks
  and helpers) and the portal clickers from the Service tab are left out. Switch it off under
  Options, Requests.
- *Add* button in the customer window: by name, your target, the whole group or one member.
- "Bag Lady: add as customer" in the right-click menus of players (unit frames, raid frames,
  chat names).
- `/bl add` without a name adds your target; `/bl addgroup` adds the group.

## 0.1.0

First version.

- Customer window (`/bl`): one row per customer with the four stops as squares, status, waiting
  time, paid / owed and where the step is known from; a tab per stop; header with your stop,
  soul shards, earnings and your other warlocks. Compact mode drops the header card and keeps
  the buttons.
- Click to summon: left-click a row casts Ritual of Summoning on that customer, right-click
  targets, middle-click removes, Shift + left-click whispers the step again. *Summon next* (also
  `/click BagLadySummonNext`) takes the first customer in your group who needs your stop.
- Requests: keywords in whispers and other chat ("bag", "sleeping bag", "inv", "invite",
  "summon", "123", matched as whole words; "bag 3" names the stop, "-bag" leaves). Auto-invite,
  and an auto-reply that only goes to people who whispered you first - one per cooldown, five an
  hour per person.
- Step tracking from the quest log of group members, NaowhForever, Questie, Attune, whispered
  numbers and your own summons; the squares set it by hand.
- Payments: trade gold is credited to the customer when the trade completes; deliveries are
  charged per summon, once for the chain, or not at all (tips). Unpaid customers are marked.
- Advertising: per-channel timers, two sets of three variants, sent by your click on
  *Advertise* or `/bl ads`. A message that doesn't fit a chat line is skipped, not cut.
- Message templates with tokens, live preview and byte counter.
- Blacklist and history.
- Sync between your warlocks: customers, payments (kept per warlock, so nothing is lost when two
  record at once), removals, blacklist, stops and shard counts. Trust by listed name, or by an
  optional pass phrase.
- Soul shard warning at a count you choose (*Options -> Service*).
- Settings in the addon's own window with profiles; minimap button.
