# Changelog

## [Unreleased]

### Fixed (playtest QA round 3, 2026-12-18)

- #12 Ending attract-loop Parade ("YOUR FOES", p4 Skeletons & p5 Wisps): both
  sprites draw their main body/rays in DMG shade 2 (`skeleton` `$1A` had 86
  shade-2 pixels at `#C0B490`; `wisp` `$08` fell back to `obj_palettes.item`
  with shade 2 at `#E8B030`), washing out against the pale parade sky.
  `creatures.skeleton` now uses dark warm-grey shade 2 (`#686050`) and
  charcoal outline (`#1C1814`), and `$08` has its own `creatures.wisp` entry
  with dark amber-bronze rays (`#6C5418`) around a golden core (`#FFF088`),
  restoring original DMG contrast.
- #13 Abyss 1_64 sea-serpents (`snake` tier-1 variant `A3A`, 27 damage):
  replaced the bright orange-yellow palette (`#F8D060/#D03828/#300808`) with a
  natural dark teal-slate sea-serpent palette (`#88B8B0/#386468/#0C181C`)
  matching DMG shade brightness and near-black outlines.
- #14 Character Select & Start Menu portraits (Mariah & Iolo): updated Mariah's
  and Iolo's 1-palette hero portrait colours so all four champions share warm
  natural skin tones and crisp dark outlines (Mariah: warm skin with dark
  plum-charcoal outline `#2C1428` instead of monochrome purple; Iolo: warm skin
  with dark espresso-brown beard/outline `#2C1C10` instead of olive-green).
- #15 Dungeon title card hearts (7:`$4619`, Cavern of Hatred & all dungeons):
  `CardHearts8` / `CardHearts9` now map the side-panel full heart tile `$F4`
  to BG palette 6 (unused on title cards) using the dungeon card's own dark
  background plus vivid red heart fill (`#E82820`) and deep ruby outline
  (`#781414`), keeping side-panel hearts red on every dungeon title card.
- #11 note (Mariah's throne-room staff): `ThroneObj9` / `ThroneOam9` now set
  `THRONE_ON = 2` for Mariah (`HERO_CACHED == 0`), colouring both halves of
  her kneeling mage staff (`$2A` and `$2E`) with warm wood-brown (`#986838`)
  in OBJ palette 1 while keeping Iolo's steel-grey sword (`$2E`) and Dupre /
  Shamino unchanged.

### Fixed (playtest QA round 2, 2026-12-17)

- #5 CGB double-speed timing: DX runs the CGB CPU at double speed, so the
  CPU-timed waits ran about twice as fast (castle intro 227 frames vs 257 in the
  original on SameBoy). The 256-iteration delay at 0:`$0739` now runs twice on CGB,
  and the frame-delay callers of the LY-145 wait (0:`$137C`, `$1506`, `$1867`,
  `$19FD`, bank 1 `$5367`, `$540E`) wait for the next LY `$91` instead of
  returning within the same line. Gameplay walking and area transitions keep the
  original frame counts.
- #8 The gold sprite in 1_5C was the ghost (`$04`), not a thrown blade: `$12` and
  `$3E` were listed as item "thrown blades" and took the gold item palette. They
  are the dragon tail graphics (missile templates, HP 1 / damage 7 like `$10` /
  `$3C`). With them moved to the dragon, 1_5C has room for the ghost's own pale
  spectral-blue palette, the same as in every other area.
- #9 Abyss lair dragons (1_65, also 1_61): the two 3-part dragons are built from
  `$00/$06` heads, `$10/$3C` body/wings and `$12/$3E` tails. `$10` was a teal
  "sea serpent" and `$12`/`$3E` gold items, so one dragon was teal with a gold
  tail. All six graphics now use the red dragon palette.
- #10 Black Knight on the 0_04 pier: grass/water showed through the visor holes
  (colour 0). The loader at 0:`$2969` now copies filled tiles from bank 9
  `BK_DX` on CGB (same hole fill as the champion faces). The DMG path restores
  bank 1 through 0:`$2990` so the return runs in bank 0; an earlier version
  returned inside bank 9 after mapping bank 1 and hung DMG loads of the Black
  Knight areas (0_04, 0_0B, 0_36).
- #11 Ending throne room: the kneeling champion's sword tile `$2E` used the
  hero's OBJ palette 0 (green). In that scene it is moved to OBJ palette 1, a
  copy of the champion palette with shade 2 steel grey.
- #7 Not changed: the troll sprite (`$22`, large `$24/$26`) shows mossy
  green-grey, slate blue or rust red. The monster templates give those three
  groups 1-2, 15-17 and 25 contact damage, so the colours are the intended
  tougher-variant shades, not per-area colours.

### Fixed (playtest QA round 1: value-matched colours, 2026-12-13)

Palette-only changes (plus one VRAM bank 1 glyph tweak); DMG mode is untouched.

