# Sprites

* Shadow OAM at `$C000`, DMA via `$FF80` (see memory_map.md).
* Loader `$28E1`: sprite slot b -> tiles `$80+b*8` (VRAM `$8800+b*$80`).
  Graphic id in `$C580+b`: bit7 = large (uses the next slots, which hold `$FF`),
  bit6 = people (bank1 `$5A92`), else monsters (bank6 `$6AD9`); 128 bytes per graphic.
* OAM tiles below `$80` are the player character (and player projectiles/effects).
* DMG OAM bit 4 (OBP1) is used on the title screen.

Known ids (from sprite sheet dumps; palette choice in `palettes/obj_categories.yaml`):
`$70` jester (folk), `$46` hooded rogue (folk), Lord British (royal). Monster graphics are all in
the `monster` category and are coloured by variant tier (green / red / purple), see monsters.md for
templates, stats and the tier rule.

## Sprite priority and the map hit flash (DMG canon vs CGB)

* DMG draws overlapping sprites by X (smaller X on top; equal X -> lower OAM index). CGB draws by
  OAM index only, and OPRI (`FF6C`) is boot-ROM-only (SameBoy ignores later writes). The game keeps
  the hero in OAM entries 0-1, so on plain CGB the hero always covered rocks/monsters; on DMG the
  rolling rock (graphic `$20`) covers the half of the hero with the larger X when it passes.
* Hit flash: the hero and monsters (tiles `$80+`) flash by setting attr bit 4 (OBP1). On the map
  OBP1 is `$00`, so DMG shows the sprite all shade 0: floor-white (invisible on the white floor, a
  white silhouette over a rock). DX used to map OBP1 sprites to palette 7 (the map fire palette).
* DX (`XPrio9`, bank 9 `$5000`, run from `Prep8` via `OamPassX` after `OamPass`): lists visible
  shadow-OAM entries, stable-sorts them by X, and only if an entry passed an overlapping one
  (|dX| < 8, |dY| < 16) or a map OBP1 flash is present builds a re-ordered copy in WRAM4 `$D000`
  (OBP1 entries get Y = 0 on the map, i.e. hidden like the floor-coloured flash). `XApply9`
  (from `SyncDirtyX` in the W2 sync) re-DMAs it from `$D0xx` in LY 144-151 once Prep8 has run.
  A conservative per-8-line band count skips the sort when any band would carry more than 10
  sprites (a re-order could change which sprites the 10-per-line limit drops).
