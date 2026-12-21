# VoidSequencer Changelog

## [2.0.0] — 2026-12-21

- **VoidSequencer is now part of VoidBars.** The rotation key lives in VoidBars 2.0 (its **Rotation key** tab; `/vseq` still opens it), with one window, one save and one update for all five Void combat addons. This version only hands each character's VoidSequencer settings to VoidBars the first time it logs in; once every character that used VoidSequencer has logged in once, you can remove it. With the CurseForge app, VoidBars installs itself with this update.

### Built after the last release, shipped inside VoidBars 2.0

- **WoW Forever Combat rogue, solo: no stuns on bosses that are immune to them.** Target Grol the Destroyer, Lady Sevine, Archmage Allistarj or Razelikh before the pull and key 1 skips Kidney Shot, which only used up your combo points there.
- **WoW Forever Combat rogue: the solo opener (Cheap Shot, then Kidney Shot) also runs when you're in a group with nobody else in it.** A layer hop can leave you "in a group" of one, and key 1 took that for a real group.
- **WoW Forever Subtlety rogue: an Eviscerate side on the switch.** In Raid (and in Dungeon on Subtlety talents), left-click the switch, or press your mode key, and key 1 uses Eviscerate instead of Death Mark, Rupture and Garrote. It's for targets that are immune to those, like Elder Tangleclaw's totems. It works mid-fight, and goes back to Single Target by itself after the fight.
- **WoW Forever Subtlety rogue (Raid, and Dungeon on Subtlety talents): Rupture stays up, and more Garrotes.** Key 1 now puts Rupture up early and renews it about when it runs out, saves its bigger finishers for Death Mark, and no longer casts Slice and Dice. It also waits for Ghostly Strike, which lets you Garrote without Stealth: before, Hemorrhage spent the energy first and it hardly ever went off.
- **The Dungeon / PvP / Farming / Raid switch is a big square icon now,** easier to click wherever you move it. The icon shows what key 1 runs: a crosshair for Single Target, Blizzard for AoE, your faction's honor badge for PvP, the raid emblem for Raid, a pile of gold for Farming. The activity (Dungeon, Raid, PvP or Farming) sits small just above it, and ST or AoE small just below it. It works the same as before: left-click switches ST / AoE, right-click picks the activity, right-click + drag moves it. Size: Small, Medium, Large (the default) or Huge, under "Look..." in /vseq.
- **The key press light is a border on the switch now,** not a separate square: it lights in your colour while you press key 1 and for a second after.
- **VoidBars:** moving the switch no longer drags the PvP bar along. The bar stays where it was.

## 1.4.10 — 2026-12-17

- **Raid activity.** Beside Dungeon, PvP and Farming, when VoidBars has its Raid setup (VoidBars 1.4.9). Key 1 runs the Dungeon rotation of the talents you're on, with its ST / AoE switch; picking Raid puts on VoidBars' Raid keys, gear and talents.
- **WoW Forever druid: a Feral rotation for key 1, from level 1, in every form.** Built from what the druids in our own WoW Forever combat logs press, and from the top level-60 Feral druids' runs.
  - **Caster form:** Moonfire once on each new target, then Wrath (levels 1-9, or whenever you drop out of a form).
  - **Cat Form:** Faerie Fire once per target, then Rake, three Claws, Rip, three Claws and Ferocious Bite. In WoW Forever you can cast Faerie Fire in Cat Form. Every fourth press is a plain Claw, so a dodged Claw can't leave a finisher stuck with no combo points. In Prowl, Pounce opens (level 36), and entering Prowl always puts key 1 back on the opener.
  - **Bear Form:** Maul, Swipe and Demoralizing Roar once a fight. Primal Bite and Lacerate join when you have them.
  - **Not on key 1:** Shred and Ravage, which need you behind the target, stay on your own keys.