- Cavern of Dishonor area 26* (hidden brick maze): the original draws the walls
  (graphic $08) and the brick floor ($0D) alike, so you have to find the path by
  walking. Red walls on a pink floor gave it away. The area now has its own
  theme, dishonor_maze (listed last: a theme inserted before the Abyss shifted
  its colours to the base set), with the same colours as Dishonor and graphic
  $0D on the walls' earth palette. Other Dishonor rooms keep the stone floor
  (graphic $0D is also the pebbled floor patch in 1C/21/23).
- The Abyss's spotted blocks ($24, bright orange fire palette) and spiky mounds
  ($3C) were mid-grey / dark in the original: they now use the Abyss earth
  palette (ember rust-brown, shade 1 about 0.6 x the floor, near-black spots and
  outline). Other dungeons keep the fire palette for them.
- Cavern of Injustice: the same spotted blocks were #F0A048 on a floor of nearly
  the same brightness. Fire shade 1 is now #B85C28 (burnt orange at about 0.6 x
  the floor), so the blocks read as dark lava again. Traps and drops keep
  shades 2 and 3.
- Side caves (0_29 and the other side cave): the dark hatched rock ($1C, grass
  palette) had shade 1 as bright as the tan floor (#98B050). The grass palette is
  now #587430 / #304810 there, so the hatch keeps its value contrast.
- Side-panel gold digits: the drop shadow is only drawn on the outside of each
  glyph. It used to fill the zero's counter and slash gap with dark pixels, so
  "10" read as "19" at 1x.
- Not changed: the hostile whirlwind sprite (OBJ tiles $3C-$47, wand-fire palette 7)
  shares its graphic and palette with the wand fireball and the weapon sprites,
  so it cannot be darkened without recolouring the player's weapons.

### Fixed (rare orange hit flash, 2026-12-13)

- The map hit flash no longer shows as an orange/red sprite on the rare frames
  where Prep8 is skipped. Root cause: Prep8 (palette bits + the XPrio9 copy
  that hides OBP1 entries) runs at the game's idle wait only when LY < 128, so
  it cannot run into VBlank. On heavy logic frames the wait comes at LY 128-145
  (about 0.1% of map frames measured), and W2Pal's fallback OamPass colours OAM
  itself, drawing OBP1 entries in OBP1_PAL (the fire palette on maps).
  The fallback now calls TierFar mode FB_SYNC_MODE first: XApply9 runs FbHide9
  (bank 9), which sets Y = 0 on map OBP1 entries in OAM (as XCopy4 does in the
  copy), only while X_FLASH (kept by XPrio9 on prepped frames: 64 frames after
  the last flash) says a flash is on. The scan takes under 2 lines (double
  speed), so fallback frames without a flash keep their VBlank time.
  Two bytes of W2Pal (call nz, SyncOBJ) make room in the full WRAM2 image.
- Fallback frames still draw overlapping sprites in CGB OAM order (no XPrio9
  copy): sorting needs more time than is left in VBlank there.

### Fixed (see-through faces in the attack poses, 2026-12-13)

- Champion attack poses (tiles $E0-$E3) no longer have see-through faces on
  DX floors. The COPY64 call at bank 0 $1989 now goes through AtkGfx3 (bank 3
  free space, mirrored in bank 9): on CGB it copies the same frame from
  HERO_ATK_DX (bank 9 $6600, built by dx_patch.hero_faces with
  HERO_ATK_FACE_BOX), where the enclosed face holes are shade 1. All four
  champions, side and down frames (plus gaps in the hair or helmet of
  back views). DMG keeps the original tiles (pixel-identical).

### Changed (Cave of Pride arrow volleys, 2026-12-13)

- The shooter statues' arrow volleys in the Cave of Pride (streak tiles
  $28-$2F, OBJ palette 7 via the weapon range) now read as wooden arrows with
  dark heads instead of red/orange fire streaks. The weapon palette's shade 3
  (arrowheads; black on DMG) goes from red #B03418 to dark rust #5C1C0C;
  shafts keep straw/wood. Champion arrowheads, bolts and the whip share the
  darker shade, and the wand fireball's edge is a darker red-brown.

### Changed (parked ship dark outline, 2026-12-13)

