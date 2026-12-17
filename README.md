# VoidSequencer - One Button Rotation Helper

**Works on:** WoW Midnight · WoW Forever (Rogue, Warrior, Paladin, Hunter, Mage, Shaman and Druid so far)

**One key, your whole rotation: built from what the best players actually press.**

VoidSequencer puts your spec's rotation on a single key. Every spec and every hero tree has one, built from the casts of top Mythic players. Pick a recommended build, press 1, and play. You still press the key for every cast; VoidSequencer only picks which spell.

> **Beta.** Every spec has a rotation, but most were generated from top players' fights and haven't been tested in game by us yet. They're labelled **Top players (beta)** in the rotation picker. The ones built and tested by hand are labelled **Tuned**. Tell us how yours plays and it moves up.

---

## Features

### A Rotation for Every Spec and Hero Tree
- **All 40 specs** — tanks and healers included, with a rotation for each hero tree.
- **Built from real play** — how often top players press each spell, in what order, with their cooldowns.
- **Cooldowns wait for their setup** — when top players always set a cooldown up first (Call Dreadstalkers before Summon Demonic Tyrant, Meteor before Combustion), it waits for that setup to land.
- **Rotation picker** — the automatic choice for your hero tree, or any tuned or generated rotation for your spec.
- **Healers** — one loop: heals land on whoever you hover, damage on a hovered enemy, and with nothing hovered the heal goes on you.
- **Single Target / AoE switch** — flip it for packs; your spec and hero tree changes are followed on their own.

### Grows With You While Leveling
- **No dead presses** — spells you haven't learned or talented yet are left out of the key.
- **New spells join by themselves** — the moment you learn one, it's in the rotation.
- **A start for brand-new characters** — with only a couple of the rotation's spells known, your class's basic attacks fill in until the real rotation takes over.

### One-Click Talent Builds
- **Builds for every spec and hero tree** — from the top Mythic+ players and the top raid players.
- **Switch to a build** — one click changes spec (if needed), talents and hero tree.
- **Put a build on your current talents** — it's laid onto your talent tree; open Talents and click Apply.
- **Leveling** — pick the build again after a level-up to spend the new points.

### Build Your Own Rotation
Don't like the suggested rotation? Make your own, completely. Every button has a tooltip that says what it does.
- **Your own rotations** — keep as many as you like per spec (WoW Forever: per class) next to the suggested one, and switch between them under **Rotation** in `/vseq`.
- **Never wiped by an update** — the suggested rotation is never edited in place: your first change makes your own copy of it. Updates only ever change the suggested one.
- **Start from a copy or from empty** — copy what runs now and tweak it, or start with a blank list.
- **Spell picker from your spellbook** — every tab of your spellbook, your pet's spells, trinkets and bag items with a Use: effect. No macro syntax needed.
- **Fallbacks** — a step can hold several spells: the first one that's ready is cast.
- **Macro lines for experts** — type any macro line into a step (`/castsequence`, `[mod:shift]`, `/use 13`...).
- **Every press** — lines that run before each step, like `/startattack` or `/petattack`.
- **Modifier casts** — hold Alt, Ctrl or Shift while pressing your key to fire a spell you choose (a cooldown, a defensive, an external).
- **Share as text** — export a rotation and paste it in Discord or to a friend; they import it in one click. Plain readable text, so anyone can check what it casts.
- **Rename, delete, restore** — and "Restore suggested steps" puts the suggested steps back into your copy.

### WoW Forever: Rogue — Dungeon, PvP and Farming
- **One switch, three things to do** — the switch next to your key says what key 1 is set up for: **Dungeon**, **PvP** or **Farming**. Right-click it to pick one. In Dungeon, a left-click flips Single Target / AoE as before, when your rotation has an AoE version (the Mutilate one doesn't: it's the same on packs, so the switch just says Dungeon). Picking one in a fight takes effect when the fight ends.
- **Dungeon follows your talents** — built from the top players' raid fights. With Mutilate learned: Mutilate, then Slice and Dice or Eviscerate, with Shank and Cold Blood on cooldown. With Hemorrhage learned: Hemorrhage, then Death Mark, Rupture or Slice and Dice, with Shank, Ghostly Strike into Garrote, and Premeditation. Any press from Stealth opens. Without either, your Sinister Strike or Backstab rotation runs.
- **PvP** — key 1 opens from Stealth with Premeditation and Cheap Shot, builds with Hemorrhage, keeps Ghostly Strike and Shank going, and finishes with Eviscerate, with Cold Blood and Blood Fury used on cooldown. Your sword set keeps its own PvP rotation.
- **Farming** — for stealth gold runs (pickpocketing, then a boss): every press opens from Stealth with Premeditation and Garrote, then Hemorrhage with Expose Armor, Slice and Dice and Death Mark as the finishers. Pick Pocket and Sap stay on your own keys. It shows up once your talent set has Hemorrhage. With VoidBars, you can pick it from your other talents too: the switch activates your Farming talents first.
- **Raid** (with VoidBars) — a fourth choice on the switch: key 1 runs the Dungeon rotation of the talents you're on, and VoidBars puts on your Raid keys, gear and talents.
- **Solo on Combat** — when you're not in a group, Cheap Shot opens every fight from Stealth and Kidney Shot follows it, so a tough mob stays locked down. In a group, Ambush opens from behind as before. Entering Stealth always puts key 1 back on the opener.
- **Talent builds for each** — "Mutilate daggers (dungeons + raids)", "Subtlety (raids)", "Combat (raids)", "Subtlety daggers (battlegrounds)" (plus a survival version) and "Farming" in the build list. With dual specs, pick a build while the talent set you want it on is active.
- **Made for how WoW Forever casts** — on WoW Forever a key press stops at the first spell that can't go off, so every cooldown gets its own press and a dodged or parried strike never leaves the key stuck.
- **With VoidBars** — each of the three keeps its own keys 2-7, Shift 1-7 and gear, and they swap with the switch.