- **WoW Forever druid: two talent builds.** "Feral (leveling + stealth runs)" is the single most common level-60 Feral build: Feral Swiftness by level 16, Shifting Power at 41. "Restoration (healer)" is the single most common level-60 Restoration build: Wild Growth at 42.
- **WoW Forever shaman: an Enhancement rotation for key 1, from level 1.** Built from what the shamans in our own WoW Forever combat logs press, and from the top level-60 Enhancement shamans' dungeon runs. Stormstrike comes first, Earth Shock is the main Shock, Flame Shock goes out once on each new target, and Searing Totem goes down on the first press of every fight and on each new target, so it's there when it counts. AoE adds Fire Nova, which needs that totem. The Shocks share one cooldown, so a press never tries two. Before you learn a spell, the one before it fills in: Lightning Bolt until Earth Shock (level 4), Earth Shock until Stormstrike. Lightning Bolt on a Maelstrom Weapon proc, heals and the other totems stay on your own keys.
- **WoW Forever shaman: two talent builds.** "Enhancement (leveling + dungeons)" is the single most common level-60 Enhancement build, and you get Stormstrike at level 25. "Restoration (healer)" is the single most common level-60 Restoration build, with Riptide at level 40.
- **WoW Forever mage: Frost and Arcane rotations.** Frost (from level 1) for leveling, with a Farming option from level 20: put your mouse on the pack and key 1 drops Blizzard there. Frost Nova stays on your own key. Arcane picks itself once you have Arcane Wrath. Talent builds: "Frost (leveling + AoE farming)" and "Arcane/Fire (dungeons + raids at 60)".
- **WoW Forever rogue on Combat, solo: Cheap Shot opens every fight, and Kidney Shot follows it.** When you're not in a group, every key-1 press in Stealth is Cheap Shot, even after a press that was out of range. The order is then one Sinister Strike and Kidney Shot, so the second stun starts about when Cheap Shot's ends. After that, Kidney Shot goes out again each time its cooldown is up, with the combo points built while you waited, so the stun is longer. Slice and Dice and Eviscerate fill in between. In a group nothing changes: no Kidney Shot (bosses can't be stunned), and Ambush opens from behind. Keep Kidney Shot on its own key too; key 1 only uses it solo.
- **WoW Forever rogue on Combat, in a group: key 1 always opens from Stealth now.** The first press after you enter Stealth (or Vanish) is the opener, whatever the last fight left behind; before, it could land on the Backstab press and do nothing. From behind it Ambushes. In front, Ambush can't land and the game stops that press, so the next press is a Sinister Strike.

## 1.4.9 — 2026-12-13

- **WoW Forever rogue, Subtlety raid rotation: Rupture now gets one more Hemorrhage first.** We checked a real dungeon run boss by boss. Death Mark and Rupture only reached 4-5 combo points when a Shank landed right before them. Two Hemorrhages alone gave 2-3, so almost half the Ruptures went out at 2-3 points. With the third Hemorrhage, our model puts low-point Ruptures at about 1 in 25 instead of about 1 in 4. Death Mark still goes out about as often as the top raid rogues use it, and Slice and Dice still goes out on 1-2 points.
- **WoW Forever rogue: new talent build "Combat (dungeons + PvP)", 21/30/0.** In level-60 dungeons it beats the 16/35/0 raid build, and the rogues at the top of the WoW Forever PvP board carry both builds equally. It swaps Hack and Slash 4 and Adrenaline Rush for Vile Poisons 4 and Venom. Key 1 runs your Combat rotation with it: Backstab with a dagger, Sinister Strike otherwise.
- **WoW Forever rogue on Combat: PvP now has Single Target and AoE too.** Left-click the switch in PvP to flip it, the same as in Dungeon (it's one setting, so it carries over between the two). AoE adds Blade Flurry on cooldown to your PvP rotation: 20% faster attacks and every swing hits a second target. Go back to Single Target before you Sap, Gouge or Blind someone next to your target, or the cleave breaks it. The Subtlety PvP rotation has no Blade Flurry, so its switch stays plain PvP.
- **WoW Forever rogue: the "Must be in Stealth" error no longer flashes on screen** when key 1 tries Garrote outside Ghostly Strike's window. Those tries are on purpose and cost nothing.
- **Key 1 stays empty after you learn new talents.** Applying a talent set at the trainer could put a new spell, like Premeditation, onto key 1's button. Key 1 is now checked again a moment after your spells change, the same way it is after a spec switch.
- Something feels off? Come tell us on Discord and we'll tune it with you.

## 1.4.8 — 2026-12-10

- **WoW Forever rogue: raid rotations, built from the top players' raid fights** in Hyjal Summit and Barrow Deeps (raids opened 12-09). We measured which spells they press, how often, and what comes before each finisher.
  - **Mutilate (Assassination) changed:** one Mutilate, then a finisher. Slice and Dice goes up first, then three Eviscerates to each Slice and Dice. Before, it waited for two Mutilates and put Eviscerate first, so far fewer finishers went out than the top players use. Shank now has two presses, and Cold Blood rides on them.
  - **Subtlety (new):** with Hemorrhage learned and no Mutilate, Dungeon runs a Subtlety rotation. Hemorrhage builds. Death Mark and Rupture are the main finishers, with Slice and Dice in between. Shank and Premeditation go out on cooldown, and Garrote follows Ghostly Strike. Any press from Stealth opens with Garrote. Vanish and Preparation stay on your own keys.
  - Combat stays as it is. Its rotation already matches the top Combat rogues closely: Sinister Strike, Shank on cooldown, and Eviscerate and Slice and Dice about equally often.
- **WoW Forever rogue: two new talent builds**, the most common ones in those raids. "Subtlety (raids)" is 12/8/31, with Boot Knife, Death Mark and Initiative. "Combat (raids)" is 16/35/0, with Flash of Steel, Blade Flurry and Adrenaline Rush. The Mutilate build stays as it is: 31/19/1 is what most Assassination rogues run in those raids.
- Something feels off? Come tell us on Discord and we'll tune it with you.

## 1.4.7 — 2026-12-07

- **WoW Forever: Warrior rotations, Fury and Protection (new; tell us how they play).** Built from what real WoW Forever warriors do: the spells, their order and how often each goes out were measured on over a thousand warriors in WoW Forever, with their talents.
  - **Fury:** Whirlwind first, then Bloodthirst, both on cooldown; Execute often, Reckless Swings to open, Berserker Rage and Bloodrage on cooldown, Heroic Strike as the rage dump; on packs Whirlwind first and Cleave. Fight in Berserker Stance.
  - **Protection (tank):** Shield Block, Shield Slam and Revenge on cooldown, Thunder Clap (on cooldown on packs), Sunder Armor in between, Heroic Strike on one target and Cleave on packs. Stay in Defensive Stance. It's picked by itself once you know Shield Slam; pick either one under Rotation in /vseq. Demoralizing Shout stays on its own key.
  - **Talent builds:** "Fury (dual wield)" and "Protection (tank)", the most common full builds of level-60 warriors on WoW Forever (the tank build takes Improved Thunder Clap).
  - Before you learn a spell it's left out; Rend, Victory Rush and Sunder Armor stand in while you level.
  - Something feels off? Come tell us on Discord and we'll tune it with you.
- A rotation you pick under Rotation now stays picked even when it's your class's main one (so a warrior with Shield Slam can keep Fury).

## 1.4.6 — 2026-12-07

- **Key 1 stays empty after a talent spec switch.** Each spec keeps its own action bars, and the other spec's bars could bring a spell back onto key 1's button (Cold Blood after switching to Dungeon). After a spec switch, key 1's slots are checked again once the bars are in and a spell there is taken off, as when the game places a new spell there. It stays in your spellbook.
- **WoW Forever rogue: Farming can be picked from Dungeon on your other talents.** With VoidBars 1.4.6, each setup keeps its own talents and the switch activates them. Farming needs your Secondary (Hemorrhage) talents, so on your Primary talents it was greyed out and the switch could never get there. Now it says "activates your Secondary talents": pick it, stand still for the 5-second cast, and Farming goes on. Until the talents are on, key 1 runs your Dungeon rotation. Without VoidBars, or before Farming has kept its talents once, nothing changes.

## 1.4.5 — 2026-12-06

- **WoW Forever rogue: the switch now picks what you're doing: Dungeon, PvP or Farming.** Right-click the switch to pick one; it shows the one you're in ("Dungeon: ST", "PvP", "Farming"). In Dungeon, left-click flips Single Target / AoE as before; with Mutilate, which has no AoE version, the switch just says "Dungeon". **What changed:** PvP is no longer the third stop when you click through ST and AoE, and the mode switch key now flips only Single Target / AoE. If you were in PvP mode, you're still in PvP. Picking one in a fight takes effect when the fight ends. Other classes and retail: nothing changes.
- **WoW Forever rogue: Dungeon follows your talents. With Mutilate learned, key 1 runs a Mutilate rotation** for daggers in dungeons and raids. Two Mutilates, then a finisher: Eviscerate first, Slice and Dice next. A plain Mutilate press keeps combo points coming even when a Mutilate is dodged. Shank has its own press, and Cold Blood goes out on cooldown. From Stealth any press opens: Cheap Shot when you're alone, Mutilate in a group. Nothing to pick: without Mutilate, your Sinister Strike or Backstab rotation runs as before.
- **WoW Forever rogue: Farming, for stealth gold runs** (pickpocketing, then a boss). From Stealth every press opens with Premeditation and Garrote, then Hemorrhage with Expose Armor as the first finisher (the opener's 5 combo points), then Slice and Dice and Death Mark, plus Ghostly Strike and Shank. Key 1 casts the finishers itself, so each goes out with the combo points built for it. Blood Fury isn't on key 1, and Pick Pocket and Sap stay on your own keys. Farming shows up once your talent set has Hemorrhage.
- **WoW Forever rogue: new talent build "Mutilate daggers (dungeons + raids)", 31/19/1.** This is the dagger set that real level-60 Forever rogues run most for PvE: Seal Fate, Mutilate, Cold Blood, Relentless Strikes and Venom, plus Puncturing Wounds and Precision from Combat. One change from theirs: Lightning Reflexes 2 instead of Efficient Strikes, which does nothing for Mutilate.
- **WoW Forever rogue: new talent build "Farming", 8/12/31.** One Subtlety set for battlegrounds and for stealth gold farming (pickpocketing, Sap and slip past): Quick Getaway (Sap two targets), Camouflage 3 (Stealth 15% less slow), Master of Deception 3, Opportunity 5, Heightened Senses 2 and Death Mark. It keeps the escapes (Endurance, Improved Sprint, Elusiveness, Preparation) and gives up Cold Blood, Lethality, Vigor and Improved Gouge.
- **With VoidBars:** each of Dungeon, PvP and Farming keeps its own keys 2-7, Shift 1-7 and gear, and they swap with the switch.

## 1.4.4 — 2026-12-03

- **VoidHub window:** VoidDungeon is listed as part of VoidMap now (it moved into VoidMap 0.4.0).
- **VoidHub window:** the PvP rank page marks your next rank on its bar; with VoidHonor installed, its voidscout.io sharing switches show there too; a new VoidLayer picture.

## 1.4.3 — 2026-12-01

- **WoW Forever rogue, Subtlety battleground rotation: Eviscerate comes much sooner.** Key 1 waited for three Hemorrhages in a row on the same target, and every target switch started the count over, so in battlegrounds it almost never finished: 182 Hemorrhages to 11 Eviscerates in 93 minutes. It now finishes after two, with the plain Hemorrhage, Ghostly Strike and Shank presses in between, so Eviscerate lands at about 3–5 combo points every 5–6 presses.
- **WoW Forever rogue: new talent build "Subtlety daggers (battlegrounds, survival)", 16/12/23.** The same battleground set plus Endurance (Sprint and Evasion cooldowns 60% shorter: 2 minutes instead of 5) and Deflection (+6% parry). It replaces Ruthlessness for Improved Expose Armor and Blood Splatter, and drops Improved Ambush, Quick Getaway and one point of Heightened Senses. Real rogues who win most of their battlegrounds run this split.

## 1.4.2 — 2026-11-30

- **VoidHub window (WoW Forever): no more redrawing over and over.** Its pages redraw only when something they're waiting for arrives. The Quest Book page used to redraw whenever any item loaded anywhere in the game (tooltips, the Auction House), and the gear upgrade pages could redraw every second with a short pause.

## 1.4.1 — 2026-11-29

- **VoidHub window, Start page:** the weather where you are, next to your zone, with an animated sky behind your name: rain, snow, a sandstorm, the sun by day, or the moon and stars on a clear night.
- **VoidHub window:** new pictures for VoidHonor (the battleground box with its capture timers) and VoidChat (the Trade board) on the pages of Void addons you don't have yet.

## 1.4.0 — 2026-11-28

- **Mode switch key.** Pick a key in `/vseq` (Mode switch key → Set Key) and each press flips the mode like clicking the ST / AoE switch: Single Target, AoE (and PvP when your build has one), then back. It works in combat and with the on-screen switch hidden. Any key or mouse button, alone or with Alt / Ctrl / Shift (the game can't bind Shift on its own). Clear gives the key back what it did before.
- **Key press light.** An optional small square on screen that lights while your rotation key is down and stays lit for 1 second after your last press, so you can see at a glance whether you're still pressing it (no extra pull between packs). Turn it on in `/vseq`, drag it where you want it while the options are open, and pick its size and color under Look.

## 1.3.0 — 2026-11-28

- **WoW Forever Rogue: battlegrounds with daggers.** A new talent build, **Subtlety daggers (battlegrounds)**: the build most WoW Forever Subtlety rogues run in battlegrounds. With dual specs, pick it while your second talent set is active.
- **PvP mode plays Subtlety for you.** With Hemorrhage talented, the PvP switch opens from Stealth with Premeditation and Cheap Shot, builds with Hemorrhage, keeps Ghostly Strike and Shank going, finishes with Eviscerate, and uses Cold Blood and Blood Fury on cooldown. Your sword set keeps its own PvP rotation; swapping talent sets swaps it on its own.
- **No more stuck key on WoW Forever.** A key press there stops at the first spell that can't go off, so every cooldown now has its own press and a plain strike always follows. A dodged or parried strike no longer leaves you pressing a finisher with no combo points.
- **Works with VoidBars 1.4.0:** switching to PvP mode can swap your other keys and your gear to a PvP setup.

## 1.2.1 — 2026-11-25

- **VoidHub window (WoW Forever):** right-click the VoidHub minimap button (or type /vhub) for every Void addon in one window: quests, layers, gear, gold, professions, combat, dungeons and more, each drawn from its own addon, with a Start page for what to do right now. Addons you don't have show a screenshot and how to get them. Shift + right-click opens Copy settings from another character. It comes inside every Void addon: nothing extra to install.

## 1.2.0 — 2026-11-25

- **Build your own rotation, completely.** Under **Rotation** in `/vseq` you can now keep as many rotations of your own as you like next to the suggested one, and switch between them. Each one holds the single-target and AoE steps, the lines that run on every press and the Alt / Ctrl / Shift casts.
- **Updates never wipe your changes again.** The suggested rotation is never edited in place: your first change makes your own copy of it. Edits you made before this version were moved into a rotation of your own called "My edits".
- **Share a rotation as text.** Export it, paste it in Discord or to a friend, and they import it in one click.
- **A spell picker from your spellbook**: every spellbook tab, your pet's spells, trinkets and bag items with a Use: effect, plus "Type a macro line" for experts.
- **Every press**: choose the lines that run before each step (`/startattack`, `/petattack`, Auto Shot...).
- **Tooltips on every button** in the editor, saying what it does.
- **WoW Forever Hunter rotation**: Raptor Strike / Mongoose Bite in melee, Hunter's Mark and Serpent Sting once per target, Arcane Shot, Multi-Shot for AoE, and your pet attacks with you.
- The options page is more compact, so more steps are visible.
- **Needs a game restart** (not just /reload) the first time: this version adds a new file.

## 1.1.1 — 2026-11-22

- **WoW Forever Rogue (swords): more Eviscerates.** The order now goes Sinister Strike three times, Eviscerate, two more, then Slice and Dice. Trash dies fast and the order starts over on every new target, so it used to spend most combo points on Slice and Dice (19 to 8 in a measured Sunken Temple run). A long fight still gets Slice and Dice up.
- **In a group, key 1 in Stealth opens with Sinister Strike** instead of Cheap Shot (60 Energy for no damage while a tank holds the pull). Solo and in world PvP it's still Cheap Shot.

## 1.1.0 — 2026-11-16

- **No rotation, no key 1.** On a class VoidSequencer has no rotation for yet (a WoW Forever Hunter, say), it no longer takes key 1 or shows the Single Target / AoE switch in the middle of the screen. Key 1 stays your own bar key. Build a rotation in the editor and VoidSequencer takes the key the moment you add the first spell.
- **Fixed: the options said "Unholy" on other classes** without a rotation. They now show your class.
- **Windows open in front** of the Void windows already open.

## 1.0.13 — 2026-11-12

- **Fixed: a side of a box could be missing**, e.g. the right line of the recipes box and its buttons when the game window is an odd number of pixels wide. Every Void box now always shows all four border lines.

## 1.0.12 — 2026-11-12

- **The rotation test windows can be dragged** and stay where you put them, even after a restart.
- **Void hub button:** left-click opens one panel with all your Void addons by name, grouped, each with its own on/off switches (it replaces the ring of icons), with a background slider. The hub's info window now stays where you put it.

## 1.0.11

- **WoW Forever:** **Defaults** no longer loads the Unholy rotation for a class without a built-in one (it says so instead), and the retail top-player rotation picker is hidden there.

## 1.0.10

- **Fixed: box borders missing a side.** Depending on where a window sat on screen, its left, right or bottom line could vanish. Borders are now exactly one screen pixel and can't round away.

## 1.0.9 (Beta) — 2026-11-08

- **WoW Forever rogue: the rotation key no longer puts you in Stealth.** Out of combat it used to cast Stealth first; now Stealth stays on your own key. When you are stealthed, the key still opens with Ambush or Cheap Shot, without an auto-attack swing breaking Stealth first.

## 1.0.8 (Beta) — 2026-11-08

- **Put the rotation on the mouse wheel.** Set Keybind (in `/vseq`) now takes the mouse wheel up or down (each notch is one press), mouse buttons 3, 4 and 5 (the wheel click is 3), and Alt / Ctrl / Shift combinations, not only plain keys. A prompt shows while it waits, and the options name the binding the way the game does ("Mouse Wheel Down"). Thanks to 777marc for asking.

## 1.0.7 (Beta) — 2026-11-07

- **WoW Forever rogue: no more getting stuck on a finisher.** When both Sinister Strikes were dodged or parried, the rotation reached Slice and Dice with no combo points and stayed there ("That ability requires combo points") until you changed target, which on a boss meant most of the fight. Key 1 now also throws a plain Sinister Strike regularly, so a combo point always comes and the finisher goes out. With swords and daggers.

## 1.0.6 (Beta) — 2026-11-07

- **WoW Forever rogue with a dagger: Ambush, Backstab and Eviscerate.** From Stealth, key 1 opens with Ambush (Cheap Shot when it can't). In the fight the order is Backstab, Backstab, Slice and Dice, Backstab, Backstab, Eviscerate (the sword order with Backstab in it); when you're in front, Sinister Strike, Sinister Strike, Eviscerate runs instead, so you still build and finish. With a sword nothing changes, and a weapon swap switches the rotation.
- **WoW Forever rogue: Shank** (the level-24 off-hand strike: 5 Energy, gives 15 back, can't miss) is in all three modes, on its own step so its cooldown never blocks the rest.
- **WoW Forever talents:** the talent picker offers a build for your class on Forever too (the rogue's Combat leveling build), laid onto your current talents node by node.
- **Settings asked for in combat open when combat ends** instead of failing.
- **Safer after a /reload mid-fight:** all of key 1's setup runs while the UI loads, before the game's combat lock; if it ever loads under the lock, it finishes the moment combat ends instead of staying dead.

## 1.0.5 (Beta) — 2026-11-03

- **Test my rotation.** A new button in the options (or `/vstest`): hit a training dummy for 2-3 minutes and see each spell's casts per minute next to the top players' for your spec and hero tree, with what the game refused (out of range, not ready) and your damage per second. Copy the short report into our Discord to help tune the rotations. It reads only your own casts; the report never has your character name or realm. English game client for now.
- **Feral (Druid of the Claw) rebuilt for single target:** four builders before every finisher (a cast sequence, so mashing can't skip one), and Incarnation / Berserk / Tiger's Fury lead every step. Before, single target skipped both big cooldowns on the Mythic+ build and spent finishers at 1-2 combo points.

## 1.0.4 (Beta) — 2026-11-02

### Changed
- **Unholy (San'layn) single target hits harder.** Festering Strike / Festering Scythe now has a step of its own, as in AoE, so it's cast closer to how often the top players do, feeding more Vampiric Strikes and Necrotic Coils. On a training dummy: 85K -> 109K damage per second.
- **Void hub:** right-click it for **Copy settings from...** to take another character's settings for your Void addons.

## 1.0.3 (Beta) — 2026-11-02

### Changed
- **Void hub icon:** your Void addons now pop out in rings around the hub icon, fanning away from the minimap, instead of one long column. The pop-up also works while another addon moves or fades the minimap.

## 1.0.2 (Beta) — 2026-11-01

### Changed
- **Void hub icon:** the list of Void addons is up to date (adds VoidGather and VoidSweep, refreshed descriptions).

## 1.0.1 (Beta) — 2026-10-31

### Fixed
- **Your edits are kept per spec.** Switching spec (or rotation) used to replace your edited sequence with the new spec's defaults, so switching back lost your edits. Each spec's edits now come back when you return to it.
- **Key 1's action slot is only cleared while VoidSequencer is on and bound to key 1.** If you moved VoidSequencer to another key or turned it off, a new spell the game placed in slot 1 is left alone.
- **WoW Forever Paladin:** the seal is recast at least once every fight (it only came back after 28 seconds without pressing the key).

## 1.0.0 (Beta) — 2026-10-30

First public release.

### Added
- **A rotation for every spec and hero tree.** All 40 specs, built from the top Mythic players' casts. Hand-built and tested ones are labelled **Tuned**; the rest are **Top players (beta)**.
- **Rotation picker** in the options: automatic for your hero tree, or any tuned or generated rotation for your spec.
- **Cooldowns wait for their setup.** When top players always set a cooldown up first (Call Dreadstalkers before Summon Demonic Tyrant, Meteor before Combustion), it waits for that setup to land. Specs with long casts get each cooldown twice per cycle so it isn't missed.
- **Grows with you while leveling.** Spells you haven't learned are left out of the key and join the moment you learn them; brand-new characters start with their class's basic attacks.
- **Builds for every hero tree**, from top Mythic+ players and top raid players.
- **Beast Mastery Hunter** rotation.

### Changed
- **Key 1 by default.** A new character has the rotation on key 1 right away; turning VoidSequencer off gives key 1 back.
- **Rotation check** reads "6 of 9 spells, the rest join as you learn them" instead of a warning.
- **Channels:** mashing your key during Mind Flay or Void Torrent no longer skips ahead.

### Removed
- **Priority mode.** A key press makes one cast attempt, so it could only ever try its first spell.

### Fixed
- A character with no spec yet (level 1-9) no longer gets another class's rotation.
- Changing your rotation key frees the old key.
- The Single Target / AoE switch is placed correctly after a reload in combat.
- A Restoration Shaman no longer loads the Restoration Druid rotation.

## 2026-10-26 (rolled into 1.0.0)

### Changed
- **Subtlety Rogue rebuilt for level 90 (12.1.5, Trickster), rev 6.** It's built from the top Mythic players' actual cast order and tested on a target dummy, single target and 3-target AoE:
  - **Builders and finishers about 1:1.** Backstab (Shadowstrike in Stealth or Shadow Dance) → Eviscerate. In AoE, Shuriken Storm → Eviscerate / Black Powder.
  - **Shadowstrike has its own sequence** for Stealth and Dance (`[stealth][bonusbar:1]`). It isn't an override of Backstab.
  - **Shadow Dance and Secret Technique share a step.** Dance is never cast while one is already running.
  - **Secret Technique and Goremaw's Bite get 3 and 2 turns per cycle,** so they go out soon after they're ready. Shadow Blades rides off the GCD on the core steps.
  - **A builder step clears the stall** where the sequence waited on Eviscerate at 0 combo points after Secret Technique spent them.

### Added
- **Dagger warning.** Backstab needs a dagger in the main hand. `/vscheck` and a main-hand swap now say so, because otherwise key 1 just stalls on Backstab.

## 0.5.0 — 2026-07-20

### Added
- **Cadence glow.** An optional green pulse on the rotation button that lights up the
  instant a press will land (you're off the global cooldown) — tap your key in rhythm
  with it so fast mashing can't skip steps. Toggle it in the options panel.

### Changed
- **Shadow Priest (Voidweaver) rotation overhaul.** Rebuilt and tuned both the
  single-target and AoE sequences — an instant-heavy core (Shadow Word: Madness maxed,
  Void Blast fired through Entropic Rift), Tentacle Slam spreading DoTs so every nuke
  cleaves via Psychic Link, and a fallback on every line so no press is wasted.
  Validated live across multiple +10 dungeons.

### Removed
- Internal press-rate / debug instrumentation that was used during rotation tuning.

## 0.4.0 — 2026-07-04

### Added
- **One-click recommended talent builds for every spec.** The options panel now has a
  dropdown of recommended builds for your current spec — one per hero talent (e.g.
  Aldrachi Reaver / Fel-Scarred), split into Raid and M+ where the best build differs.
  Pick one and it creates a saved loadout in your talent UI; open Talents, select it,
  and Apply. Covers all 40 specs across every class and role. At lower level WoW trims
  the build to the points you can afford, so it's safe to load while leveling and
  re-load as you gain levels.
- **Priority mode (mash-friendly).** A new toggle at the top of the options. Instead of
  stepping through a timed sequence, it casts your **best available ability each press** —
  so mashing the key as fast as you want can't scramble the order (there's no step counter
  to race). Off = the classic timed sequence. Great if you found the sequencer punished
  fast or uneven presses.
- **Windwalker Monk profile**, with Expel Harm woven in for self-sustain while leveling.

### Fixed
- **Talent import no longer taints the UI.** Import uses a detached copy of Blizzard's
  own loadout parser and never touches the live talent frame, so applying a build won't
  trigger the "tainted" cast-bar error (and can't leak taint into the rotation button).
  Have your Talents window handy after importing — the new loadout appears in its
  dropdown without a reload.
- **Unholy rotation: cooldowns and builders no longer get skipped.** Removed the "lone"
  cooldown steps (Soul Reaper, Dark Transformation) that cast nothing when the ability
  was down — on a real log they were dropping Soul Reaper and Festering Strike to zero.
  Every step now has a damage fallback, so no press is ever wasted.
- **Debug logger only records in combat**, so it no longer fills your SavedVariables with
  fishing/profession casts.

## 0.3.0 — 2026-07-04

### Added
- **Auto spec-swap.** VoidSequencer now detects a live spec change and loads that
  spec's rotation instantly — no `/reload` needed (it used to keep the old spec's
  sequence, e.g. firing the heal rotation while you tanked). Shows a chat line on
  swap, and tank specs default to AoE mode.
- **Modifier ability pickers.** The options panel now has ALT / CTRL / SHIFT
  dropdowns to bind any ability per spec, replacing the old hardcoded (and broken)
  Army/Death-Pact checkboxes. The panel is spec-aware, and heal externals keep
  their mouseover targeting.
- **Guardian (bear tank) profile** rebuilt to match how the top M+ Guardian bears play —
  Sundering Roar + Incarnation auto-fire; Thrash-weighted priority stacks for real
  AoE threat. SHIFT → Survival Instincts by default.

### Fixed
- Options panel showed DK abilities (Army/Death Pact) on non-DK specs.

## 0.2.0 — 2026-06-27

### Unholy DK rotation rebuilt to match top players (validated live)

Rebuilt the Unholy ST + AoE default sequences to match how the top Unholy DKs
play (~217k DPS reference). A live test
exposed three rotation-killing flaws in the old default, all now fixed:

- **Scourge Strike was buried** under 5 lone-cooldown steps that bounce — it is
  the spec's spine and was barely firing (~4/min vs the top players' ~30/min).
- **Death Coil / Necrotic Coil was absent** from the AoE sequence entirely
  (0 casts), so on a single-target boss in AoE mode all runic power went into
  weak Epidemics instead.
- **Outbreak led an AoE step** (the spell has no cooldown, so it fired every
  cycle), re-applying the disease ~32× a fight when top players cast it once.

Fixes: ST filler is now Scourge-first (falls through to Death Coil when
rune-starved) with two Death-Coil-first steps to dump runic power; AoE is
Epidemic RP-dump + Scourge cleave; Outbreak is demoted to the deepest fallback in
one step (fires only when rune AND RP are both starved, so the disease still
self-heals if it ever drops, without the spam). `DEFAULTS_VER` bumped 3 -> 4 to
force a one-time per-character re-seed.

**Live validation — Unholy DK, Sporefall Heroic, 2026-06-27 (per-minute cast rates):**

| Metric | Before (old macro) | After (new macro) |
|---|---|---|
| Scourge Strike | 4.3/min | 17-20/min (~5x) |
| Outbreak | 6.6/min (~32/fight) | 0 |
| Death Coil + Necrotic Coil (ST mode) | 0 | 75/fight (~16/min) |
| Festering Strike | over-capped (~5/min) | rebalanced (~3/min) |

On a clean single-target boss (Fallen-King Salhadaar) in ST mode the rebuild
reproduced the top-DK cast profile almost exactly — Scourge 94, Death + Necrotic
Coil 75, Epidemic 0, Outbreak 0, vs a top DK's Scourge 135 / DC+NC 80.
RP-spender rate landed within ~10% of the world's best Unholy DK. Dragons
(Vaelgor & Ezzorak, mixed ST/AoE) parsed 66 overall. Remaining gap to top is
execution (burst stacking, pre-pot), not rotation shape — the macro now does the
right thing on every press.

## 0.1.0

Initial release: secure one-button rotation sequencer. A
SecureActionButton whose macrotext is rebuilt out of combat from per-spec,
per-mode priority-stack sequences (WoW casts the first castable spell in each
step, the rest are fallbacks). Guided spell-picker editor (no macro syntax),
ST/AoE mode toggle, by-hand cooldown modifiers (Army on Alt, Death Pact on Ctrl).
Ships defaults for Unholy DK, Guardian Druid, and Havoc DH.