- The parked ship (metatile 0x49) now has a strong near-black outline and hull
  (#1C1008, the sailing ship's dark) instead of the wave blue. The ship's
  shade-2 edges join shade 3, and the surface water palette is light water,
  cream sail, wave blue, near-black. The 2026-11-18 wave remap (open-water
  0x0B/0x45-0x48 and the bank-3 scroll frames, 2->3) is reverted, so the sea
  tiles are original again: waves are shade 2 (blue) and the few original
  shade-3 water specks are near-black, as they are on DMG. The parked ship
  loses its brown deck line (one palette cannot hold water, cream, brown, blue
  and black, and no surface BG palette is spare). Town/dungeon 0x0B waves go
  back to their palettes' shade 2. On DMG the ship's edges are now black.

### Fixed (hero "fighting" rocks, face holes and orange hit flash, 2026-11-21)

- Overlapping sprites now follow the original DMG priority (by X) instead of
  CGB OAM order: when the rolling rock passes the hero, it covers the same half
  it does on the original. Bank 9 `XPrio9` re-orders a copy of the shadow OAM
  (only when an overlap or map flash is present) and `XApply9` re-DMAs it in
  VBlank; dense rows (>10 sprites per 8-line band) keep the game order.
- The map hit flash (OBP1 = `$00`, i.e. floor-coloured on DMG) no longer shows
  as an orange/red fire-palette sprite; flashing sprites are hidden instead.
- Champion walk sprites no longer have see-through faces on the lavender
  floors: enclosed transparent face pixels are filled with shade 1 in a bank 9
  copy of the walk graphics, loaded on CGB only (all four champions).

### Fixed (blank start-menu runes after a 2ca3353 save state, 2026-11-18)

- Start-menu rune icons no longer come up blank after loading a 2ca3353-era
  save state. Variant B kept the rune OBJ/BG palette indices in WRAM2
  `$DFF8-$DFFF`, filled only when the WRAM2 image is copied at CGB boot; a
  2ca3353 state leaves those bytes as `$FF`. On the next menu LCD-on,
  `RuneMenu8` wrote that `$FF` into OAM and BG attributes (VRAM bank 1 and
  flips), so every collected rune boxed out blank. Cold boot was fine. The
  8-byte index table is now copied from bank 8 ROM (`$7CB9`) into WRAM at
  every start-menu LCD-on (LCD off), masked to 3 bits, before `RuneMenu8`
  runs.

### Fixed (parked ship cream square and inventory-close flash, 2026-11-18)

- The parked ship (metatile 0x49) no longer sits on a parchment square in the
  sea. Surface themes share a boat water palette (light water, cream sail, brown
  hull, mid-blue waves); 0x49 moves from wood to water. Open-water tiles 0x0B
  and 0x45-0x48, plus the four bank-3 scrolling frames of 0x0B at $5B00, have
  their wave mid-tone remapped 2->3 so the sea does not pick up the hull brown. The ship's outline shares that mid-blue (not the sailing
  sprite's near-black). Fountain 0x0F is unchanged; town/dungeon 0x0B waves are
  slightly darker (standard water colour 3).
- Overworld cottages (0x4C) no longer sit on a parchment square: surface wood
  colour 0 is the local grass colour 0 so houses blend with the lawn. Wood A/B
  icons therefore get a green colour 0 on surface side panels (same kind of
  exception as grass/water icons already had). fire/gold/stone/earth/ui stay
  parchment so hearts, coins and the rest of the panel are unchanged.
- The two-frame white flash when closing the inventory is original behaviour
  (LCD off, then two LCD-on frames before the map is drawn). Not a DX bug;
  left alone.

### Fixed (Carmelo's b9c516e review, 2026-10-11)

- An item dropped live on the map (cheese, keys, any pickup) now shows its own colour from
  the first frame. The drop (bank 0 `$145E`) draws the slot's tiles before the per-frame
  `LiveFloor` refresh, so they took the slot's stale palette (often fire orange) for about a
  second until the attribute sweep reached them. `W2Meta` now refreshes the floor-slot LUT
  (`FloorItems`, which keeps BC/DE) before writing attributes for a floor-item tile
  ($40-$7B); other metatiles pay nothing. Bytes from a shorter `W2Meta` range check / row
  advance, a shared `Sweep` exit and `LiveFloor`/`FloorItems` tightening. Hardware scan
  unchanged (VRAM/palette blocked 0, OAM 22).

### Fixed (Carmelo's a44eb26 review, 2026-10-11)

- Sailing: the ship and the land around it no longer turn blue. The overworld has its own
  ROM theme (9), so the surface test (`MAP_THEME` 0) missed it and the ship kept a stale
  palette; `NatSurf` + bank-9 `NAT_SURF` mark surface themes. The voyage redraw (bank 1
  `$544E`, new hook `cell_redraw`) copied map cells without attributes; it now writes them
  (`W2Cell`).
- The ship has its own colours (option A of the sail mockups): white/cream sail, wood rigging,
  near-black hull (`rov_palettes.yaml` `ship`, class `ship`, bank-9 `NAT_SHIP`). Surface areas
  reserve one OBJ palette for it; every overworld / town / Abyss-isle area still fits in
  palettes 1-6 (at most 5 classes, area 04).
- Weapon sprites (arrows, bolts, boomerang, throwing axe, whip, hit puff, wand fireball, wand
  cast spark, Lightning Amulet bolt) share the projectile palette 7 (wood / straw / rust with
  dark outlines) instead of the champion's (Iolo's arrows and boomerang were green). The sword
  blade stays with the champion.