### WoW Forever: Warrior — Fury and Protection (new, tell us how it plays)
- **Built from real WoW Forever warriors** — the spells, their order and the talent builds come from over a thousand warriors seen on WoW Forever and their talents, not from a Classic guide.
- **Fury** — Whirlwind first, then Bloodthirst, both on cooldown; Execute often (it matters most on bosses), Reckless Swings to open, Berserker Rage on cooldown, Heroic Strike as the rage dump; on packs Whirlwind first and Cleave. Fight in Berserker Stance (Whirlwind needs it).
- **Protection (tank)** — Shield Block, Shield Slam and Revenge on cooldown, Thunder Clap (on cooldown on packs), Sunder Armor in between, Heroic Strike on one target and Cleave on packs. Stay in Defensive Stance. Picked by itself once you have Shield Slam; or pick either under **Rotation** in `/vseq`.
- **Talent builds** — "Fury (dual wield)" and "Protection (tank)", the most common full builds of level-60 warriors on WoW Forever (the tank build takes Improved Thunder Clap).
- Charge, Taunt, Death Wish, Concussion Blow, Demoralizing Shout (keep it up on packs and bosses), your other shouts and your big defensives stay on your own keys.
- Something feels off? Come tell us on Discord and we'll tune it with you.

### WoW Forever: Mage, Shaman and Druid (new, tell us how they play)
Built the same way as the warrior: from what the mages, shamans and druids in our own WoW Forever combat logs press, and from the top level-60 players' runs. Each one works from level 1: spells you don't have yet are left out until you learn them.
- **Mage, Frost** — Frostbolt, with Fire Blast and Ice Barrier on their own presses; AoE uses Arcane Explosion and Cone of Cold. **Farming** (from level 20): put your mouse on the pack and key 1 drops Blizzard there. Frost Nova stays on your own key: when to freeze them is your call. **Arcane** picks itself once you have Arcane Wrath.
- **Shaman, Enhancement** — Stormstrike first, Earth Shock as the main Shock, Flame Shock once on each new target, and Searing Totem on the first press of every fight and on each new target; AoE adds Fire Nova. Lightning Bolt on a Maelstrom Weapon proc, heals and your other totems stay on your own keys.
- **Druid, Feral, in every form** — caster form: Moonfire once per target, then Wrath. Cat Form: Faerie Fire once per target, then Rake, Claws, Rip and Ferocious Bite; in Prowl, Pounce opens. Bear Form: Maul, Swipe and Demoralizing Roar. Shred and Ravage (they need you behind) stay on your own keys.
- **Talent builds** — "Frost (leveling + AoE farming)" and "Arcane/Fire (dungeons + raids at 60)"; "Enhancement (leveling + dungeons)" and "Restoration (healer)" for shamans; "Feral (leveling + stealth runs)" and "Restoration (healer)" for druids. Each is the most common full build of its kind among level-60 players on WoW Forever.

### Your Key, Your Call
- **Enable toggle** — switch it off and key 1 goes back to whatever you had bound there.
- **Any key or the mouse wheel** — Set Keybind takes a key, the mouse wheel (up or down: each notch is one press), mouse buttons 3-5, or an Alt / Ctrl / Shift combination.
- **Mode switch key** — pick a second key and each press flips Single Target / AoE, like clicking the switch. Works in combat and with the on-screen switch hidden.
- **Key press light** (optional) — a small square that lights while your rotation key is down and stays lit for 1 second after your last press, so you can see at a glance whether you're still pressing it. Drag it anywhere while the options are open; pick its size and color.
- **Rotation check** — shows how many of the rotation's spells you have, like "6 of 9 spells, the rest join as you learn them".

---

## Slash Commands

| Command | What it does |
|---|---|
| `/vseq` | Open the options (also `/voidsequencer`) |
| `/vsimport` | Put your spec's top recommended build on your talents, then click Apply in Talents |
| `/vscheck` | Rotation check: which of the rotation's spells you have |
| `/vsbuild` | Show your current talent build string to copy |

---

## Getting Started
1. Install with the CurseForge app, or copy the `VoidSequencer` folder into
   `World of Warcraft/_retail_/Interface/AddOns/` (WoW Forever: `_forever_/Interface/AddOns/`).
2. Restart WoW or `/reload`.
3. Your rotation is already on **key 1**. Open `/vseq` to pick a recommended build or another rotation, then press 1.

---

## Is This Allowed?

Yes. VoidSequencer is a one-button macro: a secure button whose macro is rebuilt out of combat and casts one spell per key press. Nothing casts without you pressing the key, there's no input simulation, and no combat logic runs on its own. It only takes away the "which button next" part.

---

## Good to Know
- **English game client only** — rotations cast spells by their English names.
- **Where the rotations come from** — top players' fights and Blizzard's own game data, refreshed when talent trees change.
- **Your settings** — saved per character: your key, your rotation picks and your own rotations.

---

## Compatibility
- **WoW Midnight** 12.1.5 (Season 2): every spec
- **WoW Forever**: Rogue, Warrior, Paladin, Hunter, Mage, Shaman and Druid rotations so far; on other classes build your own
- Works on its own; no other addon needed.

---

*Part of the Void addon family by Vede · MIT licensed · [Source & bug reports](https://github.com/bughatti/voidsequencer) · [All Void addons](https://www.curseforge.com/members/bughatti/projects) · free M+ & raid player lookups at [voidscout.io](https://voidscout.io) · more at [tinkerline.io](https://tinkerline.io/addons/voidsequencer/) · [Discord](https://discord.gg/7ZHmx7zMDh)*
