-- VoidSequencer — a lean one-button rotation sequencer.
--
-- Mechanism (the standard, allowed one for one-button addons): a SecureActionButton whose "macrotext"
-- is rewritten on each click by a secure wrap-script that walks a list of
-- priority-stacked macro blocks. Each block is several "/cast" lines; WoW casts
-- the FIRST castable spell, so cooldowns/execute-gates self-skip and presses
-- aren't wasted. Sequencing across blocks weaves in wound-building so we don't
-- always-Scourge-Strike. Hold SHIFT to switch the spend/AoE lines to AoE.
--
-- v1 spec: Unholy DK (Rider build), ratios derived from a #2-caliber M+ log.
-- Big cooldowns (Army, etc.) are intentionally NOT in the auto-sequence — press
-- those yourself on pull so they're never wasted mid-pack.

local ADDON, VS = ...
VS = VS or {} -- shared namespace for sibling files (Minimap.lua, Options.lua)
-- key 1 by default: a new character had no key at all, and VoidBars leaves key 1 to us,
-- so nothing was bound (2026-10-29). Disabling still gives the old binding back (keyOrig).
local DB_DEFAULTS = { key = "1", point = { "CENTER", 0, -150 }, aoe = false, mods = {}, enabled = true, keyOrig = nil }

-- ---------------------------------------------------------------------------
-- Sequences. TWO full rotations (ST and AoE), switched by an in-combat toggle
-- (NOT a held modifier). Design rules proven by the SavedVariables logs:
--   * Never LEAD a step with a cooldown ability (Soul Reaper/Army/DT/D&D) — a CD
--     failure dead-ends the macro. Cooldowns go behind [mod] (true no-ops that
--     fall through), so the unconditional spender always fires.
--   * Resource failures DO fall through, so each step ends with a primary spender
--     + a resource alternative (Death Coil dumps RP when rune-starved, etc.).
-- Modifiers (work in BOTH modes):
--   hold ALT  -> big cooldowns (Army of the Dead, Dark Transformation)
--   hold CTRL -> Soul Reaper (TAP it during execute / when up — don't HOLD it)
-- ---------------------------------------------------------------------------
-- Cooldowns are AUTOMATIC via dedicated single-ability steps. Because you spam
-- ~2x the GCD, a step that can't fire yet (CD not ready / not in execute) just
-- BOUNCES and the next press fills the GCD — so a lone cooldown step casts the
-- instant it's available and costs ~nothing otherwise. This was the trap with
-- Soul Reaper ONLY because it led every step; one CD per step is free.
-- Army of the Dead stays on ALT so you align it with pulls/burst.
-- Sequences are now DATA (lists of spell names), stored in SavedVariables and
-- editable in the options panel. Each "step" is a priority stack: WoW casts the
-- FIRST castable spell in the step, the rest are fallbacks. The DEFAULT_* tables
-- below only SEED an empty SV — once seeded, the user's edits are authoritative.
--
-- The macro text is GENERATED from these lists at load time (stepToMacro):
--   * CONDITIONALS auto-applies known targeting (e.g. Death and Decay -> @player)
--     so the guided picker never has to expose macro syntax.
--   * Army of the Dead is a GLOBAL [mod:alt] prepend (DB.armyOnAlt), not a step,
--     so holding Alt fires it at any point in either rotation.
--
-- Default ratios derived from a #2-caliber M+ log; SR x2 + extra Festering added
-- 2026-06-12 after a side-by-side test (SR 12 vs 25, Festering 17 vs 52).

-- Spells that need an auto-applied macro conditional (picker stays spell-only).
local CONDITIONALS = {
	["Death and Decay"] = "[@player]",
	["Defile"]          = "[@player]",
	-- Resto Druid heals: cast on the friendly you're HOVERING (a VuhDo / raid-frame
	-- box), else your friendly target, else yourself. This is the whole point of the
	-- heal profile -- you aim with the cursor, the button picks the spell. @mouseover
	-- is a secure TARGETING conditional (not a data read), so it's taint-safe in 12.x.
	["Rejuvenation"]    = "[@mouseover,help][help][@player]",
	["Regrowth"]        = "[@mouseover,help][help][@player]",
	["Swiftmend"]       = "[@mouseover,help][help][@player]",
	["Lifebloom"]       = "[@mouseover,help][help][@player]",
	["Wild Growth"]     = "[@mouseover,help][help][@player]",
	["Grove Guardians"] = "[@mouseover,help][help][@player]",
	-- Defensive externals cast on a hovered raid frame (used as modifier casts).
	["Ironbark"]        = "[@mouseover,help][help][@player]",
	-- WoW Forever Paladin: solo-leveling self-heal / self-defensive on a held modifier.
	-- Plain @player keeps the macro short (Forever steps are near the 255-char cap).
	["Holy Light"]        = "[@player]",
	["Flash of Light"]    = "[@player]",
	["Divine Protection"] = "[@player]",
}

-- Spells that fail with a dagger in the MAIN hand ("Must have a One-Handed Melee
-- Weapon equipped in the main hand" -- Outlaw's Blade Rush, cast log 2026-10-24).
-- No macro conditional checks one hand ([equipped:Daggers] also matches an off-hand
-- dagger, the usual Outlaw axe + dagger), so these lines are left out of the macro
-- while the main hand is a dagger; PLAYER_EQUIPMENT_CHANGED rebuilds.
local NO_DAGGER_MH = { ["Blade Rush"] = true }
-- The other way round: spells that need a dagger in the MAIN hand. Left out of the macro
-- unless the main hand is a dagger (same rebuild on a weapon swap). Retail's rotations
-- write Backstab as a raw castsequence line, which this list doesn't touch.
-- (Ambush needs a dagger only on WoW Forever; retail Ambush takes any melee weapon.)
local DAGGER_MH_ONLY = ((select(4, GetBuildInfo()) or 0) < 100000) and { ["Ambush"] = true, ["Backstab"] = true }
	or { ["Backstab"] = true }
local function MainHandIsDagger()
	local id = GetInventoryItemID("player", INVSLOT_MAINHAND or 16)
	if not id then return false end
	local _, _, _, _, _, classID, subClassID = C_Item.GetItemInfoInstant(id)
	return classID == Enum.ItemClass.Weapon and subClassID == Enum.ItemWeaponSubclass.Dagger
end
-- A step line tagged "[dagger]..." is used only with a dagger in the main hand,
-- "[nodagger]..." only without one; returns the line without its tag, or nil to skip it.
-- (Plain text so the editor, the rotation check and the test keep working.)
local function untag(sp)
	if type(sp) ~= "string" then return sp end
	local tag, rest = sp:match("^%[(n?o?dagger)%](.*)$")
	if not tag then return sp end
	if (tag == "dagger") ~= MainHandIsDagger() then return nil end
	return rest
end

-- Per-spec defaults, keyed by the spec NAME from GetSpecializationInfo
-- ("Unholy", "Guardian", ...). Each entry has st/aoe sequences + a `mods` string
-- of the reactive cooldowns/defensives you control by HAND (held modifiers,
-- never blind-auto). Seeding picks the entry matching the character's CURRENT
-- spec, so the same addon works on every character/spec automatically.
-- Outlaw's builder -> finisher order (see Outlaw rev 4): advances only when a cast lands.
-- Healer targeting (Restoration rev 2): heal the friendly you hover, else your friendly
-- target; damage the enemy you hover, else your enemy target. No match -> the line is
-- skipped (not a failed cast), so a step's heal falls through to its damage spell.
local HEAL_HOVER = "[@mouseover,help,nodead][help,nodead]"
local DMG_HOVER = "[@mouseover,harm,nodead][harm,nodead]"
-- Rejuvenation on a fixed group member, no aiming (the ramp spread). Raw line, so it
-- carries its own channel guard. Missing unit (solo / small group) -> skipped.
local function REJUV_ON(unit)
	return "/cast [nochanneling,@" .. unit .. ",help,nodead] Rejuvenation"
end

-- Restoration's single loop (rev 3). "Hover" steps hit whoever you hover (else your
-- friendly target, else you); REJUV_ON steps spread Rejuvenation with no aiming (5 out =
-- Abundance). Swiftmend is always followed by Regrowth on the hovered ally (Soul of the
-- Forest + Power of the Archdruid: it copies to 2 nearby). Each step's damage spell fires
-- instead when you hover / target an enemy and no friendly.
-- rev 4 (2026-10-27, mash-friendly; the player mashes key 1): rev 3 gave Swiftmend and
-- Wild Growth ONE try per loop, and a press that lands in the global cooldown lost that
-- try ("Not yet recovered" x20 in one run), so they -- and the treants they summon --
-- mostly vanished. The hovered-ally heals now live in a /castsequence, which only moves
-- on when a cast LANDS: a GCD-blocked press retries the same spell next time. Rejuvenation
-- sits right before Swiftmend (it needs a HoT on the target). Damage stays the fallback
-- when no friendly is hovered/targeted. 15 steps (odd), so a steady mash rhythm can't
-- phase-lock onto the same steps; every third step spreads Rejuvenation to the group.
local RESTO_CORE = "/castsequence [nochanneling,@mouseover,help][nochanneling,help] reset=combat "
	.. "Rejuvenation, Swiftmend, Regrowth, Wild Growth, Rejuvenation, Regrowth, Rejuvenation, Regrowth"
local RESTO_LOOP = {
	{ RESTO_CORE, "Wrath" },
	{ RESTO_CORE, "Wrath" },
	{ REJUV_ON("party1"), "Starsurge" },
	{ RESTO_CORE, "Wrath" },
	{ RESTO_CORE, "Wrath" },
	{ REJUV_ON("party2"), "Wrath" },
	{ RESTO_CORE, "Moonfire" },
	{ RESTO_CORE, "Wrath" },
	{ REJUV_ON("party3"), "Starsurge" },
	{ RESTO_CORE, "Wrath" },
	{ RESTO_CORE, "Wrath" },
	{ REJUV_ON("party4"), "Wrath" },
	{ RESTO_CORE, "Wrath" },
	{ RESTO_CORE, "Wrath" },
	{ REJUV_ON("player"), "Wrath" },
}

-- Restoration's cat weave (2026-10-27): what the top Resto druids' logs show between heals
-- (Rake, Rip, Shred, the odd Ferocious Bite). Rake + 4 Shred = 5 combo points -> Rip; Rake
-- + 3 Shred -> Ferocious Bite. A castsequence only advances on a landed cast, so energy
-- starvation just retries; spells you don't know are trimmed (trimSequence).
local RESTO_CAT = "/castsequence reset=combat Rake, Shred, Shred, Shred, Shred, Rip, Rake, Shred, Shred, Shred, Ferocious Bite"

local OUTLAW_CORE = "/castsequence reset=combat Sinister Strike, Sinister Strike, Pistol Shot, Sinister Strike, Dispatch"
-- WoW Forever Rogue (see FOREVER_ROGUE): SnD at 2 combo points, Eviscerate at 4.
-- PvP mode: no Slice and Dice (player fights are short burst), Eviscerate after 3 strikes.
local FOREVER_ROGUE_PVP = "/castsequence reset=target/combat Sinister Strike, Sinister Strike, "
	.. "Sinister Strike, Eviscerate"
-- Subtlety daggers in battlegrounds (the user, 2026-11-27: "i want the rotation to be what the top rogs are doing").
-- Measured from our battleground combat logs (32 level-60 Sub rogues, 957 casts; 8 strong players = 50+ BGs and 60%+
-- won, 322 casts): Hemorrhage is the builder (a third of all their casts), Ghostly Strike about once per 8-9
-- Hemorrhages (on cooldown), Shank used; Eviscerate is the finisher (strong: 29 of 45 finishers, Kidney Shot 8 by
-- hand, Rupture / Slice and Dice rare) after 3-6 builders; openers from Stealth: Cheap Shot (Premeditation first),
-- Ambush rare; Cold Blood always straight into Eviscerate, Preparation into Vanish (both kept on the player's keys).
-- The same order text on every step: identical /castsequence lines share their place, so it advances on most presses.
-- rev 5 (the user's BG logs 11-28 + 12-01, 93 min: "i am not surviving anything"): 182 Hemorrhages, only 11 Eviscerates
-- (the other Sub rogues in the same BGs: one finisher per 3-5 Hemorrhages). The order sits on 2 of the 5 presses and
-- reset=target restarts it on every target switch, so three order Hemorrhages almost never happened before the
-- target died, ran or killed him (median 7.6 s from first hit to his death). Two order Hemorrhages plus the plain
-- Hemorrhage / Ghostly Strike / Shank presses in between still put Eviscerate at ~3-5 points, every 5-6 presses.
local FOREVER_ROGUE_HEMO = "/castsequence [nostealth] reset=target/combat Hemorrhage, Hemorrhage, Eviscerate"
-- Two forms of each core. The guarded one ([nostealth]: never breaks Stealth) is for steps
-- with no opener. The plain one follows the [stealth] Cheap Shot line, which already takes
-- the press in Stealth; leaving its guard off keeps that step + the /stopattack tail
-- under 255 chars.
-- rev 3 (retail test, levels 4-5): mobs died after ~4 Sinister Strikes, so Eviscerate (after
-- 6) never fired. Now 2 strikes -> SnD, 2 more -> Eviscerate (4 points; 5 after Cheap Shot).
-- rev 10 (Sunken Temple combat log, 2026-11-21, the user: "fix the rotation"): the order restarts on every new target,
-- so on trash it kept reaching Slice and Dice and rarely Eviscerate: 19 Slice and Dice to 8 Eviscerate in 10 pulls,
-- Eviscerate 3.6% of the damage. Now Eviscerate comes first (3 points) and Slice and Dice second: a short trash fight
-- gets the damage, a long one (a boss) still gets Slice and Dice up, and the two keep alternating.
local FOREVER_ROGUE_OPEN = "/castsequence reset=target/combat Sinister Strike, Sinister Strike, Sinister Strike, Eviscerate, "
	.. "Sinister Strike, Sinister Strike, Slice and Dice"
-- rev 10: the PvE opener press in Stealth. Solo: Cheap Shot (as before). In a group (a tank holds the pull): Sinister
-- Strike, not Cheap Shot (the run 2026-11-21 opened 9 trash pulls with Cheap Shot, 60 Energy for no damage, then
-- waited on Energy). One line, not a second /cast: the step must stay under 255 characters (251 with swords). It also
-- keeps a Vanish mid-fight from stalling: in a group the press always has a Sinister Strike to cast (Sol 11-21: the
-- order can wait on a finisher at 0 points while every other step is [nostealth]). PvP mode keeps plain Cheap Shot.
local FOREVER_ROGUE_STEALTH = "/cast [stealth,nogroup]Cheap Shot;[stealth]Sinister Strike"
local FOREVER_ROGUE_CORE = FOREVER_ROGUE_OPEN:gsub("^/castsequence ", "/castsequence [nostealth] ")
-- Solo (rev 13, the user 2026-12-16, 53 elite ogres outside Dire Maul for a Warbead quest: "if i am solo, i need cheap shot
-- to be opener ... locked up as much as possible without me having to think about it"). Measured in his log: Cheap Shot
-- gives 2 combo points and stuns ~4 s; Kidney Shot (20 s cooldown, DB2 SpellCooldowns) stunned 4 s. So the order is one
-- Sinister Strike (3 points), then Kidney Shot, which lands as Cheap Shot runs out; after that Slice and Dice and
-- Eviscerate as before. Each time the order comes round to Kidney Shot early, it waits there (a castsequence moves on
-- only when the spell casts) while the plain strike presses build points, so it goes out the moment its cooldown ends,
-- with more points (a longer stun). Never in a group: bosses are immune to stuns, and the tank holds the mob.
local FOREVER_ROGUE_SOLO = "/castsequence [nostealth] reset=target/combat Sinister Strike, Kidney Shot, Sinister Strike, "
	.. "Sinister Strike, Slice and Dice, Sinister Strike, Sinister Strike, Eviscerate"
-- Dagger main hand (rev 6, 2026-11-07): Backstab x3 -> Eviscerate. Trash died before the
-- sword order reached its 6th cast, so no Eviscerate at all in a dungeon (combat log);
-- Slice and Dice is out, Eviscerate comes on the 4th strike. A Backstab from in front fails
-- and the order waits there, so the fight step carries a second, Sinister Strike order:
-- a failed line doesn't stop the press (combat log: the next line is tried on the same
-- frame), so in front Sinister Strike x2 -> Eviscerate advances instead. Behind, the
-- Backstab order casts and the other line just meets the GCD (no advance).
-- rev 7: the Forever guides (Method, Warcraft Tavern) keep Slice and Dice up and Eviscerate
-- at 3-5 combo points, so the dagger order mirrors the sword one with Backstab in Sinister
-- Strike's place. The in-front line resets on target only (shorter: the fight step has to
-- stay under 255 characters with both orders in it).
-- Assassination / Subtlety cores (see their rev 1 notes). Keep each macro under 255 chars.
local ASSA_CORE = "/castsequence reset=combat Garrote, Mutilate, Mutilate, Rupture, Mutilate, Mutilate, Envenom, "
	.. "Mutilate, Mutilate, Envenom, Mutilate, Mutilate, Envenom"
-- Midnight (Blizzard's pre-expansion notes): Crimson Tempest awards 1 combo point and
-- copies your longest Garrote / Rupture onto 2 more enemies, so it's a builder that needs
-- Garrote + Rupture up first.
local ASSA_AOE = "/castsequence reset=combat Garrote, Fan of Knives, Fan of Knives, Rupture, Crimson Tempest, "
	.. "Fan of Knives, Fan of Knives, Envenom, Crimson Tempest, Fan of Knives, Fan of Knives, Fan of Knives, Envenom"
-- Subtlety lost Rupture and Symbols of Death in Midnight: Eviscerate is the finisher.
-- Top players' casts (Mythic Sszorak + Entombed Sentinels, 2026-10-26): at 90
-- builders and finishers are ~1:1 -- Eviscerate/Coup de Grace about as often as Backstab
-- + Shadowstrike together, inside and outside Dance. So one builder -> one finisher.
-- Shadowstrike is its own spell, NOT an override of Backstab (stealth / Shadow Dance only
-- page the action bar), so stealth and Dance get their own clause. Shadow Dance turns on
-- [bonusbar:1], not [stealth]. Each clause has its own place (one Eviscerate advances
-- both when both wait on it).
local SUB_CORE = "/castsequence [stealth][bonusbar:1] reset=combat Shadowstrike, Eviscerate; "
	.. "reset=combat Backstab, Eviscerate"
-- AoE in the same logs: Shuriken Storm -> a finisher, Eviscerate and Black Powder both.
local SUB_AOE = "/castsequence reset=combat Shuriken Storm, Eviscerate, Shuriken Storm, Black Powder"
-- Deadlock guard (dummy log 2026-10-26): Secret Technique spends combo points outside the
-- sequence, so it can sit on Eviscerate at 0 combo points ("That ability requires combo
-- points") for the rest of the fight. A press gets ONE on-GCD attempt (a failed one
-- counts; off-GCD lines after it still run), so a builder line under the sequence would
-- never fire -- the builder is its own STEP, and a later press restores combo points.
local SUB_BUILD = "/cast [stealth][bonusbar:1] Shadowstrike; Backstab"
local SUB_AOE_BUILD = "/cast Shuriken Storm"
-- Shadow Dance has 2 charges: never start one inside another.
local SUB_DANCE = "/cast [nobonusbar:1] Shadow Dance"
-- Unholy San'layn cores (rev 1, see DEFAULTS["Unholy:San'layn"]). Base names only: the game
-- casts the morph (Scourge Strike -> Vampiric Strike, Death Coil -> Necrotic Coil, Epidemic
-- -> Graveyard, Festering Strike -> Festering Scythe). 1 Festering : 4 strikes : 4 spends,
-- the top players' ratio. Castsequences with the same text share one position.
local UHS_CORE = "/castsequence reset=combat Festering Strike, Scourge Strike, Death Coil, Scourge Strike, "
	.. "Death Coil, Scourge Strike, Death Coil, Scourge Strike, Death Coil"
local UHS_AOE = "/castsequence reset=combat Festering Strike, Scourge Strike, Epidemic, Scourge Strike, "
	.. "Death Coil, Scourge Strike, Epidemic, Scourge Strike, Death Coil"
-- Outbreak once per combat (top players: 0.2/min on a boss, ~0.9/min in M+ = once a pull);
-- the old reset=target re-cast it on every target swap (5.7-9.3/min in our own keys).
local UHS_OUTBREAK = "/castsequence reset=combat Outbreak, null"
-- Leads step 1 of every Unholy list: re-summons the ghoul when it's gone (despawned, died,
-- dismissed). [nopet] skips the line entirely while it's out, so no "dismiss your current
-- pet first" errors and no wasted press (v38 removed a bare Raise Dead for exactly that).
local UH_GHOUL = "/cast [nopet] Raise Dead"
-- Havoc Metamorphosis is a targeted leap: land on yourself so key 1 never needs a click.
local HAVOC_META = "/cast [@player] Metamorphosis"
-- Feral (rev 1, see DEFAULTS["Feral:Druid of the Claw"]): 4 builders before every finisher.
-- Ferocious Bite is the base name, so a Ravage proc casts Ravage.
local FERAL_CORE = "/castsequence reset=combat Rake, Shred, Shred, Shred, Rip, Shred, Shred, Shred, Shred, "
	.. "Ferocious Bite, Rake, Shred, Shred, Shred, Ferocious Bite"

-- WoW Forever Paladin, Protection for leveling as a TANK (2026-11-25, the user: "my intent with this Paladin is to tank
-- with it, not DPS"). Forever's trees are reworked: node IDs and ranks from Blizzard's API (talent-tree 1100,
-- static-forever-us), in BUY ORDER (the stager buys down the list and comes back to anything still gated; 5 points
-- per row, like the rogue build). 51 points, 0/35/16.
-- Checked 2026-11-25 against real paladin tanks: the 59 Protection paladins (shield, Holy Shield) in our own
-- WoW Forever combat logs, their talents read from Blizzard's profile API. The 22 at level 60 all have the same
-- Protection core, and the single most common full build (8 of 22) is exactly this one: Toughness 3 (not 5), and
-- the last 16 points in Retribution (Deflection, Improved / Sanctified Judgement, Conviction, Pursuit of Justice,
-- Sacred Arbiter), not Holy. The order follows the leveling tanks (40-59): Protection up to Shieldsworn first
-- (Anticipation 1 opens row 7), then Retribution, the rest of Anticipation last.
local PALADIN_TANK_BUILD = { name = "Protection (tank leveling)", build = {
	{ 105626, 5 },   -- Redoubt: hits on you can give +30% block (row 1)
	{ 105638, 3 },   -- Precision: +3% hit, fewer misses = steadier threat (row 2)
	{ 105632, 2 },   -- Sacred Duty: Divine Protection / Templar's Bulwark 60 s sooner (row 2)
	{ 110874, 2 },   -- Shield Specialization: blocks absorb 30% more and give 4% mana back (row 3)
	{ 105630, 3 },   -- Toughness: +6% armor from items (row 3)
	{ 105625, 1 },   -- Templar's Bulwark: an absorb shield = 100% of your health, 8 s (row 3)
	{ 105634, 3 },   -- Improved Righteous Fury: 9% less damage taken while Righteous Fury is up (row 4)
	{ 110878, 1 },   -- Swift Judgement: a second Judgement on its own cooldown (row 4)
	{ 105628, 1 },   -- Holy Shield: +30% block, Holy damage per block, +20% threat (row 5, level 30)
	{ 105627, 5 },   -- Reckoning: extra attacks after blocks and crits taken (row 5)
	{ 110879, 3 },   -- Iron Creed: Holy Strike +30% threat, and 6% less damage taken with Righteous Fury (row 6)
	{ 105636, 1 },   -- Anticipation 1: the 30th point, opens row 7
	{ 110875, 1 },   -- Shieldsworn: Holy Strike hits with your shield, 4 s shorter cooldown (row 7, level 40)
	{ 105707, 5 },   -- Deflection (Retribution row 1): +5% parry
	{ 105705, 2 },   -- Improved Judgement: Judgement 2 s shorter cooldown (row 2)
	{ 105701, 3 },   -- Sanctified Judgement: Judgement gives back 60% of the seal's mana (row 2)
	{ 105703, 3 },   -- Conviction: +6% crit (row 2)
	{ 105699, 2 },   -- Pursuit of Justice: +15% movement speed (row 3)
	{ 105700, 1 },   -- Sacred Arbiter: Holy Strike +20% damage and refreshes Judgements (row 4)
	{ 105636, 5 },   -- Anticipation: the rest, +20 defense
} }

-- WoW Forever Warrior (2026-12-07, a CurseForge request: "any plans for fury and prot war?"). Built from MEASURED data
-- (tools/cmd/warrior-data): the 1,049 warriors in our own WoW Forever combat logs, their talents read from Blizzard's
-- profile API (talent tree 1117, static-forever-us), spell facts from the game's own DB2 (build 1.60.1.71309).
-- Builds = the single most common full level-60 build of each (Fury 75 of 216 players, Protection 68 of 313), in BUY
-- ORDER (the stager buys down the list and comes back to anything still gated; 5 points per row), following how the
-- leveling warriors (30-59) spend their points.
local WARRIOR_FURY_BUILD = { name = "Fury (dual wield)", build = {
	{ 105939, 5 },   -- Cruelty: +5% crit (Fury row 1)
	{ 105937, 5 },   -- Unbridled Wrath: rage from your hits (row 2)
	{ 105931, 4 },   -- Enrage (row 3)
	{ 105953, 3 },   -- Furious Precision (row 3)
	{ 105933, 5 },   -- Dual Wield Specialization (row 4)
	{ 113636, 1 },   -- Reckless Swings (row 4; 15 s cooldown, 1 s GCD)
	{ 105927, 1 },   -- Death Wish (row 5)
	{ 105932, 2 },   -- Improved Execute (row 4)
	{ 105928, 3 },   -- Flurry (row 6)
	{ 105977, 2 },   -- Improved Whirlwind: 8 s cooldown (row 6)
	{ 105930, 1 },   -- Bloodthirst (row 7; most have it by level 40-44)
	{ 105978, 2 },   -- Improved Berserker Rage (row 5)
	{ 105956, 3 },   -- Improved Rend (Arms row 1)
	{ 105954, 3 },   -- Improved Tactical Mastery (Arms row 2)
	{ 105951, 1 },   -- Anger Management (Arms row 3)
	{ 105950, 3 },   -- Deep Wounds (Arms row 3)
	{ 105952, 2 },   -- Improved Overpower (Arms row 2)
	{ 105947, 2 },   -- Impale (Arms row 4)
	{ 105958, 3 },   -- Improved Heroic Strike (Arms row 1)
} }
local WARRIOR_PROT_BUILD = { name = "Protection (tank)", build = {
	{ 105976, 5 },   -- Shield Specialization (Protection row 1)
	{ 105969, 3 },   -- Improved Revenge (row 2)
	{ 105975, 2 },   -- Anticipation 2: opens row 3 (the rest at row 5)
	{ 105970, 1 },   -- Last Stand (row 3)
	{ 105971, 2 },   -- Master of Defense (row 3)
	{ 110856, 3 },   -- Defiance (row 3)
	{ 105966, 1 },   -- Vanguard: Charge in Defensive Stance too (row 4)
	-- Improved Thunder Clap, not the rest of Anticipation (2026-12-07: 72% of the top level-60 tanks' dungeon runs take
	-- it, only 8 of 25 max Anticipation; the #2 build in our own logs too). Opens row 5
	{ 105972, 3 },   -- Improved Thunder Clap (row 2)
	{ 105965, 1 },   -- Concussion Blow (row 5; off the GCD)
	{ 105961, 3 },   -- Focused Rage (row 5)
	{ 105964, 2 },   -- Improved Shield Wall (row 5)
	{ 105962, 5 },   -- Bastion (row 6)
	{ 105959, 1 },   -- Shield Slam (row 7; most tanks have it by level 40-44)
	{ 105939, 5 },   -- Cruelty (Fury row 1)
	{ 105937, 5 },   -- Unbridled Wrath (Fury row 2)
	{ 105931, 5 },   -- Enrage (Fury row 3)
	{ 105957, 4 },   -- Deflection (Arms row 1)
} }

-- WoW Forever Mage (2026-12-15, the user's new Troll mage: "i will level and i will gold farm"). MEASURED: talent tree 1112
-- (static-forever-us, read from Blizzard's API); the level-60 builds of the mages in the top players' logged fights
-- (validation data, ~5,000 mages); the casts of the 2,243 mages in our own WoW Forever combat logs (tools/cmd/warrior-data
-- with CLASS=MAGE, levels read from the log, talents from the profile API).
-- Frost for leveling and AoE farming: the Frost AoE build those logs show (7/0/44: Improved Blizzard 3, Permafrost 3,
-- Frostbite 3, Arctic Reach 2, Shatter, Improved Cone of Cold, Winter's Chill, Ice Barrier; 15 mages in level-60 dungeon
-- runs, the rest of the Frost mages there run 18/0/33 without the Blizzard talents). Live tooltips that shape it:
-- Improved Blizzard adds a 40% Chill to Blizzard, Frostbite gives every Chill a 15% chance to Freeze for 5 s, Shatter
-- +50% crit on Frozen targets, Ice Barrier absorbs AND "you do not lose casting time when you take damage" plus +15-20%
-- Frost damage for 1 min. BUY ORDER for a leveler: Improved Frostbolt first (levels 10-14), then the Blizzard talents
-- right after Blizzard comes at level 20 (Improved Blizzard at 21-23), Ice Barrier as early as its row allows (level 42),
-- the single-target talents (Ice Lance, Fingers of Frost, Winter's Chill) and Precision after, Arcane last.
local MAGE_FROST_BUILD = { name = "Frost (leveling + AoE farming)", build = {
	{ 105779, 5 },   -- Improved Frostbolt: -0.5 s cast (Frost row 1)
	{ 105774, 3 },   -- Frostbite: Chills Freeze 15% (row 2)
	{ 105776, 3 },   -- Permafrost: Chills last 33% longer, -10% more speed (row 2)
	{ 105771, 3 },   -- Improved Blizzard: Blizzard Chills (row 3)
	{ 105772, 3 },   -- Frost Channeling: -15% mana on Frost spells (row 3)
	{ 105777, 5 },   -- Ice Shards: +100% Frost crit damage bonus (row 2)
	{ 105770, 2 },   -- Arctic Reach: Frost Nova / Cone of Cold radius, Blizzard range +20% (row 4)
	{ 105768, 3 },   -- Shatter: +50% crit on Frozen targets (row 4)
	{ 105769, 1 },   -- Ice Block (row 4)
	{ 105766, 1 },   -- Cold Snap (row 5; Ice Barrier needs it)
	{ 105765, 3 },   -- Improved Cone of Cold: +35% (row 5)
	{ 105762, 1 },   -- Ice Barrier (row 7)
	{ 105767, 1 },   -- Ice Lance (row 3; Fingers of Frost needs it)
	{ 105764, 2 },   -- Fingers of Frost (row 5)
	{ 105763, 5 },   -- Winter's Chill (row 6)
	{ 105778, 3 },   -- Precision: +6% spell hit (row 1)
	{ 105815, 2 },   -- Wand Specialization (Arcane row 1)
	{ 105802, 3 },   -- Arcane Resilience (Arcane row 1)
	{ 105812, 2 },   -- Arcane Subtlety (Arcane row 2)
} }
-- Arcane/Fire for dungeons and raids at 60: THE build of the logged level-60 mages (32/16/3: 947 mages in raid fights,
-- 570 in dungeon runs; the next one, Fire 16/32/3, 135 / 67).
local MAGE_ARCANE_BUILD = { name = "Arcane/Fire (dungeons + raids at 60)", build = {
	{ 105813, 5 },   -- Improved Channeling (Arcane row 1)
	{ 105810, 5 },   -- Arcane Concentration: Clearcasting (row 2)
	{ 105809, 2 },   -- Missile Barrage (row 2)
	{ 105812, 2 },   -- Arcane Subtlety (row 2)
	{ 105806, 1 },   -- Arcane Blast (row 3)
	{ 105807, 3 },   -- Arcane Impact (row 3)
	{ 113627, 1 },   -- Arcane Wrath (row 4)
	{ 105803, 3 },   -- Arcane Meditation (row 4)
	{ 105801, 1 },   -- Presence of Mind (row 5)
	{ 105800, 5 },   -- Arcane Mind (row 5)
	{ 105799, 3 },   -- Arcane Instability (row 6)
	{ 105798, 1 },   -- Arcane Power (row 7)
	{ 105796, 5 },   -- Incineration (Fire row 1)
	{ 105795, 2 },   -- Accelerant (Fire row 1)
	{ 105794, 5 },   -- Ignite (Fire row 2)
	{ 105790, 1 },   -- Pyroblast (Fire row 3)
	{ 105797, 2 },   -- Improved Fire Blast (Fire row 3)
	{ 105786, 1 },   -- Heating Up (Fire row 4)
	{ 105778, 3 },   -- Precision (Frost row 1)
} }

-- WoW Forever Shaman (2026-12-17, the user's dual-box shaman on the laptop: levels with the paladin / mage, partners Vede
-- later). MEASURED: talent tree 1082 (static-forever-us; Elemental Combat 375 = cols 1-4, Enhancement 373 = cols 7-10,
-- Restoration 374 = cols 14-17); the level-60 builds of the shamans in the top players' logged fights (validation data:
-- Enhancement 835 players on ONE build, the next 334; Restoration 1,009, the next 431); the casts of the 1,310 shamans
-- in our own WoW Forever combat logs (tools/cmd/warrior-data with CLASS=SHAMAN; 845 Enhancement, 617 of them at 60).
-- Enhancement 34/17: Thundering Strikes, Mental Dexterity (attack power = 100% of Intellect, opens Flurry), Elemental
-- Weapons, Shamanistic Focus (-45% Shock mana), Stormstrike, Flurry, Improved Stormstrike, Mental Quickness, Spirit
-- Weapons, Maelstrom Weapon, Rage of the Farseer; Elemental for Concussion, Reverberation (Shocks -1 s each; the Shocks
-- share one 6 s cooldown, SpellCategories 19), Call of Flame, Elemental Focus, Elemental Devastation, Trial by Fire
-- (Fire Nova -4 s). BUY ORDER for a leveler: the rows as early as they open, Stormstrike at talent point 16 (level 25).
local SHAMAN_ENH_BUILD = { name = "Enhancement (leveling + dungeons)", build = {
	{ 104753, 5 },   -- Thundering Strikes: +5% crit (Enhancement row 1)
	{ 104755, 3 },   -- Mental Dexterity: attack power from Intellect (row 2; Flurry needs it)
	{ 104756, 2 },   -- Ancestral Knowledge 2: opens row 3
	{ 104750, 3 },   -- Elemental Weapons (row 3)
	{ 104749, 1 },   -- Shamanistic Focus: -45% Shock mana (row 3)
	{ 104756, 3 },   -- Ancestral Knowledge 3: opens row 4
	{ 104743, 1 },   -- Stormstrike (row 4)
	{ 104747, 5 },   -- Flurry (row 4)
	{ 104742, 2 },   -- Improved Stormstrike (row 5)
	{ 104744, 2 },   -- Mental Quickness (row 5; Rage of the Farseer needs it)
	{ 104745, 1 },   -- Spirit Weapons (row 5)
	{ 104741, 5 },   -- Maelstrom Weapon (row 6)
	{ 104740, 1 },   -- Rage of the Farseer (row 7)
	{ 104752, 2 },   -- Improved Ghost Wolf (row 4)
	{ 104772, 5 },   -- Concussion (Elemental row 1)
	{ 104767, 3 },   -- Reverberation: Shocks -1 s each (row 2)
	{ 104770, 3 },   -- Call of Flame (row 2)
	{ 104768, 1 },   -- Elemental Focus (row 3)
	{ 104769, 3 },   -- Elemental Devastation (row 2)
	{ 104764, 2 },   -- Trial by Fire: Fire Nova -4 s (row 4)
} }
-- Restoration 0/10/41 (Enhancement 10, Restoration 41): THE healer build of the logged level-60 shamans.
local SHAMAN_RESTO_BUILD = { name = "Restoration (healer)", build = {
	{ 104739, 5 },   -- Improved Healing Wave (Restoration row 1)
	{ 104734, 3 },   -- Mindfulness: 50% mana regen while casting (row 2)
	{ 104729, 2 },   -- Tidal Focus 2: opens row 3
	{ 104733, 3 },   -- Healing Focus (row 3)
	{ 104732, 1 },   -- Water Shield (row 3)
	{ 104729, 3 },   -- Tidal Focus 3: opens row 4
	{ 104738, 5 },   -- Tidal Mastery (row 4)
	{ 104727, 3 },   -- Healing Way (row 5; Riptide needs it)
	{ 104726, 1 },   -- Nature's Swiftness (row 5)
	{ 104730, 1 },   -- Restorative Totems 1: opens row 6
	{ 104725, 5 },   -- Purification (row 6)
	{ 104724, 1 },   -- Riptide (row 7)
	{ 104728, 1 },   -- Mana Tide Totem (row 4)
	{ 104730, 5 },   -- Restorative Totems (row 4)
	{ 104731, 3 },   -- Ancestral Healing (row 3)
	{ 104729, 5 },   -- Tidal Focus (row 1)
	{ 104753, 5 },   -- Thundering Strikes (Enhancement row 1)
	{ 104756, 5 },   -- Ancestral Knowledge (Enhancement row 1)
} }

-- WoW Forever Druid (2026-12-17, the user's dual-box druid, a Windshaper Skyborne on the laptop: "druid and rogue for
-- stealth stuff, druid and paly for harder stuff and druid and mage for aoe stuff"). MEASURED: talent tree 1089
-- (static-forever-us; Balance 574 = cols 1-4, Feral 134 = cols 7-10, Restoration 573 = cols 14-17); the level-60
-- builds of the druids in the top players' logged fights (validation data: Feral 376 players on ONE build, the next
-- 264 differs by one point; Restoration 733, the next 168); the casts of the druids in our own WoW Forever combat logs
-- (tools/cmd/warrior-data with CLASS=DRUID).
-- Feral 9/32/10: Ferocity, Furor, Feral Swiftness (+30% Cat speed), Savage Fury, Shredding Attacks, Predatory Strikes,
-- Sharpened Claws, Leader of the Pack, Natural Instinct, Blood Frenzy, Rend and Tear, Predatory Discipline, Feral
-- Charge, Shifting Power (mana -> 40 Energy, 8 s); Heart of the Wild and Naturalist (+10% all damage) in Restoration;
-- Genesis, Nature's Majesty, Nature's Reach in Balance. BUY ORDER for a leveler: Feral rows as they open (Feral
-- Swiftness early), the Restoration / Balance points last.
local DRUID_FERAL_BUILD = { name = "Feral (leveling + stealth runs)", build = {
	{ 104938, 5 },   -- Ferocity: -5 Energy / Rage on Claw, Rake, Maul, Swipe, Primal Bite (Feral row 1)
	{ 104943, 2 },   -- Feral Swiftness: +30% Cat speed, +4% dodge (row 2)
	{ 104939, 3 },   -- Furor: Energy / Rage when you shift (row 1)
	{ 104948, 2 },   -- Savage Fury: +10% Claw, Rake, Shred, Maul, Swipe (row 3)
	{ 104945, 3 },   -- Shredding Attacks: Shred -18 Energy (row 3)
	{ 104952, 3 },   -- Predatory Strikes: attack power in forms (row 4; Rend and Tear needs it)
	{ 104946, 2 },   -- Sharpened Claws: +6% crit in forms (row 3; Blood Frenzy needs it)
	{ 104955, 1 },   -- Leader of the Pack (row 5)
	{ 104950, 2 },   -- Natural Instinct (row 5)
	{ 104947, 2 },   -- Blood Frenzy (row 4)
	{ 104953, 4 },   -- Rend and Tear: +15% melee on Bleeding targets (row 6)
	{ 104951, 1 },   -- Predatory Discipline (row 4; Shifting Power needs it)
	{ 104944, 1 },   -- Feral Charge (row 3)
	{ 113563, 1 },   -- Shifting Power (row 7)
	{ 104958, 5 },   -- Heart of the Wild (Restoration row 1)
	{ 104922, 5 },   -- Naturalist: +10% all damage (Restoration row 2)
	{ 104924, 5 },   -- Genesis (Balance row 1)
	{ 104927, 2 },   -- Nature's Majesty: +4% crit (Balance row 2)
	{ 104929, 2 },   -- Nature's Reach (Balance row 2)
} }
-- The Forever Feral cat order (FOREVER_DRUID): Rake, three Claws, Rip, three Claws, Ferocious Bite. Moves on only when
-- the spell casts; a new target or fight starts it over; spells not learned yet (Rake / Ferocious Bite before 24) are
-- trimmed out of it.
local DRUID_CAT_ORDER = "/castsequence reset=target/combat Rake, Claw, Claw, Claw, Rip, Claw, Claw, Claw, Ferocious Bite"
-- Restoration 18/0/33: THE healer build of the logged level-60 druids (Wild Growth at talent point 33, level 42).
local DRUID_RESTO_BUILD = { name = "Restoration (healer)", build = {
	{ 104958, 5 },   -- Heart of the Wild (Restoration row 1)
	{ 104922, 5 },   -- Naturalist (row 2; Nature's Swiftness needs it)
	{ 104920, 3 },   -- Reflection: 50% mana regen while casting (row 2)
	{ 104916, 5 },   -- Gift of Nature: +10% healing (row 3)
	{ 104918, 1 },   -- Bloom (row 3)
	{ 104914, 3 },   -- Improved Rejuvenation (row 4; Improved Regrowth needs it)
	{ 104912, 1 },   -- Swiftmend (row 4)
	{ 104921, 1 },   -- Nature's Swiftness (row 5)
	{ 104911, 3 },   -- Living Spirit (row 5; Wild Growth needs it)
	{ 104913, 5 },   -- Improved Regrowth (row 6)
	{ 104910, 1 },   -- Wild Growth (row 7)
	{ 104924, 5 },   -- Genesis (Balance row 1)
	{ 104923, 5 },   -- Starlight Wrath (Balance row 1)
	{ 104927, 2 },   -- Nature's Majesty (Balance row 2; Nature's Splendor needs it)
	{ 104925, 2 },   -- Moonglow (Balance row 2)
	{ 104929, 2 },   -- Nature's Reach (Balance row 2)
	{ 104928, 1 },   -- Nature's Splendor: longer Moonfire / Rejuvenation / Regrowth (Balance row 3)
	{ 104930, 1 },   -- Insect Swarm (Balance row 4)
} }

local DEFAULTS = {
	-- WoW Forever Paladin, leveling 1-60 (no specs in Forever; keyed by class).
	-- Built from Forever leveling guides (Oct 2026). Forever changes
	-- that shape this: Judgement is OFF the GCD and NO LONGER CONSUMES the seal (debuffs
	-- last 40s), so the loop is: keep a Seal up, Judgement + Holy Strike on cooldown,
	-- Consecration for packs (full damage on 4 targets only). Spells you haven't
	-- learned yet just fail and fall through, so one list covers every level:
	-- Judgement 4, Holy Strike 6, Exorcism 20 (undead/demon only), Consecration 20,
	-- Hammer of Wrath 44 (target <20%).
	-- Seal upkeep: "/castsequence reset=28/combat Seal, null" casts the seal once, then
	-- sits on the dead "null" entry (casts nothing) instead of re-casting it every press
	-- (mana + GCD). reset=28 counts 28s WITHOUT a press (not the seal's age), so while you
	-- mash it never fires; "/combat" re-seals at least once every fight. UNVERIFIED until
	-- WoW Forever is live: if Judgement consumes the seal there (Classic rules), this
	-- needs "Seal, Judgement" instead -- check the seal buff after one Judgement.
	-- Judgement goes FIRST: off-GCD, so it fires alongside the GCD spell below it.
	-- One step = priority mode either way (mash-safe). Swap the seal to Seal of Command
	-- in the editor once you talent it.
	["FOREVER_PALADIN"] = {
		label = "Paladin: damage (WoW Forever)",
		rev = 1,   -- 1: seal sequence also resets on leaving combat (re-seeds saved copies)
		mods = { alt = "Holy Light", ctrl = "Divine Protection" },
		st = {
			{ "Judgement", "/castsequence reset=28/combat Seal of Righteousness, null", "Hammer of Wrath", "Holy Strike", "Exorcism" },
		},
		aoe = {
			{ "Judgement", "/castsequence reset=28/combat Seal of Righteousness, null", "Consecration", "Holy Strike", "Hammer of Wrath" },
		},
		builds = { PALADIN_TANK_BUILD },
	},
	-- WoW Forever Paladin TANK (2026-11-25, the user, Undead paladin at 9: "i want to level this Paladin as a tank. I
	-- don't want to level it as a DPS"). Picked in the Rotation menu next to the damage one (WoW Forever rotation
	-- choices, FOREVER_<CLASS>:<variant>; the pick is per character). Paladins have no taunt here: threat comes from
	-- Holy damage, so the seal stays up, Judgement (off the GCD) and Swift Judgement go out on cooldown, Holy Shield
	-- (talent, 10 s, 4 charges) is kept up, Holy Strike is the main strike (Iron Creed: +30% threat and 6% less damage
	-- taken; Shieldsworn: hits with the shield), Consecration for packs. Spell names checked against the game's own
	-- SpellName table (wago DB2 build 1.60.1.70959); spells not learned yet are trimmed out of each press.
	-- Shift = Righteous Fury (a 30-minute buff, too long to cast on every press), Ctrl = Divine Protection, Alt = Holy
	-- Light.
	-- rev 2 (2026-11-25, measured on the busiest level-60 paladin tanks in our own combat logs): they never cast Seal
	-- of Righteousness, they tank in SEAL OF FURY (learned at 10, ranks at 18/26/34/42/50/58 in SkillLineAbility /
	-- SpellLevels). It lasts 30 s and Judgement does NOT use it up (2-3 Judgements per seal in the log), so the
	-- "Seal, null" upkeep stays. Their casts: Judgement > Holy Strike > Holy Shield ~ Consecration > Swift Judgement,
	-- a few Hammer of Wrath, no Exorcism at all (undead/demons only), so Exorcism is out.
	-- rev 3: the same tanks never cast Divine Protection; their big defensive is Templar's Bulwark (16 casts, an
	-- absorb = 100% of your health). Ctrl = Bulwark, Divine Protection until you take it (talent point 16, level 25).
	-- Pulls in the log: seal, then Judgement, then Holy Strike / Consecration / Holy Shield -- what key 1 does.
	-- Hammer of Wrath is out too: the rarest cast in their logs (11, one tank), and with it the level-44+ macro ran
	-- ~264 characters, over the 255 limit, which drops the Alt / Ctrl / Shift lines. Now ~242 at 60.
	["FOREVER_PALADIN:Tank"] = {
		label = "Paladin: tank (WoW Forever)",
		-- hidden from the Rotation menu until tested in game (the user, 2026-11-28 release: "Hide it for now"; Codex: the
		-- "Seal, null" upkeep below never re-seals in a fight longer than ~30 s, because reset=28 counts time WITHOUT a
		-- press). A character that already picked it keeps it.
		hidden = true,
		-- rev 4 (the user, 2026-11-26): no held-modifier spells. He plays keys 1-7 and Shift+1-7 only, so Alt / Ctrl
		-- never fired and Shift+1 held Righteous Fury, a 30-minute buff ("I don't think things like buffs should be in
		-- the key bindings"). Bulwark, Divine Protection and Holy Light get their own keys (VoidBars Suggest); buffs go
		-- on another bar.
		-- rev 5 (release review, 2026-11-28, Codex Sol + the rule measured on the user's rogue the same night): on WoW
		-- Forever any failed on-GCD cast ENDS the press, and Holy Shield, Holy Strike and Consecration are all on the GCD
		-- with their own cooldowns (SpellCooldowns: StartRecoveryTime 1500; 10 / 10 / 8 s). In one step, Holy Shield on
		-- cooldown stopped Holy Strike and Consecration from ever going out. Now each has its own press; Judgement and
		-- Swift Judgement (off the GCD) and the seal upkeep (a "Seal, null" order: null is never tried) lead every press.
		rev = 5,
		mods = {},
		st = {
			{ "Judgement", "Swift Judgement", "/castsequence reset=28/combat Seal of Fury, null", "Holy Strike" },
			{ "Judgement", "Swift Judgement", "/castsequence reset=28/combat Seal of Fury, null", "Holy Shield" },
			{ "Judgement", "Swift Judgement", "/castsequence reset=28/combat Seal of Fury, null", "Consecration" },
		},
		aoe = {
			{ "Judgement", "Swift Judgement", "/castsequence reset=28/combat Seal of Fury, null", "Consecration" },
			{ "Judgement", "Swift Judgement", "/castsequence reset=28/combat Seal of Fury, null", "Holy Shield" },
			{ "Judgement", "Swift Judgement", "/castsequence reset=28/combat Seal of Fury, null", "Holy Strike" },
		},
		builds = { PALADIN_TANK_BUILD },
	},
	-- WoW Forever Warrior, Fury (2026-12-07; see WARRIOR_FURY_BUILD for where the data comes from). Measured on the
	-- Bloodthirst warriors in our logs (levels 40-59: no level-60 warrior PvE fights in them), per active minute:
	-- Bloodthirst 5.5-6.8 (cooldown 6 s) and Whirlwind 4.5-5.3 (8 s with Improved Whirlwind) both on cooldown, neither
	-- first (Bloodthirst 56-58% when both were ready); Reckless Swings on cooldown (15 s, a 1 s GCD); Heroic Strike the
	-- rage dump (~3/min, median rage 64); Execute 1.5-2; Bloodrage ~1 (on cooldown). Packs: Whirlwind first, Cleave
	-- the dump. They fight in Berserker Stance (72-79%; Whirlwind needs it). On WoW Forever a failed on-GCD spell ends
	-- the press, so every on-GCD cooldown has its own step; off-GCD spells (Bloodrage, Heroic Strike, Cleave) lead.
	-- Heroic Strike / Cleave don't lead every step: a macro can't see rage, and on every press they'd starve
	-- Bloodthirst (two steps in eight, rev 2). Below the level a spell comes at it's trimmed out: then Rend / Victory Rush stand in (the line after
	-- a known on-GCD spell never runs when it's on cooldown, so they only fire while it isn't learned yet).
	-- Not on key 1: Charge / Intercept (gap closers), Death Wish (3 min), Pummel, shouts (own keys).
	-- rev 2 (2026-12-07, checked against the top level-60 WoW Forever Fury warriors' logged dungeon runs: 25 players,
	-- ~450 minutes): Whirlwind FIRST (pressed before Bloodthirst 80% of the time when both were ready); Execute 3.3/min
	-- (4.1-4.6 on bosses) and their #1 cast while both strikes are down: two steps; Berserker Rage on cooldown (every
	-- player, ~every 33 s; it's on the GCD here: its own step); Reckless Swings opens pulls, then on cooldown (the cycle
	-- starts with it); rage dumps ~8/min (nearly every swing): Heroic Strike / Cleave lead two steps.
	["FOREVER_WARRIOR"] = {
		label = "Warrior: Fury (WoW Forever)",
		rev = 2,
		mods = {},
		st = {
			{ "Bloodrage", "Reckless Swings" },
			{ "Whirlwind", "Victory Rush" },
			{ "Heroic Strike", "Bloodthirst", "Rend" },
			{ "Execute" },
			{ "Whirlwind" },
			{ "Heroic Strike", "Bloodthirst" },
			{ "Execute" },
			{ "Berserker Rage" },
		},
		aoe = {
			{ "Bloodrage", "Whirlwind", "Rend" },
			{ "Cleave", "Bloodthirst" },
			{ "Reckless Swings" },
			{ "Cleave", "Whirlwind" },
			{ "Bloodthirst" },
			{ "Berserker Rage" },
		},
		builds = { WARRIOR_FURY_BUILD, WARRIOR_PROT_BUILD },
	},
	-- WoW Forever Warrior, Protection (tank). Measured on the Shield Slam warriors (Defensive Stance 98-100% of the
	-- time), per active minute: Shield Slam ~8 and Shield Block ~7-9 (off the GCD, 5 s) on cooldown, Revenge ~7 (after
	-- a block / dodge / parry), Shield Slam before Revenge, both before Thunder Clap (2.2-3 on one target, ~4.4 on packs);
	-- Sunder Armor fills (1.6-2.7; tanks below 40, before Shield Slam, use it as the main strike at 8/min); Heroic Strike
	-- the dump on one target, Cleave on packs. Shield Block leads the Shield Slam / Revenge presses. Picked by itself
	-- once you know Shield Slam (autoKnown), or in the Rotation menu. Not on key 1: Taunt, Concussion Blow (a stun),
	-- Shield Wall / Last Stand, Charge, shouts (Demoralizing Shout too: every top tank uses it, 1.5-1.8/min, on its own key).
	-- rev 2 (2026-12-07, checked against the top level-60 WoW Forever tanks' logged dungeon runs: 25 players, ~480
	-- minutes): the priority holds (Shield Slam > Revenge > Thunder Clap, Shield Block on cooldown); on packs Thunder Clap
	-- ~5.7/min (on cooldown: two steps) and Cleave ~10.5/min (nearly every swing: it leads three steps); on one target
	-- Heroic Strike ~4.8/min: it now leads the plain Sunder press too.
	["FOREVER_WARRIOR:Tank"] = {
		label = "Warrior: Protection tank (WoW Forever)",
		autoKnown = { "Shield Slam" },
		rev = 2,
		mods = {},
		st = {
			{ "Shield Block", "Shield Slam", "Sunder Armor" },
			{ "Shield Block", "Revenge" },
			{ "Heroic Strike", "Sunder Armor" },
			{ "Shield Block", "Shield Slam", "Sunder Armor" },
			{ "Shield Block", "Revenge" },
			{ "Heroic Strike", "Sunder Armor" },
			{ "Shield Block", "Shield Slam", "Sunder Armor" },
			{ "Shield Block", "Revenge" },
			{ "Thunder Clap" },
		},
		aoe = {
			{ "Shield Block", "Thunder Clap" },
			{ "Cleave", "Shield Slam", "Sunder Armor" },
			{ "Shield Block", "Revenge" },
			{ "Cleave", "Thunder Clap" },
			{ "Shield Block", "Shield Slam", "Sunder Armor" },
			{ "Cleave", "Revenge" },
		},
		builds = { WARRIOR_PROT_BUILD, WARRIOR_FURY_BUILD },
	},
	-- WoW Forever Rogue, leveling 1-60 with swords (Combat). From the Forever leveling guides
	-- (Oct 2026): Sinister Strike builds, Slice and Dice is kept up, Eviscerate finishes,
	-- Riposte when it procs, Blade Flurry for packs. With a dagger main hand: Ambush opens, Backstab (rev 5).
	-- A macro can't see combo points, so the castsequence paces them: SnD at 2, Eviscerate
	-- at 4. It only advances on a cast that lands, so mashing can't skip ahead, and
	-- reset=target/combat starts it over on a new target or fight (no stalling on a
	-- finisher with 0 combo points). Spells not learned yet are trimmed out of it.
	-- In Stealth the press opens with Cheap Shot (level 26; the [stealth] condition makes
	-- the line a no-op otherwise). Garrote stays off key 1: it needs you behind the target
	-- and its failure would block the press. Adrenaline Rush, Blood Fury, Kick, Gouge,
	-- Blind, Vanish stay on their own keys (world PvP timing).
	-- Riposte (talent, off the GCD in Forever) leads the second step with the core as its
	-- fallback. Blade Flurry IS on the GCD (1 s) in Forever, so when it's on cooldown it
	-- would block the core: it gets its own step (the Outlaw pattern; a mashing player loses
	-- nothing). No Alt/Ctrl casts (user, 2026-11-01): Evasion, Sprint and the rest live on
	-- keys 2-7 and Shift 1-7.
	["FOREVER_ROGUE"] = {
		-- rev 2 (2026-11-01, retail test): opener steps use the unguarded core + /stopattack
		-- tail; re-seeds saved copies that still carry the longer guarded opener step.
		-- rev 3: shorter castsequence (Eviscerate after 4 strikes).
		-- rev 4 (2026-11-07): Shank, Forever's level-24 off-hand strike (5 Energy, gives 15
		-- back, 10 s cooldown, can't miss): free damage + energy, so on cooldown. Whether it's on
		-- the GCD isn't documented, so it gets its own step like Blade Flurry (works either way:
		-- on cooldown that press does nothing and the next one carries on). Spells you don't
		-- know are trimmed, so below 24 it's skipped.
		-- rev 5 (2026-11-07, the user plays a DAGGER main hand and works to stay behind):
		-- Ambush opens from Stealth (before Cheap Shot), Backstab gets its own step like
		-- Shank (from behind it lands; in front that press does nothing and the next one
		-- carries on). Both are left out without a dagger in the main hand (DAGGER_MH_ONLY),
		-- and a weapon swap rebuilds, so a sword goes back to Sinister Strike + Cheap Shot.
		-- rev 6 (2026-11-07): with a dagger, the strike order is Backstab x3 -> Eviscerate
		-- (+ a Sinister Strike order for when you're in front), replacing the separate
		-- Backstab step; see DAGGER_OPEN. Without a dagger nothing changes ([nodagger] lines).
		-- rev 7: the dagger order keeps Slice and Dice, like the guides (see DAGGER_OPEN).
		-- rev 8: a dagger-only plain Sinister Strike step (zero-combo-point stall, see st).
		-- rev 9: that step for swords too (the same stall, measured on a boss, see st).
		-- rev 10 (2026-11-21): sword order Eviscerate first, Slice and Dice second; in a group the Stealth press opens with Sinister Strike (see
		-- FOREVER_ROGUE_OPEN and FOREVER_ROGUE_STEALTH).
		-- rev 11 (2026-12-14, Scholomance on the Combat set with daggers: 0 Eviscerates in 49 min). The dagger lines
		-- ran a Backstab order and a Sinister Strike order in ONE press; a castsequence moves on only when its spell
		-- casts, and Backstab failed 471x on energy and 107x from the front, so the in-front order reached Eviscerate at
		-- the press where the Backstab line had just taken the global cooldown: Eviscerate failed "Not yet recovered"
		-- all 19 times and the next target reset it. Now (the user: "backstab when behind, ss otherwise"): daggers and
		-- swords share the Sinister Strike order (Eviscerate first in its press, nothing ahead of it), and Backstab
		-- is its own press: from behind it lands, in front that press does nothing and the next one carries on.
		-- rev 12 (2026-12-14, the user: "im not going to rem that" about Cold Blood, 3 casts in two Scholomance runs): Cold
		-- Blood leads the Backstab press, on cooldown. Live tooltip: the next Sinister Strike, Backstab, Ambush, Eviscerate or
		-- Mutilate crits. A macro can't see combo points, so it can't wait for a 5-point Eviscerate; on the Backstab press it
		-- makes that Backstab crit from behind, and in front (Backstab fails) it rides to the next strike. Off the GCD on
		-- Forever (rev 3 of the Sub rotation: its cooldown-fail doesn't end the press), so the Backstab line still runs.
		-- rev 13 (2026-12-16, the user's Dire Maul quest: "combat doesnt seem to be opening on cheap shot"). Two holes in the
		-- Stealth opener, both in that log: (1) only press 1 opened, and the press counter carried over from the last
		-- fight, so the first press in Stealth often hit the Cold Blood / Backstab press (nothing cast, or Cold Blood
		-- wasted) and the opener was lost when the mob turned; (2) from the FRONT, Ambush fails "must be behind" and on
		-- Forever that ends the press, so the Cheap Shot line after it never ran (12-14: 17 such Ambushes, 1 Cheap Shot).
		-- Now entering Stealth puts key 1 back on press 1 (stealthReset, read by the click snippet), and press 2 is the
		-- Stealth line + Shank: from behind press 1 Ambushes; in front press 1 fails and press 2 Sinister Strikes (in a
		-- group; solo runs d.solo below, Cheap Shot on every press). Shank moved up from press 4 for it (the Riposte press
		-- has no room: 270 of 255).
		-- Solo (no group): VS.SoloRotation picks d.solo instead (Combat only: a talent set with its own dungeon rotation,
		-- Mutilate or Subtlety, keeps it). Cheap Shot on EVERY press, so a press out of range in Stealth can't move key 1
		-- past the opener; no Ambush (the user: Cheap Shot opens solo). Rebuilt when you join or leave a group.
		rev = 13,
		stealthReset = true,
		solo = {
			st = {
				{ "Cheap Shot", FOREVER_ROGUE_SOLO },
				{ "Cheap Shot", "Riposte", "Shank" },
				{ "Cheap Shot", FOREVER_ROGUE_SOLO },
				{ "Cheap Shot", "Cold Blood", "Backstab" },
				{ "Cheap Shot", "Sinister Strike" },
			},
			aoe = {
				{ "Cheap Shot", FOREVER_ROGUE_SOLO },
				{ "Cheap Shot", "Blade Flurry" },
				{ "Cheap Shot", FOREVER_ROGUE_SOLO },
				{ "Cheap Shot", "Riposte", "Shank" },
				{ "Cheap Shot", "Cold Blood", "Backstab" },
				{ "Cheap Shot", "Sinister Strike" },
			},
		},
		mods = {},
		-- Cheap Shot stays plain [stealth] here (PvP mode's opener); the PvE steps use FOREVER_ROGUE_STEALTH (rev 10).
		cond = { ["Cheap Shot"] = "[stealth]", ["Sinister Strike"] = "[nostealth]", ["Blade Flurry"] = "[nostealth]",
			["Blood Fury"] = "[harm,nodead]", ["Shank"] = "[nostealth]", ["Ambush"] = "[stealth]",
			["Backstab"] = "[nostealth]", ["Hemorrhage"] = "[nostealth]", ["Ghostly Strike"] = "[nostealth]",
			["Premeditation"] = "[stealth,harm,nodead]", ["Cold Blood"] = "[harm,nodead]",
			-- the Farming activity opens with Garrote from Stealth; the Mutilate dungeon rotation's plain Mutilate press
			["Garrote"] = "[stealth]", ["Mutilate"] = "[nostealth]" },
		-- Key 1 no longer enters Stealth (user, 2026-11-08: "take stealth off my rotation";
		-- it had since 2026-11-01). Stealth is the player's own key now. /startattack only
		-- when not stealthed: in Stealth the press still opens (Ambush / Cheap Shot) without
		-- an auto-attack swing breaking Stealth first. Only once an opener is learned;
		-- before that it's plain /startattack (and the [nostealth] guards come off).
		macroHead = "/startattack [nostealth]\n",
		-- Test 2026-11-01 (retail orc): a press out of range tried Sinister Strike, which arms
		-- auto-attack; the next press stealthed, and the first swing on arrival broke Stealth
		-- before Cheap Shot. While stealthed, cancel any pending auto-attack.
		macroTail = "/stopattack [stealth]",
		opener = { "Ambush", "Cheap Shot" },
		-- "[dagger]Sinister Strike" step (Astra review, 2026-11-07): the two dagger orders share
		-- combo points, so the in-front order can sit on Eviscerate at 0 points while Backstab
		-- can't land from the front: nothing would build until a new target. A plain
		-- Sinister Strike press always builds one.
		-- rev 9 (BFD combat log, 2026-11-07): swords stall the same way. A castsequence advances
		-- on a cast that lands even when it's dodged or parried (no combo point), so two missed
		-- strikes reach Slice and Dice at 0 points; on a boss the target never changes, so it
		-- sat there: Old Serra'kis, 110 "requires combo points" in 54 s, 7 casts. 262 such
		-- failed presses in the run. Shank gives no combo point. So the plain step is for both.
		st = {
			{ "Ambush", FOREVER_ROGUE_STEALTH, FOREVER_ROGUE_OPEN },
			{ FOREVER_ROGUE_STEALTH, "Shank" },
			{ "Riposte", FOREVER_ROGUE_CORE },
			{ "Cold Blood", "Backstab" },
			{ "Sinister Strike" },
		},
		aoe = {
			{ "Ambush", FOREVER_ROGUE_STEALTH, FOREVER_ROGUE_OPEN },
			{ FOREVER_ROGUE_STEALTH, "Blade Flurry" },
			{ "Ambush", FOREVER_ROGUE_STEALTH, FOREVER_ROGUE_OPEN },
			{ "Riposte", FOREVER_ROGUE_CORE },
			{ "Cold Blood", "Backstab" },
			{ "Shank" },
			{ "Sinister Strike" },
		},
		-- World PvP (third position on the switch, user 2026-11-01). Every other press is a
		-- plain Sinister Strike (Riposte first when it's up), so spending combo points by
		-- hand (Kidney Shot at 30) can't leave the castsequence waiting on an Eviscerate at
		-- 0 points; with mashing those extra strikes also push Eviscerate toward 4-5 points.
		-- All control (Kick, Gouge, Kidney Shot, Blind, Vanish) stays on the player's keys.
		-- Racials (user, 2026-11-01: "any race specific stuff needs to be in pvp rotation so
		-- i dont have to think about it"): Blood Fury (Orc) leads both steps. In Forever it's
		-- off the GCD and doesn't break Stealth (wowhead forever spell 20572), so it goes out
		-- with the opener for free and a cooldown never blocks the press; [harm,nodead] keeps
		-- the Stealth-only press (no target) from wasting it. Unknown spells are trimmed, so
		-- other races just skip it.
		pvp = {
			{ "Blood Fury", "Cheap Shot", FOREVER_ROGUE_PVP },
			{ "Blood Fury", "Riposte", "Sinister Strike" },
			{ "Backstab" },
			{ "Shank" },
		},
		-- With Hemorrhage learned (the Subtlety daggers set, 2026-11-27): the battleground rotation of the Sub rogues
		-- we measured (see FOREVER_ROGUE_HEMO). Picked when the spellbook changes, so swapping talent sets swaps key 1's
		-- PvP rotation too; the Combat set keeps the one above. Like the sword one, every other press is a plain strike
		-- outside the order (Ghostly Strike when it's up, else Hemorrhage): a Kidney Shot by hand can't leave the order
		-- firing a 1-point Eviscerate, and the extra strikes push Eviscerate toward 5 points (the strong players: 3-6
		-- builders). Step 3 ends on a plain Hemorrhage: at 0 combo points its Eviscerate fails and the press builds
		-- instead (the rev 9 stall). Step 1 has no room for that line: at ~236 of the 255 characters with the head and the
		-- /stopattack [stealth] tail (with it: ~265, and the tail would be cut). Premeditation only in Stealth on a target.
		-- rev 2 (the user's first fight, 2026-11-28 combat log, "it does show errors saying you need combo points"): three
		-- parried Hemorrhages advanced the order to Eviscerate at 0 points, and then nothing built for 10 s: on Forever an
		-- ON-GCD spell failing "Not yet recovered" (Ghostly Strike, Shank on their own cooldown) ENDS the press, so the
		-- Hemorrhage lines after them never ran (energy 82-110). Off-GCD spells failing (Blood Fury, Premeditation) don't
		-- end it. Now: Ghostly Strike and Shank each have their own press; a plain Hemorrhage press always builds (a
		-- 0-point Eviscerate gets its point back on the next press); the opener sits on every press, so any press in
		-- Stealth opens at once (out of Stealth the [stealth] lines aren't even tried).
		-- rev 3 (the user, 2026-11-28: "click as few buttons as possible outside of 1"): Cold Blood goes out on cooldown
		-- (off the GCD: SpellCooldowns StartRecoveryTime 0, so its cooldown-fail doesn't end the press); in Forever
		-- Hemorrhage can't use it up, so it waits for the next Eviscerate. Measured in his next hour: 17 Cold Bloods, all
		-- 17 onto an Eviscerate. Steps 1 / 3 have no room for it (236 of 255 characters).
		-- rev 4: Ghostly Strike -> Ambush taken out again. Forever lets Ambush skip Stealth for 7 s after Ghostly Strike,
		-- but an Ambush line that fails ("Must be in Stealth" 514x, "must be behind" 23x in that hour) ENDS the press like
		-- a cooldown-fail does: Shank went from 88 casts an hour to 0 and the plain Hemorrhage press was blocked, so
		-- 0-point Eviscerates came back (50); Ambush itself landed 3 times in 56 Ghostly Strike windows.
		pvpWhen = { { spell = "Hemorrhage", seq = {
			{ "Blood Fury", "Premeditation", "Cheap Shot", FOREVER_ROGUE_HEMO },
			{ "Premeditation", "Cheap Shot", "Cold Blood", "Hemorrhage" },
			{ "Blood Fury", "Premeditation", "Cheap Shot", FOREVER_ROGUE_HEMO },
			{ "Premeditation", "Cheap Shot", "Ghostly Strike" },
			{ "Premeditation", "Cheap Shot", "Cold Blood", "Shank" },
		} } },
		-- Talents (2026-11-05). Forever's trees are reworked (not Classic's), and there are no
		-- top players to copy yet, so this is built from what each talent does for a sword
		-- Sinister Strike -> Eviscerate leveler on a PvP realm. Node IDs and ranks are from
		-- Blizzard's API (talent-tree 1111, namespace static-forever-us), in BUY ORDER: the
		-- stager buys down the list, so the first points go to the top rows. A node list,
		-- not an import string: writing a Forever string offline would mean guessing the
		-- client's node order. Assumes 5 points per row like Classic; the stager skips
		-- anything still gated and comes back to it on the next pick.
		builds = {
			-- Works with any weapon: the rotation is Sinister Strike (any weapon), and Hack and
			-- Slash pays out per weapon type (user isn't trained in swords, 2026-11-05).
			{ name = "Combat (leveling + world PvP)", build = {
				{ 105741, 2 },   -- Efficient Strikes: Sinister Strike -5 energy
				{ 105708, 3 },   -- Coup de Grace: Eviscerate +20%
				{ 105737, 3 },   -- Precision: +3% hit (dual wield misses a lot)
				{ 105738, 3 },   -- Deflection: +6% parry, opens Riposte
				{ 105735, 1 },   -- Riposte (key 1, every mode: fires after a parry)
				{ 105736, 2 },   -- Endurance: Sprint / Evasion cooldown -60%
				{ 105732, 2 },   -- Improved Sprint: Sprint clears roots and slows
				{ 105730, 3 },   -- Aggression: Sinister Strike + Eviscerate +15%
				{ 105726, 2 },   -- Weapon Expertise: -2% dodged / parried
				{ 105728, 1 },   -- Blade Flurry (AoE mode)
				{ 105727, 5 },   -- Hack and Slash: sword/axe extra attack, dagger/fist +5% crit, mace armor pen
				{ 105740, 3 },   -- Flash of Steel (row 6, needed for row 7)
				{ 105724, 1 },   -- Adrenaline Rush (Shift-6)
				{ 105740, 5 },   -- Flash of Steel, rest
				{ 113635, 2 },   -- Dual Wield Specialization: off-hand +50%
				{ 105733, 2 },   -- Improved Kick: Kick silences 2 s
				{ 108100, 1 },   -- Flawless Execution: Eviscerate -15 energy
				{ 113398, 5 },   -- Lightning Reflexes: +5% dodge
				{ 105722, 5 },   -- Malice (Assassination): +5% crit
				{ 105721, 3 },   -- Ruthlessness: finishers may add a combo point
			} },
			-- The user, 2026-11-27 (dual spec bought, "you build it in seq and i select while i am on my secondary
			-- build"): the battleground Sub daggers set real Forever rogues run. Measured: 37 level-60 Sub sets
			-- (our BG logs -> Blizzard's profile API, every talent set); this exact 16/7/28 is the most common (5
			-- players, among them the one with the most honorable kills, 121 of 192 BGs won). Pick it while the
			-- second talent set is active: it fills the active set. Rows open at 5 points per row, so each tree is
			-- listed row by row; Subtlety first. Key 1's PvP rotation switches to Hemorrhage with it (pvpWhen).
			{ name = "Subtlety daggers (battlegrounds)", build = {
				{ 105760, 3 },   -- Opportunity (row 1)
				{ 105761, 2 },   -- Master of Deception
				{ 105745, 2 },   -- Dirty Deeds (row 2)
				{ 105749, 3 },   -- Improved Ambush
				{ 105757, 2 },   -- Dirty Tricks
				{ 105756, 1 },   -- Camouflage
				{ 105743, 1 },   -- Premeditation (row 3)
				{ 105752, 3 },   -- Serrated Blades (opens Hemorrhage)
				{ 105755, 3 },   -- Initiative
				{ 105754, 1 },   -- Ghostly Strike (row 4)
				{ 105753, 2 },   -- Elusiveness
				{ 110867, 1 },   -- Quick Getaway (needs Dirty Tricks)
				{ 105748, 1 },   -- Hemorrhage (row 5)
				{ 105746, 1 },   -- Preparation
				{ 105747, 2 },   -- Heightened Senses
				{ 105722, 5 },   -- Malice (Assassination row 1)
				{ 105742, 3 },   -- Improved Gouge
				{ 105717, 2 },   -- Improved Expose Armor (row 2)
				{ 105716, 2 },   -- Lethality (row 3, needs Malice)
				{ 105720, 2 },   -- Vigor
				{ 105718, 1 },   -- Blood Splatter
				{ 105715, 1 },   -- Cold Blood (row 4)
				{ 105708, 3 },   -- Coup de Grace (Combat row 1)
				{ 105741, 2 },   -- Efficient Strikes
				{ 105732, 2 },   -- Improved Sprint (row 2)
			} },
			-- The user, 2026-12-01 ("in a 15 min bg having to wait 5 min in between all of them, i have 0
			-- survivability"): the same set with Endurance 2 (Forever: Sprint + Evasion cooldown -60%, so 5 min -> 2 min).
			-- Real Sub rogues who win run it: 16/12/23 (89 of 134 won, Ruthlessness 3 + Endurance 2), 15/12/24 (71 of 117).
			-- Paid for by talents his play never uses: Improved Ambush 3 (key 1 has no Ambush; 0 casts in 93 min of BGs),
			-- Improved Expose Armor 2 + Blood Splatter 1 (0 Expose Armor / Rupture / Garrote) -> Ruthlessness 3 (finishers,
			-- Kidney Shot too, 60% to give a point back), Quick Getaway 1 (Sap speed), Heightened Senses 2 -> 1.
			-- Combat gets Deflection 3 (+6% parry) to open row 3. Row gates checked by tools/cmd/vseq-pvp-test.
			{ name = "Subtlety daggers (battlegrounds, survival)", build = {
				{ 105760, 3 },   -- Opportunity (row 1)
				{ 105761, 2 },   -- Master of Deception
				{ 105745, 2 },   -- Dirty Deeds (row 2)
				{ 105757, 2 },   -- Dirty Tricks
				{ 105756, 1 },   -- Camouflage
				{ 105743, 1 },   -- Premeditation (row 3)
				{ 105752, 3 },   -- Serrated Blades (opens Hemorrhage)
				{ 105755, 3 },   -- Initiative
				{ 105754, 1 },   -- Ghostly Strike (row 4)
				{ 105753, 2 },   -- Elusiveness (Vanish + Blind -90 s)
				{ 105748, 1 },   -- Hemorrhage (row 5)
				{ 105746, 1 },   -- Preparation
				{ 105747, 1 },   -- Heightened Senses
				{ 105722, 5 },   -- Malice (Assassination row 1)
				{ 105742, 3 },   -- Improved Gouge
				{ 105721, 3 },   -- Ruthlessness (row 2)
				{ 105716, 2 },   -- Lethality (row 3, needs Malice)
				{ 105720, 2 },   -- Vigor
				{ 105715, 1 },   -- Cold Blood (row 4)
				{ 105708, 3 },   -- Coup de Grace (Combat row 1)
				{ 105741, 2 },   -- Efficient Strikes
				{ 105732, 2 },   -- Improved Sprint (row 2)
				{ 105738, 3 },   -- Deflection
				{ 105736, 2 },   -- Endurance (row 3: Sprint + Evasion cooldown -60%)
			} },
			-- The user, 2026-12-03 ("lets add it to seq for me to select and name it farming"): one set for battlegrounds
			-- AND the pickpocket gold farm (BRD), on the second talent set; the first stays Combat for dungeons. Planned
			-- from the live tree (every rank's tooltip read in game, VoidPick's talent dump): two Saps (Quick Getaway 1:
			-- rank 1 already gives the second Sap, rank 2 only more speed), stealth 15% less slow (Camouflage 3), seen as 3
			-- levels higher (Master of Deception 3), Opportunity 5, Heightened Senses 2, and Death Mark (row 7, 30 points in
			-- Subtlety; Coup de Grace adds 20% to it). Paid for by Cold Blood, Lethality, Vigor and Improved Gouge.
			-- Escapes kept: Endurance, Improved Sprint, Elusiveness, Preparation. 8/12/31.
			{ name = "Farming", build = {
				{ 105760, 5 },   -- Opportunity (row 1)
				{ 105761, 3 },   -- Master of Deception
				{ 105745, 2 },   -- Dirty Deeds (row 2)
				{ 105757, 2 },   -- Dirty Tricks (Sap / Blind half price)
				{ 105756, 3 },   -- Camouflage (stealth speed, cooldown)
				{ 105743, 1 },   -- Premeditation (row 3)
				{ 105752, 3 },   -- Serrated Blades (opens Hemorrhage)
				{ 105755, 3 },   -- Initiative
				{ 105754, 1 },   -- Ghostly Strike (row 4)
				{ 105753, 2 },   -- Elusiveness (Vanish + Blind -90 s)
				{ 110867, 1 },   -- Quick Getaway (a second Sap; needs Dirty Tricks)
				{ 105748, 1 },   -- Hemorrhage (row 5)
				{ 105746, 1 },   -- Preparation
				{ 105747, 2 },   -- Heightened Senses
				{ 110866, 1 },   -- Death Mark (row 7, the 31st Subtlety point; needs Preparation)
				{ 105722, 5 },   -- Malice (Assassination row 1)
				{ 105721, 3 },   -- Ruthlessness (row 2)
				{ 105708, 3 },   -- Coup de Grace (Combat row 1: Eviscerate and Death Mark +20%)
				{ 105741, 2 },   -- Efficient Strikes
				{ 105732, 2 },   -- Improved Sprint (row 2)
				{ 105738, 3 },   -- Deflection
				{ 105736, 2 },   -- Endurance (row 3)
			} },
			-- The user, 2026-12-05 ("build my seq and bars for this build, i will be doing dungeons today"): daggers for
			-- dungeons and raids on the FIRST talent set (in place of Combat swords; the second stays Farming). 31/19/1
			-- Mutilate, the research of 12-03: the most common dagger PvE set among real level-60 Forever rogues
			-- (Blizzard's profile API: 18 of the 41 Mutilate rogues run 31/19/1, 5 of them talent for talent like this),
			-- the live tooltips (Puncturing Wounds, Opportunity, Lethality, Cold Blood all name Mutilate) and the best
			-- guide's raid set agree. One change from those 5: Efficient Strikes 2 (cheaper Sinister Strike / Hemorrhage,
			-- nothing for Mutilate) -> Lightning Reflexes 2 (+2% dodge). Precision 3 is the measured one: 0 special-attack
			-- misses in 7,406 tries with it, up to 4.7% without against level 61-62 bosses. Row by row (5 points a row).
			-- Key 1 runs the Mutilate rotation by itself once Mutilate is learned (d.dungeonWhen).
			{ name = "Mutilate daggers (dungeons + raids)", build = {
				{ 105722, 5 },   -- Malice: +5% crit (Assassination row 1)
				{ 105721, 3 },   -- Ruthlessness: finishers 60% to give a point back (row 2)
				{ 105739, 3 },   -- Improved Slice and Dice: +45% duration
				{ 105716, 2 },   -- Lethality: Mutilate / Eviscerate... crit damage +20% (row 3, needs Malice)
				{ 105720, 1 },   -- Vigor: +5 Energy
				{ 105718, 1 },   -- Blood Splatter: Garrote +9 s, Rupture +6 s
				{ 105715, 1 },   -- Cold Blood: next Mutilate or Eviscerate crits (row 4; key 1, on cooldown)
				{ 105714, 3 },   -- Vile Poisons: poisons +12%
				{ 105713, 2 },   -- Improved Poisons: +4% to apply
				{ 113633, 5 },   -- Relentless Strikes: 5-point finishers give 25 Energy back (row 5)
				{ 105712, 1 },   -- Venom: Shank makes poisons +30% for 6 s (opens Mutilate)
				{ 105710, 3 },   -- Seal Fate: a crit with Mutilate gives an extra point (row 6)
				{ 105709, 1 },   -- Mutilate (row 7, the 31st Assassination point)
				{ 105708, 3 },   -- Coup de Grace: Eviscerate +20% (Combat row 1)
				{ 113398, 2 },   -- Lightning Reflexes: +2% dodge
				{ 105719, 3 },   -- Puncturing Wounds: Mutilate crit +15% (row 2)
				{ 105737, 3 },   -- Precision: +3% hit
				{ 105736, 2 },   -- Endurance: Sprint / Evasion cooldown -60% (row 3)
				{ 105759, 2 },   -- Composure
				{ 108100, 1 },   -- Flawless Execution: Eviscerate -15 Energy (row 4)
				{ 105730, 3 },   -- Aggression: Eviscerate +15%
				{ 105760, 1 },   -- Opportunity: Mutilate / Garrote +4% (Subtlety row 1)
			} },
			-- 2026-12-10: Subtlety for raids, the single most common build of the Subtlety rogues in the top players' raid
			-- fights (Hyjal Summit + Barrow Deeps): 12/8/31 is the split of 179 of their 194 players (92%), and this exact set
			-- is the most common one (32 players; the next, 28, takes Improved Expose Armor 2 + Lethality 1 in place of
			-- Improved Slice and Dice 3). Key 1 runs the Subtlety raid rotation with it (Hemorrhage known, see SUB_RAID_ORDER).
			-- Subtlety row by row first (Hemorrhage at 22 points, Boot Knife, Death Mark), then Assassination, then Combat.
			{ name = "Subtlety (raids)", build = {
				{ 105760, 5 },   -- Opportunity: Garrote / Backstab / Ambush +20% (Subtlety row 1)
				{ 105761, 2 },   -- Master of Deception
				{ 105745, 2 },   -- Dirty Deeds: Garrote from the front, -20 Energy (row 2)
				{ 105757, 2 },   -- Dirty Tricks
				{ 105756, 1 },   -- Camouflage
				{ 105743, 1 },   -- Premeditation (row 3; key 1, on cooldown)
				{ 105752, 3 },   -- Serrated Blades: ignore 9% armor, Rupture +30% (opens Hemorrhage)
				{ 105755, 3 },   -- Initiative: Garrote gives a second point
				{ 105754, 1 },   -- Ghostly Strike (row 4; Garrote without Stealth for 7 s)
				{ 105753, 2 },   -- Elusiveness
				{ 110867, 1 },   -- Quick Getaway (needs Dirty Tricks)
				{ 105748, 1 },   -- Hemorrhage (row 5)
				{ 105746, 1 },   -- Preparation
				{ 105750, 5 },   -- Boot Knife: Shank gives 2 points (row 6)
				{ 110866, 1 },   -- Death Mark (row 7, the 31st point; needs Preparation)
				{ 105722, 5 },   -- Malice: +5% crit (Assassination row 1)
				{ 105721, 3 },   -- Ruthlessness: finishers 60% to give a point back (row 2)
				{ 105739, 3 },   -- Improved Slice and Dice: +45% duration
				{ 105718, 1 },   -- Blood Splatter: Rupture +6 s, Garrote +9 s (row 3)
				{ 105708, 3 },   -- Coup de Grace: Eviscerate and Death Mark +20% (Combat row 1)
				{ 105741, 2 },   -- Efficient Strikes: Hemorrhage -5 Energy
				{ 105737, 3 },   -- Precision: +3% hit (row 2)
			} },
			-- 2026-12-10: Combat for raids, the most common build of the Combat rogues in the top players' raid fights (43 of
			-- 125; 16/35/0 is 53% of them, 21/30/0 the rest). Their play matches the sword rotation above (per minute:
			-- Sinister Strike 18.8, Shank 6.0, Eviscerate 2.7 at 4-5 points, Slice and Dice 2.6 at 1-2 points, Blade Flurry
			-- and Adrenaline Rush on cooldown: those two stay on your keys). Combat row by row first.
			{ name = "Combat (raids)", build = {
				{ 105708, 3 },   -- Coup de Grace (Combat row 1)
				{ 105741, 2 },   -- Efficient Strikes: Sinister Strike -5 Energy
				{ 105737, 3 },   -- Precision (row 2)
				{ 105738, 1 },   -- Deflection
				{ 105732, 2 },   -- Improved Sprint
				{ 105736, 2 },   -- Endurance (row 3)
				{ 105759, 2 },   -- Composure
				{ 105730, 3 },   -- Aggression (row 4)
				{ 105726, 2 },   -- Weapon Expertise (needs Precision)
				{ 108100, 1 },   -- Flawless Execution
				{ 105727, 5 },   -- Hack and Slash (row 5)
				{ 105728, 1 },   -- Blade Flurry
				{ 113635, 2 },   -- Dual Wield Specialization
				{ 105740, 5 },   -- Flash of Steel: Shank +15 Energy, 2 s shorter cooldown (row 6)
				{ 105724, 1 },   -- Adrenaline Rush (row 7; needs Blade Flurry)
				{ 105722, 5 },   -- Malice (Assassination row 1)
				{ 105721, 3 },   -- Ruthlessness (row 2)
				{ 105739, 3 },   -- Improved Slice and Dice
				{ 105716, 2 },   -- Lethality (row 3, needs Malice)
				{ 105720, 2 },   -- Vigor
				{ 105715, 1 },   -- Cold Blood (row 4)
			} },
			-- 2026-12-13: Combat for dungeons and PvP, 21/30/0 (the user: "i thought combat is going to be for dungeons/pvp").
			-- MEASURED: level-60 dungeons vs the dungeon average (talents at log time), 21/30/0 115.0% vs 16/35/0 112.9%; the
			-- 195 level-60 rogues highest on the voidscout.io Forever PvP board carry the two equally (38 / 38) and no
			-- PvP-only Combat build. This exact set is the 2nd most common Combat build in the top raid fights (67 of 238
			-- players). Against "Combat (raids)": Vile Poisons 4 + Venom in place of Hack and Slash 4 + Adrenaline Rush.
			-- Combat row by row first, then Assassination.
			{ name = "Combat (dungeons + PvP)", build = {
				{ 105708, 3 },   -- Coup de Grace (Combat row 1)
				{ 105741, 2 },   -- Efficient Strikes: Sinister Strike -5 Energy
				{ 105737, 3 },   -- Precision (row 2)
				{ 105738, 1 },   -- Deflection
				{ 105732, 2 },   -- Improved Sprint
				{ 105736, 2 },   -- Endurance (row 3)
				{ 105759, 2 },   -- Composure
				{ 105730, 3 },   -- Aggression (row 4)
				{ 105726, 2 },   -- Weapon Expertise (needs Precision)
				{ 108100, 1 },   -- Flawless Execution
				{ 105727, 1 },   -- Hack and Slash (row 5): dagger +1% crit
				{ 105728, 1 },   -- Blade Flurry
				{ 113635, 2 },   -- Dual Wield Specialization
				{ 105740, 5 },   -- Flash of Steel: Shank +15 Energy, 2 s shorter cooldown (row 6)
				{ 105722, 5 },   -- Malice (Assassination row 1)
				{ 105721, 3 },   -- Ruthlessness (row 2)
				{ 105739, 3 },   -- Improved Slice and Dice
				{ 105716, 2 },   -- Lethality (row 3, needs Malice)
				{ 105720, 2 },   -- Vigor
				{ 105714, 4 },   -- Vile Poisons: poisons +16% (row 4)
				{ 105715, 1 },   -- Cold Blood
				{ 105712, 1 },   -- Venom (row 5)
			} },
		},
	},
	-- WoW Forever Hunter (2026-11-17, the user: "he should have a forever hunter rotation, basic
	-- one"; his son's level-10 Hunter had key 1 doing nothing). A basic leveling shooter, built
	-- from Forever's own spell tables (wago DB2 build 1.60.1.70959: SpellLevels, SpellCooldowns,
	-- SpellPower): Auto Shot 1, Raptor Strike 1 (next melee swing, off the GCD, 6 s), Serpent
	-- Sting 4, Hunter's Mark 6, Arcane Shot 6 (6 s cooldown), Mongoose Bite 16 (after you
	-- dodge), Multi-Shot 18 (6 s). Spells you don't know yet are trimmed, so it grows as you level.
	-- Every press: send the pet, keep Auto Shot going ("!" = never toggles it off). Then:
	--   * Mongoose Bite / Raptor Strike first: in melee they land, at range they fail and the
	--     press carries on (a failed line doesn't stop the macro);
	--   * Hunter's Mark, then Serpent Sting, once per target (a "Spell, null" castsequence:
	--     the next target starts it over);
	--   * Arcane Shot (Multi-Shot first in AoE) whenever it's off cooldown.
	-- No /startattack: starting a melee swing at range would stop Auto Shot. Raptor Strike
	-- starts the melee swing itself. Concussive Shot, Wing Clip, aspects, traps and pet
	-- care stay on the player's keys (VoidBars puts them there).
	["FOREVER_HUNTER"] = {
		rev = 1,
		mods = {},
		macroHead = "/petattack [@target,harm,nodead]\n/cast [@target,harm,nodead] !Auto Shot\n",
		headSpells = { "Auto Shot" },   -- cast by the head line: off the player's bars too
		st = {
			{ "Mongoose Bite", "Raptor Strike", "/castsequence reset=target Hunter's Mark, null", "Arcane Shot" },
			{ "Mongoose Bite", "Raptor Strike", "/castsequence reset=target Serpent Sting, null", "Arcane Shot" },
			{ "Mongoose Bite", "Raptor Strike", "Arcane Shot" },
		},
		aoe = {
			{ "Mongoose Bite", "Raptor Strike", "/castsequence reset=target Hunter's Mark, null", "Multi-Shot", "Arcane Shot" },
			{ "Mongoose Bite", "Raptor Strike", "/castsequence reset=target Serpent Sting, null", "Multi-Shot", "Arcane Shot" },
			{ "Mongoose Bite", "Raptor Strike", "Multi-Shot", "Arcane Shot" },
		},
	},
	-- WoW Forever Mage, Frost (2026-12-15; builds and sources at MAGE_FROST_BUILD). One rotation from level 1: spells
	-- not learned yet are trimmed, and the line after a known on-GCD spell only runs while that spell isn't learned (on
	-- WoW Forever a failed on-GCD cast ends the press), so Fireball stands in for Frostbolt (level 4), Fire Blast (6) and
	-- Ice Barrier (talent, ~42). channelGuard: every line is [nochanneling], so mashing key 1 never cuts a Blizzard,
	-- Arcane Missiles or Evocation short (and the step index holds while you channel).
	-- MEASURED in our logs (open world, under level 40, per active minute; 135 mages): single mobs Frostbolt 10.0, Fire
	-- Blast 1.7, Frost Nova 1.2 (kiting, your key), Cone of Cold 0.8, wand 2.9 (low mana, your key); packs (20 mages):
	-- Arcane Explosion is the #1 AoE (60% of them, ~3.4/min), Frost Nova 75% of them, Cone of Cold 60%; level 50-59
	-- packs add Blizzard ~1.9-2.8 and Ice Barrier on cooldown (1.2/min, every ~24 s).
	-- AoE = stand in the pack: Arcane Explosion, Cone of Cold (on its own press). Blizzard is the Farming activity's key 1
	-- (at your mouse cursor), and your own key in Dungeon.
	-- Not on key 1: Frost Nova (the user, 12-15: "it should be manual": when to freeze them is your call), Blink, Counterspell, Polymorph, Evocation, Cold Snap, Ice Block, Mana Shield, Ice Lance (only worth
	-- it on a Frozen target: a macro can't see that), the wand, buffs, conjures.
	["FOREVER_MAGE"] = {
		label = "Mage: Frost (WoW Forever)",
		rev = 2,   -- 2 (12-15): Frost Nova off key 1 (manual)
		mods = {},
		channelGuard = true,
		cond = { ["Blizzard"] = "[@cursor]" },
		-- Fire Blast on one press in six (Sol 12-15: two in six came back before its 8 s cooldown, an empty press each; the
		-- logged levelers cast it ~1.7 a minute)
		st = {
			{ "Ice Barrier", "Frostbolt", "Fireball" },
			{ "Frostbolt", "Fireball" },
			{ "Frostbolt", "Fireball" },
			{ "Fire Blast", "Fireball" },
			{ "Frostbolt", "Fireball" },
			{ "Frostbolt", "Fireball" },
		},
		aoe = {
			{ "Ice Barrier", "Arcane Explosion", "Frostbolt", "Fireball" },
			{ "Arcane Explosion", "Frostbolt", "Fireball" },
			{ "Arcane Explosion", "Frostbolt", "Fireball" },
			{ "Cone of Cold", "Arcane Explosion", "Frostbolt", "Fireball" },
			{ "Arcane Explosion", "Frostbolt", "Fireball" },
			{ "Arcane Explosion", "Frostbolt", "Fireball" },
		},
		-- Farming (the user's gold farming, from level 20): put your mouse on the pack and press 1. Blizzard lands at the
		-- cursor; Ice Barrier on cooldown (no pushback while they hit you, +Frost damage). Frost Nova, Cone of Cold, Blink and
		-- Arcane Explosion stay on your keys: where the mobs are decides those, and a macro can't see that.
		farm = {
			{ "Ice Barrier", "Blizzard" },
			{ "Blizzard" },
			{ "Blizzard" },
		},
		farmNeeds = "Blizzard",
		farmNeedsWhy = "learned at level 20",
		builds = { MAGE_FROST_BUILD, MAGE_ARCANE_BUILD },
	},
	-- WoW Forever Mage, Arcane (the group build at 60, MAGE_ARCANE_BUILD). Picks itself once Arcane Wrath is known (that
	-- talent set). MEASURED (the top players' logged raid fights, 431 Arcane mages, per minute): Arcane Missiles 11.3
	-- (Missile Barrage procs make them fast and free), Arcane Blast 4.6 (stacks spell damage from Intellect for 18 s, mana
	-- cost doubles per stack), Fire Blast 2.5, Arcane Wrath 2.1 (6 s cooldown, 3.5 s cast), Pyroblast 0.8 (on Heating
	-- Up procs: your key); dungeon packs: Arcane Explosion 3.0. So an order of Arcane Blast then two Arcane Missiles,
	-- with Arcane Wrath and Fire Blast each on their own press.
	["FOREVER_MAGE:Arcane"] = {
		label = "Mage: Arcane (WoW Forever)",
		rev = 1,
		mods = {},
		channelGuard = true,
		autoKnown = { "Arcane Wrath" },
		st = {
			{ "/castsequence [nochanneling] reset=target/combat Arcane Blast, Arcane Missiles, Arcane Missiles" },
			{ "Arcane Wrath", "Arcane Missiles" },
			{ "/castsequence [nochanneling] reset=target/combat Arcane Blast, Arcane Missiles, Arcane Missiles" },
			{ "Fire Blast", "Arcane Missiles" },
		},
		aoe = {
			{ "Arcane Explosion" },
			{ "Arcane Explosion" },
			{ "Arcane Wrath", "Arcane Explosion" },
			{ "Arcane Explosion" },
			{ "Arcane Explosion" },
			{ "Fire Blast", "Arcane Explosion" },
		},
		builds = { MAGE_ARCANE_BUILD, MAGE_FROST_BUILD },
	},
	-- WoW Forever Shaman, Enhancement (2026-12-17; builds and sources at SHAMAN_ENH_BUILD). One rotation from level 1:
	-- spells not learned yet are trimmed, and the line after a known on-GCD spell only runs while that spell isn't
	-- learned (a failed on-GCD cast ends the press), so Earth Shock stands in for Stormstrike (talent, level ~25) and
	-- Lightning Bolt for Earth Shock (level 4).
	-- MEASURED in our logs (per active minute). Level-60 dungeons (validation data, 6,653 player-fights): Stormstrike
	-- first (pressed before Flame Shock 91%, before Earth Shock 69% when both were ready), Earth Shock the main Shock,
	-- Flame Shock ~1 per target, Fire Nova on packs. Our levelers: under 40, single mobs Earth Shock 5.2, Flame Shock 2.8,
	-- Stormstrike 7.6 (median of those who have it), Searing Totem 1.0; packs Earth Shock 3.5, Fire Nova 2.7, Flame Shock
	-- 2.6, Searing Totem 1.8; 40-59 Stormstrike 5.4-6.6, Earth Shock 4-5.
	-- DB2 facts that shape it: the Shocks share ONE 6 s cooldown (SpellCategories 19), so one Shock per press and Flame
	-- Shock once per target ("Flame Shock, null", reset on a new target); Stormstrike 8 s; Fire Nova (level 12, 10 s)
	-- needs an active Fire totem, so Searing Totem (level 10) goes down on the first press of every fight and every new
	-- target ("reset=target/combat": Astra 12-17, a totem dropped once a fight expired (30 s at rank 1) and Fire Nova then
	-- failed, ending its presses; the logged levelers recast it ~1.0 a minute on single mobs, 1.8 on packs;
	-- totems have a 1 s GCD); Rage of the Farseer is off the GCD (leads).
	-- Not on key 1: Lightning Bolt on Maelstrom Weapon procs (a macro can't see the proc: your key), Magma Totem, heals,
	-- Frost Shock, Purge, the other totems (Windfury, Strength of Earth, Totemic Call), Lightning / Water Shield (10-minute
	-- buffs), weapon imbues, Ghost Wolf.
	["FOREVER_SHAMAN"] = {
		label = "Shaman: Enhancement (WoW Forever)",
		rev = 1,
		mods = {},
		st = {
			{ "Rage of the Farseer", "/castsequence reset=target/combat Searing Totem, null", "Stormstrike", "Earth Shock", "Lightning Bolt" },
			{ "/castsequence reset=target Flame Shock, null", "Earth Shock", "Lightning Bolt" },
			{ "Stormstrike", "Earth Shock", "Lightning Bolt" },
			{ "Earth Shock", "Lightning Bolt" },
		},
		aoe = {
			{ "Rage of the Farseer", "/castsequence reset=target/combat Searing Totem, null", "Fire Nova", "Earth Shock", "Lightning Bolt" },
			{ "Stormstrike", "Earth Shock", "Lightning Bolt" },
			{ "/castsequence reset=target Flame Shock, null", "Earth Shock", "Lightning Bolt" },
			{ "Fire Nova", "Earth Shock", "Lightning Bolt" },
			{ "Stormstrike", "Earth Shock", "Lightning Bolt" },
			{ "Earth Shock", "Lightning Bolt" },
		},
		builds = { SHAMAN_ENH_BUILD, SHAMAN_RESTO_BUILD },
	},
	-- WoW Forever Druid, Feral (2026-12-17; builds and sources at DRUID_FERAL_BUILD). One key 1 for every form and level:
	--  * caster form (no form; levels 1-9, or after you drop out to heal): Moonfire once per target, then Wrath. Both are
	--    [nostance], so in a form they're skipped without a failed cast;
	--  * Cat Form (level 20): Faerie Fire once per target (Forever lets you cast it in Cat Form: 90-96% of the logged
	--    levelers' Faerie Fires were in Cat), then one order: Rake, three Claws, Rip, three Claws, Ferocious Bite. A macro
	--    can't see combo points, and a /castsequence moves on only when its spell casts, so a press short on Energy just
	--    tries the same spell again; a new target or fight starts it over. Rake and Ferocious Bite come at 24 (trimmed
	--    before); Shifting Power (talent: mana into 40 Energy, 8 s, 1 s GCD) has its own press. In Prowl, Pounce (36)
	--    opens; before that the order's Rake opens;
	--  * Bear Form (level 10; formLoop, rule [form:1]: Bear is the first form you learn): Maul (off the GCD, the next swing)
	--    leads, Swipe (16) is the main strike, Demoralizing Roar once a fight; Primal Bite / Lacerate (Guardian talents)
	--    join when you have them.
	-- MEASURED (our logs, per active minute). Cat, levels 40-49, single mobs (80 druids): Claw 10.0, Rake 4.7, Faerie Fire
	-- 2.9, Ferocious Bite 2.0, Rip 1.7, Shifting Power 0.9; packs: the same plus more Rip and Shifting Power (1.9). Under 40:
	-- Claw 9.2, Rake 4.0, Ferocious Bite 2.0, Faerie Fire 2.0, Rip 1.2. Bear tanks, 50-59 dungeons: Swipe 10.9, Maul 6.3,
	-- Primal Bite 4.1, Lacerate 1.8, Demoralizing Roar 1.3. Validation data, level-60 Ferals: Claw > Rake > Shred > Faerie
	-- Fire ~ Shifting Power > Rip ~ Ferocious Bite.
	-- Not on key 1: Shred and Ravage (need you behind: a failed cast ends the press; your keys), Tiger's Fury, Dash, Prowl
	-- and the forms, Barkskin, Frenzied Regeneration, Bash, Growl, Feral Charge, heals, Mark of the Wild / Thorns.
	["FOREVER_DRUID"] = {
		label = "Druid: Feral (WoW Forever)",
		rev = 1,
		mods = {},
		-- /startattack only out of Prowl: a swing would break it before the opener
		macroHead = "/startattack [nostealth]\n",
		cond = { ["Wrath"] = "[nostance]", ["Pounce"] = "[stealth]", ["Shifting Power"] = "[stance]" },
		-- Faerie Fire is [stance,nostealth]: in a form, never as the Prowl opener. Moonfire sits on press 2 (press 1 would
		-- pass the 255-character macro limit with it).
		-- Codex Sol 12-17: (1) entering Prowl puts key 1 back on press 1 (stealthReset; [stealth] is true in Prowl), so
		-- Pounce always gets to open; (2) press 4 is a plain Claw outside the order: if a dodged / parried Claw moved the
		-- order on without a combo point, Rip / Ferocious Bite would fail at 0 points every time on that target (neither
		-- reset fires mid-fight); the plain Claw gives the point and the order goes on (the rogue's Sinister Strike press).
		stealthReset = true,
		st = {
			{ "Pounce", "Wrath", "/castsequence [stance,nostealth] reset=target Faerie Fire, null", DRUID_CAT_ORDER },
			{ "/castsequence [nostance] reset=target Moonfire, null", "Wrath", DRUID_CAT_ORDER },
			{ "Shifting Power", "Wrath", DRUID_CAT_ORDER },
			{ "Wrath", "Claw" },
		},
		aoe = {
			{ "Pounce", "Wrath", "/castsequence [stance,nostealth] reset=target Faerie Fire, null", DRUID_CAT_ORDER },
			{ "/castsequence [nostance] reset=target Moonfire, null", "Wrath", DRUID_CAT_ORDER },
			{ "Shifting Power", "Wrath", DRUID_CAT_ORDER },
			{ "Wrath", "Claw" },
		},
		formLoop = {
			rule = "[form:1] form",
			seq = {
				{ "Maul", "/castsequence reset=combat Demoralizing Roar, null", "Primal Bite", "Swipe" },
				{ "Swipe" },
				{ "Maul", "Lacerate", "Swipe" },
				{ "Swipe" },
			},
		},
		builds = { DRUID_FERAL_BUILD, DRUID_RESTO_BUILD },
	},
	-- Unholy DK. Built to match how the top Unholy DKs actually play it -- their cast
	-- profile is the spec
	-- in three numbers: Scourge Strike is the SPINE (135-207x), Death Coil/Necrotic
	-- Coil is the RP dump (~85x), Outbreak is cast ONCE (disease self-maintains).
	-- The OLD default buried Scourge Strike under 5 lone-CD steps that bounce, and led
	-- AoE step 9 with Outbreak (no CD -> fired every cycle = 32x disease re-apply).
	-- A live test showed exactly that: SS 30 (should be ~150), Death Coil 0, Outbreak
	-- 32. This fixes all three: ST filler is Scourge-first (-> Death Coil when rune-
	-- starved) with two Death-Coil-first steps to dump RP; AoE is Epidemic RP-dump +
	-- Scourge cleave. Outbreak is now ONLY the deepest fallback (fires when rune AND RP
	-- are both starved) so disease still recovers if it drops, without the spam. Lone
	-- CD steps (Soul Reaper x1 / Dark Transformation / Putrefy) bounce when down. Big
	-- CDs stay by-hand: Army [alt], Death Pact [ctrl]. NOTE: toggle to Single Target
	-- mode on bosses -- AoE mode on a single-target fight is why Death Coil was zero.
	["Unholy"] = {
		-- ctrl was Death Pact until 2026-10-17: the 12.1.5 Rider build drops it, so the
		-- held-Ctrl press now pops Icebound Fortitude (the big defensive) instead.
		mods = { alt = "Army of the Dead", ctrl = "Icebound Fortitude" },
		hero = "Rider of the Apocalypse",  -- what the rotation is built for (rotation check warns otherwise)
		rev = 1,   -- rev 1 (2026-10-28): step 1 re-summons a missing ghoul
		-- Priority mode (mash-friendly) fixed order, aligned to the Midnight rework:
		-- short-CD / no-cost abilities first so they fire on cooldown -- Dark Transformation
		-- (which RESETS Soul Reaper), then Soul Reaper, then Putrefy (feeds Soul Reaper).
		-- Then Festering Strike ABOVE Scourge Strike so Lesser Ghoul stacks actually get
		-- built (Festering is the engine now; that's the 0-Festering bug), Scourge Strike to
		-- spend stacks into ghouls, Death Coil to dump RP, Outbreak as disease insurance.
		-- A fixed order can't sense stack count, so it can't perfectly balance build-vs-spend
		-- -- for that, Sequence mode (which interleaves Festering/Scourge) may edge out
		-- Priority mode on Unholy specifically.
		priST  = { "Dark Transformation", "Soul Reaper", "Putrefy", "Festering Strike", "Scourge Strike", "Death Coil", "Outbreak" },
		priAOE = { "Dark Transformation", "Death and Decay", "Soul Reaper", "Putrefy", "Epidemic", "Festering Strike", "Scourge Strike", "Outbreak" },
		-- PASS 3 (2026-07-05, from a live log + SavedVariables read): the old default had
		-- LONE cooldown steps ({Soul Reaper}, {Dark Transformation}, {Putrefy}). Because
		-- the engine is a blind step-cycler, whenever one of those steps came up while the
		-- ability was on cooldown / rune-starved, the press cast NOTHING -- so Soul Reaper
		-- and Festering Strike showed literally 0 casts on a real kill. Fix: NO lone steps.
		-- Every step has a damage fallback so a press is never wasted; Soul Reaper leads
		-- (fires the instant it's up), Festering Strike gets two rune windows.
		-- v37 12.1 REBUILD (live dummy ST read 2026-08-12): Soul Reaper now consumes 3
		-- Lesser Ghoul stacks, but it fired only 1.3/min because Scourge Strike (13.6/min)
		-- ate stacks faster than Festering (2.6/min) built them. 12.1 REVERSES PASS 3.5's
		-- anti-over-build logic: with Soul Reaper as a SECOND stack sink, build MORE.
		-- Festering now leads 4 steps; Soul Reaper gets 2 windows, each followed by a
		-- Festering refeed. Putrefy (top dmg, 18%) kept high. Every step ends in a damage
		-- fallback so no press is wasted. A/B target to beat: ~27.6k total dummy DPS.
		st = {
			-- v50/v51 TRIED + REVERTED (2026-10-22/23): Runic Power sat >=90 for 82% of a
			-- single-dummy run, so v50/v51 gave Death Coil lead steps to spend it. RP cap was
			-- fixed, but DPS FELL: v50 (DC in front of Festering) 32.0k, v51 (DC on its own
			-- extra steps) 36.0k vs v47's 40.8k. Extra coils gained ~150k, but Putrefy (same 5
			-- casts) hit a third weaker and disease damage fell ~30% -- both scale with Lesser
			-- Ghouls, and pushing Festering later in the cycle cost more than capped RP does.
			-- Lesson: capped RP is cheap here; don't trade Festering/ghoul timing for it.
			{ UH_GHOUL, "Soul Reaper", "Festering Strike", "Scourge Strike", "Death Coil" },
			{ "Festering Strike", "Scourge Strike", "Death Coil" },
			{ "Putrefy", "Scourge Strike", "Death Coil" },
			{ "Dark Transformation", "Scourge Strike", "Death Coil" },
			{ "Soul Reaper", "Festering Strike", "Scourge Strike", "Death Coil" },
			{ "Festering Strike", "Scourge Strike", "Death Coil" },
			-- v47 (2026-10-22, live 95s single-dummy log): same two leaks as AoE had --
			-- Putrefy (top dmg, 18.9%) had ONE slot and sat ready for a 33s gap, so it now
			-- also leads steps 7 and 9 (it has a CD, so it can't spam); and Outbreak re-cast
			-- 5x where 1 kept the plague up, so it's a seed-once castsequence like AoE's.
			{ "Putrefy", "Scourge Strike", "Death Coil" },
			{ "Death Coil", "Scourge Strike" },
			{ "Putrefy", "Scourge Strike", "Death Coil" },
			-- Raise Dead REMOVED from the loop (v38): the Unholy ghoul is permanent, so
			-- re-casting it spammed "must dismiss your current pet first" errors + wasted
			-- the press. Summon it once manually; the loop just refreshes disease here.
			{ "/castsequence reset=target/combat Outbreak, null", "Scourge Strike", "Death Coil" },
		},
		-- PASS 4 (2026-07-16, from the player's OWN M+ log): AoE ramped terribly on
		-- fresh packs (74k) and only hit 241k on long pulls -- because Outbreak
		-- (the ONLY source of Virulent Plague, which Epidemic's whole damage scales
		-- off) was buried at step 10, so Epidemic hit undiseased mobs for ~10 GCDs
		-- every pull. Outbreak now SEEDS at step 2, so diseases are up by GCD ~2 and
		-- Epidemic/DnD ramp instantly; it re-fires once per loop (~periodic, NOT the
		-- old spam). USE SEQUENCE MODE FOR AOE -- Priority mode structurally can't do
		-- this (a no-CD Outbreak high in the priority list spams; low = the ramp bug).
		aoe = {
			{ UH_GHOUL, "Death and Decay", "Scourge Strike", "Epidemic" }, -- drop the zone
			-- v44 (2026-10-22, live 98s/3-target log): Outbreak has no CD, so leading this
			-- step with it re-cast it every loop -- 8.6/min (~1 in 7 GCDs) re-applying a
			-- plague that was already up. The castsequence seeds it on the first press of a
			-- pull, then sits on "null" (never castable) so the step falls through to
			-- Scourge/Epidemic.
			-- A/B (v45): 41.3k (old, WITH oil+potion) -> 43.9k (new, clean); Scourge 6.1 ->
			-- 15.3/min, disease share unchanged (~20%) on ONE Outbreak per pull. A timed reset
			-- (=15) never fires because every press restarts the timer, so reset=target re-seeds
			-- when you move to a new mob (chain pulls) and reset=combat on the next pull.
			{ "/castsequence reset=target/combat Outbreak, null", "Scourge Strike", "Epidemic" }, -- SEED Virulent Plague once per target/pull
			{ "Festering Strike", "Scourge Strike", "Epidemic" },
			-- v46: Putrefy (top single hitter) had ONE slot in 10, so it sat ready for up to
			-- 42s waiting for its step (3 casts vs 5 in an identical run, 12.8% vs 15.9% dmg).
			-- It now leads steps 4/6/9; it has a cooldown, so it can't spam -- when it's down
			-- these steps fall through to Epidemic/Scourge exactly as before.
			{ "Putrefy", "Epidemic", "Scourge Strike" },
			{ "Dark Transformation", "Scourge Strike", "Epidemic" },
			{ "Putrefy", "Epidemic", "Scourge Strike" },
			{ "Soul Reaper", "Scourge Strike", "Epidemic" },
			-- v50 gave Epidemic extra lead steps to spend capped RP (69% of the AoE run);
			-- reverted untested in v52 after the same idea cost 12% single-target (see st).
			{ "Scourge Strike", "Epidemic" },
			{ "Putrefy", "Scourge Strike", "Epidemic" },
			{ "Epidemic", "Scourge Strike" },
		},
	},
	-- Unholy, San'layn hero tree (rev 1, 2026-10-28). Picked over the plain "Unholy" (Rider)
	-- entry whenever San'layn is the active hero tree. Built from the top San'layn DKs' casts
	-- (San'layn players only: Mythic Sszorak, Altar of Fangs + Murder Row keys). Per minute:
	--   raid boss: strikes 23.6, coils 22.1, Festering 6.4, Putrefy 3.4, Soul Reaper 2.3,
	--              Dark Transformation + Blightfall 2.8, Outbreak 0.2, Army 0.8
	--   M+:        strikes ~20, Epidemic/Graveyard ~9.6, coils ~9, Festering 5.9, Putrefy 3.8,
	--              Soul Reaper 1.9, DT + Blightfall 2.3, Death and Decay 1.4, Outbreak 0.9
	-- No top player ran Rider in either (0 of 24); San'layn also sims +4.5% ST / +12% at 5
	-- targets on our test gear. Goal: match top players; the player adjusts on their own keys.
	-- Mash-safe (one on-GCD try per press): the ratio lives in a castsequence (moves on only
	-- when a cast lands). Cooldowns own steps, 2x per cycle (a step whose spell isn't ready
	-- costs one press); Dark Transformation's second step casts Blightfall. A lone strike
	-- step un-sticks the core when it waits on a coil with no Runic Power; a lone spend
	-- spends when it waits on runes. Outbreak steps fall through to a spend once it's out.
	-- Army of the Dead and trinkets stay on the player's own keys: no modifiers.
	["Unholy:San'layn"] = {
		mods = {},
		hero = "San'layn",
		-- rev 4 (AoE): the 3-dummy run cast Festering + Scythe 1.9/min vs the top's ~6 (the core
		-- stalls on Epidemic waiting for RP, so its one Festering rarely comes up). Own steps
		-- fix it: 3 dummies, pets included, 95.8K (rev 2) -> 118.6K (rev 3, 2 steps, 13/min)
		-- -> 117.2K (rev 4, 1 step, 10.6/min). Same damage, and rev 4's cast mix sits closest
		-- to the top players' (Vampiric 12.8, Epidemic 5.8, Graveyard 4.8, Putrefy 3.8/min).
		-- Death and Decay sits on the second Outbreak step, which only falls through to it once
		-- Outbreak is out (1.7/min vs the top's ~1.3; its own step cast it 2.4).
		-- rev 2: step 1 re-summons a missing ghoul.
		-- rev 5 (ST, 2026-11-02 dummy): ST cast Festering + Scythe 4.1/min vs the top 3 Mythic
		-- San'layn on Nek'zali's 7.6 (3.8 + 3.8), with Vampiric 9.3 vs 15.6 and Necrotic 4.1 vs
		-- 7.7; AoE mode out-damaged ST on one dummy (its own Festering step casts 6.6/min).
		-- Top players cast NO Death and Decay / Graveyard on single target. Fix as AoE rev 4:
		-- a Festering step of its own in place of a plain Scourge Strike step.
		rev = 5,
		st = {
			{ UH_GHOUL, UHS_CORE },
			{ "Putrefy", "Scourge Strike" },
			{ UHS_CORE },
			{ UHS_OUTBREAK, "Death Coil" },
			{ UHS_CORE },
			{ "Dark Transformation", "Scourge Strike" },
			{ UHS_CORE },
			{ "Soul Reaper", "Scourge Strike" },
			{ UHS_CORE },
			{ "Putrefy", "Scourge Strike" },
			{ UHS_CORE },
			{ UHS_OUTBREAK, "Death Coil" },
			{ UHS_CORE },
			{ "Festering Strike" },
			{ UHS_CORE },
			{ "Dark Transformation", "Scourge Strike" },
			{ "Soul Reaper", "Scourge Strike" },
		},
		aoe = {
			{ UH_GHOUL, UHS_AOE },
			{ UHS_OUTBREAK, "Scourge Strike" },
			{ UHS_AOE },
			{ "Putrefy", "Scourge Strike" },
			{ UHS_AOE },
			{ "Scourge Strike" },
			{ UHS_AOE },
			{ "Dark Transformation", "Scourge Strike" },
			{ UHS_AOE },
			{ UHS_OUTBREAK, "Death and Decay" },
			{ UHS_AOE },
			{ "Soul Reaper", "Scourge Strike" },
			{ UHS_AOE },
			{ "Putrefy", "Scourge Strike" },
			{ "Epidemic" },
			{ "Dark Transformation", "Scourge Strike" },
			{ "Festering Strike" },
		},
	},
	-- Shadow Priest (Voidweaver, LEVELING build). Tuned 2026-07-09 from the player's OWN
	-- follower-dungeon combat log: Voidweaver confirmed (Void Torrent -> Void
	-- Blast in the log). The log exposed the big leak -- Voidform / Power Infusion were at
	-- ZERO casts (weren't pressing the CD keys), which is most of the missing damage AND
	-- why AoE felt weak (Voidform -> Void Volley IS the cleave). So those CDs are now
	-- WOVEN INTO the button to auto-fire on cooldown. Shadowfiend is NOT a step -- as
	-- Voidweaver it auto-summons as Voidwraith off Voidform/the rift (log: 26 Voidwraith
	-- summons, 0 manual Shadowfiend casts), so a manual cast would be dead. Spine = Mind Blast
	-- (-> Void Blast under Entropic Rift) + Shadow Word: Madness + Mind Flay; Void Torrent
	-- keeps the Rift up; Tentacle Slam spreads Vampiric Touch (the AoE engine, cleaved via
	-- Psychic Link); Vampiric Touch is the ONLY hardcast DoT -- Misery applies SW:Pain
	-- with it for free and Tentacle Slam refreshes both (97% uptime verified live on a
	-- +2), so manual SW:Pain is CUT as redundant. SW:Death is OFF the loop (self-damage +
	-- off-window when blind-cast) -> bind it to your own key for execute windows. Halo removed
	-- (it's an ARCHON ability -- re-add if this char goes Archon for raiding at 90). EVERY
	-- step ends in Mind Flay (always-castable) so no press is wasted + it backstops any
	-- proc-name. Dispersion is the only held modifier [shift]; Silence/Fade stay own keys.
	["Shadow"] = {
		mods = {},  -- no held modifiers: player wants a clean 1 + 2-6 + shift1-6 bar; CDs are woven into the button, Dispersion goes on a normal key
		channelGuard = true,  -- [nochanneling] so a spam-press can't clip Mind Flay / Void Torrent (hardcasts still need cadence)
		hero = "Voidweaver",  -- what the rotation is built for (rotation check warns otherwise)
		-- rev 1 (2026-10-28): Voidform leads 4 ST steps instead of 1. Paced at ~1.26 s a press,
		-- the lone Voidform step always followed the Mind Flay-lead step, so it landed mid-channel,
		-- the channel guard skipped it, and the cycle repeated: Voidform went unpressed for 3 minutes
		-- after coming off cooldown (0-2 casts in 5-minute dummy runs vs 3 possible). On cooldown it
		-- falls through to the rest of the step, so the extra copies cost nothing.
		rev = 1,
		priST  = { "Voidform", "Void Volley", "Power Infusion", "Mind Blast", "Void Torrent", "Tentacle Slam", "Vampiric Touch", "Shadow Word: Madness", "Mind Flay" },
		priAOE = { "Voidform", "Tentacle Slam", "Power Infusion", "Void Torrent", "Void Volley", "Mind Blast", "Vampiric Touch", "Shadow Word: Madness", "Mind Flay" },
		-- EXP4 2026-07-17: the step-cycler advances every PRESS, so with fast
		-- mashing Mind Flay (buried last in every step) never lands off-GCD (0/30
		-- on a dummy). Fix: INTERLEAVE dedicated Mind-Flay-lead steps (every ~3rd
		-- step) so a mash keeps hitting one and the filler actually fires in the
		-- gaps. Mind Flay has no CD, so on a Mind-Flay-lead step it casts whenever
		-- you're off-GCD. High-value steps (Tentacle Slam x2, Void Torrent, Void
		-- Volley, Mind Blast) still lead the other slots. (Also carries EXP2: TS
		-- to 2 steps + Void Volley.) A/B on a dummy vs the flat step list.
		-- EXP5 2026-07-18: EXP4's 4 Mind-Flay-lead steps over-corrected under paced
		-- tapping (Mind Flay hit target 8.6/min but starved Mind Blast 2.9 vs 5.6
		-- and SW:Madness 3.3 vs ~10). Pulled to 2 Mind-Flay leads; generators/
		-- spender lead the rest and Mind Flay is still the fallback everywhere, so
		-- it fills only the true gaps.
		-- v27 2026-07-18: SIM-DERIVED. Built a calibrated Go simulator (scratchpad/vsim)
		-- that reproduces BOTH real dummy runs from their profiles (v24 34.5k, v25 22.7k)
		-- using per-cast values pulled from a real Shadow log (direct + passive-engine
		-- share; Mind Blast/SW:Madness/Void Torrent/Voidform/Tentacle each drive ~46k of
		-- proc/rift damage, Mind Flay & SW:Pain drive ~0). Search over orderings @1240ms
		-- returned ~37.7k (+9%): the lever is MAXING SW:Madness (your 98k-value cast:
        -- 9.7/min vs v24's 6.7), Mind Blast on CD, Mind Flay as FILLER (35k >> SW:Pain's
		-- 5k), and DROP SW:Pain entirely (dead weight). So: Mind Blast leads fall to
		-- SW:Madness (double-dip the spender), SW:Madness leads with Mind Flay filler,
		-- real CDs (Void Torrent/Tentacle/Void Volley/Voidform/PI) kept though the sim
		-- under-values them (didn't model PI haste / VT Insanity). ⚠ Press at ~1240-1280ms
		-- NOT 1100 (GCD floor 1240 -- faster wastes half the presses in-GCD + scrambles
		-- the order). Test vs 34.5k. [[voidseq-shadow-press-rate-diagnosis]]
		-- v36 2026-07-19: made ST consistent with AoE -- close EVERY line with a
		-- Mind Flay fallback so no line can dead-press. The 5 { CD-cast, SW:Madness }
		-- lines (Mind Blast x4, Void Volley x1) previously whiffed when the lead was
		-- on CD AND Insanity was empty; now they fall through to Mind Flay. Safe
		-- because Mind Flay = Void Blast (INSTANT ~30k) during Entropic Rift and real
		-- damage outside it -- not a pure channel-block. Baseline to beat: v29 = 35.7k
		-- on the in-game meter. If this holds or beats it, keep; if it drops, revert to
		-- the v29 backup. [[voidseq-shadow-dps-verdict-2026-07-18]]
		-- v39 12.1: Void Volley is now 3 CHARGES per Voidform (5 w/ Improved Voidform),
		-- not a cooldown. Live dummy read: Voidform entered ~0.6/min and Void Volley
		-- fired only 1x -- charges left undumped. Spread Void Volley across 3 steps (2,6,9)
		-- so a Voidform window cycles through and dumps its charges; each falls through to
		-- Mind Blast/SW:Madness/Mind Flay when out of Voidform (no charges = unavailable).
		-- SW:Madness stays maxed (now also stacks haste + extends Voidform). Beat ~34.4k.
		st = {
			{ "Voidform", "Mind Flay" },
			{ "Void Volley", "Mind Blast", "Shadow Word: Madness", "Mind Flay" },
			{ "Shadow Word: Madness", "Mind Flay" },
			{ "Void Torrent", "Mind Flay" },
			{ "Voidform", "Mind Blast", "Shadow Word: Madness", "Mind Flay" },
			{ "Void Volley", "Shadow Word: Madness", "Mind Flay" },
			{ "Tentacle Slam", "Mind Flay" },
			{ "Voidform", "Shadow Word: Madness", "Mind Flay" },
			{ "Void Volley", "Mind Blast", "Shadow Word: Madness", "Mind Flay" },
			{ "Shadow Word: Madness", "Mind Flay" },
			{ "Power Infusion", "Mind Flay" },
			{ "Voidform", "Mind Blast", "Shadow Word: Madness", "Mind Flay" },
			{ "Shadow Word: Madness", "Mind Flay" },
			{ "Mind Flay", "Shadow Word: Madness" },
		},
		-- AoE REBUILT 2026-07-18 (user caught it: we tuned ST all session, never AoE --
		-- and you're in AoE mode ~90% of a dungeon). Old list LED with Mind Flay (a
		-- single-target CHANNEL = worst AoE button) 3x and under-used SW:Madness. Same
		-- lesson as ST: Mind Flay is a trap, max the spender. Voidweaver AoE = spread
		-- DoTs (Tentacle Slam) so every nuke cleaves via Psychic Link, then SW:Madness
		-- / Mind Blast / Void Torrent / Void Volley (all cleave). Mind Flay = fallback
		-- ONLY (never leads). Test in a KEY / multi-dummy -- a single dummy can't show AoE.
		-- v43 2026-10-16 (12.1.5 audit): AoE had ONE Void Volley step in 12, so a Voidform's
		-- 3 charges (Ancient Madness build) went mostly unspent -- the same leak v39 fixed in
		-- ST. Void Volley now leads steps 6/8/10; out of Voidform each falls through to
		-- SW:Madness/Mind Blast/Mind Flay. 12.1.5 had no Shadow changes; build = a
		-- Voidweaver AoE build without the S2 4pc.
		aoe = {
			{ "Voidform", "Tentacle Slam", "Mind Flay" },
			{ "Tentacle Slam", "Shadow Word: Madness", "Mind Flay" },
			{ "Void Torrent", "Shadow Word: Madness", "Mind Flay" },
			{ "Mind Blast", "Shadow Word: Madness", "Mind Flay" },
			-- v48 (2026-10-22, two live 4-dummy AoE logs): Mind Flay fired ZERO times and the
			-- player sat idle ~3-4s at a time (~25-30% of the fight). Cause: when SW:Madness
			-- fails for "Not enough insanity" the game counts that as the press's one cast
			-- attempt, so the Mind Flay line after it never runs (21x in one run). A cooldown
			-- failure falls through; a RESOURCE failure does not. So two steps now LEAD with
			-- Mind Flay (as ST already does) to fill the Insanity-starved gaps; SW:Madness
			-- still leads/backs 7 other steps.
			-- v49: a blocked press (channel guard) still ADVANCES the step, so the lone Power
			-- Infusion step kept landing mid-channel and PI never fired (0 attempts in 37s).
			-- PI / Voidform now also front the two Mind Flay steps -- a COOLDOWN failure falls
			-- through, so when they are down these steps still channel Mind Flay.
			{ "Power Infusion", "Mind Flay", "Shadow Word: Madness" },
			{ "Shadow Word: Madness", "Tentacle Slam", "Mind Flay" },
			{ "Void Volley", "Shadow Word: Madness", "Mind Flay" },
			{ "Tentacle Slam", "Mind Blast", "Mind Flay" },
			{ "Void Volley", "Shadow Word: Madness", "Mind Blast", "Mind Flay" },
			{ "Voidform", "Mind Flay", "Shadow Word: Madness" },
			{ "Power Infusion", "Shadow Word: Madness", "Mind Flay" },
			{ "Void Volley", "Mind Blast", "Shadow Word: Madness", "Mind Flay" },
			{ "Tentacle Slam", "Shadow Word: Madness", "Mind Flay" },
			{ "Shadow Word: Madness", "Mind Flay" },
		},
	},
	-- Feral, Druid of the Claw (rev 1, 2026-11-03). Replaces the generated entry, whose ST list
	-- came from top raid Ferals on another build (Feral Frenzy, Berserk, Convoke, Moonfire):
	-- on the M+ build (Frantic Frenzy + Incarnation) ST mode skipped both cooldowns, which
	-- did 15-34% of the damage in the player's open-world log. That log (AoE list, plain
	-- priority) also cast finishers at 1-2 combo points: Rip 6 of 20, Ravage 6 of 17, Bite 7
	-- of 11. ST now runs FERAL_CORE (a castsequence, so mashing can't skip a builder) and
	-- takes either version of each cooldown; unknown spells drop out. Incarnation / Berserk /
	-- Tiger's Fury are off the GCD, so they lead every step. Moonfire is left out (without
	-- Lunar Inspiration it would knock you out of Cat Form), and so is Convoke (a channel
	-- the next press would clip). Top Ferals on Nek'zali (single target), per minute:
	-- Shred 17.3, Bite 13.4, Rake 5.7, Rip 3.4, Tiger's Fury 2.0, Feral Frenzy 2.0.
	-- AoE is the generated list as it was.
	["Feral:Druid of the Claw"] = {
		mods = {},
		hero = "Druid of the Claw",
		class = "DRUID",
		rev = 1,
		fallback = { "Wrath", "Shred", "Ferocious Bite", "Mangle", "Thrash" },
		st = {
			{ "Incarnation: Avatar of Ashamane", "Berserk", "Tiger's Fury", FERAL_CORE },
			{ "Incarnation: Avatar of Ashamane", "Berserk", "Tiger's Fury", "Frantic Frenzy", "Feral Frenzy", "Shred" },
			{ "Incarnation: Avatar of Ashamane", "Berserk", "Tiger's Fury", FERAL_CORE },
			{ "Incarnation: Avatar of Ashamane", "Berserk", "Tiger's Fury", FERAL_CORE },
		},
		aoe = {
			{ "Incarnation: Avatar of Ashamane" }, { "Frantic Frenzy" }, { "Tiger's Fury" }, { "Rip" },
			{ "Swipe" }, { "Shred" }, { "Ferocious Bite" }, { "Rake" }, { "Swipe" }, { "Ravage" },
			{ "Primal Wrath" }, { "Shred" }, { "Ferocious Bite" }, { "Swipe" },
		},
	},
	-- Guardian Druid (tank). Built to match how the top M+ Guardian bears actually
	-- play -- their real cast breakdown. MOONFIRE-SPAM + LUNAR BEAM build (Galactic
	-- Guardian fires Moonfire off-GCD, the #1 cast at ~26/min). Key finding: the top
	-- M+ bear
	-- DOES run Sundering Roar (snap threat, ~on CD) AND Incarnation on CD (not
	-- saved) — so BOTH are now lone steps in the auto-loop (bounce when on CD). He
	-- casts NO Swipe (Moonfire covers AoE), so Ironfur falls through to Moonfire
	-- everywhere. Weights matched: Moonfire >> Ironfur (rage dump) > Thrash (high
	-- uptime) > Lunar Beam > Mangle; Barkskin rolls on CD in-loop. Reactive
	-- defensives stay by-hand: ALT -> Frenzied Regen (heal), SHIFT -> Survival
	-- Instincts (big DR). Skull Bash (kick) + Growl (taunt) stay your own keys.
	["Guardian"] = {
		-- rev 1 (2026-10-27): no held modifiers (keys 1-7 + Shift only); Frenzied Regeneration
		-- and Survival Instincts go on Naga keys via VoidBars Suggest instead of Alt / Shift.
		rev = 1,
		mods = {},
		-- PASS 2 (2026-07-02, tuned off a live +6 Windrunner Spire): pass 1 got the
		-- abilities IN (Sundering Roar + Incarnation confirmed firing at the top bear's
		-- rate) but Thrash landed at HALF his rate (8 vs 16/min) and Lunar Beam/
		-- Ironfur were starved — Moonfire (off-GCD via Galactic Guardian) hogged the
		-- lone-step cycle. Fix: priority-STACK every step so the high-value ability
		-- fires the instant it's ready and Moonfire only fills the gap (no dead
		-- presses). Thrash appears in almost every step -> it fires on every CD;
		-- Ironfur-first steps still dump rage; Lunar Beam gets two shots.
		-- v40 12.1: added MAUL as a rage DAMAGE/threat spender. Live baseline showed rage
		-- dumped 100% into Ironfur (10/min), Maul never cast -- leaving threat on the table.
		-- 12.1 buffed this: Gory Fur (Ironfur -> free Maul & vice-versa), Wild Guardian
		-- (Maul +Nature dmg), all dmg +8%. Ironfur still LEADS its steps (mitigation priority
		-- for real tanking); Maul follows (Gory-Fur-free) + gets 2 dedicated steps. Every
		-- step ends in Moonfire (off-GCD filler) so no dead press. Threat proxy = damage.
		-- 12.1: MAUL EXPERIMENT REVERTED (v40/v41). This character is an ASTRAL build
		-- (Elune's Chosen — damage from Moonfire/Lunar Beam/Starsurge/Thrash, NOT rage
		-- spenders). Maul is not in the build; it fired 0x even when leading. Back to the
		-- proven rage->Ironfur + Astral-fill rotation. If the user ever specs a rage-spender
		-- (Druid of the Claw) build, re-add Maul then.
		st = {
			{ "Sundering Roar", "Thrash", "Moonfire" },
			{ "Mangle", "Moonfire" },
			{ "Thrash", "Moonfire" },
			{ "Ironfur", "Moonfire" },
			{ "Lunar Beam", "Moonfire" },
			{ "Thrash", "Moonfire" },
			{ "Ironfur", "Moonfire" },
			{ "Mangle", "Moonfire" },
			{ "Incarnation: Guardian of Ursoc", "Thrash", "Moonfire" },
			{ "Thrash", "Moonfire" },
			{ "Barkskin", "Moonfire" },
			{ "Ironfur", "Moonfire" },
		},
		aoe = {
			{ "Sundering Roar", "Thrash", "Moonfire" },
			{ "Thrash", "Moonfire" },
			{ "Ironfur", "Moonfire" },
			{ "Lunar Beam", "Thrash", "Moonfire" },
			{ "Thrash", "Moonfire" },
			{ "Ironfur", "Moonfire" },
			{ "Mangle", "Thrash", "Moonfire" },
			{ "Incarnation: Guardian of Ursoc", "Thrash", "Moonfire" },
			{ "Lunar Beam", "Thrash", "Moonfire" },
			{ "Ironfur", "Moonfire" },
			{ "Thrash", "Moonfire" },
			{ "Barkskin", "Moonfire" },
		},
	},
	-- Havoc DH (DPS). Built 2026-06-15 for LEVELING (char is L80 climbing to 90),
	-- so it's the CORE kit available now, NOT a max-level end-game build. Untalented/
	-- unlearned abilities (Essence Break, Felblade, Glaive Tempest) just bounce
	-- until you pick them up. Cooldowns (Immolation Aura, Eye Beam) are lone steps;
	-- spenders (Chaos Strike / Blade Dance) fall through to Demon's Bite when
	-- Fury-starved. Metamorphosis (burst) on ALT, Blur (defensive) on CTRL — never
	-- auto. Re-do the full top-player analysis at level 90, like the DK.
	-- rev 1 (2026-10-29, level-81 Fel-Scarred dummy run vs a top Fel-Scarred Mythic kill):
	-- the old lists never cast Blade Dance (top: Blade Dance + Death Sweep 10.5/min), The Hunt
	-- (0.9/min) or Metamorphosis (0.5/min, Alt only, and the player uses no modifiers), and
	-- overused Felblade (9.6/min vs 3.0). Demon's Bite does nothing with Demon Blades talented.
	-- rev 2 (same night, rev 1 tested 10 min on the dummy): a step whose first spell is on
	-- cooldown ("Not yet recovered") ENDS the press, so nothing after it in that step ever
	-- casts (Chaos Strike: 0 casts in 10 min, though in melee range 98% of the time). One spell
	-- per step now: Chaos Strike every other step (always castable with Fury), each cooldown
	-- on its own step. A step that isn't ready costs one 250 ms press, not a GCD.
	-- (Throw Glaive shows ~28 casts/min in the log with or without a step: a talent fires it.)
	-- rev 3: rev 2 cast Blade Dance + Death Sweep 5.1/min (top 10.5) and Eye Beam 1.3 (top 2.4)
	-- but Felblade 6.8 (top 3.0) with 287 "Not enough fury" Chaos Strike presses. Blade Dance
	-- and Eye Beam get more steps; Felblade sits after Chaos Strike so it only builds once
	-- Fury runs dry.
	-- rev 4 (2026-10-29, full talent build, 7,599 on the middle dummy with rev 3): Essence
	-- Break is talented but rev 3 never cast it (top raid Havoc: 1.9/min, ~6% of damage).
	-- It follows each Eye Beam, and Eye Beam follows Metamorphosis (Chaotic Transformation
	-- resets Eye Beam and Blade Dance on Meta).
	-- rev 5 (2026-10-29, rev 4 = 8,119 middle dummy): chosen offline by voidsim's havocsim, a
	-- rotation model fitted on the rev 4 log (it predicted the rev 3 run within 1%). Eye Beam
	-- gets four steps: its press often lands on the GCD and misses, and every Eye Beam is a
	-- Demonic Metamorphosis (more Annihilation / Death Sweep). Meta and The Hunt are listed
	-- twice only for more chances; their cooldowns still gate them. Predicted 8,650.
	["Havoc"] = {
		mods = {},
		rev = 5,
		-- Recommended builds, generated by the talent-pull tool from current top raid
		-- players' active loadouts (Fel-Scarred is the dominant Havoc hero right now).
		builds = {
			{ name = "Fel-Scarred (Raid)", build = "CEkAG5bbocFKcv+yIq8fPd6ORZmZmZmZ2mxMzMGzkxMDAAAAAAYWMmtZYmBmx2sNzMjxALDsNbmxwsopxMzYGbAAAADAABAzMYAIAAwA" },
			{ name = "Aldrachi Reaver (Raid)", build = "CEkAG5bbocFKcv+yIq8fPd6ORZGMzMz2MmZmxMzEmZAAAAAAAzyDMGzwMzsNzMzysNPwMWGMjtZWmZZWmZmZZb2mmmxMjZsAAAAAAgAMzMzgBgAAAD" },
		},
		st = {
			{ HAVOC_META },
			{ "Felblade" },
			{ "Eye Beam" },
			{ "Essence Break" },
			{ "Eye Beam" },
			{ "Blade Dance" },
			{ "Chaos Strike" },
			{ HAVOC_META },
			{ "Eye Beam" },
			{ "The Hunt" },
			{ "Blade Dance" },
			{ "Immolation Aura" },
			{ "Immolation Aura" },
			{ "Chaos Strike" },
			{ "The Hunt" },
			{ "Eye Beam" },
			{ "Blade Dance" },
			{ "Chaos Strike" },
			{ "Felblade" },
		},
		aoe = {
			{ "Blade Dance" },
			{ "Chaos Strike" },
			{ "Eye Beam" },
			{ "Essence Break" },
			{ "Blade Dance" },
			{ "Immolation Aura" },
			{ "Chaos Strike" },
			{ "Blade Dance" },
			{ HAVOC_META },
			{ "Glaive Tempest" },
			{ "Blade Dance" },
			{ "Chaos Strike" },
			{ "The Hunt" },
			{ "Blade Dance" },
			{ "Felblade" },
		},
	},
	-- Devourer: no hand-tuned list; the generated per-hero-tree rotations (Rotations.lua) load.
	-- Windwalker Monk (DPS). The first version was an unverified Shado-Pan leveling draft
	-- (multi-spell steps, Alt/Ctrl cooldowns); rev 1 below replaces it.
	-- rev 1 (2026-10-29, level-81 Conduit of the Celestials, from the top 5 Mythic Nek'zali
	-- Windwalkers' casts: Tiger Palm 10.7/min, Spinning Crane Kick 9.0, Rising Sun
	-- Kick 8.0, Fists of Fury 7.3, Blackout Kick 5.9, Whirling Dragon Punch 2.5, Rushing Wind
	-- Kick 2.5, Zenith 1.0, Xuen 0.7). One spell per step: a step whose first spell isn't
	-- ready ends the press, so multi-spell steps starve everything behind them (Havoc lesson).
	-- Xuen and Zenith are woven into key 1 (no Alt/Ctrl). Combo Strikes: the same spell is
	-- never in two steps in a row, and fillers (Tiger Palm / Blackout Kick / Spinning Crane
	-- Kick) sit at least two steps apart, so a failed step between them can't make a repeat.
	-- Left out: Touch of Death (needs a low-health target), Expel Harm and Flying Serpent Kick
	-- (top players don't use them for damage), Strike of the Windlord / Storm, Earth, and Fire
	-- (not in the current build). Celestial Conduit unlocks later (hero tree); add it then.
	["Windwalker"] = {
		mods = {},
		rev = 1,
		st = {
			{ "Invoke Xuen, the White Tiger" },
			{ "Tiger Palm" },
			{ "Zenith" },
			{ "Fists of Fury" },
			{ "Rising Sun Kick" },
			{ "Spinning Crane Kick" },
			{ "Whirling Dragon Punch" },
			{ "Tiger Palm" },
			{ "Fists of Fury" },
			{ "Rising Sun Kick" },
			{ "Blackout Kick" },
			{ "Spinning Crane Kick" },
			{ "Rushing Wind Kick" },
			{ "Tiger Palm" },
			{ "Rising Sun Kick" },
			{ "Fists of Fury" },
			{ "Blackout Kick" },
			{ "Spinning Crane Kick" },
		},
		aoe = {
			{ "Invoke Xuen, the White Tiger" },
			{ "Spinning Crane Kick" },
			{ "Zenith" },
			{ "Fists of Fury" },
			{ "Tiger Palm" },
			{ "Whirling Dragon Punch" },
			{ "Spinning Crane Kick" },
			{ "Rising Sun Kick" },
			{ "Tiger Palm" },
			{ "Fists of Fury" },
			{ "Spinning Crane Kick" },
			{ "Rushing Wind Kick" },
			{ "Blackout Kick" },
			{ "Spinning Crane Kick" },
			{ "Tiger Palm" },
		},
	},
	-- Beast Mastery Hunter (DPS). Pack Leader with the "Pack Leader (M+)" build from Builds.lua.
	-- rev 2 (2026-10-29): single target from the top 3 Mythic BM players' casts on a
	-- single-target raid boss (per minute): Kill Command 18.0, Cobra Shot 15.6, Barbed Shot
	-- 10.5, Bestial Wrath 2.0, Wild Thrash 1.8. Rev 1's level-80 dummy run cast Wild Thrash
	-- 4.0/min, so it's out of the ST list; its global cooldowns go to Kill Command / Barbed Shot
	-- (15.0 and 8.5/min in that run). AoE (rev 1) follows Mythic+ trash casts: Wild Thrash
	-- is the AoE button (no Multi-Shot). One spell per step (a step whose spell isn't ready
	-- just ends that press). Dire Beast casts itself from talents; Kill Shot / Multi-Shot unused.
	["Beast Mastery"] = {
		mods = {},
		rev = 2,
		st = {
			{ "Bestial Wrath" },
			{ "Barbed Shot" },
			{ "Kill Command" },
			{ "Cobra Shot" },
			{ "Kill Command" },
			{ "Barbed Shot" },
			{ "Kill Command" },
			{ "Cobra Shot" },
			{ "Kill Command" },
			{ "Barbed Shot" },
			{ "Cobra Shot" },
			{ "Kill Command" },
			{ "Cobra Shot" },
		},
		aoe = {
			{ "Bestial Wrath" },
			{ "Wild Thrash" },
			{ "Barbed Shot" },
			{ "Kill Command" },
			{ "Wild Thrash" },
			{ "Cobra Shot" },
			{ "Kill Command" },
			{ "Barbed Shot" },
			{ "Wild Thrash" },
			{ "Kill Command" },
			{ "Cobra Shot" },
		},
	},
	-- Restoration Druid (Keeper of the Grove) HEALER. Built to match a top M+ Keeper's
	-- casts. HEAL-ONLY: the cat/moonkin DPS
	-- weave that even Keepers do is intentionally stripped. The whole profile heals
	-- whoever you HOVER (a VuhDo / raid-frame box) -- the heal spells carry an
	-- [@mouseover,help] conditional (see CONDITIONALS), so each press casts on the
	-- box under your cursor (falls to your target, then self). ST = spot-heal cycle
	-- (Rejuvenation spine + Swiftmend/Regrowth); AoE = group ramp (Wild Growth + Rejuv
	-- spread). Big cooldowns are by-hand: ALT -> Tranquility (raid save), CTRL ->
	-- Ironbark (external on the hovered box), SHIFT -> Convoke. NOTE: the macro picks
	-- the SPELL, your cursor picks WHO -- it can't triage HP, so it blankets HoTs and
	-- spot-heals. A learning/throughput tool; pair with VuhDo/Cell for the frames.
	-- rev 2 (2026-10-27): rebuilt from the top 3 Mythic Resto druids' casts (Ula'tek,
	-- Entombed Sentinels) + 12.1.5 guides. Swiftmend on cooldown (~12s) then Regrowth
	-- (Soul of the Forest), Regrowth chains under Abundance (5 Rejuvenations out),
	-- Rejuvenation recast = Germination, Wild Growth often, Starsurge/Wrath/Moonfire when
	-- nothing needs a heal. Lifebloom is NOT here: it lives on key 2 ("VS Lifebloom",
	-- auto-aimed at the group's tank), with Ironbark / Nature's Cure / Rebirth macros
	-- (HEAL_MACROS). No held modifiers (keys 1-7 + Shift only): Tranquility, Convoke,
	-- Nature's Swiftness go on keys. Efflorescence places itself (Lifetreading).
	-- WHO: hover a friendly frame -> heals them; target/hover an enemy (and no friendly
	-- hovered) -> damage; neither -> heals you (healSelfLast). channelGuard: a press
	-- during Tranquility / Convoke waits instead of clipping it.
	["Restoration"] = {
		class = "DRUID",   -- spec names collide: a Restoration Shaman must not load this
		rev = 4,
		mods = {},
		channelGuard = true,
		healSelfLast = true,
		-- rev 3 (2026-10-27): ONE loop, no ST/AoE switch (the player: "healers should always be
		-- in AoE healing mode"). Who you hover is the only choice: spot heals land on them while
		-- the loop keeps Rejuvenation spread over the group and Wild Growth going. Ratio per
		-- 16 presses ~ the top logs: 7 Rejuvenation, 5 Regrowth, 2 Swiftmend, 2 Wild Growth.
		oneMode = true,
		cond = {
			["Rejuvenation"] = HEAL_HOVER, ["Regrowth"] = HEAL_HOVER, ["Swiftmend"] = HEAL_HOVER,
			["Wild Growth"] = HEAL_HOVER,
			["Starsurge"] = DMG_HOVER, ["Wrath"] = DMG_HOVER, ["Moonfire"] = DMG_HOVER,
		},
		st = RESTO_LOOP,
		aoe = RESTO_LOOP,
		-- In Cat Form (bonusbar 1; 2 = prowling) key 1 runs the cat weave instead, unless
		-- you hover a friendly frame: then it heals them, which drops you out of cat.
		formLoop = {
			rule = "[bonusbar:1/2,@mouseover,help,nodead] heal; [bonusbar:1/2] form",
			seq = { { RESTO_CAT } },
		},
	},
	-- ===== ROGUE -- leveling basics. Level-agnostic: abilities you haven't
	-- learned yet (Mutilate/Envenom, Dispatch/Between the Eyes, Backstab,
	-- Shuriken Storm, etc.) simply bounce until you pick them up, so this
	-- auto-upgrades as you level. At ~10 the button effectively runs the spec
	-- builder -> Eviscerate + Slice and Dice. Every step falls through to a
	-- guaranteed attack (no dead presses). No held modifiers (the player uses only
	-- 1-7 + Shift 1-7, 2026-10-23): each spec's damage cooldown is woven in as a step lead
	-- (off-GCD ones fire alongside the next line); Evasion/Vanish go on keys. NOTE: a
	-- finisher fires at ANY combo point (it only fails at 0), so spending is paced by step
	-- order -- builders between finishers. Outlaw is paced (rev 2: 4 builders -> finisher);
	-- Assassination/Subtlety still spend early and need the same pass. AoE leads with the
	-- spec's multi-target ability. =====
	-- Assassination / Subtlety rev 1 (2026-10-24): same design as Outlaw rev 4 (see there and
	-- memory wow-macro-ongcd-fail-blocks). The old steps paced combo points by step order and
	-- put a cooldown in front of each filler, which a mashing player breaks (phase-lock) and a
	-- failed on-GCD cooldown blocks. Now every other step is a castsequence (builders ->
	-- finisher, advances only on a landed cast; spells you don't have are trimmed out), and
	-- the steps between each try ONE cooldown. Slice and Dice stays out (re-casting it while
	-- up spammed "A more powerful spell is already active" on Outlaw).
	["Assassination"] = {
		mods = {},
		rev = 1,
		-- Mutilate = 2 combo points: 2 builders -> finisher. Garrote opens the pull and is
		-- refreshed once a cycle; Rupture once per 4 finishers (it lasts far longer than Envenom).
		st = {
			{ ASSA_CORE },
			{ "Deathmark" },
			{ ASSA_CORE },
			{ "Kingsbane" },
			{ ASSA_CORE },
			{ "Shiv" },
		},
		aoe = {
			{ ASSA_AOE },
			{ "Deathmark" },
			{ ASSA_AOE },
			{ "Shiv" },
		},
	},
	["Outlaw"] = {
		mods = {},
		-- rev: re-seeds ONLY this spec when bumped (DEFAULTS_VER would re-seed every character).
		-- rev 1 (2026-10-24): Slice and Dice out -- Outlaw doesn't use it, and re-casting it
		-- while it was up spammed "A more powerful spell is already active".
		-- rev 2 (2026-10-24): combo-point pacing. A macro can't see combo points and a
		-- finisher fires at 1 CP, so the old 6-step cycle (2 finishers) spent at ~2 CP.
		-- Now 4 builders -> 1 finisher (Sinister Strike's extra hits land ~5-6 CP), and
		-- Blade Rush (talent) is woven in.
		-- rev 3 (2026-10-24, cast log): the player mashes key 1 (~5 presses per GCD) and every
		-- press advanced the 5-step cycle, so only the step that happened to line up with the
		-- GCD ending ever cast -- phase-locked on one step (AoE ~ all Sinister Strike; Dispatch /
		-- Between the Eyes almost never). Now ONE step whose builder->finisher order is a
		-- /castsequence, which only advances when a cast LANDS, so mashing can't skip it.
		-- Cooldowns go first and fire whenever they're ready (they fail silently on CD).
		-- Between the Eyes (has a cooldown, so it can't sit inside the castsequence -- it
		-- would stall it) comes after: it fires only when the sequence couldn't cast this
		-- press (mostly short on energy at the Dispatch slot, i.e. with combo points up).
		-- rev 4 (2026-10-24, second cast log): rev 3 cast NOTHING. A /cast of an on-GCD spell
		-- that fails (on cooldown, or during the GCD) ends the macro for that press -- Blade
		-- Flurry / Roll the Bones on cooldown blocked every line after them. Only off-GCD
		-- spells (Adrenaline Rush) fail without blocking. So each press tries at most ONE
		-- on-GCD spell: every other step is the castsequence (builders -> Dispatch, advances
		-- only on a landed cast), the steps between each try one cooldown; one that isn't
		-- ready wastes that press only, and the next press is the castsequence again.
		-- rev 5 (2026-10-25, dungeon): Blade Rush out. It charges you to the target, and
		-- several times that pulled the player in when they needed to get away. Never put
		-- a gap closer in key 1.
		rev = 5,
		st = {
			{ "Adrenaline Rush", OUTLAW_CORE },
			{ "Adrenaline Rush", "Roll the Bones" },
			{ "Adrenaline Rush", OUTLAW_CORE },
			{ "Adrenaline Rush", "Between the Eyes" },
		},
		aoe = {
			{ "Adrenaline Rush", OUTLAW_CORE },
			{ "Adrenaline Rush", "Blade Flurry" },
			{ "Adrenaline Rush", OUTLAW_CORE },
			{ "Adrenaline Rush", "Roll the Bones" },
			{ "Adrenaline Rush", OUTLAW_CORE },
			{ "Adrenaline Rush", "Between the Eyes" },
		},
	},
	["Subtlety"] = {
		mods = {},
		rev = 6,
		-- Backstab (Gloomblade counts) = 1 combo point, plus Shadow Techniques from auto
		-- attacks: 3 builders -> Eviscerate. Midnight: Symbols of Death and Rupture are gone,
		-- Shadow Dance is a 20s cooldown, Secret Technique is baseline (level 25), Shuriken
		-- Tornado is now a chance effect of Shuriken Storm (nothing to press).
		-- rev 2 (2026-10-26, level 90, 12.1.5 Trickster): 4 builders -> Eviscerate (spend at
		-- 6+); Shadow Dance (off-GCD) leads Secret Technique so ST lands inside Dance, the
		-- usual "ST on Dance" macro; Goremaw's Bite (reworked 12.1: bleed on 3 targets) on
		-- its own step. Vanish stays on a key (it drops threat / combat).
		-- rev 3 (same day, top-player cast logs): 1 builder : 1 finisher (rev 2's 4 Backstabs
		-- overcapped). Logs confirm Dance -> Secret Technique, Goremaw's ~47s, Blades ~95s.
		-- Top players also Vanish -> Shadowstrike in the opener; that stays on the Vanish key.
		-- rev 4 (dummy log 2026-10-26: 4 Dances, 2 STs): Shadow Dance has 2 charges, so
		-- "/cast Shadow Dance" spent both while Secret Technique was on cooldown; top players
		-- pair every Dance with an ST. Now ST goes FIRST in that press: on cooldown (or no
		-- combo points / mid-GCD) the on-GCD failure ends the press, so Dance only goes out
		-- right behind a landed ST. A castsequence can't gate it (it re-arms Dance after the
		-- pair, and the 2nd charge goes out unpaired). Cost: ST lands just before Dance.
		-- rev 5 (second dummy log): rev 4's gate didn't hold -- one on-GCD attempt per press,
		-- but Dance is OFF the GCD, so it still went out after ST failed. Worse, the core
		-- deadlocked on Eviscerate at 0 combo points after ST spent them. Now: a builder step
		-- (SUB_BUILD) un-sticks the core; Dance first again (ST gets Dance's bonus) but never
		-- inside a Dance. No macro can check ST's cooldown, so an unpaired Dance can still
		-- happen (mostly the opener's 2nd charge); Dance recharge ~= ST cooldown after that.
		-- rev 6 (third dummy log): no more deadlock, 1.3 builders : 1 finisher. But a ready
		-- cooldown only goes out when ITS step meets the free GCD, so with 1 step in 7 Secret
		-- Technique went out ~7s late and Goremaw's ~10s late. Their steps now come 3x / 2x
		-- per cycle; a step whose spell is still on cooldown costs one press (~0.2s). Shadow
		-- Blades is OFF the GCD (cast 0.35s after a Coup de Grace in the log), so it leads the
		-- core steps instead of owning one, like Outlaw's Adrenaline Rush. (Dance: ~11s with
		-- finishers' cooldown cut, ST ~30s, so only ~1 Dance in 3 can hold an ST.)
		st = {
			{ "Shadow Blades", SUB_CORE },
			{ SUB_DANCE, "Secret Technique" },
			{ "Goremaw's Bite" },
			{ "Shadow Blades", SUB_CORE },
			{ SUB_DANCE, "Secret Technique" },
			{ SUB_BUILD },
			{ "Shadow Blades", SUB_CORE },
			{ SUB_DANCE, "Secret Technique" },
			{ "Goremaw's Bite" },
		},
		-- Shuriken Storm = 1 combo point per enemy hit: 2 storms -> finisher. Black Powder
		-- and Eviscerate alternate (a missing Black Powder is trimmed, Eviscerate remains).
		aoe = {
			{ "Shadow Blades", SUB_AOE },
			{ SUB_DANCE, "Secret Technique" },
			{ "Goremaw's Bite" },
			{ "Shadow Blades", SUB_AOE },
			{ SUB_DANCE, "Secret Technique" },
			{ SUB_AOE_BUILD },
			{ "Shadow Blades", SUB_AOE },
			{ SUB_DANCE, "Secret Technique" },
			{ "Goremaw's Bite" },
		},
	},
}

-- WoW Forever Rogue, gold farming (the user, 2026-12-03: "i need a suggested for gold farming, pick pocket and kill a
-- couple bosses"; the "Farming" talent set, 8/12/31). The rogue's FARMING ACTIVITY (d.farm; picked on the switch, see
-- ACTIVITIES below), offered once Hemorrhage is known (d.farmNeeds: the Farming talent set).
-- Key 1 is the fight only: Pick Pocket and Sap stay on your stealth keys (a picked mob or a Sapped one must not start
-- a fight). In Stealth every press opens with Premeditation + Garrote (Dirty Deeds: from the front, -20 Energy;
-- Opportunity +20%; Initiative +1 point; Death Mark stores Garrote at twice the rate): 4 points before the first
-- strike. Then the battleground rotation's shape (measured, see FOREVER_ROGUE_HEMO): a shared Hemorrhage order on
-- steps 1 and 3, a plain Hemorrhage, Ghostly Strike and Shank each on their own press (an on-GCD cooldown-fail ends
-- the press on Forever). A boss fight is long, so the order keeps Slice and Dice up: Hemorrhage first (a fight
-- without an opener builds before it), Slice and Dice second (5 points after an opener: 21 s), then Eviscerate after
-- every two Hemorrhages. (Blood Fury rode on the plain Hemorrhage press until rev 5.)
-- rev 2 (Pyromancer log 12-03 18:25): reset=combat only. reset=target restarted the order when he hit a Scorching Totem
-- and came back, so Slice and Dice went out again with ~10 s left on it; and one more Hemorrhage before the last
-- Eviscerate (Slice and Dice once per 8 order casts, not 7).
-- rev 3 (Pyromancer log 12-03 19:46, boss left at 17%): Death Mark pressed by hand took the points this order counts
-- on (a macro can't see combo points): his Death Marks went out at 3 and 1 points (625, 176 of a 973 cap at 5) and
-- the order's next Eviscerate at 1 point (265 vs 713 at 4). Death Mark is now the order's first finisher, in place
-- of the first Eviscerate, so it always gets the points built for it, early in a fight (it stores 6 s of damage).
-- Its 10 s cooldown is up again long before the order comes back to it (one round took 20+ s in that log); VoidBars
-- no longer suggests it on a key of its own.
-- rev 4 (the user, 12-03: "could [expose armor] be the first thing to use 5 points"; trained): the Pyromancer is a
-- race against the Saps (45 s; ~375 damage a second needed, ~250 done) and ~80% of the damage is armor-bound (melee,
-- Hemorrhage, finishers; Garrote and poisons aren't). Expose Armor takes the 5 points the opener leaves (Premeditation +
-- Garrote + Initiative), Slice and Dice is second (attack speed for the rest of the fight), Death Mark third; Eviscerate
-- is out (no room: the order presses are at the 255-character limit). A TEST: his armor isn't measured yet; his melee
-- hits before / after Expose Armor in the next log decide whether it stays (rev 3 order: Slice and Dice, Death Mark,
-- Eviscerate).
local FARM_ROGUE_ORDER = "/castsequence [nostealth] reset=combat Hemorrhage, Expose Armor, Hemorrhage, "
	.. "Hemorrhage, Slice and Dice, Hemorrhage, Hemorrhage, Death Mark"
-- rev 5 (the user, 2026-12-04 Plugger log: Blood Fury went out on the Guzzling Patrons at 20:07:10, wasn't back until
-- 10 s after his Vanish from Plugger at 39%; "take blade fury out and lets add it back to evasion, thats when it always
-- worked the best"): Blood Fury is off key 1, it goes out with Evasion (his own Evasion macro, VoidBars puts it on the
-- Evasion key), so it's saved for the fight he chooses.
DEFAULTS["FOREVER_ROGUE"].farm = {
	{ "Premeditation", "Garrote", FARM_ROGUE_ORDER },
	{ "Premeditation", "Garrote", "Hemorrhage" },
	{ "Premeditation", "Garrote", FARM_ROGUE_ORDER },
	{ "Premeditation", "Garrote", "Ghostly Strike" },
	{ "Premeditation", "Garrote", "Shank" },
}
DEFAULTS["FOREVER_ROGUE"].farmNeeds = "Hemorrhage"

-- WoW Forever Rogue, Mutilate daggers for dungeons and raids (the user, 2026-12-05: "build my seq and bars for this
-- build, i will be doing dungeons today"; the "Mutilate daggers (dungeons + raids)" talent set, 31/19/1, from the
-- 12-03 research: the most common dagger PvE set among real level-60 Forever rogues, Blizzard's profile API). The
-- rogue's DUNGEON rotation whenever Mutilate is known (d.dungeonWhen, like d.pvpWhen): nothing to pick, the talent set
-- decides; without Mutilate the Sinister Strike / Backstab rotation above runs.
-- Mutilate (live tooltip): both weapons, 2 combo points, +20% on a poisoned target; Seal Fate 3 adds a point on every
-- crit. So two Mutilates make 4-6 points: the order is Mutilate x2 -> a finisher. Eviscerate first, Slice and Dice
-- second (the sword order's rev 10 lesson: the order restarts on every new target, so short trash fights get the
-- damage and a boss still gets Slice and Dice up, +45% duration from Improved Slice and Dice). Rules measured on this
-- rogue before (see FOREVER_ROGUE_HEMO): an on-GCD spell that fails (Shank on its cooldown) ENDS the press, so Shank
-- has its own press; a plain Mutilate press always builds, so an order waiting on a finisher at 0 points (two dodged
-- Mutilates) gets its points back. Cold Blood (off the GCD: its cooldown-fail doesn't end the press) leads the order
-- presses, on cooldown; it goes onto the next Mutilate or Eviscerate. In Stealth every press opens: Cheap Shot alone
-- (as before), Mutilate in a group (the tank holds the pull).
-- MEASURED (Scholomance trash, 2026-12-05 10:43-10:54): Mutilate needs no facing (24 of 42 hits landed from in front
-- of the mob, no "must be behind"); crit 47.6% per hand; Seal Fate 11 extra points in 24 casts; 0 "requires combo
-- points" fails; Relentless Strikes refunded on 7 of 9 finishers.
-- rev 2 (2026-12-10, the top players' raid fights, Hyjal Summit + Barrow Deeps: 104 Assassination rogues, 198 boss
-- kills, 740 minutes; 31/19/1 is 57% of them): they finish far more often than the rev 1 order did. Per minute:
-- Mutilate 12.2, Eviscerate 6.6, Shank 4.8 (on cooldown, every 10.7 s), Slice and Dice 2.4 (every 21.5 s), Cold Blood
-- on cooldown; ~1.3 Mutilates per finisher (Seal Fate makes one Mutilate 2-3 points), Rupture / Garrote / Expose Armor
-- rare. Slice and Dice is their FIRST finisher (at ~5 s, after one Mutilate), then about three Eviscerates to each Slice
-- and Dice. Rev 1 (two Mutilates per finisher, Eviscerate first) gave ~2 Eviscerates a minute in a press-by-press
-- model of these presses (tools/cmd/rogue-raid-data -sim); this order gives Mutilate 11.5, Eviscerate 6.4, Shank 5.3,
-- Slice and Dice 2.3. Shank now has two presses (a dead press while it's down is fine). Cold Blood leads the Shank
-- presses (the order presses are at the 255-character limit); like before it goes onto the next Mutilate or Eviscerate.
local MUT_ORDER = "/castsequence [nostealth] reset=target/combat Mutilate, Slice and Dice, Mutilate, Eviscerate, "
	.. "Mutilate, Eviscerate, Mutilate, Eviscerate"
local MUT_STEALTH = "/cast [stealth,nogroup]Cheap Shot;[stealth]Mutilate"
do
	local loop = {
		{ MUT_STEALTH, MUT_ORDER },
		{ "Cold Blood", MUT_STEALTH, "Shank" },
		{ MUT_STEALTH, MUT_ORDER },
		{ MUT_STEALTH, "Mutilate" },
		{ MUT_STEALTH, MUT_ORDER },
		{ "Cold Blood", MUT_STEALTH, "Shank" },
	}
	DEFAULTS["FOREVER_ROGUE"].dungeonWhen = { { spell = "Mutilate", st = loop, aoe = loop } }
end

-- PvP AoE (the user, 2026-12-14: "why would i not have st and aoe on the pvp button" / "yes add aoe to pvp"): the PvP
-- rotation with Blade Flurry on its own press after the first, like Dungeon's AoE list (whether it's on the GCD isn't
-- documented, and on Forever an on-GCD cooldown-fail ends the press). Only while Blade Flurry is known and the PvP
-- rotation doesn't already cast it (the Combat set; the Sub set's Hemorrhage rotation has none): then the switch's
-- left-click flips PvP between ST and AoE, sharing Dungeon's ST / AoE pick. ST keeps the cleave off your own Sap / Blind.
DEFAULTS["FOREVER_ROGUE"].pvpAoe = { spell = "Blade Flurry", after = 1 }

-- WoW Forever Rogue, Subtlety for raids (2026-12-10; the "Subtlety (raids)" talent set, 12/8/31, the build of 92% of the
-- Subtlety rogues in the top players' raid fights). The rogue's Dungeon rotation whenever Hemorrhage is known and
-- Mutilate isn't (d.dungeonWhen, after the Mutilate entry): the Subtlety talent sets (raids, battlegrounds, Farming)
-- all teach Hemorrhage; before this they ran the Sinister Strike / Backstab rotation in Dungeon.
-- MEASURED (Hyjal Summit + Barrow Deeps, 2026-12-09/10: 194 Subtlety rogues, 433 boss kills, 1,560 minutes; the 171
-- pulls with this build's Improved Slice and Dice 3), per minute: Hemorrhage 15.5 (half of all their casts), Shank 4.7
-- (on cooldown, every 10.9 s: Boot Knife 5 makes it 2 points), Death Mark 3.7 (every 13 s, 10 s cooldown, at 4-5
-- points), Rupture 2.3 (every 23 s, its length with Blood Splatter, at 4-5 points), Garrote 2.0 and Ghostly Strike 1.7
-- (every 28 s; 70% of their Garrotes come right after a Ghostly Strike, which lets Garrote go without Stealth for 7 s),
-- Slice and Dice 1.3 (every 25 s, at 1-2 points), Premeditation on cooldown in combat (no Stealth needed on Forever),
-- Eviscerate 0.3 (rare). First uses in a pull: Garrote from Stealth, then Death Mark (~7 s), Rupture (~10 s), Slice and
-- Dice (~12 s). Between two Ruptures: one or two Death Marks.
-- So: one order, Hemorrhage x2 -> Death Mark, Hemorrhage x2 -> Rupture, Hemorrhage -> Slice and Dice, Hemorrhage x2 ->
-- Death Mark, on three presses (the other presses' Shank / Ghostly Strike / Garrote points come on top, so the
-- finishers go out at ~4 points; Death Mark on its cooldown just waits in the order). Shank twice, Ghostly Strike, and a
-- plain Garrote press twice (it only goes off in Ghostly Strike's 7 s or in Stealth; a failed press costs nothing while
-- you mash). A plain Hemorrhage press (an order waiting on a finisher at 0 points gets its point back). In Stealth any
-- press opens with Garrote (Dirty Deeds: from the front too). Checked in a press-by-press model of these presses
-- (tools/cmd/rogue-raid-data -sim): Hemorrhage 14.8, Shank 4.9, Death Mark 3.2, Ghostly Strike 1.8, Rupture 1.6, Slice
-- and Dice 1.6, Garrote 1.4. Not on key 1: Vanish (94% of theirs go straight into Garrote: key 1 does that from
-- Stealth), Preparation, Kidney Shot, Expose Armor.
-- 2026-12-13, a third Hemorrhage before Rupture: the user's UBRS bosses (5 pulls; the Forever log gives the combo points
-- of every cast as "energy|points") had 5 of 11 Ruptures and 5 of 23 Death Marks at 2-3 points. A finisher reached
-- 4-5 only when a Shank (2 points with Boot Knife) landed in front of it; two Hemorrhages alone give 2-3. The
-- Death Mark -> Rupture gap had a Shank in only 6 of 12. Press model (tools/cmd/rogue-raid-data -subcp, fast presses,
-- the speed that matched his casts): Ruptures at 1-3 points 27% -> 4%, Death Mark 3.6 -> 3.3 a minute (top 3.4),
-- Slice and Dice still at 1-2 points. A third Hemorrhage before the second Death Mark too (1-3 points 12% -> 3%) cut
-- Death Mark to 3.0 a minute, below the top players, so only Rupture got one.
-- No [nostealth] on the order any more (the step would be 259 characters, over 255, and capMacro would drop the
-- /stopattack [stealth] tail): every step with the order starts with the [stealth] Garrote line, which takes the press
-- in Stealth (a failed on-GCD cast ends the press), the same as the plain cores after the Cheap Shot line. 247 now.
local SUB_RAID_ORDER = "/castsequence reset=target/combat Hemorrhage, Hemorrhage, Death Mark, Hemorrhage, "
	.. "Hemorrhage, Hemorrhage, Rupture, Hemorrhage, Slice and Dice, Hemorrhage, Hemorrhage, Death Mark"
-- Premeditation in combat (the PvP / Farming rotations keep it to Stealth: their cond)
local SUB_RAID_PREM = "/cast [harm,nodead]Premeditation"
-- Garrote with no [stealth]: after Ghostly Strike (or as the opener)
local SUB_RAID_GARROTE = "/cast Garrote"
do
	local loop = {
		{ "Garrote", SUB_RAID_ORDER },
		{ SUB_RAID_PREM, "Garrote", "Shank" },
		{ "Garrote", "Ghostly Strike" },
		{ "Garrote", SUB_RAID_ORDER },
		{ SUB_RAID_GARROTE },
		{ "Garrote", "Shank" },
		{ "Garrote", SUB_RAID_ORDER },
		{ "Garrote", "Hemorrhage" },
		{ SUB_RAID_GARROTE },
	}
	table.insert(DEFAULTS["FOREVER_ROGUE"].dungeonWhen, { spell = "Hemorrhage", st = loop, aoe = loop })
end

-- Spec used when the character's current spec has no defaults defined yet.
local DEFAULT_SPEC = "Unholy"
-- Spec API: C_SpecializationInfo, the plain globals only as a fallback (they live in
-- Blizzard's deprecation shims, which can be switched off).
local CSI = C_SpecializationInfo
local GetSpecialization = (CSI and CSI.GetSpecialization) or GetSpecialization
local GetSpecializationInfo = (CSI and CSI.GetSpecializationInfo) or GetSpecializationInfo
local GetSpecializationRole = (CSI and CSI.GetSpecializationRole) or GetSpecializationRole
-- Bump when the DEFAULTS rotations change — forces a one-time re-seed so live
-- characters pick up the updated rotation on their next /reload. (v2: Guardian
-- rebuilt to match top M+ play — Moonfire-spam/Lunar Beam. v3: Ironfur + Barkskin
-- added to the Guardian auto-loop. v4: Unholy rebuilt to match top Unholy play.
-- v5: Restoration (Keeper of the Grove) heal profile added. v6: more Swiftmend in
-- Resto AoE so Efflorescence (the ground circle) stays up. v10: Windwalker profile
-- added, with Expel Harm woven in for leveling self-sustain. v11: Unholy PASS 3 --
-- removed lone cooldown steps that dead-pressed and ate Soul Reaper/Festering Strike.
-- v12: Unholy PASS 3.5 -- Festering Strike 2 lead steps -> 1 (was over-building Lesser
-- Ghoul stacks ~1:1 vs the top's ~1:3-4, per a live dummy read).) v18: Rogue
-- specs added (Assassination / Outlaw / Subtlety) as leveling basics.
-- v19: Shadow ST/AoE aligned to top Voidweaver profile (Tentacle Slam ->2 steps,
-- Void Volley added). + "!" force-anchor on toggle/form spells (Shadowform drop fix).
-- v20: Shadow ST/AoE interleave Mind-Flay-lead steps so the filler fires under fast
-- mashing (step-cycler advances per press; buried Mind Flay was landing 0/30).
-- v21: Shadow ST rebalanced -- 4 Mind-Flay-lead steps -> 2 (EXP4 over-fed the
-- filler under paced tapping, starving Mind Blast/SW:Madness).
-- v53: Rogue -- no held modifiers; Adrenaline Rush / Shadow Dance / Deathmark woven in.
local DEFAULTS_VER = 53
-- Updated on login + spec change. modPrefix/seeding read it.
local currentSpec = DEFAULT_SPEC
-- Globally-unique spec id (e.g. 251 = Frost DK). Used to look up recommended builds,
-- since spec NAMES collide across classes (Frost DK vs Frost Mage, Holy Pal vs Priest).
local currentSpecID = nil

local function specDefaults()
	return DEFAULTS[currentSpec] or DEFAULTS[DEFAULT_SPEC]
end

-- Current spec NAME (e.g. "Guardian"), falling back if the API isn't ready. Also stashes
-- the spec id for build lookups.
-- WoW Forever (Classic+ on the modern client, TOC 16001) has no specs: rotations
-- there are keyed by class, "FOREVER_<CLASSFILE>" (e.g. FOREVER_PALADIN).
local IS_FOREVER = (select(4, GetBuildInfo()) or 0) < 100000
VS.IS_FOREVER = IS_FOREVER   -- the options panel and the VoidHub page: no "Automatic" rotation pick there

-- Generated rotations (Rotations.lua, from voidscout-data/tools/cmd/rotation-pull): one
-- per spec and hero tree, built from the top players' casts, so every spec has one. They
-- join DEFAULTS as "<Spec>:<Hero>" (hero trees belong to one class, so those keys never
-- collide); a hand-tuned entry under the same key wins. Spec NAMES do collide (Restoration,
-- Frost, Holy, Protection), so a hand entry with `class` only loads for that class.
local function genSteps(list)
	local out = {}
	for i, spell in ipairs(list or {}) do out[i] = { spell } end
	return out
end
-- A cheap content hash: a regenerated rotation reseeds like a hand-tuned rev bump.
local function genRev(r)
	local s, h = table.concat(r.st or {}, ",") .. "|" .. table.concat(r.aoe or {}, ","), 0
	for i = 1, #s do h = (h * 31 + s:byte(i)) % 2147483647 end
	return h
end
local function registerGen(specID, name)
	local g = VS.GenRotations and VS.GenRotations[specID]
	if not (g and name) then return end
	local _, classFile = UnitClass("player")
	for hero, r in pairs(g) do
		local key = name .. ":" .. hero
		if not DEFAULTS[key] then
			local d = { st = genSteps(r.st), aoe = genSteps(r.aoe), mods = {}, hero = hero, class = classFile,
				gen = true, players = r.players, rev = genRev(r), fallback = r.fallback }
			if r.heal then
				-- healers: one loop like the Resto Druid one; heals land on who you hover,
				-- damage on a hovered enemy, else heals go on you
				d.oneMode, d.healSelfLast, d.channelGuard = true, true, true
				d.aoe = d.st
				d.cond = {}
				for _, list in ipairs({ r.st or {}, r.fallback or {} }) do
					for _, spell in ipairs(list) do
						d.cond[spell] = (r.heals and r.heals[spell]) and HEAL_HOVER or DMG_HOVER
					end
				end
			end
			DEFAULTS[key] = d
		end
	end
end
local function fitsClass(key)
	local d = key and DEFAULTS[key]
	if not d then return false end
	local _, classFile = UnitClass("player")
	return not d.class or d.class == classFile
end
-- The generated rotation to use before you have a hero tree (under level 71): the hero
-- tree of the spec's most-played build (first in Builds.lua), else the first one sorted.
local function firstGenHero(specID)
	local g, first = VS.GenRotations and VS.GenRotations[specID], nil
	if not g then return nil end
	local top = VS.RecoBuilds and VS.RecoBuilds[specID] and VS.RecoBuilds[specID][1]
	local topHero = top and top.name and top.name:gsub("%s*%(.-%)%s*$", "")
	if topHero and g[topHero] then return topHero end
	for hero in pairs(g) do
		if not first or hero < first then first = hero end
	end
	return first
end

-- Before level 10 there is no spec. The class's own leveling buttons (the fallback list
-- every generated rotation of the class carries) make the rotation then; without data
-- there is none. Before, a spec-less character of ANY class got the Unholy rotation
-- (Codex review, 2026-10-30).
local NO_SPEC = "No spec yet"
local function levelingKey()
	local _, classFile, classID = UnitClass("player")
	if not classFile then return NO_SPEC end
	local key = "Leveling:" .. classFile
	if DEFAULTS[key] then return key end
	local count = (CSI and CSI.GetNumSpecializationsForClassID and CSI.GetNumSpecializationsForClassID(classID))
		or (GetNumSpecializationsForClassID and GetNumSpecializationsForClassID(classID)) or 0
	for i = 1, count do
		local specID = GetSpecializationInfoForClassID and GetSpecializationInfoForClassID(classID, i)
		for _, r in pairs(VS.GenRotations and specID and VS.GenRotations[specID] or {}) do
			if r.fallback and #r.fallback > 0 then
				DEFAULTS[key] = { st = genSteps(r.fallback), aoe = genSteps(r.fallback), mods = {},
					class = classFile, gen = true, rev = 1 }
				return key
			end
		end
	end
	return NO_SPEC
end

local function detectSpec()
	-- testForever (dev, /vsforever): a retail character runs its class's WoW Forever
	-- rotation, to test it before Forever is playable.
	if IS_FOREVER or (VoidSequencerDB and VoidSequencerDB.testForever) then
		local _, classFile = UnitClass("player")
		currentSpecID = nil
		if not classFile then return DEFAULT_SPEC end
		-- a picked variant of the class rotation (FOREVER_PALADIN:Tank, 2026-11-25), kept per character
		local base = "FOREVER_" .. classFile
		local pick = VoidSequencerCharDB and VoidSequencerCharDB.rotPick and VoidSequencerCharDB.rotPick.forever
		if type(pick) == "string" and DEFAULTS[pick] and pick:sub(1, #base + 1) == base .. ":" then return pick end
		if pick == base then return base end   -- the class rotation picked on purpose
		-- nothing picked: a variant that marks itself by a spell you know (the warrior tank: Shield Slam, 2026-12-07)
		for key, d in pairs(DEFAULTS) do
			if d.autoKnown and not d.hidden and key:sub(1, #base + 1) == base .. ":" then
				for _, sp in ipairs(d.autoKnown) do
					local info = C_Spell.GetSpellInfo(sp)
					local id = info and info.spellID
					if id and C_SpellBook.IsSpellKnown and C_SpellBook.IsSpellKnown(id) then return key end
				end
			end
		end
		return base
	end
	local i = GetSpecialization and GetSpecialization()
	if not i then return levelingKey() end
	local specID, name = GetSpecializationInfo(i)
	currentSpecID = specID
	if not name then return levelingKey() end
	registerGen(specID, name)
	-- Hero-tree variant (2026-10-28): a spec can carry one rotation per hero tree, keyed
	-- "<Spec>:<Hero>" (Unholy:San'layn). The active hero tree picks it, else the plain entry.
	local cfg = C_ClassTalents and C_ClassTalents.GetActiveConfigID and C_ClassTalents.GetActiveConfigID()
	local sub = cfg and C_ClassTalents.GetActiveHeroTalentSpec and C_ClassTalents.GetActiveHeroTalentSpec()
	local info = sub and C_Traits.GetSubTreeInfo(cfg, sub)
	local hero = info and info.name
	-- 1) the rotation picked for this spec in the options (VS.SetRotationPick)
	local pick = VoidSequencerCharDB and VoidSequencerCharDB.rotPick and VoidSequencerCharDB.rotPick[specID]
	if pick and fitsClass(pick) then return pick end
	-- 2) a hand-tuned rotation for this hero tree
	local heroKey = hero and (name .. ":" .. hero)
	if heroKey and fitsClass(heroKey) and not DEFAULTS[heroKey].gen then return heroKey end
	-- 3) the hand-tuned spec rotation, unless it was built for another hero tree and a
	--    generated one matches the active tree
	if fitsClass(name) then
		local h = DEFAULTS[name].hero
		if not (h and hero and h ~= hero and fitsClass(heroKey)) then return name end
	end
	-- 4) the generated rotation for this hero tree, else the spec's first one
	if heroKey and fitsClass(heroKey) then return heroKey end
	local first = firstGenHero(specID)
	if first then return name .. ":" .. first end
	return name
end

-- The rotations this spec can run, for the options picker: hand-tuned ones first, then
-- one generated per hero tree. { key, label }.
function VS.RotationChoices()
	-- WoW Forever: the spec API reports a placeholder spec, and the retail rotations don't apply; the choices are the
	-- class rotation (FOREVER_<CLASS>) and its variants (FOREVER_PALADIN:Tank, 2026-11-25). One rotation = no menu.
	if IS_FOREVER then
		local _, classFile = UnitClass("player")
		local base = classFile and ("FOREVER_" .. classFile)
		if not base then return {} end
		local out = {}
		for key, d in pairs(DEFAULTS) do
			-- a variant still being tested (d.hidden) stays out of the menu
			if key == base or (key:sub(1, #base + 1) == base .. ":" and not d.hidden) then
				out[#out + 1] = { key = key, label = VS.SpecLabel and VS.SpecLabel(key) or key }
			end
		end
		if #out < 2 then return {} end
		table.sort(out, function(a, b) return a.key < b.key end)
		return out
	end
	local i = GetSpecialization and GetSpecialization()
	local specID, name
	if i then specID, name = GetSpecializationInfo(i) end
	if not name then return {} end
	registerGen(specID, name)
	local out = {}
	for key, d in pairs(DEFAULTS) do
		if (key == name or key:sub(1, #name + 1) == name .. ":") and fitsClass(key) then
			local label = (key:gsub("^[^:]+:", ""))
			if key == name then label = name .. (d.hero and (" (" .. d.hero .. ")") or "") end
			if d.gen then
				label = label .. " (Top players, beta)"
			else
				label = label .. " (Tuned)"
			end
			out[#out + 1] = { key = key, label = label, gen = d.gen }
		end
	end
	table.sort(out, function(a, b)
		if (a.gen or false) ~= (b.gen or false) then return not a.gen end
		return a.label < b.label
	end)
	return out
end
function VS.GetRotationPick()
	-- WoW Forever: the rotation that runs (the picked variant, else the class rotation itself), never nil: there's no
	-- "Automatic" there
	if IS_FOREVER then
		local _, classFile = UnitClass("player")
		local p = VoidSequencerCharDB and VoidSequencerCharDB.rotPick and VoidSequencerCharDB.rotPick.forever
		return p or (classFile and ("FOREVER_" .. classFile))
	end
	local i = GetSpecialization and GetSpecialization()
	local specID = i and GetSpecializationInfo(i)
	return specID and VoidSequencerCharDB and VoidSequencerCharDB.rotPick and VoidSequencerCharDB.rotPick[specID]
end

-- "Unholy:San'layn" -> "Unholy (San'layn)" for chat and the options panel.
local function specLabel(key)
	-- a rotation with its own label ("Paladin: tank (WoW Forever)")
	local d = DEFAULTS[key]
	if d and d.label then return d.label end
	-- "FOREVER_HUNTER" reads "Hunter (WoW Forever)"; "Unholy:San'layn" reads "Unholy (San'layn)"
	local cls = tostring(key):match("^FOREVER_(%u+)$")
	if cls then return cls:sub(1, 1) .. cls:sub(2):lower() .. " (WoW Forever)" end
	return (tostring(key):gsub("^([^:]+):(.+)$", "%1 (%2)"))
end
VS.SpecLabel = specLabel

-- deep-copy a sequence (list of {spell,...} steps) so SV never aliases a default.
local function copySeq(src)
	local out = {}
	for i, step in ipairs(src) do
		local s = {}
		for j, spell in ipairs(step) do s[j] = spell end
		out[i] = s
	end
	return out
end

-- Build one modifier's /cast line. Abilities in CONDITIONALS (heals/externals)
-- keep their targeting (mouseover the hovered frame, then target, then self) with
-- the modifier injected into every clause; everything else is a plain self-cast
-- under the held modifier. Empty slot -> nil (skipped).
local function modCast(mod, spell)
	if not spell or spell == "" then return nil end
	local cond = CONDITIONALS[spell]
	if cond and cond ~= "" then
		return "/cast " .. cond:gsub("%[", "[mod:" .. mod .. ",") .. spell
	end
	return "/cast [mod:" .. mod .. "]" .. spell
end

-- Global modifier prepends, applied to EVERY step so a held modifier fires its
-- assigned ability at any point in the rotation. Assignments live in
-- VoidSequencerDB.mods ({alt=,ctrl=,shift=}), seeded per spec + rebindable in the
-- options panel's modifier pickers. No modifier held -> the [mod:*] lines fail
-- and fall through to the real rotation.
-- Your own rotation for this spec when one is picked (MyRotations.lua), else nil: the suggested one runs.
-- VS.mineSlot = the spec / Forever class it belongs to, set by ApplySpec.
local function mine()
	return VS.Mine and VS.mineSlot and VS.Mine.Active(VS.mineSlot) or nil
end
-- the Alt / Ctrl / Shift casts that run: your own rotation's, else the suggested one's
local function curMods()
	local my = mine()
	if my then my.mods = my.mods or {}; return my.mods end
	return VoidSequencerDB and VoidSequencerDB.mods or {}
end

-- A rotation's modsFallback = { ctrl = "Divine Protection" }: while the seeded Ctrl spell (Templar's Bulwark, a
-- level-25 talent) isn't learned yet, the slot casts the fallback instead. Only when the slot still holds the
-- rotation's own pick (one you chose yourself is never swapped). The macros are rebuilt on SPELLS_CHANGED, so the
-- slot moves to the real spell by itself the moment you learn it.
local function modSpell(mod, spell)
	local d = DEFAULTS[currentSpec]
	local fb = d and d.modsFallback and d.modsFallback[mod]
	if not fb or not spell or not (d.mods and d.mods[mod] == spell) or mine() then return spell end
	local info = C_Spell.GetSpellInfo(spell)
	local id = info and info.spellID
	local known = id and ((C_SpellBook.IsSpellKnownOrInSpellBook and C_SpellBook.IsSpellKnownOrInSpellBook(id))
		or (not C_SpellBook.IsSpellKnownOrInSpellBook and C_SpellBook.IsSpellKnown(id)))
	return known and spell or fb
end

local function modPrefix()
	local m = curMods()
	local lines = {}
	for _, mod in ipairs({ "alt", "ctrl", "shift" }) do
		local c = modCast(mod, modSpell(mod, m[mod]))
		if c then lines[#lines + 1] = c end
	end
	if #lines == 0 then return "" end
	return table.concat(lines, "\n") .. "\n"
end

-- Toggle/stance/form/aura abilities that CANCEL when re-cast. A blind spam that
-- loops back onto one of these while it's already active would toggle it OFF --
-- e.g. re-casting Voidform/Shadowform drops you out of form, which is exactly the
-- "must be in Shadowform" errors seen in a +10 log (23x). The "!" force
-- anchor makes the game turn the form ON but never OFF. Harmless on non-toggle
-- spells (a no-op there), so this list is safe to keep broad. Injected in
-- stepToMacro so the DEFAULTS arrays stay pure spell names (CONDITIONALS + any
-- future icon rendering keep matching).
local TOGGLE_SPELLS = {
	["Shadowform"] = true, ["Voidform"] = true,
	["Bear Form"] = true, ["Cat Form"] = true, ["Moonkin Form"] = true,
	["Stealth"] = true, ["Prowl"] = true, ["Metamorphosis"] = true,
}

-- A /castsequence stalls for good on a spell you don't have (a talent you skipped, a
-- spell you only get later while leveling), so its unknown spells are left out of the
-- macro. Only once the spellbook has loaded -- before that nothing is trimmed -- and the
-- macros are rebuilt when your spells change (SPELLS_CHANGED). Talent overrides count
-- as known (Gloomblade over Backstab).
-- Buttons that only exist while a buff transforms another spell (DB2 aura 332 targets).
-- Out of combat, when the macros are rebuilt, the game calls them unknown, so they're
-- never trimmed. Generated rotations use the base button instead.
local TRANSFORMS = { ["Void Volley"] = true, ["Rushing Wind Kick"] = true }
local function knownForMacro(name)
	if TRANSFORMS[name] then return true end
	local info = C_Spell.GetSpellInfo(name)
	local id = info and info.spellID
	if not id then return false end
	if C_SpellBook.IsSpellKnownOrInSpellBook then return C_SpellBook.IsSpellKnownOrInSpellBook(id) and true or false end
	return C_SpellBook.IsSpellKnown(id) and true or false
end
local function spellbookReady()
	return C_SpellBook.GetNumSpellBookSkillLines and (C_SpellBook.GetNumSpellBookSkillLines() or 0) > 0
end
-- The PvP rotation for this spec right now: the first d.pvpWhen entry whose spell you know (a talent set that teaches
-- it: the rogue's Hemorrhage), else d.pvp. Before the spellbook has loaded: d.pvp (the rebuild on SPELLS_CHANGED
-- picks again).
function VS.PvpRotation(d)
	if not d then return nil end
	if d.pvpWhen and spellbookReady() then
		for _, alt in ipairs(d.pvpWhen) do
			if alt.spell and knownForMacro(alt.spell) then return alt.seq end
		end
	end
	return d.pvp
end
-- The PvP rotation's AoE version (d.pvpAoe): the PvP rotation with d.pvpAoe.spell on its own step, once that spell is
-- known and the PvP rotation doesn't cast it already; else nil (no AoE flip in PvP).
function VS.PvpAoeRotation(d)
	local pa = d and d.pvpAoe
	local base = pa and VS.PvpRotation(d)
	if not (base and #base > 0 and spellbookReady() and knownForMacro(pa.spell)) then return nil end
	for _, step in ipairs(base) do
		for _, sp in ipairs(step) do
			if type(sp) == "string" and sp:find(pa.spell, 1, true) then return nil end
		end
	end
	local out = {}
	for i, step in ipairs(base) do
		out[#out + 1] = step
		if i == (pa.after or 1) then out[#out + 1] = { pa.spell } end
	end
	return out
end
-- The dungeon (ST / AoE) rotation a talent set brings with it: the first d.dungeonWhen entry whose spell you know (the
-- rogue's Mutilate set), else nil = the saved ST / AoE lists. Like d.pvpWhen; checked on every rebuild.
function VS.DungeonRotation(d)
	if not (d and d.dungeonWhen and spellbookReady()) then return nil end
	for _, alt in ipairs(d.dungeonWhen) do
		if alt.spell and knownForMacro(alt.spell) then return alt end
	end
	return nil
end
-- The Farming activity's rotation (d.farm), once its talent set is in (d.farmNeeds known), else nil.
function VS.FarmRotation(d)
	if not (d and d.farm) then return nil end
	if d.farmNeeds and not (spellbookReady() and knownForMacro(d.farmNeeds)) then return nil end
	return d.farm
end
local function trimSequence(line)
	local body = line:match("^/castsequence%s+(.*)$")
	if not body or not spellbookReady() then return line end
	local opts = {}
	while true do   -- leading options: [conditions] and reset=...
		local o = body:match("^(%b[])%s*") or body:match("^(reset=%S+)%s*")
		if not o then break end
		opts[#opts + 1] = o
		body = body:sub(#o + 1):gsub("^%s+", "")
	end
	-- ";" alternatives / further [conditions]: syntax this trimmer doesn't parse -> as-is
	if body:find("[;%[]") then return line end
	local keep, real = {}, false
	for part in body:gmatch("[^,]+") do
		local s = strtrim(part)
		if s == "null" then
			keep[#keep + 1] = s
		elseif s ~= "" and knownForMacro((s:gsub("^!", ""))) then
			keep[#keep + 1] = s
			real = true
		end
	end
	if not real then return nil end
	opts[#opts + 1] = table.concat(keep, ", ")
	return "/castsequence " .. table.concat(opts, " ")
end

-- One step (priority list of spells) -> one macro block string.
-- channelGuard specs (casters) get a [nochanneling] prefix on every rotation cast, so a
-- press mid-channel (e.g. Mind Flay / Void Torrent) can't clip it -- it no-ops until the
-- channel ends. Does NOT protect hardcasts (no macro conditional exists for those; they
-- still need press-at-cadence). Held-modifier lines are left unguarded so you can always
-- panic-cast a defensive during a channel. Read live from DEFAULTS, so it applies on a
-- plain /reload (no re-seed needed).
local function stepToMacro(step)
	local d = DEFAULTS[currentSpec]
	local guard = (d and d.channelGuard) and "[nochanneling]" or ""
	-- Per-spec targeting (d.cond) wins over the shared CONDITIONALS table.
	local function condFor(spell) return (d and d.cond and d.cond[spell]) or CONDITIONALS[spell] or "" end
	-- Guard EVERY clause: "[@mouseover,help][help]" with only the first guarded still
	-- cast through the second clause mid-channel (Tranquility / Convoke clipped).
	local function guarded(cond)
		if guard == "" then return cond end
		return (cond ~= "") and cond:gsub("%[", "[nochanneling,") or guard
	end
	local lines = {}
	local daggerMH = MainHandIsDagger()
	local firstHeal
	for _, tagged in ipairs(step) do
		local spell = untag(tagged)
		if spell == nil then
			-- left out: tagged for the other kind of main hand ([dagger] / [nodagger])
		elseif daggerMH and NO_DAGGER_MH[spell] then
			-- left out: fails with a dagger in the main hand
		elseif not daggerMH and DAGGER_MH_ONLY[spell] then
			-- left out: needs a dagger in the main hand (Ambush, Backstab)
		elseif spell and spell:sub(1, 1) == "/" then
			-- Raw macro line (e.g. "/castsequence reset=combat Seal of X, Judgement"):
			-- passed through as-is, for things a plain /cast list can't express
			-- (a castsequence minus the spells you don't have yet).
			local line = trimSequence(spell)
			if line then lines[#lines + 1] = line end
		elseif spell and spell ~= "" and spellbookReady() and not knownForMacro(spell) then
			-- left out: not learned yet (leveling) or not talented. SPELLS_CHANGED rebuilds
			-- the macros, so it joins the rotation the moment you learn it.
		elseif spell and spell ~= "" then
			local cond = condFor(spell)
			if not firstHeal and cond:find("help", 1, true) then firstHeal = spell end
			local force = TOGGLE_SPELLS[spell] and "!" or ""   -- ensure-on, never toggle-off
			lines[#lines + 1] = "/cast " .. guarded(cond) .. force .. spell
		end
	end
	-- Healer specs: nobody friendly hovered and no target at all -> heal yourself. The
	-- /stopmacro keeps a failed hovered heal (out of range) or a target from ending up on you.
	if d and d.healSelfLast and firstHeal then
		lines[#lines + 1] = "/stopmacro [@mouseover,help,nodead][exists]"
		lines[#lines + 1] = "/cast " .. guarded("[@player]") .. firstHeal
	end
	-- second value: how many casts the step has left (0 = every spell in it is unknown)
	return modPrefix() .. table.concat(lines, "\n"), #lines
end

-- Live sequence accessor (reads straight from SV; the editor mutates these).
-- The solo version of the Dungeon rotation (d.solo: the Forever Combat rogue's Cheap Shot + Kidney Shot), when you're not
-- in a group; nil otherwise. Rebuilt on GROUP_ROSTER_UPDATE.
function VS.SoloRotation(d)
	if not (d and d.solo) or IsInGroup() then return nil end
	return d.solo
end
-- keys: what VoidBars' suggested keys should see (the group rotation: Kidney Shot stays on your own key, solo too)
local function seqFor(mode, keys) -- mode == "AOE" or "ST"
	local my = mine()
	if my then return mode == "AOE" and my.aoe or my.st end
	-- a talent set that brings its own dungeon rotation (the rogue's Mutilate set)
	local alt = VS.DungeonRotation(DEFAULTS[currentSpec])
	if alt then return mode == "AOE" and alt.aoe or alt.st end
	local solo = not keys and VS.SoloRotation(DEFAULTS[currentSpec])
	if solo then return mode == "AOE" and solo.aoe or solo.st end
	if mode == "AOE" then return VoidSequencerDB.seqAOE else return VoidSequencerDB.seqST end
end

-- WoW macros cap at 255 chars. If a Priority-mode macro overflows, drop the trailing
-- (lowest-priority) /cast lines so it stays a valid macro instead of truncating mid-line.
local function capMacro(text)
	if #text <= 255 then return text end
	local out, total = {}, 0
	for line in (text .. "\n"):gmatch("([^\n]*)\n") do
		if total + #line + 1 > 255 then break end
		out[#out + 1] = line
		total = total + #line + 1
	end
	return table.concat(out, "\n")
end

-- Priority mode: collapse a mode to a SINGLE step holding every ability in priority
-- order. The engine casts the first CASTABLE spell in the current step, and with one
-- step there's no counter to race -- each press just fires your best available ability,
-- so mashing is harmless. Uses an explicit DEFAULTS[spec].priST / priAOE where defined,
-- else flattens the editor sequence (first occurrence = highest priority).
local function priorityList(mode)
	local d = not VS.unsupportedSpec and DEFAULTS[currentSpec]   -- never Unholy's list on another class
	local explicit = d and (mode == "AOE" and d.priAOE or d.priST)
	if explicit then return explicit end
	local seen, out = {}, {}
	for _, step in ipairs(seqFor(mode) or {}) do
		for _, sp in ipairs(step) do
			if sp and sp ~= "" and not seen[sp] then seen[sp] = true; out[#out + 1] = sp end
		end
	end
	return out
end

-- Steps to load for a mode: one flat priority step when Priority mode is on, else the
-- full timed sequence.
local function seqOrPriority(mode)
	-- Priority mode (one step holding every spell) is gone: a press makes ONE on-GCD try,
	-- so it only ever tried the first spell (memory wow-macro-ongcd-fail-blocks).
	return seqFor(mode)
end

-- ---------------------------------------------------------------------------
-- Secure casting button + step-advancing wrap-script.
-- ---------------------------------------------------------------------------
-- Secure setup. TWO things are essential (the standard one-button-addon pattern):
--   1. BOTH templates: SecureActionButtonTemplate + SecureHandlerBaseTemplate.
--   2. The macro strings live in the button's SECURE restricted environment
--      (loaded via :Execute), NOT as insecure attributes. A macrotext set from a
--      secure value can run /cast; one derived from an insecure attribute gets
--      the protected cast BLOCKED (the "/startattack works, /cast doesn't" bug).
local btn = CreateFrame("Button", "VoidSeqButton", nil, "SecureActionButtonTemplate,SecureHandlerBaseTemplate")
-- Register BOTH up and down: depending on the cast-on-key-down/up cvar, the
-- protected cast fires on the up event. Registering only Down ran the macro
-- (/startattack) but never delivered the cast. A "stepped" gate in the snippet
-- prevents the down+up pair from double-advancing. (RegisterForClicks is in the
-- whenSecure step below.)
-- A /reload in the middle of a fight runs this file under combat lockdown, where every
-- secure setup step below is blocked: attributes, WrapScript, frame refs and state
-- drivers all go through protected attribute sets (ADDON_ACTION_BLOCKED here, seen
-- 2026-11-07 in a dungeon) and key 1 stayed dead all session. whenSecure runs a setup
-- step now, or in order the moment combat ends.
local secureQueue
local function whenSecure(fn)
	if not InCombatLockdown() then fn() return end
	if not secureQueue then
		secureQueue = {}
		local w = CreateFrame("Frame")
		w:RegisterEvent("PLAYER_REGEN_ENABLED")
		w:SetScript("OnEvent", function(self)
			self:UnregisterAllEvents()
			local q = secureQueue
			secureQueue = nil
			for _, f in ipairs(q) do f() end
			print("|cffcc66ffVoidSequencer|r: set up now that combat is over.")
		end)
	end
	secureQueue[#secureQueue + 1] = fn
end
whenSecure(function()
	btn:RegisterForClicks("AnyUp", "AnyDown")
	btn:SetAttribute("type", "macro")
	btn:SetAttribute("step", 1)
end)

-- Load steps into the SECURE environment using Lua LONG-STRING brackets
-- ([=======[ ... ]=======]). Long strings preserve real
-- newlines verbatim with NO escaping — which is the whole fix. (%q and manual
-- escaping both mangled the multi-line macro down to just its first line.) The
-- 7 equals signs ensure a "]" inside "[mod:shift]" can't close the string early.
local function loadTable(name, seq, numVar, lines, noAttack, fallback)
	lines[#lines + 1] = name .. " = newtable()"
	-- /startattack prepended for melee auto-attack; long-string embedding
	-- preserves real newlines (see the recipe — %q mangles them). Each step
	-- is GENERATED from its spell list here, so editor changes flow straight in.
	-- Healer loops skip it: with a friendly hovered/targeted it errors "nothing to
	-- attack" on every press (Resto, 2026-10-27); their cat loop keeps it.
	-- Steps whose spells you don't have yet are skipped, so a leveling character presses
	-- only what it knows (no dead presses); the rest keep their order and share.
	local kept = {}
	for i = 1, #seq do
		local body, casts = stepToMacro(seq[i])
		if casts > 0 then kept[#kept + 1] = body end
	end
	-- A low-level character may know only one or two of the rotation's spells: then the
	-- class's leveling buttons (d.fallback, generated rotations) fill in, the known ones
	-- only. At max level the rotation is all known and these never load.
	if #kept < 3 and fallback then
		for _, spell in ipairs(fallback) do
			local body, casts = stepToMacro({ spell })
			if casts > 0 and not (C_Spell.IsSpellPassive and C_Spell.IsSpellPassive(spell)) then kept[#kept + 1] = body end
		end
	end
	if #kept == 0 then   -- nothing known (spellbook not loaded yet): the full list as-is
		for i = 1, #seq do kept[i] = (stepToMacro(seq[i])) end
	end
	-- A spec's macroHead replaces the /startattack line (FOREVER_ROGUE: /startattack only
	-- when not stealthed; a swing would break Stealth before the [stealth] opener ran).
	-- Until the spec's opener is learned (Cheap Shot, level 26) there's nothing to open
	-- with: plain /startattack, and the [nostealth] guard comes off so key 1 attacks from
	-- Stealth instead of doing nothing.
	local dSpec = DEFAULTS[currentSpec]
	local attack, noGuard, tail = "/startattack\n", false, ""
	-- opener: one spell or a list (any of them ready counts); a dagger-only one (Ambush)
	-- counts only with a dagger in the main hand
	local function openerReady(o)
		if type(o) == "table" then
			for _, s in ipairs(o) do if openerReady(s) then return true end end
			return false
		end
		if DAGGER_MH_ONLY[o] and not MainHandIsDagger() then return false end
		return knownForMacro(o)
	end
	local my = mine()
	if my then
		-- your own rotation: its own "every press" lines, exactly as you wrote them (none = nothing before the step)
		attack = (my.head and my.head ~= "") and (my.head .. "\n") or ""
		-- the class safety line stays (Forever Rogue: /stopattack [stealth], so a queued auto-attack never breaks Stealth)
		if dSpec and dSpec.macroTail then tail = "\n" .. dSpec.macroTail end
	elseif dSpec and dSpec.macroHead then
		if not dSpec.opener or openerReady(dSpec.opener) then
			attack = dSpec.macroHead
			-- Last line, so if a macro ever runs long capMacro drops this one first.
			if dSpec.macroTail then tail = "\n" .. dSpec.macroTail end
		else
			noGuard = true
		end
	end
	for i, body in ipairs(kept) do
		if noGuard then body = (body:gsub("%[nostealth%] ", "")) end
		local head = noAttack and "" or attack
		local macro = head .. body .. tail
		if #macro > 255 and modPrefix() ~= "" and body:sub(1, #modPrefix()) == modPrefix() then
			macro = head .. body:sub(#modPrefix() + 1) .. tail   -- the rotation line wins over held-key extras
		end
		macro = capMacro(macro)
		lines[#lines + 1] = name .. "[" .. i .. "] = [=======[" .. macro .. "]=======]"
	end
	lines[#lines + 1] = numVar .. " = " .. #kept
end

-- Rebuild the secure macro tables from the SV sequences. MUST run out of combat
-- (btn:Execute writes the restricted env); queues to PLAYER_REGEN_ENABLED if
-- locked down. Single "apply my edits" entry point used by the options editor.
local seqDirty = false
local loadedText
-- onlyIfChanged: skip when the macros come out the same (SPELLS_CHANGED fires often).
local function LoadSequences(onlyIfChanged)
	local lines = {}
	local d = DEFAULTS[currentSpec]
	-- your own rotation runs exactly as built: its own "every press" lines, no filled-in leveling buttons,
	-- no PvP or form loop from the suggested one
	local my = mine() and true or false
	local noAttack = not my and d and d.healSelfLast   -- healer loops: no /startattack
	local fb = not my and d and d.fallback
	loadTable("macrosST", seqOrPriority("ST"), "numST", lines, noAttack, fb)
	loadTable("macrosAOE", seqOrPriority("AOE"), "numAOE", lines, noAttack, fb)
	-- PvP: a third mode only for specs that define one (d.pvp, defaults only, not edited). d.pvpWhen: a PvP rotation
	-- for when a spell is known (the rogue's Hemorrhage set), checked each rebuild (SPELLS_CHANGED after a respec).
	local pvpSeq = not my and d and VS.PvpRotation(d)
	loadTable("macrosPVP", pvpSeq or {}, "numPVP", lines, noAttack)
	-- its AoE version (d.pvpAoe: the Combat rogue's Blade Flurry), run in PvP while the switch is on AoE
	local pvpAoeSeq = not my and d and VS.PvpAoeRotation(d)
	loadTable("macrosPVPAOE", pvpAoeSeq or {}, "numPVPAOE", lines, noAttack)
	-- Farming: the rogue's farming activity (d.farm), once its talent set is in (see VS.FarmRotation)
	local farmSeq = not my and d and VS.FarmRotation(d)
	loadTable("macrosFARM", farmSeq or {}, "numFARM", lines, noAttack)
	-- Optional form loop (d.formLoop = { rule = "<conditions> form; ...", seq = {...} }):
	-- the click snippet runs it when the rule says "form" (Resto: Cat Form, no friendly hovered).
	local fl = not my and d and d.formLoop
	loadTable("macrosFORM", (fl and fl.seq) or {}, "numFORM", lines)
	lines[#lines + 1] = "formRule = " .. ((fl and fl.rule) and ("[=======[" .. fl.rule .. "]=======]") or "nil")
	local text = table.concat(lines, "\n")
	if onlyIfChanged and text == loadedText then return end
	if InCombatLockdown() then seqDirty = true; return end
	loadedText = text
	btn:Execute(text)
	-- The activities this rotation offers right now (PvP; Farming once its talent set is in). The saved pick is kept
	-- when one goes away (a respec): key 1 runs Dungeon meanwhile, and the pick comes back with the talent set.
	-- ready: whether the spellbook could be checked (before it loads, the saved activity stands as it is; once it
	-- loads, an activity the talent set doesn't offer drops to Dungeon), so that change refreshes too (Codex 12-05)
	-- oneDungeon: the Dungeon rotation the talent set brings has no AoE version (the rogue's Mutilate set: no Blade
	-- Flurry, the same loop on packs; the user, 12-05: "i dont think im aoe with daggers am i"). The switch then says
	-- just "Dungeon" and left-click doesn't flip a mode that changes nothing ("noaoe" on the key, read by the switch).
	local dalt = not my and d and VS.DungeonRotation(d)
	local old = VS.acts
	VS.acts = {
		pvp = (pvpSeq and #pvpSeq > 0) and true or false,
		farm = (farmSeq and #farmSeq > 0) and true or false,
		farmDefined = (not my and d and d.farm) and true or false,
		ready = spellbookReady(),
		oneDungeon = (dalt and dalt.st == dalt.aoe) and true or false,
		pvpAoe = (pvpAoeSeq and #pvpAoeSeq > 0) and true or false,
		-- Raid (the user, 12-14: "my primary talents is for sub for raid, we dont have a button for it"): key 1 runs the
		-- Dungeon rotation of the talents you're on (Subtlety's is the raid one), with its ST / AoE; the point is
		-- VoidBars' own Raid setup (its keys, gear and talent set). Offered with PvP / Farming, only when VoidBars has it.
		-- Also kept once picked or once VoidBars has a Raid setup (Astra 12-17: a Frost mage's first Raid pick put the
		-- Arcane talents on, whose rotation has no PvP / Farming, and Raid dropped back to Dungeon)
		raid = ((pvpSeq and #pvpSeq > 0) or (not my and d and d.farm) or VS.RaidKept()) and VS.RaidSetup() or false,
	}
	-- the Forever rogue (rev 13): entering Stealth puts key 1 back on press 1, its opener (read by the click snippet)
	btn:SetAttribute("stealthreset", (not my and d and d.stealthReset) and true or false)
	btn:SetAttribute("noaoe", VS.acts.oneDungeon)
	btn:SetAttribute("pvpaoe", VS.acts.pvpAoe)
	if VS.RefreshSwitch and not (old and old.pvp == VS.acts.pvp and old.farm == VS.acts.farm
		and old.farmDefined == VS.acts.farmDefined and old.ready == VS.acts.ready
		and old.oneDungeon == VS.acts.oneDungeon and old.pvpAoe == VS.acts.pvpAoe and old.raid == VS.acts.raid) then
		VS.RefreshSwitch()
	end
	btn:SetAttribute("step", 1)
	btn:SetAttribute("fstep", 1)
	btn:SetAttribute("stepped", false)
end

-- Pre-click secure snippet: set this press's macro from the secure table, then
-- advance. The "stepped" gate stops the down+up pair from double-advancing,
-- while leaving the macro set for whichever event the cast-key cvar fires on.
whenSecure(function() btn:WrapScript(btn, "OnClick", [[
	if self:GetAttribute("stepped") then
		self:SetAttribute("stepped", false)
		return
	end
	-- [channeling] advance-gate: while channeling (Mind Flay / Void Torrent), do
	-- NOT advance the index. The [nochanneling] macro no-ops the cast anyway, so
	-- without this every press during a ~3s channel BURNS a step (skips ahead).
	-- Holding the index means auto-spamming through a channel lands on the CORRECT
	-- next step the instant it ends -- kills the 3-4s channel stalls on long channels.
	-- "vschan" is set SECURELY by RegisterStateDriver below (no taint; same tech
	-- as action-bar paging). This does nothing to a slow presser; it makes fast
	-- spam channel-safe.
	local chan = self:GetAttribute("state-vschan")
	if chan == 1 or chan == "1" then
		return
	end
	-- Form loop (Resto cat weaving): in Cat Form and NOT hovering a friendly frame, run
	-- the cat loop on its own step counter. Hovering a friendly falls through to the heal
	-- loop, whose heal drops you out of cat. formRule / macrosFORM come from LoadSequences.
	if formRule and numFORM and numFORM > 0 and SecureCmdOptionParse(formRule) == "form" then
		local fs = self:GetAttribute("fstep") or 1
		if fs > numFORM then fs = 1 end
		self:SetAttribute("type", "macro")
		self:SetAttribute("macrotext", macrosFORM[fs])
		self:SetAttribute("stepped", true)
		fs = fs + 1
		if fs > numFORM then fs = 1 end
		self:SetAttribute("fstep", fs)
		return
	end
	-- pick the rotation: the activity (PvP / Farming), else Dungeon's Single Target or AoE
	local aoe = self:GetAttribute("aoe")
	local macros = aoe and macrosAOE or macrosST
	local n = aoe and numAOE or numST
	local act = self:GetAttribute("act")
	if act == "pvp" and aoe and numPVPAOE and numPVPAOE > 0 then
		macros, n = macrosPVPAOE, numPVPAOE
	elseif act == "pvp" and numPVP and numPVP > 0 then
		macros, n = macrosPVP, numPVP
	elseif act == "farm" and numFARM and numFARM > 0 then
		macros, n = macrosFARM, numFARM
	end
	if not macros or not n or n < 1 then return end
	local step = self:GetAttribute("step") or 1
	if step > n then step = 1 end
	-- The Forever rogue (rev 13): the first press after entering Stealth is press 1 (Ambush from behind; press 2 is
	-- Cheap Shot for when you're in front), not wherever the last fight left the counter. Stealth is read right here
	-- (a state driver lags up to a frame); "wasstealth" says this Stealth already had its first press, so only that one
	-- resets. VoidSeqStealthWatch (below) clears it when Stealth ends, also with no press after (an Ambush that
	-- killed the mob), so the next Stealth starts on press 1 again (Codex review 12-16).
	if self:GetAttribute("stealthreset") then
		local inStealth = SecureCmdOptionParse("[stealth] 1; 0") == "1"
		if inStealth and not self:GetAttribute("wasstealth") then step = 1 end
		self:SetAttribute("wasstealth", inStealth)
	end
	self:SetAttribute("type", "macro")
	self:SetAttribute("macrotext", macros[step])
	self:SetAttribute("stepped", true)
	step = step + 1
	if step > n then step = 1 end
	self:SetAttribute("step", step)
]]) end)

-- [channeling] state driver: sets btn's SECURE "vschan" attribute to "1" while
-- channeling, "0" otherwise, updated by the game even in combat. Read by the
-- OnClick gate above so spamming through a channel doesn't burn/skip steps.
-- State drivers are the canonical secure mechanism -- no taint, no insecure
-- clock feeding the button (that was the blocked path). Registered out of combat.
whenSecure(function() RegisterStateDriver(btn, "vschan", "[channeling] 1; 0") end)
-- The rogue's stealthreset (the click snippet above): when Stealth ends, clear key 1's "this Stealth had its first press"
-- mark, whether or not a press came after (an Ambush that killed). A secure state handler, so it works in combat.
local stealthWatch = CreateFrame("Frame", "VoidSeqStealthWatch", UIParent, "SecureHandlerStateTemplate")
whenSecure(function()
	stealthWatch:SetFrameRef("seq", btn)
	-- words, not 1 / 0: the driver turns numbers into numbers (tonumber), so "0" would never match (Codex 12-16).
	-- UPDATE_STEALTH makes the driver look on the next frame, so the clear comes a frame after Stealth ends.
	stealthWatch:SetAttribute("_onstate-vsstealth", [[
		if newstate == "off" then self:GetFrameRef("seq"):SetAttribute("wasstealth", false) end
	]])
	RegisterStateDriver(stealthWatch, "vsstealth", "[stealth] on; off")
end)

-- ---------------------------------------------------------------------------
-- ST/AoE mode toggle. A clickable SECURE handler button that flips the "aoe"
-- attribute on the cast button — works in combat (hardware click + secure
-- snippet manipulating a ref'd frame's attribute). NOT a held modifier.
-- ---------------------------------------------------------------------------
local toggle = CreateFrame("Button", "VoidSeqToggle", UIParent, "SecureHandlerBaseTemplate,UIPanelButtonTemplate")
whenSecure(function()
toggle:RegisterForClicks("AnyUp")
SecureHandlerSetFrameRef(toggle, "seq", btn)
SecureHandlerWrapScript(toggle, "OnClick", toggle, [[
	-- Left-click (and the mode switch key): Single Target <-> AoE, in Dungeon, and in PvP when its rotation has an AoE
	-- version (the Combat rogue's Blade Flurry, 12-14). Farming has one rotation; there, and on a right-click, the click
	-- opens the activity menu instead (PostClick, out of combat).
	if button ~= "LeftButton" then return end
	local seq = self:GetFrameRef("seq")
	local act = seq:GetAttribute("act")
	if act == "pvp" then
		if not seq:GetAttribute("pvpaoe") then return end
	elseif act and act ~= "" and act ~= "raid" then
		return
	elseif seq:GetAttribute("noaoe") then
		return   -- a Dungeon rotation with no AoE version (Mutilate)
	end
	seq:SetAttribute("aoe", not seq:GetAttribute("aoe"))
]])
end)

-- The button shows what you are CURRENTLY in (not what it switches to). A rotation with activities (PvP, Farming)
-- names the activity: "Dungeon: AoE", "PvP", "Farming"; any other keeps the plain "Single Target" / "AoE mode".
local function hasActivities()
	local a = VS.acts
	return a and (a.pvp or a.farmDefined) and true or false
end
local function modeLabel(aoe, act)
	if act == "pvp" and VS.acts and VS.acts.pvpAoe then
		return aoe and "|cffff4040PvP|r: |cffffaa00AoE|r" or "|cffff4040PvP|r: |cff55ff55ST|r"
	end
	if act == "pvp" then return "|cffff4040PvP|r" end
	if act == "farm" then return "|cffffd700Farming|r" end
	if act == "raid" then
		if VS.acts and VS.acts.oneDungeon then return "|cffff8000Raid|r" end
		return aoe and "|cffff8000Raid|r: |cffffaa00AoE|r" or "|cffff8000Raid|r: |cff55ff55ST|r"
	end
	if hasActivities() and VS.acts.oneDungeon then return "|cff55ff55Dungeon|r" end
	if hasActivities() then return aoe and "Dungeon: |cffffaa00AoE|r" or "Dungeon: |cff55ff55ST|r" end
	return aoe and "|cffffaa00AoE mode|r" or "|cff55ff55Single Target|r"
end

-- ---------------------------------------------------------------------------
-- Error-spam suppression. A one-button priority stack constantly attempts
-- abilities that aren't usable yet (Soul Reaper out of execute, cooldowns,
-- resource gaps) — each failed /cast throws a red "you can't do that" message.
-- Filter the known cast-failure spam from the error frame. Cosmetic only; the
-- secure cast path is untouched.
-- ---------------------------------------------------------------------------
local ERR_FILTER = {}
for _, k in ipairs({
	"ERR_ABILITY_COOLDOWN", "ERR_SPELL_COOLDOWN", "ERR_OUT_OF_RUNIC_POWER",
	"ERR_OUT_OF_RUNES", "ERR_OUT_OF_ENERGY", "ERR_OUT_OF_FOCUS",
	"SPELL_FAILED_NOT_READY", "SPELL_FAILED_SPELL_IN_PROGRESS",
	"SPELL_FAILED_BAD_TARGETS", "SPELL_FAILED_BAD_IMPLICIT_TARGETS",
	"SPELL_FAILED_OUT_OF_RANGE", "ERR_OUT_OF_RANGE", "ERR_GENERIC_NO_TARGET",
	"SPELL_FAILED_UNIT_NOT_INFRONT", "ERR_GENERIC_NO_VALID_TARGETS",
	"SPELL_FAILED_TARGET_AURASTATE", "SPELL_FAILED_CASTER_AURASTATE",
	"SPELL_FAILED_MOVING", "SPELL_FAILED_NOT_BEHIND", "SPELL_FAILED_NOT_INFRONT",
	"SPELL_FAILED_NO_POWER", "ERR_NOT_ENOUGH_POWER",
}) do
	if _G[k] then ERR_FILTER[_G[k]] = true end
end
-- WoW Forever only: the Subtlety raid rotation's own Garrote press fails "must be in Stealth" outside Ghostly Strike's
-- 7 s (2026-12-10)
if IS_FOREVER and SPELL_FAILED_ONLY_STEALTHED then ERR_FILTER[SPELL_FAILED_ONLY_STEALTHED] = true end
-- ...but the Forever client shows it as "Must be in Stealth" (the user's first raid-rotation test, 2026-12-12: 9 of
-- them on screen; VoidDev's bindProbe logged the UI_ERROR_MESSAGE text), so that text is filtered too
if IS_FOREVER then ERR_FILTER["Must be in Stealth"] = true end
local _origAddMessage = UIErrorsFrame.AddMessage
UIErrorsFrame.AddMessage = function(self, msg, ...)
	if type(msg) == "string" and ERR_FILTER[msg] then return end
	return _origAddMessage(self, msg, ...)
end

-- ---------------------------------------------------------------------------
-- Cadence pacer. A green BORDER glow on the ST/AoE button that lights up when
-- you're OFF the global cooldown and not casting/channeling -- i.e. "a press
-- will LAND now." The step-cycler advances on EVERY press, so mashing faster
-- than the GCD skips steps; tapping in rhythm with the glow lands one cast per
-- press. The glow is a separate frame anchored TO (not parented INTO) the toggle
-- so it follows it without tainting the secure button. Toggle in the options.
-- ---------------------------------------------------------------------------
local GCD_SPELL = 61304  -- Blizzard's Global Cooldown spell: its cooldown IS the GCD
local function voidseq_onGCD()
	local info = C_Spell and C_Spell.GetSpellCooldown and C_Spell.GetSpellCooldown(GCD_SPELL)
	if info and (info.duration or 0) > 0 then
		return (info.startTime + info.duration) > GetTime()
	end
	return false
end

local pacer = CreateFrame("Frame", "VoidSeqPacer", UIParent, "BackdropTemplate")
-- MEDIUM (matching the toggle button), NOT HIGH -- HIGH made it float OVER full-
-- screen panels like the Great Vault. Sit just above the button in the same strata.
pacer:SetFrameStrata("MEDIUM")
pacer:SetFrameLevel(toggle:GetFrameLevel() + 5)
pacer:SetPoint("TOPLEFT", toggle, "TOPLEFT", -3, 3)
pacer:SetPoint("BOTTOMRIGHT", toggle, "BOTTOMRIGHT", 3, -3)
pacer:SetBackdrop({ edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 3 })
pacer:SetBackdropBorderColor(0.25, 1.0, 0.4, 0)   -- green, hidden until ready
pacer:Hide()

local function pacerEnabled()
	return not (VoidSequencerDB and VoidSequencerDB.pacer == false)
end

-- Show/run the glow ONLY IN COMBAT. Out of combat you're always off-GCD, so the
-- border would sit permanently lit over whatever's on screen (the reported bug:
-- an empty green box over the Great Vault). Hiding out of combat also stops the
-- OnUpdate from running while idle (hidden frames don't tick).
local function pacerRefresh()
	if pacerEnabled() and UnitAffectingCombat("player") then
		pacer:Show()
	else
		pacer:SetBackdropBorderColor(0.25, 1.0, 0.4, 0)
		pacer:Hide()
	end
end

pacer:SetScript("OnUpdate", function(self, elapsed)
	self._t = (self._t or 0) + elapsed
	if self._t < 0.04 then return end
	self._t = 0
	local busy = UnitCastingInfo("player") or UnitChannelInfo("player")
	-- no glow while the button itself is hidden (VoidBars hides it in skinned vehicles)
	local ready = toggle:IsVisible() and (not busy) and (not voidseq_onGCD())
	self:SetBackdropBorderColor(0.25, 1.0, 0.4, ready and 1 or 0)
end)

pacer:RegisterEvent("PLAYER_LOGIN")
pacer:RegisterEvent("PLAYER_REGEN_DISABLED")  -- entered combat
pacer:RegisterEvent("PLAYER_REGEN_ENABLED")   -- left combat
pacer:SetScript("OnEvent", function(_, event)
	VoidSequencerDB = VoidSequencerDB or {}
	if VoidSequencerDB.pacer == nil then VoidSequencerDB.pacer = true end
	pacerRefresh()
	-- the key light never takes the mouse in a fight (lockdown only starts after this event)
	if event == "PLAYER_REGEN_DISABLED" and VS.keyLight then
		VS.keyLight:EnableMouse(false)
		VS.keyLight.hint:Hide()
	end
end)

function VS.SetPacer(on)
	VoidSequencerDB = VoidSequencerDB or {}
	VoidSequencerDB.pacer = on and true or false
	pacerRefresh()
end
function VS.GetPacer() return not (VoidSequencerDB and VoidSequencerDB.pacer == false) end

-- ---------------------------------------------------------------------------
-- Key press light (a CurseForge request, 2026-11-27): a small square that lights while the
-- rotation key is down and stays lit for 1 second after the last press, so you can see at a
-- glance whether key 1 is still firing (between packs in Mythic+). Off by default. Its own
-- frame, never part of the secure button: it only hears the button's PostClick (insecure,
-- after the cast), which gets down = true on key down and false on key up.
-- Settings (per character): keyLight on/off, lightSize, lightColor {r,g,b}; position via VoidMove.
-- ---------------------------------------------------------------------------
local LIGHT_LINGER = 1.0
local LIGHT_COLOR = { 1, 0.82, 0 }   -- gold until the player picks one
local light = CreateFrame("Frame", "VoidSeqKeyLight", UIParent, "BackdropTemplate")
light:SetFrameStrata("MEDIUM")
light:SetSize(28, 28)
-- starts just right of the ST / AoE switch (mid-screen it sat under the options window; in game 2026-11-28)
light:SetPoint("LEFT", toggle, "RIGHT", 8, 0)
light:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 2 })
light:EnableMouse(false)   -- never eats a click in a fight; draggable only while the options are open
light:Hide()
light.hint = light:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
light.hint:SetPoint("TOP", light, "BOTTOM", 0, -2)
light.hint:SetText("drag me")
light.hint:Hide()
VS.keyLight = light

local lightHeld, lightLast = false, -10
local function lightRGB()
	local c = VoidSequencerDB and VoidSequencerDB.lightColor
	if type(c) == "table" and c[1] then return c[1], c[2], c[3] end
	return LIGHT_COLOR[1], LIGHT_COLOR[2], LIGHT_COLOR[3]
end
local function lightPaint(lit)
	local r, g, b = lightRGB()
	if lit then
		light:SetBackdropColor(r, g, b, 0.95)
		light:SetBackdropBorderColor(r, g, b, 1)
	else
		light:SetBackdropColor(0, 0, 0, 0.35)
		light:SetBackdropBorderColor(r, g, b, 0.45)
	end
end
-- runs only while lit: turns itself off once the key is up and the second has passed
local function lightTick(self, elapsed)
	self._t = (self._t or 0) + elapsed
	if self._t < 0.05 then return end
	self._t = 0
	local idle = GetTime() - lightLast
	if lightHeld and idle > 30 then lightHeld = false end   -- a lost key-up never sticks it on
	if not lightHeld and idle >= LIGHT_LINGER then
		lightPaint(false)
		self:SetScript("OnUpdate", nil)
	end
end
btn:HookScript("PostClick", function(_, _, down)
	if not light:IsShown() then return end
	lightLast = GetTime()
	-- a wheel notch has no key-up: each notch is one tap
	local k = VoidSequencerDB and VoidSequencerDB.key or ""
	lightHeld = (down and not k:find("MOUSEWHEEL")) and true or false
	lightPaint(true)
	light:SetScript("OnUpdate", lightTick)
end)

function VS.GetKeyLight() return VoidSequencerDB and VoidSequencerDB.keyLight and true or false end
-- shown when it's on and key 1 runs a rotation; the options panel makes it draggable
function VS.RefreshKeyLight(editing)
	if editing ~= nil then light.editing = editing end
	local db = VoidSequencerDB
	local on = db and db.keyLight and db.enabled and not VS.keyHeldEmpty and VS.HasRotation and VS.HasRotation()
	local size = tonumber(db and db.lightSize) or 28
	light:SetSize(size, size)
	light:EnableMouse(on and light.editing and not InCombatLockdown() and true or false)
	light.hint:SetShown(on and light.editing and true or false)
	-- on top of the options window while you place it; back among the action bars after
	light:SetFrameStrata((on and light.editing) and "FULLSCREEN_DIALOG" or "MEDIUM")
	if on then
		light:Show()
		if not light:GetScript("OnUpdate") then lightPaint(false) end
	else
		light:SetScript("OnUpdate", nil)
		light:Hide()
	end
end
function VS.SetKeyLight(on)
	VoidSequencerDB = VoidSequencerDB or {}
	VoidSequencerDB.keyLight = on and true or false
	VS.RefreshKeyLight()
end
function VS.SetKeyLightSize(size)
	VoidSequencerDB.lightSize = math.max(12, math.min(96, math.floor(tonumber(size) or 28)))
	VS.RefreshKeyLight()
end
function VS.SetKeyLightColor(r, g, b)
	VoidSequencerDB.lightColor = (r and { r, g, b }) or nil   -- nil = back to gold
	VS.RefreshKeyLight()
end
function VS.GetKeyLightColor() return lightRGB() end
function VS.ResetKeyLight()
	if VS.MoveReset then VS.MoveReset(light) end   -- forgets the saved spot too
end
-- dragged like every Void box; the spot is kept (VoidSequencerDB.positions.keyLight)
if VS.Move then
	VS.Move(light, { db = function() return VoidSequencerDB end, key = "keyLight", handle = false })
	if VS.MoveHandle then VS.MoveHandle(light, light) end
end

-- ---------------------------------------------------------------------------
-- Keybind handling. SetOverrideBindingClick must run out of combat; queue if
-- we're locked down and apply on PLAYER_REGEN_ENABLED.
-- ---------------------------------------------------------------------------
-- Vehicle pass-through. The rotation key is a REAL binding (SetBindingClick),
-- which outranks the action bar even inside a vehicle — so the key would fire the
-- rotation, not the vehicle's button. This secure state handler watches vehicle/
-- possess/override-bar/skyriding state and, while you're in one, sets a PRIORITY override
-- sending the key to ACTIONBUTTON1 (the vehicle's slot 1). Priority overrides
-- outrank the real binding, so the vehicle works; on exit the override clears and
-- the rotation key is itself again. Secure state driver -> works in combat too
-- (boss vehicles). HANDLE:SetBinding / ClearBindings verified in RestrictedFrames.lua.
local vehHandler = CreateFrame("Frame", "VoidSeqVehicle", UIParent, "SecureHandlerStateTemplate")
-- With VoidBars running, Blizzard's main bar is parked and no longer pages, so
-- ACTIONBUTTON1 would still fire the normal slot 1 ("can't attack while mounted").
-- Then the key goes to VoidBars' own bar-1 button 1, which does page (attribute
-- "voidbtn"). Seen in the VoidBars key log 2026-10-24.
whenSecure(function()
vehHandler:SetAttribute("_vsapply", [[
	self:ClearBindings()
	local key = self:GetAttribute("voidkey")
	if not key or key == "" or self:GetAttribute("state-vehicle") ~= "in" then return end
	local btn = self:GetAttribute("voidbtn")
	if btn and btn ~= "" then
		self:SetBindingClick(true, key, btn, "Keybind")
	else
		self:SetBinding(true, key, "ACTIONBUTTON1")
	end
]])
vehHandler:SetAttribute("_onstate-vehicle", [[ self:RunAttribute("_vsapply") ]])
-- [bonusbar:5] = skyriding: the main bar becomes the skyriding abilities, and key 1
-- has to be ability 1 (Surge Forward) instead of the attack rotation (2026-10-24).
-- That bar stays up after landing while still mounted, so on the ground with a live
-- hostile target key 1 is the rotation again: its cast dismounts and attacks
-- (2026-10-25; seen on a DK and a rogue: key 1 hit the skyriding slot, which
-- does nothing on the ground). On the ground with no target it stays the skyriding slot.
RegisterStateDriver(vehHandler, "vehicle",
	"[vehicleui][overridebar][possessbar] in; [bonusbar:5,flying] in; [bonusbar:5,harm,nodead] out; [bonusbar:5] in; out")
end)

-- Out of combat only. Re-runs the handler so a reload while already mounted (the
-- state fired before the key was known) or a VoidBars takeover takes effect now.
local function SyncVehicleKey()
	if InCombatLockdown() then return end
	local vb = _G.VoidBars
	local btn = vb and vb.blizzardHidden and _G.VoidBarsbar1Button1
	vehHandler:SetAttribute("voidbtn", btn and btn:GetName() or "")
	vehHandler:Execute([[ self:RunAttribute("_vsapply") ]])
end

local pendingKey
local pendingEnable
-- Push the saved ST/AoE mode to the secure button (+ the switch's label). The attribute
-- is protected in combat: deferred to PLAYER_REGEN_ENABLED then. Returns the mode.
local pendingMode
local pendingPlace   -- the switch's position, waiting for combat to end
-- ---------------------------------------------------------------------------
-- ACTIVITIES (the user, 2026-12-05: "dungeon, pvp and farming with the ability in dungeon to switch between st and
-- aoe ... clean, not confusing"). A rotation can offer more than one activity: Dungeon (always: its ST / AoE lists),
-- PvP (d.pvp / d.pvpWhen) and Farming (d.farm, once d.farmNeeds is known). The switch shows the one you're in;
-- left-click flips ST / AoE in Dungeon; right-click (or a click in PvP / Farming) picks the activity. Saved per
-- character as VoidSequencerDB.act ("pvp" | "farm" | nil = Dungeon); the secure button reads its "act" attribute.
-- VoidBars follows the activity: its Dungeon, PvP and Farming setups (keys 2-7, Shift 1-7, gear).
-- Replaces 1.4.x's third switch position (ST -> AoE -> PvP); a saved PvP mode carries over (VoidSequencerDB.pvp).
-- ---------------------------------------------------------------------------
local ACT_LABEL = { [""] = "Dungeon", pvp = "PvP", farm = "Farming", raid = "Raid" }
-- the activity in effect: the saved one while this rotation offers it. Before the spellbook has loaded (the first
-- seconds after login) the saved one stands: it can't be checked yet, and dropping to Dungeon for a moment would make
-- VoidBars swap your keys and gear away and back.
-- VoidBars (1.4.6+) keeps talents per setup and activates them when you switch: "Primary" / "Secondary" when the
-- activity's setup brings its own talents (12-07: Farming needs the Secondary talents, so from Dungeon on Primary it
-- was greyed out and the switch could never get there). Meanwhile key 1 runs the Dungeon rotation (the secure button
-- falls back when the activity's list is empty) until the talents are on.
-- VoidBars 1.4.9+ keeps a Raid setup (keys, gear, talent set) of its own: without it Raid would be Dungeon by another name
function VS.RaidSetup()
	local vb = _G.VoidBars
	return (type(vb) == "table" and vb.RAID_SETUP == true) and true or false
end
-- Raid picked, or VoidBars keeps a Raid talent set: Raid stays on offer whatever the talents' rotation offers
function VS.RaidKept()
	if VoidSequencerDB and VoidSequencerDB.act == "raid" then return true end
	local vb = _G.VoidBars
	local ok, g = pcall(function() return vb and vb.ActivityTalents and vb.ActivityTalents("raid") end)
	return ok and g ~= nil
end
-- the activity's own talents are the ones on now (VoidBars 1.4.9+); false without it
local function talentsOn(a)
	local vb = _G.VoidBars
	local ok, on = pcall(function() return vb and vb.ActivityTalentsOn and vb.ActivityTalentsOn(a) end)
	return ok and on == true
end
local function talentsComing(a)
	local vb = _G.VoidBars
	local ok, g = pcall(function() return vb and vb.ActivityTalents and vb.ActivityTalents(a) end)
	return ok and g or nil
end
local function curAct()
	local a = VoidSequencerDB and VoidSequencerDB.act
	if a ~= "pvp" and a ~= "farm" and a ~= "raid" then return "" end
	if not spellbookReady() then return a end
	if VS.acts and VS.acts[a] then return a end
	if talentsComing(a) then return a end
	return ""
end
-- PvP as the switch has it (kept for VoidBars 1.4.x, which asks this)
function VS.PvpModeOn() return curAct() == "pvp" end
-- "dungeon" | "pvp" | "farm" | "raid"
function VS.Activity() local a = curAct(); return a == "" and "dungeon" or a end
-- whether a left-click flips Single Target / AoE right now: Dungeon (unless its rotation has no AoE version), PvP when
-- its rotation has one (d.pvpAoe, 12-14); never Farming. The secure switch checks the same on the key's attributes.
function VS.CanFlipAoe()
	local a, acts = curAct(), VS.acts or {}
	if a == "pvp" then return acts.pvpAoe and true or false end
	if a ~= "" and a ~= "raid" then return false end
	return not acts.oneDungeon
end
-- tell the watchers (VoidBars' setup swap): fn(pvp, activity); each in its own pcall so one can't break the switch
function VS.FireModeChange()
	local pvp, act = VS.PvpModeOn(), VS.Activity()
	for _, fn in ipairs(VS.modeWatchers or {}) do pcall(fn, pvp, act) end
end
local function PushMode()
	local aoe = VoidSequencerDB and VoidSequencerDB.aoe and true or false
	local act = curAct()
	toggle:SetText(modeLabel(aoe, act))
	VS.FireModeChange()
	if InCombatLockdown() then pendingMode = true return aoe end
	btn:SetAttribute("aoe", aoe)
	btn:SetAttribute("act", act)
	return aoe
end
VS.RefreshSwitch = function() PushMode() end
-- pick an activity ("" / "dungeon" = Dungeon, "pvp", "farm"). The key 1 rotation can't change in a fight (the game's
-- rule for the secure button): picked in combat, it's saved and goes on when the fight ends.
function VS.SetActivity(a)
	if a == "dungeon" then a = "" end
	a = a or ""
	if a ~= "" and not (VS.acts and VS.acts[a]) and not talentsComing(a) then return end
	if not VoidSequencerDB then return end
	VoidSequencerDB.act = (a ~= "") and a or nil
	if InCombatLockdown() then
		print("|cffcc66ffVoidSequencer|r: " .. ACT_LABEL[a] .. " goes on when the fight ends.")
	end
	PushMode()
end
-- Dungeon, Raid, PvP, Farming as the menu offers them: { key, label, ok, why }
function VS.ActivityList()
	local a = VS.acts or {}
	local out = { { key = "dungeon", label = "Dungeon", ok = true } }
	if a.raid then
		local coming = talentsComing("raid")
		out[#out + 1] = { key = "raid", label = "Raid", ok = true,
			why = coming and not talentsOn("raid") and ("activates your " .. coming .. " talents") or nil }
	end
	if a.pvp then out[#out + 1] = { key = "pvp", label = "PvP", ok = true } end
	if a.farmDefined then
		local d = DEFAULTS[currentSpec]
		local coming = not a.farm and talentsComing("farm")
		-- its talents already on but no farming rotation in them (12-14: Farming kept the Combat talents, no Hemorrhage):
		-- say what's missing, not "activates" a switch that won't happen
		local on = coming and talentsOn("farm")
		out[#out + 1] = { key = "farm", label = "Farming", ok = a.farm or (coming and true or false),
			why = (coming and not on and ("activates your " .. coming .. " talents"))
				or ((on and d and d.farmNeeds) and ("needs " .. d.farmNeeds .. ": in Farming, switch to the talents that have it; Farming keeps them"))
				or ((not a.farm and d and d.farmNeeds) and ("needs " .. d.farmNeeds .. " (" .. (d.farmNeedsWhy or "your farming talent set") .. ")")) or nil }
	end
	return out
end
-- Restore the key to whatever was bound there BEFORE VoidSequencer grabbed it
-- (e.g. ACTIONBUTTON1), so disabling frees the key for the user's own bar again --
-- the "try it, disable it, put a spell back on 1" flow.
local function ReleaseKey(key)
	if not key or InCombatLockdown() then return end
	local orig = VoidSequencerDB and VoidSequencerDB.keyOrig
	if orig and orig ~= "" and not orig:find("VoidSeqButton") then
		SetBinding(key, orig)
	else
		SetBinding(key)
	end
	vehHandler:SetAttribute("voidkey", "")
	SyncVehicleKey()
end
local function ApplyKey(key)
	if not key then return end
	if InCombatLockdown() then pendingKey = key; return end
	-- Master enable toggle OFF -> don't grab the key; release it so the user's own
	-- keybind/bar on that key keeps working.
	if not (VoidSequencerDB and VoidSequencerDB.enabled) then ReleaseKey(key); return end
	-- nothing to cast: never take the key (also covers a key change deferred past combat)
	if not VS.HasRotation() then return end
	-- Record what was bound to this key before we take it, so disabling can restore
	-- it. Guard against re-capturing our OWN binding on relogs where it persisted.
	local prev = GetBindingAction and GetBindingAction(key)
	if prev and prev ~= "" and not prev:find("VoidSeqButton") then
		VoidSequencerDB.keyOrig = prev
	end
	-- A REAL binding (SetBindingClick), NOT an override. An override
	-- binding runs the macro (so /startattack fires) but does NOT deliver the
	-- protected /cast. Clear the key first, then bind it to left-click the button.
	SetBinding(key)
	SetBindingClick(key, "VoidSeqButton", "LeftButton")
	-- hand the vehicle pass-through handler the current key (out of combat only)
	vehHandler:SetAttribute("voidkey", key)
	SyncVehicleKey()
end

-- ---------------------------------------------------------------------------
-- The ST/AoE switch — a standalone, MOVABLE button. (The on-screen keybind tile
-- is gone; the keybind lives in the options panel now.) Left-click flips mode
-- (secure, works in combat); right-click-drag repositions; position is saved.
-- ---------------------------------------------------------------------------
-- (size, clicks, strata and level of a protected button: whenSecure, see above)
whenSecure(function()
	toggle:ClearAllPoints()
	toggle:SetSize(110, 22)
	toggle:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	toggle:SetMovable(true)
	toggle:SetClampedToScreen(true)
	-- Above action bars: Blizzard's bottom bars re-laid out over it after a vehicle
	-- (Kings' Rest), and VoidBars' pet bar later sat on top of it -- both left the
	-- mode untouchable mid-run. MEDIUM strata with a high frame level, NOT "HIGH":
	-- HIGH put it on top of the map, talents and other windows (2026-10-25).
	toggle:SetFrameStrata("MEDIUM")
	toggle:SetFrameLevel(60)
	pacer:SetFrameLevel(toggle:GetFrameLevel() + 5)
end)
toggle:SetText(modeLabel(false, ""))
-- the activity menu: Dungeon, PvP, Farming (a Farming whose talent set isn't in shows greyed, with the reason)
local function OpenActivityMenu(owner)
	if not (MenuUtil and MenuUtil.CreateContextMenu) then return end
	GameTooltip:Hide()
	MenuUtil.CreateContextMenu(owner, function(_, root)
		root:CreateTitle("Key 1 for...")
		local cur = VS.Activity()
		for _, e in ipairs(VS.ActivityList()) do
			local r = root:CreateRadio(e.label .. (e.why and (" |cff888888(" .. e.why .. ")|r") or ""),
				function(k) return k == cur end, function(k) VS.SetActivity(k) end, e.key)
			if not e.ok and r.SetEnabled then r:SetEnabled(false) end
		end
	end)
end
toggle:HookScript("PostClick", function(self, button)
	local aoe = btn:GetAttribute("aoe") and true or false
	if VoidSequencerDB then VoidSequencerDB.aoe = aoe end
	self:SetText(modeLabel(aoe, curAct()))
	VS.FireModeChange()
	-- a right-click that wasn't a drag, or a left-click in PvP / Farming (no ST / AoE there): the activity menu
	if not hasActivities() or self.vsDragged then return end
	-- (the mode switch key clicks it too, and a key press must never pop a menu up: only a real mouse press counts,
	-- seen by OnMouseDown, which a key binding's click never fires; IsMouseOver alone opened it when the cursor
	-- happened to rest on the switch, Sol 12-06)
	local byMouse = self.vsMouse
	self.vsMouse = nil
	local noFlip = not VS.CanFlipAoe()   -- nothing for a left-click to flip
	if button == "RightButton" or (button == "LeftButton" and noFlip and byMouse and self:IsMouseOver()) then
		OpenActivityMenu(self)
	end
end)
toggle:RegisterForDrag("RightButton")
toggle:SetScript("OnDragStart", function(self)
	self.vsDragged = true   -- this right-button press moves the switch; its release isn't a menu click
	if not InCombatLockdown() then self:StartMoving() end
end)
toggle:HookScript("OnMouseDown", function(self) self.vsDragged = nil; self.vsMouse = true end)
local function FinishDrag(self)
	self:StopMovingOrSizing()
	local p, _, _, x, y = self:GetPoint()
	if VoidSequencerDB then VoidSequencerDB.point = { p, x, y } end
end
toggle:SetScript("OnDragStop", function(self)
	-- a drag that outlasts the pull: the secure switch can't stop moving in combat
	-- (ADDON_ACTION_BLOCKED) -- finish it when combat ends
	if InCombatLockdown() then self.vsDragPending = true return end
	FinishDrag(self)
end)
VS.FinishToggleDrag = FinishDrag
-- "Dungeon, Raid, PvP or Farming": the activities the menu offers now
local function activityWords()
	local names = {}
	for _, e in ipairs(VS.ActivityList()) do names[#names + 1] = e.label end
	if #names < 2 then return names[1] or "Dungeon" end
	return table.concat(names, ", ", 1, #names - 1) .. " or " .. names[#names]
end
toggle:SetScript("OnEnter", function(self)
	GameTooltip:SetOwner(self, "ANCHOR_TOP")
	GameTooltip:SetText("|cffcc66ffVoidSequencer|r", 1, 1, 1)
	local acts = hasActivities()
	if acts and not VS.CanFlipAoe() then
		GameTooltip:AddLine("Key 1 runs your " .. ACT_LABEL[curAct()] .. " rotation.", 0.85, 0.85, 0.85, true)
		if curAct() == "" or curAct() == "raid" then
			GameTooltip:AddLine("Your talent set's dungeon rotation has no AoE version: key 1 is the same on packs.", 0.7, 0.7, 0.7, true)
		end
		GameTooltip:AddLine("Click: pick " .. activityWords(), 0.85, 0.85, 0.85)
	else
		GameTooltip:AddLine("Left-click: switch Single Target / AoE", 0.85, 0.85, 0.85)
		local mk = VoidSequencerDB and VoidSequencerDB.modeKey
		if mk then GameTooltip:AddLine("Or press " .. ((GetBindingText and GetBindingText(mk)) or mk), 0.85, 0.85, 0.85) end
		if acts then GameTooltip:AddLine("Right-click: pick " .. activityWords(), 0.85, 0.85, 0.85) end
	end
	if acts and _G.VoidBars then
		GameTooltip:AddLine("VoidBars puts that activity's keys 2-7, Shift 1-7 and gear on with it.", 0.7, 0.7, 0.7, true)
	end
	GameTooltip:AddLine("Right-click + drag: move it", 0.7, 0.7, 0.7)
	GameTooltip:AddLine("Options: minimap icon or /vseq", 0.7, 0.7, 0.7)
	GameTooltip:Show()
end)
toggle:SetScript("OnLeave", function() GameTooltip:Hide() end)

-- key-capture overlay, triggered by the options panel's "Set Keybind" button.
-- Keys, the mouse wheel and mouse buttons 3-5, with Alt / Ctrl / Shift (a CurseForge
-- request, 2026-11-01: "so i can use the mousewheel" -- each wheel notch is one press).
-- Left and right click are never taken: the UI needs them.
local capture = CreateFrame("Frame", nil, UIParent)
capture:SetAllPoints(UIParent)
capture:EnableKeyboard(true)
capture:EnableMouse(true)
capture:EnableMouseWheel(true)
capture:SetFrameStrata("FULLSCREEN_DIALOG")
capture:Hide()
do
	local bg = capture:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints()
	bg:SetColorTexture(0, 0, 0, 0.35)
	local msg = capture:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
	msg:SetPoint("CENTER", 0, 80)
	-- the same overlay sets the rotation key and the mode switch key (capture.target)
	capture:SetScript("OnShow", function(self)
		msg:SetText("|cffcc66ffVoidSequencer|r: press the key for "
			.. (self.target == "mode" and "switching ST / AoE" or "your rotation") .. "\n"
			.. "|cffaaaaaa(a key, the mouse wheel up or down, or mouse button 3, 4 or 5;\n"
			.. "Alt / Ctrl / Shift combinations work too. Esc cancels.)|r")
	end)
end
local function withMods(key)
	return (IsAltKeyDown() and "ALT-" or "") .. (IsControlKeyDown() and "CTRL-" or "")
		.. (IsShiftKeyDown() and "SHIFT-" or "") .. key
end
local function deliver(key)
	local target = capture.target
	capture.target = nil
	if target == "mode" then VS.SetModeKey(key) else VS.SetKey(key) end
end
capture:SetScript("OnKeyDown", function(self, key)
	if key == "LSHIFT" or key == "RSHIFT" or key == "LCTRL" or key == "RCTRL"
		or key == "LALT" or key == "RALT" or key == "UNKNOWN" then return end
	self:Hide()
	if key ~= "ESCAPE" then deliver(withMods(key)) else capture.target = nil end
end)
capture:SetScript("OnMouseWheel", function(self, delta)
	self:Hide()
	deliver(withMods(delta > 0 and "MOUSEWHEELUP" or "MOUSEWHEELDOWN"))
end)
local MOUSE = { MiddleButton = "BUTTON3", Button4 = "BUTTON4", Button5 = "BUTTON5" }
capture:SetScript("OnMouseDown", function(self, button)
	local key = MOUSE[button]
	if not key then return end   -- left / right click: keep waiting
	self:Hide()
	deliver(withMods(key))
end)

-- ---- Shared API for sibling files (Minimap.lua / Options.lua) ----
VS.toggle = toggle
function VS.GetKey() return VoidSequencerDB and VoidSequencerDB.key end
function VS.SetKey(key)
	if not key then return end
	if InCombatLockdown() then print("|cffcc66ffVoidSequencer|r: leave combat to rebind.") return end
	-- taking the mode switch key for the rotation: the mode switch lets go of it first
	if VoidSequencerDB.modeKey == key and VS.SetModeKey then VS.SetModeKey(nil) end
	local old = VoidSequencerDB.key
	if old and old ~= key then
		ReleaseKey(old)   -- gives the old key back what was bound there before
		VoidSequencerDB.keyOrig = nil   -- the new key records its own
	end
	VoidSequencerDB.key = key
	ApplyKey(key)
	if VS.RefreshOptions then VS.RefreshOptions() end
end
function VS.CaptureKey()
	if InCombatLockdown() then
		print("|cffcc66ffVoidSequencer|r: leave combat to rebind.")
		return
	end
	capture.target = "rot"
	capture:Show()
end
-- Mode switch key (a CurseForge request, 2026-11-27): one key of your choice that clicks the
-- ST / AoE switch, so each press flips Single Target / AoE (in Dungeon; PvP and Farming have one rotation each),
-- in combat too: it is a real binding that clicks the secure switch (CLICK VoidSeqToggle), the
-- same as clicking it with the mouse. Works with the on-screen switch hidden. Per character
-- (VoidSequencerDB.modeKey); whatever was on the key before comes back when it's cleared.
local pendingModeKey
local function ReleaseModeKey(k)
	if not k or k == "" or InCombatLockdown() then return end
	local cur = GetBindingAction(k)
	if not (cur and cur:find("VoidSeqToggle")) then return end   -- never clear a key that isn't ours
	local orig = VoidSequencerDB and VoidSequencerDB.modeKeyOrig
	if orig and orig ~= "" and not orig:find("VoidSeq") then SetBinding(k, orig) else SetBinding(k) end
end
local function ApplyModeKey()
	local db = VoidSequencerDB
	local k = db and db.modeKey
	if not k or k == "" then return end
	if InCombatLockdown() then pendingModeKey = true return end
	if not db.enabled or VS.keyHeldEmpty then ReleaseModeKey(k) return end
	local prev = GetBindingAction(k)
	if prev and prev ~= "" and not prev:find("VoidSeq") then db.modeKeyOrig = prev end
	SetBinding(k)
	SetBindingClick(k, "VoidSeqToggle", "LeftButton")
end
VS.ApplyModeKey = ApplyModeKey
VS.PendingModeKey = function() local p = pendingModeKey; pendingModeKey = nil; return p end
function VS.GetModeKey() return VoidSequencerDB and VoidSequencerDB.modeKey end
-- nil clears it
function VS.SetModeKey(key)
	if InCombatLockdown() then print("|cffcc66ffVoidSequencer|r: leave combat to rebind.") return end
	if key and key == VoidSequencerDB.key then
		print("|cffcc66ffVoidSequencer|r: that's your rotation key. Pick another key for the mode switch.")
		return
	end
	local old = VoidSequencerDB.modeKey
	if old and old ~= key then
		ReleaseModeKey(old)
		VoidSequencerDB.modeKeyOrig = nil   -- the new key records its own
	end
	VoidSequencerDB.modeKey = key
	ApplyModeKey()
	if VS.RefreshOptions then VS.RefreshOptions() end
end
function VS.CaptureModeKey()
	if InCombatLockdown() then
		print("|cffcc66ffVoidSequencer|r: leave combat to rebind.")
		return
	end
	capture.target = "mode"
	capture:Show()
end

-- Master enable/disable. On -> bind the key + show the mode toggle; off -> release
-- the key (restoring its original binding) + hide the toggle. Binding changes are
-- out-of-combat only, so a mid-fight toggle defers to PLAYER_REGEN_ENABLED.
function VS.GetEnabled() return not (VoidSequencerDB and VoidSequencerDB.enabled == false) end
local function ApplyEnabled()
	-- The toggle is a secure frame: its visibility is a state driver, which also hides it
	-- in vehicles / quest override bars so Blizzard's vehicle bar has the screen (the
	-- player, 2026-10-25). Out of combat only (ApplyEnabled callers defer in combat).
	if InCombatLockdown() then pendingEnable = true return end
	-- On, but nothing to cast (a class with no built-in rotation and an empty editor, e.g. a
	-- WoW Forever Hunter): don't take key 1 or show the ST/AoE switch mid-screen; key 1 stays
	-- the player's own bar key until a rotation is built (VS.Apply re-runs this).
	VS.keyHeldEmpty = VoidSequencerDB.enabled and not VS.HasRotation() or nil
	if VS.keyHeldEmpty then
		-- give key 1 back only if it's still ours (never clear a key we never took)
		local k = VoidSequencerDB.key
		local cur = k and GetBindingAction(k)
		if cur and cur:find("VoidSeqButton") then ReleaseKey(k) end
		RegisterStateDriver(toggle, "visibility", "hide")
	elseif VoidSequencerDB.enabled then
		ApplyKey(VoidSequencerDB.key)
		-- one-mode specs (healers: one loop, who you hover decides) have nothing to switch
		local oneMode = DEFAULTS[currentSpec] and DEFAULTS[currentSpec].oneMode
		RegisterStateDriver(toggle, "visibility", (VoidSequencerDB.switchHidden or oneMode) and "hide"
			or "[vehicleui][overridebar] hide; show")   -- honor "switch hidden" (options / right-click)
	else
		ReleaseKey(VoidSequencerDB.key)
		RegisterStateDriver(toggle, "visibility", "hide")
	end
	ApplyModeKey()        -- bound while key 1 runs a rotation, released with it
	VS.RefreshKeyLight()
end
VS.ApplyEnabled = ApplyEnabled
-- Does key 1 run anything for this character? A built-in rotation (WoW Forever's FOREVER_<CLASS>
-- ones included) or one built in the editor. (Per character: VoidSequencerDB is per character.)
function VS.HasRotation()
	if not VoidSequencerDB then return false end
	for _, mode in ipairs({ "ST", "AOE" }) do   -- (an AoE-only editor rotation counts too)
		for _, step in ipairs(seqFor(mode) or {}) do
			for _, sp in ipairs(step) do
				if type(sp) == "string" and sp ~= "" then return true end
			end
		end
	end
	return false
end
function VS.SetEnabled(on)
	VoidSequencerDB.enabled = on and true or false
	if InCombatLockdown() then pendingEnable = true; return end
	ApplyEnabled()
end
function VS.IsAoE() return btn:GetAttribute("aoe") and true or false end

-- Priority (mash-friendly) mode: casts your best available ability each press instead of
-- stepping a timed sequence. Rebuilds the macros on toggle.
function VS.GetPriority() return VoidSequencerDB and VoidSequencerDB.priority and true or false end
function VS.SetPriority(on)
	if not VoidSequencerDB then return end
	VoidSequencerDB.priority = on and true or false
	VS.Apply()
end

-- ---------------------------------------------------------------------------
-- Talent export -- PROOF that live C_Traits access works from inside this secure
-- addon. GenerateImportString reads the CURRENT build and serialises it to the
-- same paste-able string the talent UI exports. C_Traits is "AllowedWhenUntainted",
-- and VoidSequencer is full of secure handlers -- so if this works despite our
-- taint, ImportLoadout (applying a recommended build) will too; if it's blocked,
-- we pivot to a sibling addon. Copyable box; final UX will be a panel button, this
-- slash is just the test.
-- ---------------------------------------------------------------------------
StaticPopupDialogs["VOIDSEQ_BUILDSTRING"] = {
	text = "VoidSequencer -- your current talent build (Ctrl+C to copy):",
	button1 = CLOSE,
	hasEditBox = true,
	OnShow = function(self)
		local box = self.editBox or (self.GetEditBox and self:GetEditBox())
		if box then box:SetText(VS._buildString or ""); box:HighlightText(); box:SetFocus() end
	end,
	EditBoxOnEscapePressed = function(self) self:GetParent():Hide() end,
	timeout = 0, whileDead = true, hideOnEscape = true,
}
function VS.ExportBuild()
	if not (C_ClassTalents and C_ClassTalents.GetActiveConfigID and C_Traits and C_Traits.GenerateImportString) then
		print("|cffcc66ffVoidSequencer|r: talent API not available on this client.")
		return
	end
	local cfg = C_ClassTalents.GetActiveConfigID()
	if not cfg then print("|cffcc66ffVoidSequencer|r: no active talent config.") return end
	local ok, str = pcall(C_Traits.GenerateImportString, cfg)
	if not ok then
		print("|cffcc66ffVoidSequencer|r: talent API was BLOCKED (taint) -> " .. tostring(str))
		return
	end
	if type(str) == "string" and str ~= "" then
		VS._buildString = str
		StaticPopup_Show("VOIDSEQ_BUILDSTRING")
		print("|cffcc66ffVoidSequencer|r: read your current build OK (" .. #str .. " chars). Copy it from the box.")
	else
		print("|cffcc66ffVoidSequencer|r: got no usable string back (value: " .. tostring(str) .. ").")
	end
end
SLASH_VSBUILD1 = "/vsbuild"
SlashCmdList["VSBUILD"] = function() VS.ExportBuild() end

-- Talent IMPORT -- reuses Blizzard's OWN parser (ClassTalentImportExportMixin) so
-- the bit-format decode is guaranteed correct; we only supply the frame-context
-- methods it needs. Creates a loadout from the string (WoW auto-trims a max build
-- to the player's available points). PROOF slash; final UX is a panel button.
-- IMPORTANT: we deliberately do NOT call the talent frame's RefreshLoadoutOptions
-- ourselves. Running that Blizzard method from our (tainted) addon context taints the
-- live frame, and the talent-commit cast bar reads a SECRET value in 12.0 -> a "tainted"
-- error the moment you hit Apply (and taint could break our own rotation button too).
-- Import only ever touches a DETACHED copy of Blizzard's parser, never the live frame.
-- If your Talents window is OPEN when you import, Blizzard refreshes the dropdown itself
-- in a clean context; if it's closed, reopen it (or /reload) to see the new loadout.
-- Blizzard's import parser on a detached table (never the live talent frame).
function VS.DetachedImporter()
	local imp = CreateFromMixins(ClassTalentImportExportMixin)
	function imp:GetConfigID() return C_ClassTalents.GetActiveConfigID() end
	function imp:GetTreeInfo()
		local ci = C_Traits.GetConfigInfo(self:GetConfigID())
		return { ID = ci and ci.treeIDs and ci.treeIDs[1] }
	end
	function imp:IsInspecting() return false end
	function imp:ShowImportError(err) print("|cffcc66ffVoidSequencer|r import error: " .. tostring(err)) end
	function imp:OnTraitConfigCreateStarted() end
	return imp
end

function VS.ImportBuild(str, name)
	if InCombatLockdown() then print("|cffcc66ffVoidSequencer|r: leave combat to import talents.") return end
	if type(str) ~= "string" or str == "" then print("|cffcc66ffVoidSequencer|r: no build string (node builds can only be put on your current talents).") return end
	if C_AddOns and C_AddOns.LoadAddOn then C_AddOns.LoadAddOn("Blizzard_PlayerSpells") end
	if not (ClassTalentImportExportMixin and CreateFromMixins and C_ClassTalents and C_ClassTalents.GetActiveConfigID) then
		print("|cffcc66ffVoidSequencer|r: talent import API not available.")
		return
	end
	local imp = VS.DetachedImporter()
	local ok, res = pcall(imp.ImportLoadout, imp, str, name or "VoidSeq Recommended")
	if not ok then
		print("|cffcc66ffVoidSequencer|r: import call ERRORED (taint or bad reuse) -> " .. tostring(res))
	elseif res then
		print("|cffcc66ffVoidSequencer|r: build loaded -- now open your Talents, pick 'VoidSeq ...' from the loadout dropdown, and Apply.")
	else
		print("|cffcc66ffVoidSequencer|r: import returned false (see the error line above).")
	end
end
-- Talent STAGING -- the leveling-friendly way to load a build. Instead of creating a new
-- loadout (which WoW trims once and never tops up), this resets your class + spec points
-- in the CURRENT loadout and re-buys them from the build, so picking the same build again
-- after a level-up adds the new points. Points the build can't use yet (its next talents
-- are behind a gate you haven't reached) go on any open talent so none sit unspent; the
-- next re-pick past the gate moves them back into the build. Hero talents are never
-- refunded or switched; new hero points go into the hero tree you already picked.
-- Then VS.ApplyStaged commits it with C_ClassTalents.CommitConfig, the call behind
-- Blizzard's Apply Changes (2026-11-05). The live talent frame is never touched from addon
-- code (see ImportBuild): with Talents open, you click its Apply button yourself.
local function decodeBuild(str)
	if C_AddOns and C_AddOns.LoadAddOn then C_AddOns.LoadAddOn("Blizzard_PlayerSpells") end
	if not (ClassTalentImportExportMixin and ExportUtil and C_ClassTalents and C_Traits) then
		return nil, "talent API not available."
	end
	local cfg = C_ClassTalents.GetActiveConfigID()
	local ci = cfg and C_Traits.GetConfigInfo(cfg)
	local treeID = ci and ci.treeIDs and ci.treeIDs[1]
	if not treeID then return nil, "no active talent config." end
	local imp = CreateFromMixins(ClassTalentImportExportMixin)
	local stream = ExportUtil.MakeImportDataStream(str)
	local ok, version, specID, hash = imp:ReadLoadoutHeader(stream)
	if not ok then return nil, "that build string is broken." end
	if version ~= C_Traits.GetLoadoutSerializationVersion() then return nil, "that build is from another game version." end
	if specID ~= PlayerUtil.GetCurrentSpecID() then return nil, "that build is for another spec." end
	if not imp:IsHashEmpty(hash) and not imp:HashEquals(hash, C_Traits.GetTreeHash(treeID)) then
		return nil, "that build is out of date (talent trees changed)."
	end
	local content = imp:ReadLoadoutContent(stream, treeID)
	return imp:ConvertToImportLoadoutEntryInfo(cfg, treeID, content), cfg, treeID
end

-- A build given as talent nodes instead of an import string (WoW Forever builds):
-- { {nodeID, ranks}, ... } in buy order, ranks = the node's TOTAL at that point. A node can
-- be listed twice (Flash of Steel to 3, Adrenaline Rush, then Flash of Steel to 5).
local function nodeBuild(nodes)
	if not (C_ClassTalents and C_ClassTalents.GetActiveConfigID and C_Traits) then
		return nil, "talent API not available."
	end
	local cfg = C_ClassTalents.GetActiveConfigID()
	local ci = cfg and C_Traits.GetConfigInfo(cfg)
	local treeID = ci and ci.treeIDs and ci.treeIDs[1]
	if not treeID then return nil, "no active talent config." end
	return nodes, cfg, treeID
end

-- The hero tree a decoded build picks: name + subTreeID of its SubTreeSelection choice.
local function buildHero(entries, cfg)
	for _, e in ipairs(entries or {}) do
		local ei = e.selectionEntryID and C_Traits.GetEntryInfo(cfg, e.selectionEntryID)
		if ei and ei.subTreeID then
			local st = C_Traits.GetSubTreeInfo(cfg, ei.subTreeID)
			return st and st.name, ei.subTreeID
		end
	end
end

-- Check the current spec's recommended builds in game, for every class and spec: each
-- must decode for this talent tree and pick the hero tree it's named after. Runs when
-- the talent UI loads and on spec change; prints only problems, once per spec a session.
local checkedSpecs = {}
function VS.ValidateBuilds(force)
	if not (C_AddOns and C_AddOns.IsAddOnLoaded and C_AddOns.IsAddOnLoaded("Blizzard_PlayerSpells")) then return end
	local specID = PlayerUtil and PlayerUtil.GetCurrentSpecID and PlayerUtil.GetCurrentSpecID()
	if not specID or (checkedSpecs[specID] and not force) then return end
	checkedSpecs[specID] = true
	local bad = {}
	for _, b in ipairs(VS.RecommendedBuilds and VS.RecommendedBuilds() or {}) do
		if type(b.build) == "table" then
			-- node build (Forever): every node must be in this tree with enough ranks
			local nodes, cfg = nodeBuild(b.build)
			if not nodes then bad[#bad + 1] = (b.name or "?") .. ": " .. tostring(cfg) end
			for _, e in ipairs(nodes or {}) do
				local n = C_Traits.GetNodeInfo(cfg, e[1])
				if not (n and n.ID and n.ID ~= 0 and (n.maxRanks or 0) >= (e[2] or 0)) then
					bad[#bad + 1] = (b.name or "?") .. ": talent node " .. tostring(e[1]) .. " isn't in your tree"
				end
			end
		else
			local entries, cfg = decodeBuild(b.build or "")
			local want = (b.name or ""):gsub("%s*%(.-%)%s*$", "")
			if not entries then
				bad[#bad + 1] = (b.name or "?") .. ": " .. tostring(cfg)
			else
				local hero = buildHero(entries, cfg)
				if not hero then
					bad[#bad + 1] = (b.name or "?") .. ": no hero talent tree in the build"
				elseif want ~= "" and hero ~= want then
					bad[#bad + 1] = (b.name or "?") .. ": the build picks " .. hero
				end
			end
		end
	end
	for _, line in ipairs(bad) do print("|cffcc66ffVoidSequencer|r build check -- " .. line) end
	return bad
end
do
	local f, waiting = CreateFrame("Frame"), false
	local function run()
		if InCombatLockdown() then waiting = true return end   -- retried when combat ends
		waiting = false
		VS.ValidateBuilds()
	end
	f:RegisterEvent("ADDON_LOADED")
	f:RegisterEvent("PLAYER_SPECIALIZATION_CHANGED")
	f:RegisterEvent("PLAYER_REGEN_ENABLED")
	f:SetScript("OnEvent", function(_, e, arg)
		if e == "PLAYER_REGEN_ENABLED" then
			if waiting then run() end
			return
		end
		if e == "ADDON_LOADED" and arg ~= "Blizzard_PlayerSpells" then return end
		if e == "PLAYER_SPECIALIZATION_CHANGED" and arg ~= "player" then return end
		C_Timer.After(2, run)
	end)
end

function VS.StageBuild(str, label)
	local P = "|cffcc66ffVoidSequencer|r: "
	if InCombatLockdown() then print(P .. "leave combat to change talents.") return end
	local isNodes = type(str) == "table"
	local entries, cfg, treeID
	if isNodes then entries, cfg, treeID = nodeBuild(str) else entries, cfg, treeID = decodeBuild(str or "") end
	if not entries then print(P .. cfg) return end

	-- 1) refund class + spec points (not hero), the same as the talent frame's Reset
	local currencies = C_Traits.GetTreeCurrencyInfo(cfg, treeID, false) or {}
	for i = 1, 2 do
		local c = currencies[i]
		if c and c.traitCurrencyID then C_Traits.ResetTreeByCurrency(cfg, treeID, c.traitCurrencyID) end
	end

	-- 2) buy the build's talents. Blizzard's converter gives tiered nodes one record per
	-- entry, so total the wanted ranks per node first. Several passes so a talent whose
	-- parent comes later in tree order still gets bought once the parent is in. Hero
	-- talents: only adds points inside the hero tree you already picked, never switches it.
	local want, order = {}, {}
	-- Node builds: each line is its own target (buy the node up to that many ranks), kept
	-- in list order, so a node listed twice fills in two steps.
	if isNodes then
		for _, e in ipairs(entries) do order[#order + 1] = { nodeID = e[1], ranks = e[2] or 0 } end
		entries = {}
	end
	for _, e in ipairs(entries) do
		local w = want[e.nodeID]
		if not w then
			w = { nodeID = e.nodeID, ranks = 0 }
			want[e.nodeID] = w
			order[#order + 1] = w
		end
		w.ranks = w.ranks + (e.ranksPurchased or 0)
		w.selectionEntryID = w.selectionEntryID or e.selectionEntryID
	end
	local heroNote, heroEntry, buildHeroEntry
	local function buy(w)
		local n = C_Traits.GetNodeInfo(cfg, w.nodeID)
		if not n or w.ranks == 0 then return false end
		if n.type == Enum.TraitNodeType.SubTreeSelection then
			-- No hero tree picked yet (first time at hero level): take the build's, so the
			-- hero points get spent -- before, every hero talent was skipped and the points
			-- sat unspent (2026-10-24). A tree you already picked is never switched.
			local cur = n.activeEntry and n.activeEntry.entryID
			if not w.selectionEntryID then return false end
			if cur and (n.ranksPurchased or 0) > 0 then
				heroEntry = cur
				if cur ~= w.selectionEntryID then heroNote, buildHeroEntry = "different", w.selectionEntryID end
				return false
			end
			if not C_Traits.CanPurchaseRank(cfg, w.nodeID, w.selectionEntryID) then return false end
			if C_Traits.SetSelection(cfg, w.nodeID, w.selectionEntryID) then
				heroNote, heroEntry = "picked", w.selectionEntryID
				return true
			end
			return false
		end
		if n.subTreeID and not n.subTreeActive then return false end   -- the other hero tree
		if n.type == Enum.TraitNodeType.Selection then
			if not w.selectionEntryID or (n.ranksPurchased or 0) > 0 then return false end
			if not C_Traits.CanPurchaseRank(cfg, w.nodeID, w.selectionEntryID) then return false end
			return C_Traits.SetSelection(cfg, w.nodeID, w.selectionEntryID) and true or false
		end
		local bought = false
		while (n.ranksPurchased or 0) < w.ranks do
			local entryID = (n.nextEntry and n.nextEntry.entryID) or (n.activeEntry and n.activeEntry.entryID)
				or (n.entryIDs and n.entryIDs[1])
			if not (entryID and C_Traits.CanPurchaseRank(cfg, w.nodeID, entryID)) then break end
			if not C_Traits.PurchaseRank(cfg, w.nodeID) then break end
			bought = true
			n = C_Traits.GetNodeInfo(cfg, w.nodeID)
		end
		return bought
	end
	local fromBuild = 0
	for _ = 1, 30 do
		local progress = false
		for _, w in ipairs(order) do
			if buy(w) then progress = true; fromBuild = fromBuild + 1 end
		end
		if not progress then break end
	end

	-- 3) leftover points: any open class/spec talent (first in tree order)
	local filler = {}
	for _ = 1, 60 do
		local progress = false
		for _, nodeID in ipairs(C_Traits.GetTreeNodes(treeID) or {}) do
			local n = C_Traits.GetNodeInfo(cfg, nodeID)
			if n and n.isVisible and not n.subTreeID and n.type ~= Enum.TraitNodeType.SubTreeSelection
				and (n.ranksPurchased or 0) < (n.maxRanks or 0) then
				local isChoice = n.type == Enum.TraitNodeType.Selection
				local entryID = (not isChoice and n.nextEntry and n.nextEntry.entryID) or (n.entryIDs and n.entryIDs[1])
				local open = entryID and (not isChoice or (n.ranksPurchased or 0) == 0)
				if open and C_Traits.CanPurchaseRank(cfg, nodeID, entryID) then
					local ok
					if isChoice then ok = C_Traits.SetSelection(cfg, nodeID, entryID) else ok = C_Traits.PurchaseRank(cfg, nodeID) end
					if ok then
						progress = true
						local e = C_Traits.GetEntryInfo(cfg, entryID)
						local d = e and e.definitionID and C_Traits.GetDefinitionInfo(e.definitionID)
						filler[#filler + 1] = (d and d.spellID and C_Spell.GetSpellName(d.spellID)) or ("talent " .. nodeID)
						break   -- re-check from the top: points and gates just changed
					end
				end
			end
		end
		if not progress then break end
	end

	print(P .. "staged " .. (label or "the build") .. ": " .. fromBuild .. " talent pick(s) from the build"
		.. (#filler > 0 and (", " .. #filler .. " spare point(s) on " .. table.concat(filler, ", ") .. " until the build can use them") or "")
		.. ".")
	if heroNote == "picked" then
		print(P .. "picked the build's hero talent tree and spent your hero points in it.")
	elseif heroNote == "different" then
		local function heroName(entryID)
			local ei = entryID and C_Traits.GetEntryInfo(cfg, entryID)
			local st = ei and ei.subTreeID and C_Traits.GetSubTreeInfo(cfg, ei.subTreeID)
			return (st and st.name) or "another hero tree"
		end
		local mine, theirs = heroName(heroEntry), heroName(buildHeroEntry)
		print(P .. ("you're on %s; this build is %s. Your class and spec talents were staged and your %s hero"
			.. " talents kept. For %s, use \"Switch to a build\" in VoidSequencer's options."):format(mine, theirs, mine, theirs))
	end
	-- Self-check, same for every class and spec: points still unspent after staging.
	local cur = C_Traits.GetTreeCurrencyInfo(cfg, treeID, false) or {}
	local left = ((cur[1] and cur[1].quantity) or 0) + ((cur[2] and cur[2].quantity) or 0)
	local heroLeft = 0
	if not heroEntry then   -- the build had no hero choice: read the tree you have picked
		for _, nodeID in ipairs(C_Traits.GetTreeNodes(treeID) or {}) do
			local n = C_Traits.GetNodeInfo(cfg, nodeID)
			if n and n.type == Enum.TraitNodeType.SubTreeSelection and (n.ranksPurchased or 0) > 0 and n.activeEntry then
				heroEntry = n.activeEntry.entryID
				break
			end
		end
	end
	local ei = heroEntry and C_Traits.GetEntryInfo(cfg, heroEntry)
	local st = ei and ei.subTreeID and C_Traits.GetSubTreeInfo(cfg, ei.subTreeID)
	for _, c in ipairs(cur) do
		if st and st.traitCurrencyID and c.traitCurrencyID == st.traitCurrencyID then heroLeft = c.quantity or 0 end
	end
	if left + heroLeft > 0 then
		print(P .. ("%d class/spec and %d hero point(s) are still unspent -- spend them in Talents (N)."):format(left, heroLeft))
	end
	VS.ApplyStaged(cfg, label)
end

-- Apply what StageBuild laid on, like retail's "Switch to a build" does (user, 2026-11-05:
-- picking a build should put it on, no trip to Talents). Same call as Blizzard's Apply
-- Changes button (ClassTalentsFrameMixin:CommitConfigInternal), with your selected saved
-- loadout so the change is saved there too. Never with the Talents window open: its own
-- Apply button is right there, and we don't touch the live frame (see ImportBuild).
local applyWatch = CreateFrame("Frame")
applyWatch:SetScript("OnEvent", function(self, event, arg)
	if arg ~= self.cfg and arg ~= self.saved then return end   -- another trait config (profession, etc.)
	if event == "CONFIG_COMMIT_FAILED" then
		print("|cffcc66ffVoidSequencer|r: the talent change failed (moved, or got interrupted?). Pick the build again.")
	else
		print("|cffcc66ffVoidSequencer|r: " .. (self.label or "build") .. " applied.")
	end
	self:UnregisterAllEvents()
	self.token = (self.token or 0) + 1
end)
function VS.ApplyStaged(cfg, label)
	local P = "|cffcc66ffVoidSequencer|r: "
	label = label or "the build"
	if not C_Traits.ConfigHasStagedChanges(cfg) then
		print(P .. "your talents already match " .. label .. ".")
		return
	end
	local tf = PlayerSpellsFrame and PlayerSpellsFrame.TalentsFrame
	if tf and tf:IsVisible() then
		print(P .. "staged " .. label .. " -- click |cffffd700Apply Changes|r in your Talents window.")
		return
	end
	if C_ClassTalents.CanEditTalents then
		local ok, err = C_ClassTalents.CanEditTalents()
		if not ok then
			print(P .. "talents can't change right now" .. ((err and err ~= "") and (": " .. err) or "")
				.. ". Open Talents (N) and click |cffffd700Apply Changes|r when you can.")
			return
		end
	end
	-- the loadout selected in the dropdown (what Blizzard's Apply passes); none / the
	-- starter build = apply to your current talents without saving to a loadout
	local specID = PlayerUtil and PlayerUtil.GetCurrentSpecID and PlayerUtil.GetCurrentSpecID()
	local saved = specID and C_ClassTalents.GetLastSelectedSavedConfigID and C_ClassTalents.GetLastSelectedSavedConfigID(specID)
	local starter = Constants and Constants.TraitConsts and Constants.TraitConsts.STARTER_BUILD_TRAIT_CONFIG_ID
	if saved and (saved == starter or not tContains(C_ClassTalents.GetConfigIDsBySpecID(specID) or {}, saved)) then
		saved = nil
	end
	-- watch BEFORE committing: the result event can come before CommitConfig returns
	applyWatch.cfg, applyWatch.saved, applyWatch.label = cfg, saved, label
	applyWatch.token = (applyWatch.token or 0) + 1
	local token = applyWatch.token
	applyWatch:RegisterEvent("TRAIT_CONFIG_UPDATED")
	applyWatch:RegisterEvent("CONFIG_COMMIT_FAILED")
	if not C_ClassTalents.CommitConfig(saved) then
		applyWatch:UnregisterAllEvents()
		applyWatch.token = token + 1
		print(P .. "the game wouldn't apply " .. label .. ". Open Talents (N) and click |cffffd700Apply Changes|r.")
		return
	end
	if applyWatch.token ~= token then return end   -- already confirmed (or failed) during the call
	C_Timer.After(20, function()
		if applyWatch.token == token then
			applyWatch:UnregisterAllEvents()
			print(P .. "the talent change didn't confirm. Open Talents (N) to check.")
		end
	end)
	print(P .. "applying " .. label .. " -- stand still for the cast.")
end

-- The recommended talent builds for the player's CURRENT spec: a list of
-- { name = "<hero talent>", build = "<import string>" }, one per hero-talent choice
-- (e.g. Havoc -> Aldrachi Reaver / Fel-scarred). Empty list if none baked yet. The
-- options panel renders one button per entry.
-- A spec's builds: the M+ ones (Builds.lua, from the talent-pull sweep), then the raid
-- build of each generated rotation's players (Rotations.lua) as "<Hero> (Raid)". Keyed by
-- spec id to avoid the Frost-DK-vs-Frost-Mage name collision. Hand-curated
-- DEFAULTS[spec].builds only for specs neither sweep covered.
local function specBuilds(specID, specName)
	local out = {}
	for _, b in ipairs(VS.RecoBuilds and specID and VS.RecoBuilds[specID] or {}) do out[#out + 1] = b end
	local g = VS.GenRotations and specID and VS.GenRotations[specID]
	if g then
		local heroes = {}
		for hero, r in pairs(g) do if r.build then heroes[#heroes + 1] = hero end end
		table.sort(heroes)
		for _, hero in ipairs(heroes) do out[#out + 1] = { name = hero .. " (Raid)", build = g[hero].build } end
	end
	if #out > 0 then return out end
	local d = specName and DEFAULTS[specName]
	return (d and d.builds) or {}
end
function VS.RecommendedBuilds()
	local d = DEFAULTS[currentSpec]
	return specBuilds(currentSpecID, d and not d.gen and currentSpec or nil)
end
-- Builds for any spec of the player's class (for the switch menu). None in WoW Forever:
-- its spec IDs reuse retail's (Assassination = 253), which would list retail builds.
function VS.BuildsForSpec(specID, specName)
	if IS_FOREVER then return {} end
	return specBuilds(specID, specName)
end

-- ---- One-click switch: spec + talents + hero tree ----
-- "Switch to a build" does what the player would do by hand: change spec if needed,
-- make a fresh "VS <build>" loadout from the build string, and load it with auto-apply --
-- the same C_ClassTalents.LoadConfig call Blizzard's loadout dropdown makes. None of these
-- needs a hardware click. The live talent frame is never touched (see ImportBuild), and
-- the switch won't start while the Talents tab is open (its own handler would load the new
-- loadout too). Bars, key 1 and frame clicks follow the spec change on their own.
-- Loadouts: each switch makes the build's loadout fresh (so it's always the advertised
-- build, even after the weekly list changes or a hand edit) and deletes only the one THIS
-- feature made before for that build -- recorded by config ID, never matched by name.
local SW_P = "|cffcc66ffVoidSequencer|r: "
local sw           -- the switch in progress
local swFrame = CreateFrame("Frame")

local function swSpecIndex(specID)
	local _, _, classID = UnitClass("player")
	for i = 1, (C_SpecializationInfo.GetNumSpecializationsForClassID(classID) or 0) do
		local id, name = C_SpecializationInfo.GetSpecializationInfo(i)
		if id == specID then return i, name end
	end
end

local function swCurrentSpecID()
	local i = C_SpecializationInfo.GetSpecialization()
	return i and (C_SpecializationInfo.GetSpecializationInfo(i))
end

local function swDone(msg)
	if msg then print(SW_P .. msg) end
	sw = nil
	swFrame:UnregisterAllEvents()
end

-- Each wait gets a deadline; entering any new stage cancels the older one's.
local function swStage(stage, seconds, timeoutMsg)
	local s = sw
	s.stage = stage
	s.token = (s.token or 0) + 1
	if not seconds then return end
	local token = s.token
	C_Timer.After(seconds, function()
		if sw == s and s.token == token then swDone(timeoutMsg) end
	end)
end

local function swStore()
	VoidSequencerCharDB = VoidSequencerCharDB or {}
	VoidSequencerCharDB.switchLoadouts = VoidSequencerCharDB.switchLoadouts or {}
	return VoidSequencerCharDB.switchLoadouts
end

local function swFinished(configID)
	local s = sw
	C_ClassTalents.UpdateLastSelectedSavedConfigID(s.specID, configID)
	swDone(("now %s: %s. Your bars, key 1 and frame clicks follow the spec."):format(s.specName, s.label))
end

local function swLoad(configID)
	local s = sw
	if not s then return end
	local result, err = C_ClassTalents.LoadConfig(configID, true)
	if result == Enum.LoadConfigResult.Error then
		swDone("the game wouldn't load the " .. s.label .. " loadout" .. ((err and err ~= "") and (": " .. err) or "."))
		return
	end
	if result == Enum.LoadConfigResult.NoChangesNecessary then swFinished(configID) return end
	if result == Enum.LoadConfigResult.Ready then
		-- like Blizzard's Apply: commit only if changes are still staged
		if not C_Traits.ConfigHasStagedChanges(C_ClassTalents.GetActiveConfigID()) then swFinished(configID) return end
		if not C_ClassTalents.CommitConfig(configID) then
			swDone("the game wouldn't apply the " .. s.label .. " talents. Open Talents (N), pick \"" .. s.name .. "\" and Apply.")
			return
		end
	end
	-- the talent change casts: wait for the game to confirm it (or say it failed)
	s.applyID = configID
	swStage("apply", 20, "the talent change didn't confirm. Open Talents (N) to check \"" .. s.name .. "\".")
end

local function swImport()
	local s = sw
	if not s then return end
	if not C_ClassTalents.CanCreateNewConfig() then
		swDone("your loadout list for " .. s.specName .. " is full. Delete one in Talents (N), then try again.")
		return
	end
	swStage("create", 15, "the new loadout didn't arrive. Open Talents (N): if \"" .. s.name .. "\" is there, pick it and Apply.")
	local ok, res = pcall(function() local imp = VS.DetachedImporter(); return imp:ImportLoadout(s.build, s.name) end)
	if not ok or not res then
		swDone("couldn't make the " .. s.label .. " loadout" .. ((not ok) and (" (" .. tostring(res) .. ")") or " (see the error above)."))
	end
end

-- Spec is right: drop the loadout this feature made last time for this build (by ID), then
-- make it fresh.
local function swLoadout()
	local s = sw
	if not s then return end
	local store = swStore()
	local rec = store[s.key]
	local function exists(id)
		for _, c in ipairs(C_ClassTalents.GetConfigIDsBySpecID(s.specID) or {}) do
			if c == id then return true end
		end
	end
	if not (rec and rec.configID and exists(rec.configID)) then
		store[s.key] = nil   -- gone already (deleted by hand): nothing to clean up
		swImport()
		return
	end
	local old = rec.configID
	s.deleting = old
	swStage("delete")   -- cancels earlier deadlines; the fallback below checks it went
	-- the record is dropped only once the old loadout is really gone, so a failed delete
	-- never loses track of it (or fills a slot with a second copy)
	local failMsg = "couldn't remove the old \"" .. s.name .. "\" loadout. Delete it in Talents (N), then try again."
	if not C_ClassTalents.DeleteConfig(old) then swDone(failMsg) return end
	C_Timer.After(5, function()
		if sw ~= s or s.stage ~= "delete" then return end
		if exists(old) then swDone(failMsg) return end
		store[s.key] = nil
		swImport()
	end)
end

swFrame:SetScript("OnEvent", function(_, event, arg)
	local s = sw
	if not s then return end
	if event == "PLAYER_REGEN_DISABLED" then
		swDone("combat started, switch stopped. Try again after the fight.")
	elseif event == "PLAYER_SPECIALIZATION_CHANGED" then
		if arg == "player" and s.stage == "spec" and swCurrentSpecID() == s.specID then
			swStage("settle")
			C_Timer.After(1, function() if sw == s and s.stage == "settle" then swLoadout() end end)
		end
	elseif event == "TRAIT_CONFIG_DELETED" then
		if s.stage == "delete" and arg == s.deleting then
			swStore()[s.key] = nil
			swImport()
		end
	elseif event == "TRAIT_CONFIG_CREATED" then
		local ci = arg
		if s.stage ~= "create" or not ci or ci.name ~= s.name then return end
		swStore()[s.key] = { configID = ci.ID, build = s.build }
		local tf = PlayerSpellsFrame and PlayerSpellsFrame.TalentsFrame
		if tf and tf:IsVisible() then
			-- Talents was opened mid-switch: Blizzard's handler loads a new loadout itself
			swDone(("%s: %s made -- your open Talents window is putting it on."):format(s.specName, s.label))
		elseif C_ClassTalents.IsConfigPopulated(ci.ID) then
			swLoad(ci.ID)
		else
			s.newID = ci.ID
			swStage("populate", 10, "the new loadout is still filling in. Open Talents (N), pick \"" .. s.name .. "\" and Apply.")
		end
	elseif event == "TRAIT_CONFIG_UPDATED" then
		if s.stage == "populate" and arg == s.newID then
			swLoad(s.newID)
		elseif s.stage == "apply" and (arg == s.applyID or arg == C_ClassTalents.GetActiveConfigID()) then
			swFinished(s.applyID)
		end
	elseif event == "CONFIG_COMMIT_FAILED" then
		if s.stage == "apply" then swDone("the talent change failed (moved, or got interrupted?). Click again.") end
	end
end)

function VS.SwitchToBuild(specID, b)
	if sw then print(SW_P .. "a switch is already running.") return end
	if InCombatLockdown() then print(SW_P .. "leave combat to switch.") return end
	local idx, specName = swSpecIndex(specID)
	if not idx then print(SW_P .. "that spec isn't one of yours.") return end
	if C_AddOns and C_AddOns.LoadAddOn then C_AddOns.LoadAddOn("Blizzard_PlayerSpells") end
	if not (ClassTalentImportExportMixin and CreateFromMixins and C_ClassTalents.LoadConfig) then
		print(SW_P .. "the game's talent tools aren't available right now.") return
	end
	local tf = PlayerSpellsFrame and PlayerSpellsFrame.TalentsFrame
	if tf and tf:IsVisible() then print(SW_P .. "close your Talents window first, then pick the build again.") return end
	local canEdit, err = C_ClassTalents.CanEditTalents()
	if not canEdit then print(SW_P .. "talents can't change right now" .. ((err and err ~= "") and (": " .. err) or ".")) return end
	local label = b.name or "Build"
	sw = { specID = specID, specName = specName, build = b.build, label = label,
		name = "VS " .. label, key = specID .. ":" .. label }
	for _, e in ipairs({ "PLAYER_REGEN_DISABLED", "PLAYER_SPECIALIZATION_CHANGED", "TRAIT_CONFIG_CREATED",
		"TRAIT_CONFIG_UPDATED", "TRAIT_CONFIG_DELETED", "CONFIG_COMMIT_FAILED" }) do
		swFrame:RegisterEvent(e)
	end
	if swCurrentSpecID() ~= specID then
		swStage("spec", 20, "the spec change didn't finish (moved, or got interrupted?). Click again.")
		if not C_SpecializationInfo.SetSpecialization(idx) then swDone("the game refused the spec change.") return end
		print(SW_P .. "switching to " .. specName .. "... stand still for the cast.")
	else
		swLoadout()
	end
end

-- ---- Group Finder role follows the spec ----
-- WoW keeps the role boxes from your last queue, and follower dungeons switch your spec to
-- the role you queued as -- so a Resto druid with Tank still ticked got put back in Guardian
-- (2026-10-27). On any spec change: if the new spec's role isn't ticked, tick only that one.
-- A role that's already ticked leaves your boxes alone (tank + dps on purpose stays), and
-- Leader is never touched. The Group Finder refreshes itself from LFG_ROLE_UPDATE.
local ROLE_BOX = { TANK = 1, HEALER = 2, DAMAGER = 3 }
local function MatchQueueRole()
	if not (GetLFGRoles and SetLFGRoles) then return end
	local i = C_SpecializationInfo.GetSpecialization()
	local role = i and select(5, C_SpecializationInfo.GetSpecializationInfo(i))
	local box = role and ROLE_BOX[role]
	if not box then return end
	local leader, tank, healer, dps = GetLFGRoles()
	local ticked = { tank, healer, dps }
	if ticked[box] then return end
	SetLFGRoles(leader, box == 1, box == 2, box == 3)
	print("|cffcc66ffVoidSequencer|r: Group Finder role set to "
		.. (box == 1 and "Tank" or box == 2 and "Healer" or "Damage") .. " to match your spec.")
end
do
	local f, waitCombat = CreateFrame("Frame"), false
	f:RegisterEvent("PLAYER_SPECIALIZATION_CHANGED")
	f:RegisterEvent("PLAYER_REGEN_ENABLED")
	f:RegisterEvent("PLAYER_ENTERING_WORLD")   -- login / reload: the spec may have changed before
	f:SetScript("OnEvent", function(_, e, unit, isReload)
		if e == "PLAYER_REGEN_ENABLED" then
			if waitCombat then waitCombat = false; MatchQueueRole() end
			return
		end
		if e == "PLAYER_ENTERING_WORLD" then
			if not (unit or isReload) then return end   -- (isLogin, isReloadingUi); zoning is ignored
			C_Timer.After(3, function()
				if InCombatLockdown() then waitCombat = true else MatchQueueRole() end
			end)
			return
		end
		if unit ~= "player" then return end
		if InCombatLockdown() then waitCombat = true return end
		C_Timer.After(0.5, MatchQueueRole)
	end)
end

-- Puts the first build for the current spec on your talents and applies it. Handy while
-- leveling. With the Talents window open it only stages, and you click Apply Changes.
SLASH_VSIMPORT1 = "/vsimport"
SlashCmdList["VSIMPORT"] = function()
	local b = VS.RecommendedBuilds()[1]
	if b then
		VS.StageBuild(b.build, b.name)
	else
		print("|cffcc66ffVoidSequencer|r: no recommended build for " .. tostring(currentSpec) .. " yet.")
	end
end

-- ---- Rotation check: does the loaded rotation fit your talents? ----
-- Steps cast the first spell you can; one you don't have is skipped without a word, so
-- a rotation can look fine while half its steps fall through. This reports:
--   * spells the rotation uses that you don't have (not talented / not learned yet),
--   * steps where you have NONE of the spells (every press on them is wasted),
--   * talented active abilities the rotation never casts (some are utility -- fine),
--   * a hero-tree mismatch when the rotation was built for a specific one.
local function spellKnown(name)
	local info = C_Spell.GetSpellInfo(name)
	local id = info and info.spellID
	if not id then return false end
	if C_SpellBook.IsSpellKnown(id) then return true end
	local base = C_Spell.GetBaseSpell and C_Spell.GetBaseSpell(id)
	return (base and base ~= id and C_SpellBook.IsSpellKnown(base)) and true or false
end

-- Active (non-passive) abilities from talents you have, including your hero tree. Node
-- info also reflects talent picks that haven't been applied yet, so each spell must also
-- be known right now to count.
local function talentedActives()
	local out = {}
	local cfg = C_ClassTalents and C_ClassTalents.GetActiveConfigID and C_ClassTalents.GetActiveConfigID()
	local ci = cfg and C_Traits.GetConfigInfo(cfg)
	for _, treeID in ipairs(ci and ci.treeIDs or {}) do
		for _, nodeID in ipairs(C_Traits.GetTreeNodes(treeID) or {}) do
			local n = C_Traits.GetNodeInfo(cfg, nodeID)
			if n and n.activeEntry and (n.activeRank or 0) > 0 and not (n.subTreeID and not n.subTreeActive) then
				local e = C_Traits.GetEntryInfo(cfg, n.activeEntry.entryID)
				local d = e and e.definitionID and C_Traits.GetDefinitionInfo(e.definitionID)
				local sid = d and d.spellID
				if sid and not C_Spell.IsSpellPassive(sid) and C_SpellBook.IsSpellKnown(sid) then
					local nm = C_Spell.GetSpellName(sid)
					if nm then out[nm] = true end
				end
			end
		end
	end
	return out
end

local function activeHeroName()
	local cfg = C_ClassTalents and C_ClassTalents.GetActiveConfigID and C_ClassTalents.GetActiveConfigID()
	local sub = C_ClassTalents and C_ClassTalents.GetActiveHeroTalentSpec and C_ClassTalents.GetActiveHeroTalentSpec()
	local info = cfg and sub and C_Traits.GetSubTreeInfo(cfg, sub)
	return info and info.name
end

function VS.CheckRotation()
	local r = { missing = {}, dead = {}, unused = {}, total = 0, known = 0 }
	if IS_FOREVER or not VoidSequencerDB then return r end
	local used, seen = {}, {}
	local function note(name)
		name = name and strtrim(name)
		if not name or name == "" then return nil end
		used[name] = true
		if seen[name] == nil then
			seen[name] = spellKnown(name)
			r.total = r.total + 1
			if seen[name] then r.known = r.known + 1 else r.missing[#r.missing + 1] = name end
		end
		return seen[name]
	end
	-- A raw macro line ("/castsequence reset=combat A, B" or "/cast [cond] A"): check
	-- the spells it names. True if you have any of them.
	local function noteRaw(line)
		local body = line:match("^/%a+%s+(.*)$") or ""
		body = body:gsub("reset=%S+", ""):gsub("%b[]", "")
		local any = false
		for part in body:gmatch("[^,;]+") do
			local name = strtrim((part:gsub("^%s*!", "")))
			-- "null" is the castsequence's do-nothing slot (Outbreak once per combat), not a spell
			if name ~= "null" and note(name) then any = true end
		end
		return any
	end
	-- Check exactly what's loaded: the flat priority list in Priority mode, else the steps.
	for _, mode in ipairs({ "ST", "AOE" }) do
		local prio = VoidSequencerDB.priority
		for i, step in ipairs(seqOrPriority(mode) or {}) do
			local any, real = false, false
			for _, tagged in ipairs(step) do
				local sp = untag(tagged)   -- a line for the other main hand isn't loaded: skip it
				if sp and sp ~= "" then
					real = true
					if sp:sub(1, 1) == "/" then
						if noteRaw(sp) then any = true end
					elseif note(sp) then
						any = true
					end
				end
			end
			if real and not any then
				r.dead[#r.dead + 1] = (mode == "AOE" and "AoE" or "ST") .. (prio and " priority list" or (" step " .. i))
			end
		end
	end
	local d = DEFAULTS[currentSpec]
	for _, sp in pairs(curMods()) do note(sp) end
	for nm in pairs(talentedActives()) do
		if not used[nm] then r.unused[#r.unused + 1] = nm end
	end
	table.sort(r.missing); table.sort(r.unused)
	r.used = used
	r.hero, r.wantHero = activeHeroName(), d and d.hero
	r.heroMismatch = r.wantHero and r.hero and r.hero ~= r.wantHero or false
	return r
end

local function heroLine(r)
	return "rotation was built for |cffffd700" .. r.wantHero .. "|r, you're on |cffffd700" .. r.hero .. "|r"
end

-- One-line summary (options panel + chat).
function VS.RotationSummary(r)
	r = r or VS.CheckRotation()
	if r.total == 0 then return "|cff888888nothing to check|r" end
	-- Spells you don't have are left out of the button (and join it when you learn them),
	-- so missing ones are normal while leveling, not an error.
	local parts = {}
	if r.heroMismatch then parts[#parts + 1] = "|cffffaa33" .. heroLine(r) .. "|r" end
	if #r.missing == 0 then
		return "|cff55ff55OK|r -- all " .. r.total .. " spells known" .. (#parts > 0 and ("; " .. table.concat(parts, "; ")) or "")
	end
	return "|cff55ff55" .. r.known .. " of " .. r.total .. " spells|r -- the rest join as you learn them"
		.. (#parts > 0 and ("; " .. table.concat(parts, "; ")) or "")
end

function VS.PrintRotationCheck()
	local r = VS.CheckRotation()
	local P = "|cffcc66ffVoidSequencer|r rotation check (" .. specLabel(currentSpec) .. "): "
	print(P .. VS.RotationSummary(r))
	if #r.missing > 0 then print("  Not in your spellbook yet: " .. table.concat(r.missing, ", ") .. "  (left out of the button; each joins the rotation when you learn or talent it)") end
	if #r.dead > 0 then print("  Steps skipped until you learn their spell: " .. table.concat(r.dead, ", ")) end
	if r.heroMismatch then print("  Hero tree: " .. heroLine(r) .. ". Load a matching build or expect a weaker rotation.") end
	if #r.unused > 0 then print("  Talented but not in the rotation (fine if utility): " .. table.concat(r.unused, ", ")) end
	if VS.DaggerWarning then VS.DaggerWarning(r) end
end

-- Backstab (Subtlety) only works with a dagger in the MAIN hand; without one the
-- castsequence waits on it forever and key 1 looks broken. Say so.
function VS.DaggerWarning(r)
	-- (WoW Forever's rogue leaves Backstab / Ambush out without a dagger: DAGGER_MH_ONLY)
	if (select(4, GetBuildInfo()) or 0) < 100000 then return end
	r = r or VS.CheckRotation()
	if r.used and r.used["Backstab"] and not MainHandIsDagger() then
		print("|cffcc66ffVoidSequencer|r: |cffff5555Backstab needs a dagger in your MAIN hand|r -- "
			.. "equip one or key 1 stalls on Backstab.")
	end
end
-- ---- Healer key macros (Restoration) ----
-- Per-character macros for the keys around key 1, re-aimed out of combat whenever the
-- group or roles change: Lifebloom goes on the group's tank (in a raid: you, as top
-- raiders play it), Ironbark on whoever you hover else the tank, Nature's Cure and
-- Rebirth on whoever you hover. Macros can't look up "the tank" themselves, so the
-- tank's unit token is written into the macro text. VoidBars' suggested layout places
-- them (VoidSequencerAPI.HealMacros).
local HEAL_MACROS = {
	[105] = {   -- Restoration Druid (by spec ID: Resto Shaman shares the name)
		{ name = "VS Lifebloom", spell = "Lifebloom", aim = "tankFirst" },
		{ name = "VS Ironbark", spell = "Ironbark", aim = "hoverTank" },
		{ name = "VS Cure", spell = "Nature's Cure", aim = "hover" },
		{ name = "VS Rebirth", spell = "Rebirth", aim = "dead" },
	},
}

local function roleOf(unit)
	local r = UnitGroupRolesAssigned(unit)
	if issecretvalue and issecretvalue(r) then return nil end
	return r
end

-- Unit token of the group's tank (not you), or nil.
local function groupTank()
	if IsInRaid() then
		for i = 1, GetNumGroupMembers() do
			local u = "raid" .. i
			if UnitExists(u) and not UnitIsUnit(u, "player") and roleOf(u) == "TANK" then return u end
		end
	elseif IsInGroup() then
		for i = 1, 4 do
			local u = "party" .. i
			if UnitExists(u) and roleOf(u) == "TANK" then return u end
		end
	end
end

local function healMacroBody(m, tank)
	local t = tank and ("[@" .. tank .. ",help,nodead]") or ""
	local cond
	if m.aim == "tankFirst" then
		cond = (IsInRaid() and "" or t) .. "[@mouseover,help,nodead][@player]"
	elseif m.aim == "hoverTank" then
		cond = "[@mouseover,help,nodead]" .. t .. "[help,nodead][@player]"
	elseif m.aim == "dead" then
		cond = "[@mouseover,help,dead][help,dead]"
	else
		cond = "[@mouseover,help,nodead][help,nodead][@player]"
	end
	return "#showtooltip " .. m.spell .. "\n/cast " .. cond .. " " .. m.spell
end

-- Create / update this spec's macros. Out of combat only (macro edits are blocked in
-- combat). Returns { [spell] = macroName } for the ones that exist.
local healMacroTank
local function UpdateHealMacros(quiet)
	local list = currentSpecID and HEAL_MACROS[currentSpecID]
	if not list or InCombatLockdown() then return {} end
	local tank = groupTank()
	local out, full = {}, false
	for _, m in ipairs(list) do
		local body = healMacroBody(m, tank)
		local idx = GetMacroIndexByName(m.name)
		if idx and idx > 0 then
			local _, _, cur = GetMacroInfo(idx)
			if cur ~= body then EditMacro(idx, m.name, "INV_MISC_QUESTIONMARK", body) end
			out[m.spell] = m.name
		else
			local _, nChar = GetNumMacros()
			if nChar < ((Constants and Constants.MacroConsts and Constants.MacroConsts.MAX_CHARACTER_MACROS) or MAX_CHARACTER_MACROS or 30) and CreateMacro(m.name, "INV_MISC_QUESTIONMARK", body, true) then
				out[m.spell] = m.name
			else
				full = true
			end
		end
	end
	if full and not quiet then
		print("|cffcc66ffVoidSequencer|r: your character macro list is full -- free a slot so the healer key macros (Lifebloom on the tank, ...) can be made.")
	end
	if tank ~= healMacroTank then
		healMacroTank = tank
		local nm = tank and UnitName(tank)
		if tank and not (issecretvalue and issecretvalue(nm)) and nm and not quiet then
			print("|cffcc66ffVoidSequencer|r: Lifebloom / Ironbark keys now aim at " .. nm .. " (tank).")
		end
	end
	return out
end
do
	local f, pending = CreateFrame("Frame"), false
	for _, e in ipairs({ "GROUP_ROSTER_UPDATE", "PLAYER_ROLES_ASSIGNED", "PLAYER_SPECIALIZATION_CHANGED",
		"PLAYER_ENTERING_WORLD", "PLAYER_REGEN_ENABLED" }) do
		f:RegisterEvent(e)
	end
	f:SetScript("OnEvent", function(_, e)
		if e == "PLAYER_REGEN_ENABLED" and not pending then return end
		if InCombatLockdown() then pending = true return end
		pending = false
		C_Timer.After(1, function()
			if InCombatLockdown() then pending = true else UpdateHealMacros() end
		end)
	end)
end

-- Small read-only API for sibling addons (VoidBars' suggested layout): which spells
-- the rotation + held modifiers already cast, so they don't need their own key.
-- WoW Forever: CheckRotation stays off there (its warnings are for retail builds), so the spell
-- names come straight from the rotation: plain steps, castsequence lines and the head line
-- (FOREVER_HUNTER's Auto Shot). VoidBars uses this to keep them off the player's other keys.
local function rotationNames()
	local used = {}
	local function add(n)
		n = n and strtrim(n)
		if n and n ~= "" and n ~= "null" then used[n] = true end
	end
	local function addRaw(line)
		local body = line:gsub("^/%a+%s*", ""):gsub("%[.-%]", ""):gsub("reset=%S+", "")
		for part in body:gmatch("[^,;]+") do add(part) end
	end
	if not VoidSequencerDB then return used end
	local d = DEFAULTS[currentSpec]
	-- what key 1 casts in the mode you're in (the user's rogue, 2026-11-27): in PvP mode the PvP rotation (the one your
	-- talent set picks; VoidBars' suggested keys had left Hemorrhage and Ghostly Strike on keys 5 and Shift-2 while key
	-- 1 cast them), else ST + AoE. Not both: the ST rotation's Ambush and Slice and Dice would then stay off a PvP
	-- setup's keys although key 1 never casts them in PvP. VoidBars keeps a dungeon and a PvP setup apart (ModeSwap).
	local pvpOn = VS.PvpModeOn and VS.PvpModeOn() and not mine()   -- your own rotation has no PvP mode (Codex 11-27)
	-- the Farming activity: only its rotation (the same reasoning: what key 1 casts there, nothing else)
	local farmOn = not pvpOn and VS.Activity and VS.Activity() == "farm" and not mine()
	if farmOn then
		for _, step in ipairs((d and VS.FarmRotation(d)) or {}) do
			for _, sp in ipairs(step) do
				if type(sp) == "string" and sp ~= "" then
					if sp:sub(1, 1) == "/" then addRaw(sp) else add(sp) end
				end
			end
		end
	end
	for _, mode in ipairs((pvpOn or farmOn) and {} or { "ST", "AOE" }) do
		for _, step in ipairs(seqFor(mode, true) or {}) do
			for _, sp in ipairs(step) do
				if type(sp) == "string" and sp ~= "" then
					local s = sp:gsub("^%[n?o?dagger%]", "")
					if s:sub(1, 1) == "/" then addRaw(s) else add(s) end
				end
			end
		end
	end
	if pvpOn and not mine() then
		-- and its AoE version's (Blade Flurry, 12-14): key 1 casts it in PvP AoE, as in Dungeon's AoE
		local steps = {}
		for _, s in ipairs((d and VS.PvpAoeRotation(d)) or (d and VS.PvpRotation(d)) or {}) do steps[#steps + 1] = s end
		for _, step in ipairs(steps) do
			for _, sp in ipairs(step) do
				if type(sp) == "string" and sp ~= "" then
					local s = sp:gsub("^%[n?o?dagger%]", "")
					if s:sub(1, 1) == "/" then addRaw(s) else add(s) end
				end
			end
		end
	end
	for _, n in ipairs(d and d.headSpells or {}) do add(n) end
	-- in PvP mode, a spell key 1 only casts in a narrow case stays the player's on their bars (the rogue's Ambush
	-- after Ghostly Strike; their stealth-page Ambush is still theirs)
	if pvpOn then
		for n in pairs(d and d.keepOnBars or {}) do used[n] = nil end
	end
	return used
end

VoidSequencerAPI = {
	RotationSpells = function()
		if IS_FOREVER then return rotationNames() end
		return VS.CheckRotation().used or {}
	end,
	IsEnabled = function() return VS.GetEnabled() end,
	-- true when key 1 actually runs something for this character: a built-in rotation (WoW Forever's
	-- FOREVER_<CLASS> ones included) or one built in the editor. RotationSpells is empty on Forever,
	-- so VoidBars asks this before reserving key 1 for us.
	HasRotation = function() return VS.HasRotation() end,
	SyncVehicleKey = SyncVehicleKey,   -- VoidBars calls this when it parks / restores Blizzard's bars
	-- { [spell] = macroName } for this spec's healer key macros (made / updated now; out of combat)
	HealMacros = function() return UpdateHealMacros(true) end,
	-- The activity key 1 runs: "dungeon" (its Single Target / AoE), "pvp" or "farm" (see ACTIVITIES). VoidBars puts
	-- that activity's keys 2-7, Shift 1-7 and gear on with it.
	Activity = function() return VS.Activity() end,
	-- true in the PvP activity (VoidBars 1.4.x asks this)
	IsPvpMode = function() return VS.PvpModeOn() end,
	-- fn(pvp, activity) runs whenever the activity or ST / AoE is set (a click, a pick, login); can run in combat
	OnModeChange = function(fn) VS.modeWatchers = VS.modeWatchers or {}; table.insert(VS.modeWatchers, fn) end,
}

SLASH_VSCHECK1 = "/vscheck"
SlashCmdList["VSCHECK"] = function() VS.PrintRotationCheck() end

-- After a talent change (or level-up / spec swap) re-check once things settle and say so
-- in chat only when the result changed -- no spam on every login.
local lastCheck
local function AutoCheck()
	C_Timer.After(2, function()
		local r = VS.CheckRotation()
		local s = VS.RotationSummary(r)
		if lastCheck and s ~= lastCheck then
			print("|cffcc66ffVoidSequencer|r rotation check: " .. s .. ((#r.missing + #r.dead > 0 or r.heroMismatch) and "  (/vscheck for details)" or ""))
		end
		lastCheck = s
		if VS.RefreshOptions then VS.RefreshOptions() end
	end)
end
VS.AutoCheck = AutoCheck

-- ---- Rotation-editor API (Options.lua's editor, the VoidHub page) ----
-- The editor changes the tables VS.Seq() returns, then calls VS.Apply() to rebuild the macros.
-- The SUGGESTED rotation is never edited: the first change makes your own copy of it ("My <spec>"), picked at once,
-- so an update to the suggested one can't wipe your work (MyRotations.lua). The copy keeps everything key 1 did:
-- both step lists, the "every press" lines and the Alt / Ctrl / Shift casts.
local function suggestedHead()
	local d = not VS.unsupportedSpec and DEFAULTS[currentSpec]
	if not d then return "/startattack" end
	if d.healSelfLast then return "" end
	return ((d.macroHead or "/startattack\n"):gsub("\n+$", ""))
end
function VS.SuggestedLabel()
	if VS.unsupportedSpec then return VS.unsupportedSpec end
	return specLabel(currentSpec)
end
-- the name a new copy of the suggested rotation gets: "My Hunter", "My Unholy (San'layn)"
function VS.MineDefaultName()
	return "My " .. (VS.SuggestedLabel():gsub(" %(WoW Forever%)$", ""))
end
local function editable()
	if mine() or not (VS.Mine and VS.mineSlot and VoidSequencerDB) then return end
	local d = not VS.unsupportedSpec and DEFAULTS[currentSpec]
	-- what runs now (a talent set's own dungeon rotation included: the rogue's Mutilate one), copied
	local r = VS.Mine.Create(VS.mineSlot, VS.MineDefaultName(), seqFor("ST"), seqFor("AOE"),
		suggestedHead(), VoidSequencerDB.mods, { from = currentSpec, fromRev = d and ((d.rev or 0) .. ":" .. DEFAULTS_VER) or nil })
	VS.Mine.SetActive(VS.mineSlot, r.name)
	print("|cff9966ffVoidSequencer|r: your change started your own rotation, |cffffd700" .. r.name
		.. "|r. The suggested one stays as it ships; switch back any time under |cffffd700Rotation|r in /vseq.")
	if VS.RefreshOptions then VS.RefreshOptions() end
end
function VS.Seq(mode) return seqFor(mode) end       -- the step list that runs
function VS.AddStep(mode) editable(); local s = seqFor(mode); s[#s + 1] = { "" } end
function VS.RemoveStep(mode, i) editable(); table.remove(seqFor(mode), i) end
function VS.MoveStep(mode, i, dir)
	editable()
	local s = seqFor(mode); local j = i + dir
	if s[i] and s[j] then s[i], s[j] = s[j], s[i]; return j end
	return i
end
local function clean(e) return VS.Mine and VS.Mine.CleanEntry(e) or e end
function VS.SetSpell(mode, stepIdx, slotIdx, spell)
	editable()
	-- slotIdx nil = a new spell at the end of the step (+ Spell: only added once one is picked)
	local step = seqFor(mode)[stepIdx]; if step then step[slotIdx or (#step + 1)] = clean(spell) end
end
function VS.AddSpell(mode, stepIdx, spell)
	editable()
	local step = seqFor(mode)[stepIdx]; if step then step[#step + 1] = clean(spell or "") end
end
function VS.RemoveSpell(mode, stepIdx, slotIdx)
	editable()
	local step = seqFor(mode)[stepIdx]; if step then table.remove(step, slotIdx) end
end
-- Restore: on your own rotation, that mode's steps become the suggested ones again (the rest of it stays yours);
-- on the suggested rotation there's nothing to restore (it's never edited).
function VS.Defaults(mode)
	local my = mine()
	if not my then
		if VS.unsupportedSpec then
			print("|cff00c7ffVoidSequencer|r has no suggested rotation for |cffffd700" .. VS.unsupportedSpec
				.. "|r yet: build your own in the editor (/vseq).")
		end
		return
	end
	if mode == "AOE" then my.aoe = copySeq(VoidSequencerDB.seqAOE or { { "" } })
	else my.st = copySeq(VoidSequencerDB.seqST or { { "" } }) end
	VS.Apply()
end
-- Apply edits. Returns true if applied now, false if queued until combat ends.
function VS.Apply()
	LoadSequences()
	-- the first spell typed into an empty editor (or the last one removed) gives key 1 to us / back
	if VoidSequencerDB and VoidSequencerDB.enabled and (not VS.HasRotation()) ~= (VS.keyHeldEmpty == true) then
		ApplyEnabled()
	end
	return not InCombatLockdown()
end
-- Current spec name (for the options-panel header).
-- (a class with no rotation keeps currentSpec = DEFAULT_SPEC internally; show its real name, not
-- "Unholy" on a WoW Forever Hunter, the user's son's PC 2026-11-16)
function VS.CurrentSpec() return VS.unsupportedSpec or currentSpec end
-- For the rotation test (RotationTest.lua): spec ID, hero tree, spell check, rotation rev.
function VS.CurrentSpecID() return currentSpecID end
VS.ActiveHero = activeHeroName
VS.SpellKnown = spellKnown
function VS.RotationRev()
	local d = DEFAULTS[currentSpec]
	return d and d.rev or 0, d and d.gen and true or false
end
-- The shipped steps for a mode (read-only).
function VS.DefaultSteps(mode)
	local d = specDefaults()
	return d and (mode == "AOE" and d.aoe or d.st) or {}
end
-- Modifier ability assignments (ALT/CTRL/SHIFT -> ability), edited by the panel.
function VS.GetMod(mod) return curMods()[mod] or "" end
function VS.SetMod(mod, spell)
	editable()
	local m = curMods()
	if not mine() then   -- no rotation of your own possible yet (before the spec is known): the stored set
		VoidSequencerDB.mods = VoidSequencerDB.mods or {}
		m = VoidSequencerDB.mods
	end
	spell = clean(spell or "")
	m[mod] = spell ~= "" and spell or nil
	VS.Apply()
end
-- "Every press": the lines that run before each step (/petattack, /startattack, Auto Shot...)
function VS.GetHead()
	local my = mine()
	if my then return my.head or "" end
	return suggestedHead()
end
function VS.SetHead(text)
	editable()
	local my = mine()
	if not my then return end
	my.head = VS.Mine.CleanLines(text)
	VS.Apply()
end

-- ---- Your own rotations (MyRotations.lua) ----
function VS.MineList() return VS.Mine and VS.mineSlot and VS.Mine.List(VS.mineSlot) or {} end
function VS.MineActive() local my = mine(); return my and my.name or nil end
local function switched(msg)
	if InCombatLockdown() then print("|cff9966ffVoidSequencer|r: it loads when combat ends.") end
	VS.Apply()
	PushMode()
	if msg then print("|cff9966ffVoidSequencer|r: " .. msg) end
	if VS.RefreshOptions then VS.RefreshOptions() end
end
-- name = one of yours, nil = the suggested rotation
function VS.UseMine(name)
	if not (VS.Mine and VS.mineSlot) then return end
	VS.Mine.SetActive(VS.mineSlot, name)
	local my = mine()
	switched(my and ("running your rotation |cffffd700" .. my.name .. "|r.")
		or ("running the suggested rotation (|cffffd700" .. VS.SuggestedLabel() .. "|r)."))
end
-- blank = start from nothing; else a copy of what runs now (the suggested rotation or one of yours)
function VS.NewMine(name, blank)
	if not (VS.Mine and VS.mineSlot and VoidSequencerDB) then return end
	local r
	if blank then
		r = VS.Mine.Create(VS.mineSlot, name, { { "" } }, { { "" } }, suggestedHead(), {})
	else
		r = VS.Mine.Create(VS.mineSlot, name, seqFor("ST"), seqFor("AOE"), VS.GetHead(), curMods())
	end
	VS.Mine.SetActive(VS.mineSlot, r.name)
	switched("made |cffffd700" .. r.name .. "|r" .. (blank and ", empty: add steps in the editor." or "."))
	return r
end
function VS.RenameMine(old, new)
	if not (VS.Mine and VS.mineSlot) then return end
	local n = VS.Mine.Rename(VS.mineSlot, old, new)
	if VS.RefreshOptions then VS.RefreshOptions() end
	return n
end
function VS.DeleteMine(name)
	if not (VS.Mine and VS.mineSlot) then return end
	local wasActive = VS.MineActive() == name
	VS.Mine.Delete(VS.mineSlot, name)
	if wasActive then switched("deleted |cffffd700" .. name .. "|r; the suggested rotation runs again.")
	elseif VS.RefreshOptions then VS.RefreshOptions() end
end
local function classFile() return select(2, UnitClass("player")) end
function VS.ExportMine(name)
	local r = name and VS.Mine and VS.mineSlot and VS.Mine.Find(VS.mineSlot, name)
	if not r then   -- the running one, suggested included
		r = { name = VS.MineActive() or VS.SuggestedLabel(), st = seqFor("ST"), aoe = seqFor("AOE"), head = VS.GetHead(), mods = curMods() }
	end
	return VS.Mine.Export(r, classFile(), VS.mineSlot)
end
-- returns the new rotation, or nil + what's wrong; a warning when it's another class's
function VS.ImportMine(text)
	if not (VS.Mine and VS.mineSlot) then return nil, "Log in fully first." end
	local r, warn = VS.Mine.Import(VS.mineSlot, text, classFile())
	if not r then return nil, warn end
	VS.Mine.SetActive(VS.mineSlot, r.name)
	switched("imported |cffffd700" .. r.name .. "|r and switched to it." .. (warn and (" " .. warn) or ""))
	return r, warn
end

-- ---- What the picker offers ----
-- Spells in groups, like the spellbook: { { label = "Hunter", list = { names } }, ..., { label = "Pet", ... } }.
-- Learned, not passive, not another spec's.
function VS.SpellGroups()
	local out = {}
	local SB = C_SpellBook
	local bank = Enum and Enum.SpellBookSpellBank
	local SPELL = Enum and Enum.SpellBookItemType and Enum.SpellBookItemType.Spell or 1
	if SB and SB.GetNumSpellBookSkillLines and SB.GetSpellBookItemInfo and bank then
		for i = 1, SB.GetNumSpellBookSkillLines() or 0 do
			local line = SB.GetSpellBookSkillLineInfo(i)
			if line and not line.shouldHide and not line.offSpecID then
				local seen, list = {}, {}
				for k = line.itemIndexOffset + 1, line.itemIndexOffset + line.numSpellBookItems do
					local info = SB.GetSpellBookItemInfo(k, bank.Player)
					if info and info.itemType == SPELL and not info.isPassive and not info.isOffSpec and info.name
						and info.name ~= "" and not seen[info.name] then
						seen[info.name] = true; list[#list + 1] = info.name
					end
				end
				table.sort(list)
				if #list > 0 then out[#out + 1] = { label = line.name, list = list } end
			end
		end
		local n = SB.HasPetSpells and SB.HasPetSpells()
		if n and n > 0 and bank.Pet then
			local seen, list = {}, {}
			for k = 1, n do
				local info = SB.GetSpellBookItemInfo(k, bank.Pet)
				if info and info.name and info.name ~= "" and not info.isPassive and not seen[info.name] then
					seen[info.name] = true; list[#list + 1] = info.name
				end
			end
			table.sort(list)
			if #list > 0 then out[#out + 1] = { label = "Pet", list = list } end
		end
	end
	return out
end
-- { { text = shown, value = "/use ..." } }: worn trinkets with a use, then bag items with a use (potions, food...)
function VS.ItemChoices()
	local out, seen = {}, {}
	local getSpell = (C_Item and C_Item.GetItemSpell) or GetItemSpell
	local function nameOf(x) return (C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(x)) end
	for _, slot in ipairs({ 13, 14 }) do
		local link = GetInventoryItemLink("player", slot)
		if link and getSpell and getSpell(link) then
			local nm = link:match("%[(.-)%]") or ("slot " .. slot)
			out[#out + 1] = { text = ("Trinket %d: %s"):format(slot - 12, nm), value = "/use " .. slot }
		end
	end
	if C_Container and C_Container.GetContainerNumSlots then
		for bag = 0, 4 do
			for s = 1, C_Container.GetContainerNumSlots(bag) or 0 do
				local info = C_Container.GetContainerItemInfo(bag, s)
				local id = info and info.itemID
				-- only what belongs in a fight: no recipes (9), quest items (12) or Hearthstone & co. (15, misc)
				local instant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
				local classID = id and instant and select(6, instant(id))
				local skip = classID == 9 or classID == 12 or classID == 15
				if id and not skip and not seen[id] and getSpell and getSpell(id) then
					seen[id] = true
					local nm = nameOf(id) or (info.hyperlink and info.hyperlink:match("%[(.-)%]"))
					if nm then out[#out + 1] = { text = nm, value = "/use " .. nm } end
				end
			end
		end
	end
	table.sort(out, function(a, b) return a.text < b.text end)
	return out
end
-- every spell in one sorted list (the modifier menus, the VoidHub page): action bars, the spellbook, the rotation
function VS.SpellPool()
	local set, list = {}, {}
	local function add(nm) if nm and nm ~= "" and not set[nm] then set[nm] = true; list[#list + 1] = nm end end
	for slot = 1, 120 do
		local atype, id = GetActionInfo(slot)
		if atype == "spell" and id and C_Spell and C_Spell.GetSpellName then add(C_Spell.GetSpellName(id)) end
	end
	for _, g in ipairs(VS.SpellGroups()) do for _, nm in ipairs(g.list) do add(nm) end end
	for _, m in ipairs({ "ST", "AOE" }) do
		for _, step in ipairs(seqFor(m) or {}) do
			for _, sp in ipairs(step) do add(sp) end
		end
	end
	table.sort(list)
	return list
end

-- ---------------------------------------------------------------------------
-- Boot.
-- ---------------------------------------------------------------------------
-- Detect the current spec and (re)seed its sequences, then push them into the
-- secure env. Runs on login AND on live spec change, so swapping spec swaps the
-- rotation with NO /reload -- fixes the bug where switching Resto -> Guardian kept
-- firing the leftover heal sequence. Re-seeds only when the spec actually changed
-- (or version bump / first run), so a same-spec /reload keeps your edits.
local function sameSeq(a, b)
	if type(a) ~= "table" or type(b) ~= "table" or #a ~= #b then return false end
	for i = 1, #a do
		local x, y = a[i], b[i]
		if type(x) ~= "table" or type(y) ~= "table" or #x ~= #y then return false end
		for j = 1, #x do if x[j] ~= y[j] then return false end end
	end
	return true
end
local function sameMods(a, b)
	a, b = a or {}, b or {}
	for _, k in ipairs({ "alt", "ctrl", "shift" }) do
		if (a[k] or "") ~= (b[k] or "") then return false end
	end
	return true
end
local function anySpell(seq)
	for _, step in ipairs(seq or {}) do
		for _, e in ipairs(step) do if type(e) == "string" and e ~= "" then return true end end
	end
	return false
end
-- Until 1.2.0 the editor changed the suggested rotation itself, and an update put the suggested one back over your
-- edits. Once per spec: what you'd built becomes a rotation of your own (MyRotations.lua) and keeps running. When the
-- suggested rotation changed since (another version), your old one is kept too, but not switched on: you pick it.
-- one stored set of lists -> a rotation of your own when they differ from what ships; second value: switch it on
local function migrateOne(slot, key, st, aoe, mods, ver, rev)
	local old = key and DEFAULTS[key]
	if not old then   -- no suggested rotation behind them: you built them from nothing
		if anySpell(st) or anySpell(aoe) or not sameMods(mods, nil) then return VS.Mine.Create(slot, "My rotation", st, aoe, "/startattack", mods), true end
		return nil
	end
	if sameSeq(st, old.st) and sameSeq(aoe, old.aoe) and sameMods(mods, old.mods) then return nil end
	local sameVersion = ver == DEFAULTS_VER and (rev or 0) == (old.rev or 0)
	local head = old.healSelfLast and "" or ((old.macroHead or "/startattack\n"):gsub("\n+$", ""))
	return VS.Mine.Create(slot, sameVersion and "My edits" or "My edits (before the update)", st, aoe, head, mods), sameVersion
end
local function migrateEdits(slot)
	local db = VoidSequencerDB
	if not (VS.Mine and slot and db) then return end
	db.mineMigrated = db.mineMigrated or {}
	if db.mineMigrated[slot] then return end
	db.mineMigrated[slot] = true
	local made, active
	local seeded = type(db.seededSpec) == "string" and db.seededSpec or nil
	if db.seqST and (not seeded or seeded:match("^[^:]+") == slot) then
		local r, on = migrateOne(slot, seeded, db.seqST, db.seqAOE, db.mods, db.defaultsVer, db.seededRev)
		if r then
			made = r; if on then active = r end
			-- the suggested lists go back to how they ship, so switching back to it gives the real one
			local old = seeded and DEFAULTS[seeded]
			db.seqST = old and copySeq(old.st) or { { "" } }
			db.seqAOE = old and copySeq(old.aoe) or { { "" } }
		end
	end
	-- edits kept for this spec while you played another one
	for key, saved in pairs(db.specStash or {}) do
		if type(key) == "string" and key:match("^[^:]+") == slot and type(saved) == "table" and saved.st then
			local r, on = migrateOne(slot, key, saved.st, saved.aoe, saved.mods, saved.ver, saved.rev)
			if r then
				made = made or r
				if on and not active then active = r end
				db.specStash[key] = nil
			end
		end
	end
	if active then
		VS.Mine.SetActive(slot, active.name)
	elseif made then
		C_Timer.After(8, function()
			print("|cff9966ffVoidSequencer|r: the suggested rotation was updated. Your edited one is saved as |cffffd700"
				.. made.name .. "|r: pick it under |cffffd700Rotation|r in /vseq to keep using it.")
		end)
	end
end

local function ApplySpec()
	if not VoidSequencerDB then return end
	VS.unsupportedSpec = nil
	currentSpec = detectSpec()
	-- your own rotations belong to the spec (WoW Forever: the class), whichever suggested one is picked
	VS.mineSlot = type(currentSpec) == "string" and currentSpec:match("^[^:]+") or tostring(currentSpec)
	migrateEdits(VS.mineSlot)
	local specDef = DEFAULTS[currentSpec]
	if specDef then
		-- Your edits are kept per spec (and per rotation): the one you're leaving is
		-- stashed, and switching back restores it instead of re-seeding the defaults --
		-- unless the defaults changed since (a new version replaces old edits, as before).
		local db = VoidSequencerDB
		db.specStash = db.specStash or {}
		if db.seededSpec and db.seededSpec ~= currentSpec and db.seqST then
			db.specStash[db.seededSpec] = { st = db.seqST, aoe = db.seqAOE, mods = db.mods,
				aoeMode = db.aoe, actMode = db.act, ver = db.defaultsVer, rev = db.seededRev }
		end
		local saved = db.seededSpec ~= currentSpec and db.specStash[currentSpec]
		if saved and saved.ver == DEFAULTS_VER and (saved.rev or 0) == (specDef.rev or 0) and saved.st then
			db.seqST, db.seqAOE, db.mods, db.aoe = saved.st, saved.aoe, saved.mods, saved.aoeMode
			db.act = saved.actMode or (saved.pvpMode and "pvp") or nil
			db.seededSpec, db.defaultsVer, db.seededRev = currentSpec, DEFAULTS_VER, specDef.rev or 0
		end
		db.specStash[currentSpec] = nil   -- it's live in seqST/seqAOE now
		if VoidSequencerDB.seededSpec ~= currentSpec
			or VoidSequencerDB.defaultsVer ~= DEFAULTS_VER
			or (VoidSequencerDB.seededRev or 0) ~= (specDef.rev or 0)
			or not VoidSequencerDB.seqST then
			VoidSequencerDB.seqST  = copySeq(specDef.st)
			VoidSequencerDB.seqAOE = copySeq(specDef.aoe)
			VoidSequencerDB.seededSpec = currentSpec
			VoidSequencerDB.defaultsVer = DEFAULTS_VER
			VoidSequencerDB.seededRev = specDef.rev or 0
			-- Tanks live in AoE (M+ trash is the whole game), so default a tank spec
			-- to AoE mode on (re)seed; DPS/heal default to ST. You can still toggle
			-- per-fight (e.g. flip to ST on a lone boss).
			local si = GetSpecialization and GetSpecialization()
			local role = si and GetSpecializationRole and GetSpecializationRole(si)
			local TANKS = { Guardian = true, Blood = true, Protection = true, Brewmaster = true, Vengeance = true }
			VoidSequencerDB.aoe = (role == "TANK") or (TANKS[currentSpec] == true)
			VoidSequencerDB.act = nil   -- a freshly seeded spec starts in Dungeon (no PvP / Farming)
			-- seed this spec's modifier assignments (ALT/CTRL/SHIFT -> ability); the
			-- options-panel pickers edit these.
			VoidSequencerDB.mods = {
				alt   = specDef.mods and specDef.mods.alt,
				ctrl  = specDef.mods and specDef.mods.ctrl,
				shift = specDef.mods and specDef.mods.shift,
			}
		end
	else
		-- no defaults for this spec yet: don't seed wrong-class spells.
		-- the real name, for the spec-change message ("FOREVER_WARRIOR" reads "Warrior (WoW Forever)")
		local cls = type(currentSpec) == "string" and currentSpec:match("^FOREVER_(%u+)$")
		VS.unsupportedSpec = cls and (cls:sub(1, 1) .. cls:sub(2):lower() .. " (WoW Forever)") or currentSpec
		currentSpec = DEFAULT_SPEC
		if not VoidSequencerDB.seqST then VoidSequencerDB.seqST = { { "" } } end
		if not VoidSequencerDB.seqAOE then VoidSequencerDB.seqAOE = { { "" } } end
	end
	LoadSequences()
end

-- Dev: /vsforever runs this class's WoW Forever rotation on a retail character (and back).
SLASH_VSFOREVER1 = "/vsforever"
SlashCmdList["VSFOREVER"] = function()
	if not VoidSequencerDB then return end
	if InCombatLockdown() then print("|cff9966ffVoidSequencer|r: leave combat first.") return end
	VoidSequencerDB.testForever = (not VoidSequencerDB.testForever) or nil
	ApplySpec()
	PushMode()
	print("|cff9966ffVoidSequencer|r: Forever test " .. (VoidSequencerDB.testForever
		and ("|cff55ff55ON|r, running " .. tostring(currentSpec)) or "|cffff5555OFF|r"))
end

-- Pick the rotation for the current spec (nil = automatic: tuned, else your hero tree's).
-- Saved per character and spec; loads at once out of combat.
function VS.SetRotationPick(key)
	if InCombatLockdown() then print("|cffcc66ffVoidSequencer|r: leave combat to change the rotation.") return end
	VoidSequencerCharDB = VoidSequencerCharDB or {}
	VoidSequencerCharDB.rotPick = VoidSequencerCharDB.rotPick or {}
	if IS_FOREVER then
		-- WoW Forever: one pick per character (the spec API is a placeholder there). The class rotation picked on purpose
		-- is kept too (2026-12-07): without a pick a variant can choose itself (the warrior tank, by Shield Slam), and a
		-- Protection warrior who wants Fury must be able to say so.
		VoidSequencerCharDB.rotPick.forever = key or nil
	else
		local i = GetSpecialization and GetSpecialization()
		local specID = i and GetSpecializationInfo(i)
		if not specID then return end
		VoidSequencerCharDB.rotPick[specID] = key
	end
	if VS.Mine and VS.mineSlot then VS.Mine.SetActive(VS.mineSlot, nil) end   -- a suggested one runs; yours are kept
	ApplySpec()
	PushMode()
	ApplyEnabled()
	print("|cff00c7ffVoidSequencer|r loaded the |cffffd700" .. specLabel(currentSpec) .. "|r rotation.")
	if VS.RefreshOptions then VS.RefreshOptions() end
end

-- Key 1 belongs to VoidSequencer, so its action slot stays EMPTY. After a spec or talent
-- change the game drops newly learned spells into the first empty slot, which is slot 1
-- (the user, 2026-10-28: "that needs to be corrected every time"). SPELL_PUSHED_TO_ACTIONBAR
-- names the slot it used; a key-1 slot (main page 1, or a form / stealth page 7-10) is
-- emptied again. The spell stays in the spellbook. PickupAction is protected in combat,
-- so it waits for combat to end; never while something is on the cursor (a drag).
local KEY1_SLOTS = { [1] = true, [73] = true, [85] = true, [97] = true, [109] = true }
local pushed = {}
-- Only while VoidSequencer is on and owns key 1: bound elsewhere (or off), slot 1 is
-- an ordinary action button the player uses.
local function OwnsKey1()
	return VS.GetEnabled() and (VS.GetKey() or "1") == "1"
end
local function ClearPushedKey1()
	if InCombatLockdown() or GetCursorInfo() then return end
	if not OwnsKey1() then wipe(pushed) return end   -- re-checked: it can change in the wait
	for slot, spellID in pairs(pushed) do
		pushed[slot] = nil
		local t, id = GetActionInfo(slot)
		if t == "spell" and id == spellID then
			PickupAction(slot)
			ClearCursor()
			print("|cff00c7ffVoidSequencer|r: took " .. (C_Spell.GetSpellName(spellID) or "a new spell")
				.. " off key 1 (the game put it there). It's in your spellbook.")
		end
	end
end
-- Dual spec: each talent spec keeps its own action bars, and switching loads the other spec's saved bars a moment
-- AFTER the switch (the user, 2026-12-07: PvP -> Dungeon put Cold Blood on 1; the push above had been emptied, then
-- the Primary spec's own bars brought it back). After a spec switch the key-1 slots are checked again once the bars
-- have settled, and a spell there is taken off the same way.
local afterSwap = false
local cursorTries = 0
local function ClearKey1AfterSwap()
	if InCombatLockdown() then afterSwap = true return end   -- again when the fight ends
	-- something on the cursor (you're moving a spell or item): again a second later, for up to a minute (Sol 12-07:
	-- the retry only came after a fight)
	if GetCursorInfo() then
		afterSwap = true
		if cursorTries < 60 then cursorTries = cursorTries + 1; C_Timer.After(1, ClearKey1AfterSwap) end
		return
	end
	afterSwap, cursorTries = false, 0
	if not OwnsKey1() then return end
	for slot in pairs(KEY1_SLOTS) do
		local t, id = GetActionInfo(slot)
		if t == "spell" and id then pushed[slot] = id end
	end
	ClearPushedKey1()
end
-- New talents learned (WoW Forever, 2026-12-12: the user unlearned at the trainer, applied "Subtlety (raids)", and
-- Premeditation sat on key 1 with no push caught above). Any change to the spells you know checks the key-1 slots
-- again, once, a moment later (one timer however many events fire).
local spellsCheck = false
local function ClearKey1AfterSpells()
	spellsCheck = false
	ClearKey1AfterSwap()
end
local pushWatch = CreateFrame("Frame")
pushWatch:RegisterEvent("SPELL_PUSHED_TO_ACTIONBAR")
pushWatch:RegisterEvent("PLAYER_REGEN_ENABLED")
pushWatch:RegisterEvent("ACTIVE_TALENT_GROUP_CHANGED")
pushWatch:RegisterEvent("SPELLS_CHANGED")
pushWatch:RegisterEvent("TRAIT_CONFIG_UPDATED")
pushWatch:SetScript("OnEvent", function(_, event, spellID, slot)
	if event == "SPELL_PUSHED_TO_ACTIONBAR" then
		if not (KEY1_SLOTS[slot] and OwnsKey1()) then return end
		pushed[slot] = spellID
		C_Timer.After(0.5, ClearPushedKey1)   -- let the game finish placing it first
	elseif event == "SPELLS_CHANGED" or event == "TRAIT_CONFIG_UPDATED" then
		if not spellsCheck then
			spellsCheck = true
			C_Timer.After(2, ClearKey1AfterSpells)
		end
	elseif event == "ACTIVE_TALENT_GROUP_CHANGED" then
		C_Timer.After(1.5, ClearKey1AfterSwap)   -- the spec's own bars come in after the switch
		C_Timer.After(4, ClearKey1AfterSwap)
	else   -- a fight ended
		if afterSwap then C_Timer.After(0.5, ClearKey1AfterSwap)
		elseif next(pushed) then C_Timer.After(0.5, ClearPushedKey1) end
	end
end)

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:RegisterEvent("PLAYER_REGEN_ENABLED")
ev:RegisterEvent("PLAYER_SPECIALIZATION_CHANGED")
ev:RegisterEvent("TRAIT_CONFIG_UPDATED")
ev:RegisterEvent("PLAYER_LEVEL_UP")
ev:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
ev:RegisterEvent("SPELLS_CHANGED")
ev:RegisterEvent("GROUP_ROSTER_UPDATE")
local lastDaggerMH, spellsPending, lastInGroup
ev:SetScript("OnEvent", function(_, event, unit)
	if event == "GROUP_ROSTER_UPDATE" then
		-- joined or left a group: the solo rotation (d.solo) comes or goes; in a fight it waits for the end (seqDirty)
		local g = IsInGroup() and true or false
		if g ~= lastInGroup then
			lastInGroup = g
			if VoidSequencerDB and VoidSequencerDB.seqST then LoadSequences(true) end
		end
		return
	end
	if event == "SPELLS_CHANGED" then
		-- new / lost spells (level-up, talents): castsequences re-trimmed (trimSequence);
		-- debounced, and a no-op when the macros come out the same
		if spellsPending or not (VoidSequencerDB and VoidSequencerDB.seqST) then return end
		spellsPending = true
		C_Timer.After(1, function() spellsPending = nil; LoadSequences(true) end)
		return
	end
	if event == "PLAYER_EQUIPMENT_CHANGED" then
		-- main-hand swap between a dagger and another weapon: rebuild (NO_DAGGER_MH)
		if unit ~= (INVSLOT_MAINHAND or 16) or not VoidSequencerDB then return end
		local d = MainHandIsDagger()
		if d ~= lastDaggerMH then
			lastDaggerMH = d; LoadSequences()
			if not d then VS.DaggerWarning() end
		end
		return
	end
	if event == "TRAIT_CONFIG_UPDATED" or event == "PLAYER_LEVEL_UP" then
		AutoCheck()
		-- a talent change can switch hero tree, and with it the rotation variant
		-- (Unholy -> Unholy:San'layn): load it like a spec change, out of combat
		if event == "TRAIT_CONFIG_UPDATED" and VoidSequencerDB and not InCombatLockdown()
			and detectSpec() ~= currentSpec then
			ApplySpec()
			PushMode()
			ApplyEnabled()
			if VS.unsupportedSpec then
				-- same wording as a spec change: a spec without a built-in rotation loads
				-- nothing (it printed "loaded the Unholy rotation" on a Hunter, 2026-10-29)
				print("|cff00c7ffVoidSequencer|r has no built-in rotation for |cffffd700"
					.. VS.unsupportedSpec .. "|r yet. Build one in the editor (/vseq).")
			else
				print("|cff00c7ffVoidSequencer|r loaded the |cffffd700" .. specLabel(currentSpec) .. "|r rotation (hero tree changed).")
			end
		end
		if event == "PLAYER_LEVEL_UP" then
			-- Leveling: a saved loadout never gains points, so point at /vsimport (which
			-- re-lays the build onto your current talents) when there are points to spend.
			C_Timer.After(3, function()
				local b = VS.RecommendedBuilds()[1]
				local cfg = C_ClassTalents and C_ClassTalents.GetActiveConfigID and C_ClassTalents.GetActiveConfigID()
				local ci = cfg and C_Traits.GetConfigInfo(cfg)
				local treeID = ci and ci.treeIDs and ci.treeIDs[1]
				if not (b and treeID) then return end
				local unspent = 0
				for _, c in ipairs(C_Traits.GetTreeCurrencyInfo(cfg, treeID, false) or {}) do
					unspent = unspent + (c.quantity or 0)
				end
				if unspent > 0 then
					print("|cffcc66ffVoidSequencer|r: " .. unspent .. " new talent point(s). Type |cffffd700/vsimport|r to spend them ("
						.. (b.name or "recommended build") .. ").")
				end
			end)
		end
		return
	end
	if event == "PLAYER_LOGIN" then
		VoidSequencerDB = VoidSequencerDB or {}
		local newKey = VoidSequencerDB.key == nil
		for k, v in pairs(DB_DEFAULTS) do
			if VoidSequencerDB[k] == nil then VoidSequencerDB[k] = v end
		end
		VoidSequencerDB.log, VoidSequencerDB.reloadTrace = nil, nil   -- leftovers of removed debug logs
		-- 1.4.x saved PvP mode as its own switch position; it's the PvP activity now (Dungeon / PvP / Farming)
		local carryAct = VoidSequencerDB.pvp and "pvp" or nil
		VoidSequencerDB.pvp = nil
		-- the unreleased "Rogue: farming" / "Rogue: Mutilate daggers" picks (12-03..05) are activities / follow the talent
		-- set now: a pick of a rotation that no longer exists goes back to the class rotation, and Farming carries over
		local rp = VoidSequencerCharDB and VoidSequencerCharDB.rotPick
		if rp and type(rp.forever) == "string" and not DEFAULTS[rp.forever] then
			if rp.forever:find(":Farming$") then carryAct = "farm" end
			rp.forever = nil
		end
		if VoidSequencerCharDB then VoidSequencerCharDB.castlog, VoidSequencerCharDB.errlog = nil, nil end
		-- Seed the sequences for the character's CURRENT spec (see ApplySpec). This
		-- now also re-runs live on PLAYER_SPECIALIZATION_CHANGED, so swapping spec
		-- no longer needs a /reload.
		ApplySpec()
		-- the carried-over activity goes on AFTER ApplySpec: moving off a rotation that no longer exists restores the
		-- class rotation's stash or reseeds it, and either would overwrite it (Codex 12-05)
		if carryAct then VoidSequencerDB.act = carryAct end
		for k in pairs(VoidSequencerDB.specStash or {}) do
			if type(k) == "string" and k:find("^FOREVER_") and not DEFAULTS[k] then VoidSequencerDB.specStash[k] = nil end
		end
		-- (after ApplySpec: a first login has no rotation seeded before it)
		if newKey and VoidSequencerDB.enabled and VS.HasRotation() then
			print("|cff00c7ffVoidSequencer|r is on key |cffffd7001|r. Change it in /vseq.")
		end
		AutoCheck()   -- first run only records the baseline (spell data needs a moment)
		-- restore saved mode + position. A /reload in combat logs in under lockdown: the
		-- secure attribute / position wait for combat to end (ADDON_ACTION_BLOCKED, 2026-10-25).
		PushMode()
		if not InCombatLockdown() then
			local p = VoidSequencerDB.point or { "CENTER", 0, -150 }
			toggle:ClearAllPoints()
			toggle:SetPoint(p[1], UIParent, p[1], p[2], p[3])
		else
			pendingPlace = true   -- placed when combat ends
		end
		ApplyEnabled()
	elseif event == "PLAYER_SPECIALIZATION_CHANGED" then
		-- Live spec swap (e.g. Resto heal <-> Guardian tank): re-detect and load the
		-- new spec's rotation so the one-button stops firing the old spec's sequence.
		-- The event can fire for other units; only act on the player. A visible
		-- confirmation means the swap is never silent (the bug was you couldn't tell
		-- the heal sequence was still loaded while tanking).
		if unit == "player" or unit == nil then
			ApplySpec()
			-- ApplySpec set the role-default mode (tank -> AoE); push it to the button.
			local aoe = PushMode()
			ApplyEnabled()   -- one-mode specs (healers) hide the ST/AoE switch, others show it
			local oneMode = DEFAULTS[currentSpec] and DEFAULTS[currentSpec].oneMode
			if VS.unsupportedSpec then
				-- "loaded the Unholy rotation" on a Demonology warlock read as wrong
				-- spells being loaded (2026-10-25); nothing is seeded for these specs
				print("|cff00c7ffVoidSequencer|r has no built-in rotation for |cffffd700"
					.. VS.unsupportedSpec .. "|r yet. Build one in the editor (/vseq).")
			else
				print("|cff00c7ffVoidSequencer|r loaded the |cffffd700" .. specLabel(currentSpec)
					.. "|r rotation (" .. (oneMode and "one mode: who you hover decides" or (aoe and "AoE" or "ST") .. " mode") .. ").")
			end
			AutoCheck()
		end
	elseif event == "PLAYER_REGEN_ENABLED" then
		if pendingMode then pendingMode = nil; PushMode() end
		if pendingPlace then
			pendingPlace = nil
			local p = VoidSequencerDB.point or { "CENTER", 0, -150 }
			toggle:ClearAllPoints()
			toggle:SetPoint(p[1], UIParent, p[1], p[2], p[3])
		end
		if toggle.vsDragPending then toggle.vsDragPending = nil; VS.FinishToggleDrag(toggle) end
		if pendingEnable then pendingEnable = nil; ApplyEnabled() end
		if pendingKey then local k = pendingKey; pendingKey = nil; ApplyKey(k) end
		if VS.PendingModeKey() then VS.ApplyModeKey() end
		VS.RefreshKeyLight()   -- draggable again while the options are open
		-- flush any rotation edits made during combat
		if seqDirty then seqDirty = false; LoadSequences() end
	end
end)


-- for tools/cmd/vseq-pvp-test (offline): the defaults and how one step becomes its macro (head + step + tail)
VS._test = {
	DEFAULTS = DEFAULTS,
	setSpec = function(s) currentSpec = s end,
	stepToMacro = function(step) return stepToMacro(step) end,
	-- what LoadSequences found the rotation offers (PvP, Farming): set by hand offline
	setActs = function(t) VS.acts = t end,
	loadSequences = function() LoadSequences() end,
	detectSpec = function() return detectSpec() end,
}