- Portraits: Lord British (robe red off the hair), Chuckles (brow and ear skin), Utomo,
  Taynith (cloak off the face), Penumbra (hairline), Eep Eep (the hole under him earth brown,
  not a red puddle), Gnu Gnu (neck and jaw stay skin; shirt folds red), Johann (eyebrows
  brown, not olive; the left edge of his jaw skin), Loubet (left eye skin; his short beard
  brown, the coat stays teal), Melissa (cheek beside the nose skin, not hood red), Zoltan
  (hairline under the bandana and the beard edge brown, not lavender / purple), Finn (fringe
  under the cap brown; the cap keeps its blue stripes). Finn's fringe and Zoltan's hairline
  shared a shade with the cap / bandana fill inside the same tiles, so the DX build remaps
  those tiles' shades (`game_layout.PORTRAIT_REMAPS`, data only, original bytes verified)
  and colours them with `finn_cap` / `zoltan_band`. Pixel audit of every portrait (face and
  hair pixels against hat / hood / clothes palettes): nothing else found.
- Rune shrine: the champion no longer flashes between his colours and a creature colour while
  he walks up to the altar. Off the map, `SlotCount` now reports no loaded monster slots, so
  the walk frames (tiles $80-$8F, which the dungeon's stale slot count made creature
  palette 1) stay in the champion's palette. The original keeps OBP0 throughout the walk.
- Floor items: heart key red, rock grey; the Cavern of Selfishness boulders and cobbles grey
  stone. Item $17 (was labelled "lamp") is the Lightning Amulet: gold on the floor, in the
  menu and on the side panel.
- Flask of oil ($06): fire palette (orange flame, dark glass) instead of water. Dropped with
  the LCD on it was drawn in the floor slots' default fire (gold-orange) and turned blue when
  `LiveFloor`'s attribute sweep caught up (~1 s); now both are fire. Cheese ($2F, and $35,
  what a dropped cheese becomes) is cheese yellow (gold) instead of wood brown.
- Music: not changed. The dungeon song and the slow-down in crowded rooms match the original
  (the driver ticks once per main-loop pass, so game lag slows it there too).

### Changed (talk-dialog portraits in per-tile colours, 2026-10-11)

- Portraits break the one-palette limit: each of the 16 portrait tiles picks its palette.
  `DlgPortrait8` loads the portrait's base palette into BG palette 5 as before and up to two
  more into UI palettes the dialog screen does not show (grass, water, stone, wood, minus the
  two the side-panel A/B icons use: `PORTRAIT_SLOTS`), and writes the tile palettes into the
  live LUT before the attribute fill. The next screen reloads its theme and LUT, so the
  borrowed palettes come back. Text, frames and side panel are unchanged.
- Human NPCs: face tiles in natural skin (ecffaca), hair / hat / hood / clothes tiles in their
  map hue at ecffaca contrast: Chuckles' jester hat red and green, Melissa's hood rose,
  Penumbra's hair indigo, Taynith's hood forest green, Ariana's hair gold, Zoltan's bandana
  purple, Finn's cap blue, Loubet teal, Johann olive, Utomo saffron (outline only). Royals:
  skin face, gold crown, red robe. Animals, the sign and the Black Knight keep one palette.
- Config: `rov_palettes.yaml` `portrait_palettes` (named, with a `why`; `bold` for the two
  saturated fills, jester red and royal red) and `dialog_portraits` `tiles` / `pals`; the
  builder validates them (2 extra palettes at most, enough free palettes for any A/B icons).
  Bank 8: `PORTRAIT_TAB` entries are now (portrait, base, extra 1, extra 2, tile map),
  `PORTRAIT_POOL` `$7A00` (was the unused THEME_OBJ_ROM), `PORTRAIT_SLOTS` `$7B80`.

### Changed (NPC portraits and sprites at ecffaca contrast, 2026-10-11)

- Every portrait (except the Black Knight's inverted helm) keeps the value contrast of the
  ecffaca portraits: light / mid within 8% of the earth palette's luminance (208 / 123), the
  line shade as dark (<= 34). Character colour is only a hue shift of the mid and line shades;
  human faces stay skin (light `#F6C5A4`, mid a skin shadow tinted toward the character).
  Royal portraits: `#F8CCA0` / `#AC6F44` / dark royal red `#4A0C14`. New test
  `test_portrait_contrast_like_ecffaca`.
- Map sprites of the named NPCs (v4, distinct hues): most NPC sprites draw body and outline
  in colour 3, so colour 3 is the saturated character hue at luminance ~50-80 (dark enough to
  outline on castle, town and dungeon floors) and colour 2 the hood / hair / trim at ~123.
  Hues spread round the wheel: Chuckles red with green trim, Klip/Klop chestnut, Dr Cat
  ginger, Utomo saffron, Johann olive, Taynith forest green, Loubet teal, Finn blue, Penumbra
  indigo, Zoltan purple, Ariana plum (gold hair), Melissa rose; Sherry, Kador, Beh Lem stay
  near-neutral. Portraits keep skin faces and carry the hue in their line (`line:` now takes
  a colour, the map hue at ~27). Tests: same-sprite NPCs and common pairs differ by > 40
  degrees of hue; portrait lines stay in the map body's hue family.

### Changed (named NPCs in their own colours on the map, 2026-10-11)

- Each named NPC now has its own natural colour on the map, allocated per area like the
  creatures (`rov_palettes.yaml` `npcs`, with a `why` per entry): Chuckles jester green/red,
  Dr Cat orange tabby, Kador white, Sherry mouse brown-grey, Klip and Klop one chestnut horse,
  Beh Lem slate grey, Utomo saffron, Finn sailor blue, Ariana plum, and the NPCs that share a
  graphic by template: Penumbra midnight blue, Taynith forest green, Melissa rose (hooded
  figure `$46`), Johann green, Loubet teal, Zoltan purple (townsman `$6A`). Unnamed townsfolk,
  Lord British, guards and royals keep their shared palettes.
- Allocation: NPCs go after creatures and shared classes; when a room wants more than 6
  palettes, folk is loaded before them and the NPCs that do not fit wear folk brown. A
  shared-graphic NPC whose area lists one named variant only gets that variant's colours in a
  single palette. Overflow: town `$01` (Johann, Loubet brown) and Pride/Abyss `$38` (Dr Cat
  brown).
- Talk-dialog portraits of the named NPCs use exactly their map colours (`npc:`); royal
  portraits (Lord British, Gnu Gnu, Eep Eep) have a skin-tone face with royal red only in the
  outline / crown shade instead of a red face with a navy outline.
- Parade: the two friends pages show the NPC colours (page 2 preloads 3 palettes).
- Runtime: bank 9 `NAT_NPC` (`$7A00`), WRAM3 scratch `NAT_TM` (`$D1C0`), `NAT_NPCS`
  (`$D200`); `TIER_TAB` also carries the NPC template tiers. Worst-case allocation
  ~+1% vs HEAD on the same scenes (the NEED/PH/SZ clear is unrolled).
- SameBoy vs ecffaca: blocked writes unchanged (OAM 24, pre-existing parade; VRAM/BGPD/OBPD 0);
  re-colour stress in towns `$01`/`$55`: OCPD writes all at LY 146 (VBlank), 0 blocked, Prep8
  ends by LY 79 (HEAD 74); parade OCPD writes LY 147-150, 0 blocked.

### Changed (talk-dialog portraits in their speakers' colours, 2026-10-11)

- Every talk-dialog portrait now takes the colours of the speaker's map sprite instead of the
  shared `earth` skin tones (named NPCs: their map colours, royals softened, see above), signs pale gold like the map sign, and the Black Knight a near-black helm
  (dark steel plates, grey trim, black outline) like his sprite. `rov_palettes.yaml`
  `dialog_portraits`, keyed by the portrait byte of the speaker's text record (`sprite` = map
  graphic whose colours are used, or explicit `colors`).
- Runtime: bank-8 `DlgPortrait8` (from `SceneHook`, LCD off) reads the portrait byte the game
  keeps on its stack at the dialog LCD-on 0:`$1323` and loads BG palette 5 from `PORTRAIT_TAB`
  (bank 8 `$7F00`); text, frame and side panel unchanged. SameBoy: no new blocked writes.

### Changed (natural creature colours, 2026-10-10)

- Monsters use one natural colour per creature everywhere (`rov_palettes.yaml` `creatures`:
  rats brown, slimes green, skeletons bone, trolls mossy green-grey, ...). A different shade
  marks only a tougher version of the same sprite (slime, gremlin, skeleton, jagger, troll,
  snake, centipede). Replaces the green/red/purple tier palettes, the per-area knight theme and
  the Black Knight palette borrow.
- OBJ palettes 1-6 are allocated per area to the classes present and re-allocated when the
  loaded sprites change (outside VBlank, CRAM writes in VBlank only). In the 4 areas that want
  more than 6 palettes the variants fall back to the base colour.
- The attract parade preloads each foe page's colours during the previous page.
- SameBoy: OAM blocked writes 24 (HEAD 25, pre-existing parade OamPass), OBPD 0 blocked.

### Changed (Black Knight near-black via palette borrow, issue #10, prototype 2026-10-08)

- The Black Knight (`$52`) borrows the `royal` OBJ palette 5 while he is loaded and no other
  royal sprite (Lord British, guards, `$50`) is drawn; the runtime rewrites that palette with
  `knight_colors` (near-`black` by default; `steel` and the `black_helm` experiment available) and puts the royal colours back as
  soon as a royal sprite is drawn and on every non-map screen. Tier-2 trolls keep the elite
  purple; the purple stays the knight's fallback. One CRAM palette write (8 bytes) in VBlank,
  only on a change made with the LCD on (`KnightScan8` / `KnightSet8` / `KnightSync8`).

### Fixed (Black Knight colour, issue #10, 2026-10-08)

- The Black Knight (sprite `$52`) no longer uses the `royal` OBJ palette meant for Lord British,
  which drew his grey armour red. He uses the dark `monster_elite` purple everywhere (overworld
  and dungeons); no OBJ palette is free for a separate steel colour.

### Fixed (attract-mode parade, 2026-10-08)

- The "YOUR FRIENDS / YOUR FOES" parade of the title/attract loop now colours each sprite like
  in gameplay: foes in the monster palette (base tier, green), Lord British and Gnu Gnu royal,
  the wisp gold, townsfolk folk. It used OBJ palette 0 for everything after power-on, and the
  last area's sprite-slot palettes after a game. Bank-7 hook on the parade's graphics loader
  (`ParadeLoad`, 7:`$7FF8`), table `PARADE_PAL_ROM` built from OBJPAL
  (`reverse_engineering/notes/ending.md`).

### Fixed (hardware timing, monster flash, panel icons, 2026-10-03)

- VBlank budget on real hardware: sprite palettes are now computed at the game's idle waits
  (halt wait 0:`$1EE7`, VBlank-flag wait 0:`$02EA`, animated-tile wait 0:`$175A`) into the shadow OAM, so the OAM DMA carries them
  and the VBlank hook no longer overruns. Instrumented SameBoy: blocked VRAM writes 3,184 → 0,
  blocked OAM writes 436 → 36 (2 title frames), palette writes 0 (`reverse_engineering/notes/hardware_timing.md`).
  This fixes torn animated tiles (the game's 0:`$176A` copy) and one-frame wrong sprite palettes.
- Strong monsters no longer flash the base (green) palette for a frame when they spawn or change
  sprite slot: tiers are rebuilt from the records right before the DMA (0 wrong frames in 6,400).
- A/B icons no longer sit on a tinted square: new `overworld` BG theme (areas 00, 02-05, 46 alt)
  with parchment colour 0 for stone/wood/earth/fire; Lycaeum grounds, market and Simon's shop
  aligned; water/grass item icons fall back to the panel palette on surface maps (`IconPal`).
  Food and rocks now use `wood` instead of `earth`.
- Start menu: the portrait (BG palette 5, `earth`, now unused by items) takes the current
  champion's colours (Mariah violet, Iolo green, Dupre red, Shamino leather).
- Side-panel live refresh gets more VBlank time (1,519 → 2,260 cells per 600 frames).

### Added (tools)

- `tools/sameboy_harness` + `scripts/hw_access_scan.py`: SameBoy-core write logger for
  VRAM / CGB palette / OAM access while blocked, per speed and PC.

### Changed (monster variants and floor pickups, 2026-10-02)

- Monster templates decoded (`reverse_engineering/notes/monsters.md`). Each monster graphic keeps
  one colour everywhere; variants of the same sprite with more HP/damage use the next tier:
  `monster` green (OBJ 1), `monster_strong` red (OBJ 2), `monster_elite` purple (OBJ 3). Tiers
  come from the template (bank-2 allocator hook, `monsters.py` at build time), never from the area:
  red slimes (48/16 vs 64/8), strong gremlins, 25-damage skeletons, big rock beasts and worms,
  three troll tiers.
- Removed the per-dungeon steel tint of the black knights (`obj_themes`); they are `royal`
  everywhere. Replaced the fiend/beast/undead OBJ palettes. Rat moved to `monster`, imp `$40` and
  `$5E` (talking NPCs only) to `folk`.
- Floor pickups (BG tiles `$40-$7B`) use their item's palette (gold coins/keys/stars, red hearts
  and potions, steel swords/armour, wood bows, blue flasks/staffs, brown food) instead of all red.

### Added (end game and story screens, 2026-10-02)

- The ending, credits, death screen and rune shrine are colorized
  (`reverse_engineering/notes/ending.md`): congratulations text in royal purple on vellum; the
  throne room with stone walls, sky windows, a crimson banner with a gold ankh, a gold throne,
  Lord British in red and carpeted steps; credits in cream on night blue; ledger-green high
  scores; the friends-and-foes parade on pale sky paper with folk-brown sprites; the rune shrine
  in lavender marble with golden light and a red rune; the skull in bone on blood-black with
  white/gold stars.
- Scene mechanism: bank-8 `SceneHook` (via WRAM2 `SceneTramp`) picks a theme, picture LUT and
  OBJ palette 0 per LCD-on site (`bg_tile_categories.yaml scenes`, `rov_palettes.yaml scene_obj`).
- The rune text (0:`$0AEB`) and the 2-player "Please wait" screen (0:`$14FF`) are dialog sites
  (they showed map colours, with blue blocks behind spaces).
- Dungeon title cards are tinted per dungeon (`rov_palettes.yaml card_tints`); the Cavern of
  Hatred card is unchanged.
- The side-panel gold amount is bright gold with a dark shadow on map screens (digits redrawn
  into VRAM bank 1).
- Not handled: 2-player-only screens (game over, score, link "Please wait"), which keep the
  default text colours.

### Added (champion colours, 2026-10-02)

- Each champion has its own sprite colours, picked from `$D133` (0 Mariah, 1 Iolo, 2 Dupre,
  3 Shamino; `reverse_engineering/notes/heroes.md`): Mariah in violet robes, Iolo in forest
  green, Dupre in steel armour with red trim, Shamino in a dark green cloak with leather brown.
  Walking, the attack pose and weapon, and the entrance-cutscene champion all follow; monsters
  and NPCs are unchanged.
- The champion-select portraits each get their own palette (BG palettes 1-4) to match.
- `rov_palettes.yaml` `heroes`; bank 8 `HERO_OBJ_ROM`, WRAM2 `HERO_CACHED`/`HERO_BG`.
- Not handled: the 2-player (link cable) partner sprite.

### Added (themes for castles, shops and side caves, 2026-10-02)

- Every valid area outside the dungeons was identified from NPC dialog and warps
  (`reverse_engineering/notes/areas.md`). Each now has a theme instead of the Hatred fallback:
  `castle` (Lord British's castle wings), `simon` (Lord Simon's castle), `lycaeum_grounds` /
  `lycaeum`, `town` (Gnu Gnu's shops, Utomo's armoury), `market` (Gnu Gnu's stall, the Isle of the
  Avatar shop), `catslair`, `sidecave` (spider-web cave, Loubet's cave), `abbey` (Empath Abbey),
  `gypsy` (Zoltan's camp). Lord British's throne room, the overworld and the dungeons are unchanged.
- Theme table 16 -> 32 ROM themes; themes share up to 16 metatile palette maps through `MP_IDX`.
  `surface: true` lets a theme claim surface-atlas areas.
- Area `08*` mapped to Injustice; `22` (unreached copy of Hatred `23`) to Hatred.

### Added (per-dungeon themes, 2026-10-02)

- Each of the eight dungeons has its own color theme; the areas of each one were decoded from
  the warp lists (`reverse_engineering/notes/dungeons.md`). Themes are picked by the area id
  `$D12F` and the second-area-set flag `$D13E`, so Injustice, Dishonor, Pride and the Abyss
  (which reuse area ids) are mapped correctly. Hatred looks unchanged.
- Theme table expanded from 4 to 16 ROM themes: colors live in bank 8 (`THEME_BG_ROM`,
  `THEME_OBJ_ROM`, `METAPAL` 16x128, `AREA_THEME` 512) and the active dungeon theme is copied
  into WRAM slot 1 by `MapTheme` when an area loads.
- `surface_areas_alt` (`45 46`, the Abyss isle). Areas `45 46 4C` with `$D13E` = 0 are
  Selfishness levels, not surface areas.

### Fixed (livestream issues #1-#6, PR #7, 2026-09-27)

- #1 Champion select: portraits in skin tones (LCD-on sites bank 3 `$78F8/$7954/$79C7`, mode `$7F`).
- #2 Text screens and dialogs: gold box frames, skin-toned speaker portrait.
- #3 The champion's attack pose keeps the player palette (sprites in slots past the loader count
  `$C539` are not monsters).
- #4 Map attributes are swept (16 cells per VBlank) after metatile slots reload with the LCD on,
  so caves/trees no longer stay blue after a voyage.
- #5 Every dungeon-atlas area (not in `surface_areas`) gets the cavern theme, including Deceit.
- #6 The sailing ship is brown (`ship: folk`).

### Added (PR #7)

- Wand fireballs orange-red; trumpet icon gold; empty hearts/stars grey in every theme; dungeon
  black knights in dark steel (per-theme OBJ palette 5, `obj_themes`).
- Title logo: **STRUKTURED LABS** credit and a DX plate (`palettes/branding.yaml`), both original
  hand-drawn art in `branding.py` (no ROM font data). MAX_THEMES 8 -> 4.

### Added (start menu + side panel, 2026-09-26)

- Start menu (0:`$10A8`) has its own LCD mode and `menu` theme: paper background, gold-brown
  frames, skin-toned portrait, gold digits, red/orange cursor, and every item icon coloured by
  item id (`item_palettes`: wood bows, steel swords/armour, gold coins/keys, red potions/hearts,
  blue/green runes...).
- Side panel (A/B items, gold, hearts, stars) coloured on the map, in dialogs and in the menu:
  cream/parchment panel (dusty in the cavern), gold coin, stars and letters, red hearts, A/B icons
  in their inventory colours. It is the window layer on the map, so scrolling does not disturb it.
- Live refresh: equipping inside the menu recolours the A/B icons and the swapped slot at once
  (hook at the end of `$04C1`), plus a rotating per-frame refresh.
- `scripts/capture_menu.py`: `artifacts/menu_compare.png`, `artifacts/side_panel_compare.png`,
  `save_states/{og,dx}_menu.state`. Notes: `menu.md`.

### Fixed (menu run)

- The start menu was treated as a map screen (random coloured blocks); dialogs now use the UI
  theme and closing the menu/dialog restores the area theme.

### Added (dungeon entrance cutscene, 2026-09-26)

- Dungeon title card (bank 7 `$4619`) in its own `entrance` theme: navy card,
  gold letters, gold HUD.
- Entrance cutscene (bank 7 `$4692`: cliff, cave mouth, mountains, plain, the
  champion walking into the cave) colored with its own tile->palette LUT
  (`pictures.entrance`, bank 8 `$5600`) plus per-cell fixups (`$5700`): brown
  cliff, violet mountains, misty green plain, ochre ground, banded dusk sky.
  Picture palettes share colours 2-3 so region boundaries have no seams.
- Blank transition screens (bank 7 `$438B`) and flat DMG palettes
  (`BGP=$00/$FF`) render one uniform `flat_bg` colour: no mosaic of palette
  colour 0 before the title card.
- `scripts/capture_entry_sequence.py`: frame-by-frame recordings of the
  entrance (GIFs, strips, cutscene/title-card comparisons), exit and ladder
  transitions in `artifacts/`. Notes: `cutscene.md`.

### Fixed

- The cutscene hero was drawn black: OBP0 `$34` shows shade 0 on the hero;
  OBJ palettes' colour 0 is now white as on DMG.
- `capture_screens.py`: the original's run now reaches cavern level 3 (more
  retries per step while a monster blocks the way); new `cavern_approach` scene/state.

### Added (dungeon colors, 2026-09-26 run 3)

- Per-area themes: `area_themes` in `bg_tile_categories.yaml` + `bg_themes` in
  `rov_palettes.yaml`; runtime swaps BG base colours and metatile palettes by
  area id `$D12F`. First theme `cavern` for the Cavern of Hatred (areas
  `$18-$1A`): dusty floor shared by all palettes, slate cobbles, wood
  furniture/doors, gold arrow floors, blue fountains.
- Map vs text screen modes for game LCD-on sites (mode byte after `rst $28`):
  story/champion/dialog/game-over screens use the UI palette only; floor
  pickups (tiles `$40-$4F`) are red on the map.
- Dungeon monster palettes: bat/skeleton undead, rat folk, gremlin fiend.
- `capture_screens.py`: cell-accurate navigation (`$FF91`), START-until-
  champion-screen sync so DMG and DX runs pick the same champion, second route
  into the Cavern of Hatred, dialog scenes, save states in `save_states/`.
- Notes: `dungeons.md`; area map buffer `$C600`, player cell `$FF91`.

### Added (first color milestone, 2026-09-26)

- `sm83asm`: pure-Python two-pass SM83 assembler (validated against ~95k
  disassembled instructions) used to build the DX runtime from
  `src/ultima_rov_dx/asm/dx.asm`.
- DX runtime + `dx_patch.build`: ROM expanded to 256 KiB (MBC2 max, banks
  8-15 free), CGB-compatible header, double-speed boot, CGB palettes from
  YAML with DMG fade mirroring, BG attributes from metatile graphic index
  (tile-program translator, slot/metatile/LCD-on/logo-dissolve hooks),
  OBJ palettes from sprite graphic ids patched after every OAM DMA.
  Every hook verifies its original bytes; DMG hardware still runs the
  original code paths.
- `game_layout.py` filled with verified addresses; RE notes
  (`memory_map.md`, `bg_tiles.md`, `sprites.md`, `colorization_design.md`).
- Palettes YAML (8 BG + 8 OBJ Ultima-themed palettes), metatile/title
  categories (schema v2), new `obj_categories.yaml`.
- `scripts/capture_screens.py`: headless PyBoy DMG-vs-DX screenshots and
  contact sheet in `artifacts/` (gitignored, generated).

### Changed

- `scripts/build_dx.py` now produces `rom/working/ultima_rov_dx.gbc` and
  `rom/ultima_rov_dx.ips`; launchers use the `.gbc` name.
- `artifacts/` and `rom/*.ips` are gitignored (derived outputs).

### Added

- Project scaffold modeled on penta-dragon-dx: Python ROM patcher layout,
  palette YAML, ROM identification against No-Intro hashes, IPS tooling,
  mGBA single-flight launcher/guard, agent hook, pre-commit policy, and
  ROM-free unit tests.
- Builder fails closed: exit 66 when `rom/Ultima - Runes of Virtue (USA).gb`
  is missing, 65 on a wrong dump, 78 until game hooks are reverse engineered.
