; Ultima: Runes of Virtue DX -- CGB colorization runtime.
;
; Assembled by ultima_rov_dx.sm83asm (see build_dx.py). All addresses of
; original-game code referenced here are documented in
; reverse_engineering/notes/ and game_layout.py.
;
; Design summary (details: reverse_engineering/notes/colorization_design.md)
;   * Boot (CGB only): switch to double speed, copy the WRAM-bank-2 runtime
;     image from ROM bank 8 to $D000-$DDFF (SVBK=2).
;   * BG attributes: every write path to the $9800/$9C00 maps is mirrored:
;       - bank1 tile-program generator/executor ($4A61/$4B45): the program
;         in WRAM $D800 is translated into an attribute program that runs
;         right after it with VBK=1 (hook at bank1:$4B3C).
;       - single metatile writer $066B (hook).
;       - every LCD-on site (rst $28 / rst $30): full attribute recompute
;         of both maps while the LCD is still off.
;     Attribute of a tile = LUT[tile id]. LUT[$00-$3F] follows the HRAM
;     metatile slot system (slot s = tiles s*4..s*4+3, hook at bank1:$4F6C).
;   * OBJ: the HRAM OAM-DMA routine ($FF80, called from ~10 sites) now
;     jumps to DmaHook; after the DMA, OAM attribute bits 0-2 are set from
;     the sprite slot's graphic id ($C580 list) or the player palette.
;   * DMG palette registers (fades/blanking): when BGP/OBP0/OBP1 change the
;     CGB palettes are rebuilt by mapping each DMG shade to the base color.

; ---------------------------------------------------------------- hardware
rKEY1   equ $4D
rVBK    equ $4F
rSVBK   equ $70
rBCPS   equ $68
rBCPD   equ $69
rOCPS   equ $6A
rOCPD   equ $6B
rLCDC   equ $40
rLY     equ $44
rSCX    equ $43
rWX     equ $4B
rBGP    equ $47
rOBP0   equ $48
rOBP1   equ $49
rP1     equ $00
rIE     equ $FF

; ---------------------------------------------------------------- game
GAME_INIT       equ $1AE2   ; original target of jp at $0150 / rst $00
OAM_DMA_HRAM    equ $FF80
HRAM_DMA_CORE   equ $FF83   ; our relocated DMA start+wait (A = source page)
EXEC_RETURN     equ $4B8F   ; bank1: tile program returns here (restores SP)
META_CONT       equ $066E   ; body of the metatile writer after 3 bytes
COPY64          equ $01A9   ; wait vblank + copy 64 bytes DE->HL
SPRITE_IDS      equ $C580   ; 16 sprite-slot graphic ids ($FF = continuation)
SPRITE_COUNT    equ $C539   ; sprite slots in use (bank 0 $291B loader)
TILE_PROG       equ $D800   ; WRAM bank 1: generated tile program
MBC_BANK        equ $2100

; ---------------------------------------------------------------- ours
HR_DISPATCH     equ $FF98   ; bank-8 far-call index
HR_LCDMODE      equ $FF99   ; 0 = game site (mode byte decides map/text), 1 = castle title, 9 = logo
HR_SLOTG        equ $FF9A   ; scratch: graphic index in Slot
HR_VBLANK       equ $FF8E   ; game: set by its VBlank interrupt, cleared at its idle waits
PARADE_LIST     equ $FF9C   ; low byte of the parade's graphic list (bank 7 $7CA6 + 5k), set by ParadeLoad (also on DMG: unused HRAM)
PARADE_ON       equ $FF9D   ; 1 = the attract-loop parade is up: OamPass colours its sprites from PARADE_TAB (CGB)
NAT_DIRTY       equ $FF9E   ; bit p = OBJ palette p changed in BASE_OBJ with the LCD on (creature colours): CRAM sync due (CGB)
PARADE_CUR      equ $FF9F   ; PARADE_LIST whose colours are in OBJ palettes 1-6 (parade page change, CGB)
PARADE_STEP     equ $FFE8   ; index into the NAT_PLIST entry of the page being loaded (ParadeStep9)
PARADE_TGT      equ $FFE9   ; parade list whose colours ParadeStep9 is loading
HR_CGB          equ $FF9B   ; 1 = CGB (set by Boot on every power-up; KEY1 is not
                            ;     a reliable DMG test on all emulators)

W2_BASE         equ $D000
OBJPAL          equ $D500   ; 128: palette per sprite graphic id (id & $7F)
BASE_BG         equ $D580   ; 8 x 4 BGR555 colours (DMG shade 0..3)
BASE_OBJ        equ $D5C0
LUT             equ $D600   ; 256: BG attribute per tile id (live)
LAST_BGP        equ $D700
LAST_OBP0       equ $D701
LAST_OBP1       equ $D702
LCD_MODE        equ $D703
CUR_THEME       equ $D704   ; area theme currently loaded into BASE_BG
ENTRANCE_THEME  equ $D705   ; theme of dungeon title cards + entrance cutscene (set by builder)
LCD_BYTE        equ $D706   ; mode byte of the last game LCD-on site
MAP_THEME       equ $D707   ; area theme of the play field (set by Slot, restored at map LCD-on)
UI_THEME        equ $D710   ; theme of text screens, dialogs and the start menu (set by builder)
LIVE_K          equ $D711   ; frame counter: start-menu slot pair refreshed this frame
LIVE_R          equ $D712   ; next side-panel cell (0-35) refreshed after the OAM DMA
SHIP_PAL        equ $D713   ; OBJ palette of the ship sprite while sailing (set by builder)
SWEEP_LO        equ $D714   ; map attribute sweep: next $98xx/$9Bxx cell, SWEEP_HI = 0 idle
SWEEP_HI        equ $D715
MAP_CACHED      equ $D716   ; ROM theme held in WRAM slot SLOT_MAP ($FF = none; set by bank-8 MapTheme)
HERO_CACHED     equ $D717   ; champion whose colours are in OBJ palette 0 ($FF = none; set by bank-8 HeroObj)
FIRE_OBJ        equ $DFF0   ; 4 colours of the wand's fireball (OBJ palette 7 on map screens, via OBP0)
FIRE_TILES      equ $38     ; wand projectile tiles $38-$47 (item $06)
SPELL_SLOT      equ $0A     ; OBJ tiles $D0-$D7 (slot 10 when unloaded): wand cast spark $D0/$D2, Lightning Amulet bolt $D4/$D6
BODY_TILES      equ $68     ; champion body OBJ tiles $68-$7F; weapons below: arrows $00-$07,
                            ; bolts $08-$0F, sword $10-$17, whip $20-$27, hit puff $30-$37,
                            ; wand fire $38-$47, boomerang $48-$57, throwing axe $58-$67
SWORD_TILES     equ $10     ; melee blade beside the attack pose (champion palette)
FIRE_PAL        equ 7
SWEEP_CELLS     equ 16      ; cells per frame (replaces the 4-cell side-panel refresh)
STAND_G         equ $FF96   ; graphic under the player ($2B = ship, bank 0 $2331)
SHIP_G          equ $2B
MENU_OBJ        equ $D718   ; 4 colours of the start-menu cursor (OBJ palette 7 in menu mode)
RUNE_OBJ_PAL    equ $DFF8   ; 5: OBJ palette of start-menu rune sprites (Honesty..Sacrifice)
RUNE_BG_PAL     equ $DFFD   ; 3: BG palette of start-menu rune tiles $C0-$CB (Honor..Humility)
HR_BACKUP       equ $D720   ; 12: HRAM bytes under HELPER while it is installed
TEXT_RANGES     equ $D72C   ; 20: text screens, then champion select: count, (first, last, palette)*
TEXT_RANGES_LEN equ 20
ITEM_PAL        equ $D740   ; 64: BG palette per item id (inventory / side-panel icons)
INV             equ $D780   ; 64: copy of WRAM1 $D100-$D13F (inventory $D100-$D11F, B $D125, A $D126, armour $D134)
FLAT_BG         equ $D708   ; 4 colours used when a DMG palette maps every shade alike (blank/fade)
SLOTG           equ $D7E0   ; 16: graphic index g of metatile slot s (debug/inspection)
SLOTPAL         equ $D7F0   ; 16: palette of metatile slot s
ATTR_PROG       equ $D800   ; translated attribute program
REC_TIER        equ $D7C0   ; 16: colour tier 0-2 of object record i ($D000+16i), set by the bank-2 AllocHook
TIERED          equ $80     ; OBJPAL bit 7: the creature has a block of palettes, one per tier (TierPal adds the tier)
ENTRY_TIER      equ $DB10   ; 40: tier per OAM entry (TierEnd, from REC_TIER and [record+3]; read by TierPal)
ITEM_IDS        equ $C5B0   ; WRAM0: item id of floor-item slot k (BG tiles $40+4k-$43+4k; $FF = empty)
ITEM_CACHE      equ $D7D0   ; 15: ITEM_IDS as last coloured (low byte = low(ITEM_IDS) + $20)
PREP_DONE       equ $D7DF   ; 1 = Prep8 coloured the shadow OAM since the last DMA (the hook skips its OAM pass)
PREP_LY         equ 128     ; Prep8 runs only below this line (or past 145): done before VBlank
FLOOR_TILES     equ $40
FLOOR_SLOTS     equ 15      ; bank 0 $1450/$2721: slots $C5B0-$C5BE -> tiles $40-$7B
W2C_ORG         equ $DB40   ; WRAM2 code section wram2c (past the longest attribute program, $DB0F)
TEMPLATE_BASE   equ $55AF   ; bank 1: 9-byte object templates (alt group at $580A = template 67)
SPAWN_RET       equ $2898   ; return address of the template spawner's call $5FE6 (bank 0 $2895)
CLONE_RET       equ $5B4A   ; return address of the record cloner's call $5FE6 (bank 2 $5B47)
ALLOC_REST      equ $5FE9   ; bank 2 allocator after its first instruction (ld bc,$d000)
TIER_TAB        equ $7FBA   ; bank 2: nibble per template (monsters.tier_table), after section bank2_alloc
LUT_MENU        equ $DC00   ; 256: start menu (items overlaid from ITEM_PAL at LCD-on)
LUT_GAME        equ $DD00   ; 256 (entries $00-$3F unused: from SLOTPAL)
BG_THEMES       equ $DE00   ; 4 slots x 64: BG base colours (0 surface, 1 current dungeon, 2 entrance, 3 UI)
W2_IMAGE_LEN    equ $1000
MAX_THEMES      equ 4           ; WRAM theme slots: BG_THEMES $DE00-$DEFF; $DF00-$DFFF holds W2 code (section wram2b)
SLOT_MAP        equ 1           ; WRAM slot that caches the current dungeon's ROM theme
ROM_THEMES      equ 32          ; themes in bank 8 (THEME_BG_ROM, RT_SLOT, MP_IDX)
MP_SETS         equ 16          ; metatile palette sets in METAPAL (themes share them via MP_IDX)
AREA_FLAG       equ $D13E       ; WRAM bank 1: second area set (Injustice, Dishonor, Pride, Abyss; bank 0 $2355)
HELPER          equ $FFF3   ; 12 bytes of HRAM: reads WRAM bank 1 for WRAM2 code (installed only while used)
CURSOR_PAL      equ 7
PORTRAIT_PAL    equ 5           ; BG palette `earth`: start-menu portrait (no item uses it, see item_palettes)
PLAYER_PAL      equ 0
OBP1_PAL        equ 7

BANK8_ORG       equ $4000
W2_IMAGE_ROM    equ $4400   ; bank 8 address of the WRAM2 image
PICTURE_LUT     equ $5600   ; bank 8: tile -> BG palette for the dungeon-entrance cutscene (256)
PICTURE_FIX     equ $5700   ; bank 8: attribute fixups (VRAM lo, hi, attr)..., hi = 0 ends (<= 256 bytes)
PICTURE_BANK    equ 7       ; ROM bank of the (only) picture LCD-on site, restored after the copy
LUT_TITLE_ROM   equ $5C00   ; bank 8: castle title LUT (256), copied at the bank-7 title LCD-on
LUT_LOGO_ROM    equ $5D00   ; bank 8: logo LUT (256)
BRAND_TILES     equ $6000   ; bank 8: logo branding tile data (palettes/branding.yaml), BRAND_TILES_LEN bytes
BRAND_CELLS     equ $6600   ; bank 8: (lo, hi, tile)*, hi = 0 ends: $9800 map cells of the branding
BRAND_TILES_LEN equ $600    ; tiles $A0-$FF (all unused by the logo), zero-padded by the builder
BRAND_VRAM      equ $8A00   ; tile $A0 with LCDC $89 (signed tile data, $80-$FF at $8800)
AREA_THEME      equ $6800   ; bank 8: ROM theme per area id [$D12F], 256 with AREA_FLAG = 0, then 256 with 1
METAPAL         equ $6A00   ; bank 8: palette per metatile graphic, 128 per set (MP_SETS)
THEME_BG_ROM    equ $7200   ; bank 8: 64 bytes of BG base colours per ROM theme
PORTRAIT_POOL   equ $7A00   ; bank 8: talk-dialog portrait palettes, colours 1-3 (6 bytes) each, MAX_PORTRAIT_POOL (builder)
MAX_PORTRAIT_POOL equ 42
RT_SLOT         equ $7B00   ; bank 8: WRAM slot per ROM theme (0 surface, 1 dungeon cache, 2 entrance, 3 UI)
MP_IDX          equ $7B20   ; bank 8: METAPAL set per ROM theme
SCENE_LUTS      equ $5800   ; bank 8: 256-byte LUTs of scene pictures (MAX_SCENE_LUTS, SCENES LUT index)
MAX_SCENE_LUTS  equ 4
SCENES          equ $5E00   ; bank 8: (lo, hi, ROM theme, LUT, OBJ)* of scene LCD-on return addresses, hi = 0 ends
SCENE_OBJ       equ $5F00   ; bank 8: 8 bytes per scene OBJ palette 0 (SCENES OBJ index)
BANK_SIG        equ $5FF0   ; bank 8: byte at $4001 of ROM banks 1-7 (finds the caller's bank again)
HERO_OBJ_ROM    equ $7B40   ; bank 8: 4 x 8 bytes, OBJ palette 0 (PLAYER_PAL) per champion (HERO_ID)
CARD_TINT       equ $7C00   ; bank 8: 16 x 8 bytes, title-card UI palette per dungeon ([HR_CARD] & 15; SCENES theme $FF)
CARD_UI         equ $7C80   ; bank 8: low byte of BASE_BG's UI palette (where CARD_TINT goes)
RUNE_OBJ_COLS   equ $7C88   ; bank 8: 5 x 8, OBJ pals 1-5 colours for the start-menu rune sprites
RUNE_BG_COL     equ $7CB0   ; bank 8: 8, optional BG pal retint (domino greyscale)
RUNE_BG_SLOT    equ $7CB8   ; bank 8: 1, palette index to retint ($FF = none)
RUNE_PAL_ROM    equ $7CB9   ; bank 8: 8, OBJ pals 1-5 + 3 BG pals; copied to WRAM each menu LCD-on
GOLD_DIGITS     equ $7D00   ; bank 8: DIGIT_LEN bytes, side-panel digits $E8-$F1 redrawn in gold (VRAM bank 1)
PARADE_PAL_ROM  equ $7E00   ; bank 8: PARADE_LEN bytes, OBJ palette per byte of the parade lists 7:$7CA6-$7CBE (builder, from OBJPAL)
PORTRAIT_TAB    equ $7F00   ; bank 8: talk-dialog portraits: count, (portrait byte, base, extra 1, extra 2, 4 tile-map bytes)* (builder, rov_palettes.yaml dialog_portraits)
PORTRAIT_SLOTS  equ $7B80   ; bank 8: 64 x 2: the two UI palettes a portrait borrows, per (A icon palette * 8 + B icon palette)
DLG_RET         equ $1324   ; return address of the talk dialog's LCD-on site 0:$1323 (rst $28)
DLG_PORTRAIT_SP equ 25      ; DlgPortrait8: SP offset of the speaker's portrait byte (D pushed at 0:$12B8, popped at 0:$1372)
PARADE_TAB      equ ENTRY_TIER  ; WRAM2: PARADE_PAL_ROM copied over ENTRY_TIER (unused off map screens, cleared at every LCD-on)
; Natural creature colours (reverse_engineering/notes/monsters.md "Colours",
; creatures.py): each creature type has its own colour everywhere, tougher
; variants of the same sprite get a variant colour. On map screens OBJ
; palettes 1-6 are filled per area from the loaded sprite slots by bank-9
; NatAssign9 (at map LCD-on, and from Prep8 when the slots change with the
; LCD on); the attract-loop parade fills them per page (ParadePage9).
BANK9_ORG       equ $4000
BANK9_SIG_ADDR  equ $4001   ; bank 9 signature byte (SigBank: VBlank interrupting bank-9 code)
NAT_KEY_CLASS   equ $7000   ; bank 9: 64, base colour class per sprite key >> 1
NAT_TIERS       equ $7100   ; bank 9: 64, tiers per base class (1-3; 0 = variant class)
NAT_TPL         equ $7200   ; bank 9: 139, template U -> tier << 6 | base class (tier >= 1; NPC graphics also tier 0)
NAT_FB          equ $7300   ; bank 9: 3 per class, nearest-coloured base classes (more than 6 classes)
NAT_COL         equ $7400   ; bank 9: 8 per class (64), the colours; tiers of a creature are consecutive classes
NAT_PARADE      equ $7600   ; bank 9: 64 per parade page: colours of OBJ palette p at 8 x p (creatures.parade_plan)
NAT_PLIST       equ $7800   ; bank 9: 16 per parade page: the OBJ palettes it loads, $FF-terminated
NAT_FOLK        equ $7900   ; bank 9: townsfolk class (overflowing named NPCs wear it)
NAT_SHIP        equ $7901   ; bank 9: class of the sailing ship (surface maps reserve it)
NAT_SURF        equ $7B00   ; bank 9: 32, 1 = ROM theme drawn from the surface atlas (the ship can sail there)
NAT_NPC         equ $7A00   ; bank 9: 64, 1 = named-NPC class (allocated after the others; overflow wears folk)
BANK9_SIG       equ $9D     ; byte at bank 9 $4001 (builder: differs from banks 1-8)
NAT_FIRST       equ 1       ; OBJ palettes NAT_FIRST..NAT_LAST are allocated per area
NAT_LAST        equ 6
NORMAL_TYPES    equ 67      ; templates of the first object group (monsters.py)
FLOOR_TYPES     equ $48     ; area list types >= $48: floor items
AREA_LIST       equ $C5C0   ; area object list (position, type | $80), type 0 ends
AREA_ALT        equ $C508   ; low byte of the first alt-group entry
; WRAM bank 3 (unused by the game), bank-9 scratch:
NAT_SIG         equ $D000   ; 19: slot count, area id, area flag, 16 slot ids of the last allocation
NAT_NEED        equ $D100   ; 64 per class: tiers wanted (0 = not loaded)
NAT_PH          equ $D140   ; 64 per class: first OBJ palette | TIERED
NAT_SZ          equ $D180   ; 64 per class: palettes owned (0 = shares another class's)
NAT_TM          equ $D1C0   ; 64 per class: tiers in the area list (bit mask), then the solo NPC variant (0 = none)
NAT_ORD         equ $D300   ; base classes in allocation order
NAT_N           equ $D3F0   ; their count
NAT_NPCS        equ $D200   ; 16: classes of the loaded named-NPC slots (allocated after the others)
SYNC_MODE       equ 8       ; TierFar mode: SyncDirty8
FB_SYNC_MODE    equ $18     ; SYNC_MODE + bit 4: XApply9 runs FbHide9 (W2Pal fallback, Prep8 skipped)
; WRAM bank 4 (unused by the game): DMG sprite priority (XPrio9 / XApply9)
X_OAM           equ $D000   ; 160: the shadow OAM re-ordered for the second DMA (page aligned)
X_PEND          equ $D0A0   ; 1 = X_OAM is this frame's OAM (Prep8 built it), second DMA due
X_N             equ $D0A1   ; visible entries in X_L
X_FLAGS         equ $D0A2   ; bit 0 = overlapping entries re-ordered, bit 1 = OBP1 flash hidden
X_KY            equ $D0A3   ; Y of the entry being inserted
X_MODE          equ $D0A4   ; LCD_MODE copy (0 = map)
X_FLASH         equ $D0A5   ; frames left of a recent map hit flash (XPrio9 saw OBP1 entries): FbHide9 scans OAM
FLASH_HOLD      equ 64      ; X_FLASH after a prepped frame with a flash (it blinks: on and off frames)
X_L             equ $D100   ; 40: shadow-OAM offsets of the visible entries
X_BANDS         equ $D140   ; 22: entries touching each 8-line band (line + 16) >> 3
X_BANK          equ 4
X_TRIGGER       equ $40     ; NAT_DIRTY bit (palette 6: a harmless re-sync) that makes W2Pal call SyncDirtyX
HERO_DX         equ $6000   ; bank 9: the four champions' walk tiles ($180 each), face holes filled (builder)
HERO_ATK_DX     equ $6600   ; bank 9: the four champions' attack-pose tiles ($C0 each), face holes filled (builder)
BK_DX           equ $6900   ; bank 9: Black Knight ($52) tiles (128B), visor/helmet holes filled (builder)
BK_GFX_SRC      equ $5F12   ; bank 1: original Black Knight tiles (PEOPLE_GFX + 9 x 128)
THRONE_ON       equ $DB38   ; WRAM2: 1 = ending throne room (kneeling champion's sword uses OBJ pal 1)
THRONE_RET      equ $4AE4   ; bank 7 $4AE3 LCD-on return address (ending_throne scene)
HERO_ATK_SRC    equ $4000   ; bank 3: the original attack-pose tiles (3 x 64 per champion)
HERO_GFX_SRC    equ $4300   ; bank 3: original walk tiles, $180 per champion ($D133)
HERO_GFX_CONT   equ $6FCA   ; bank 3 $6FC7 after `ld hl,$4300`
HERO_GFX_DONE   equ $3D6B   ; bank 0: `ld a,1; ld [$2100],a; ret` after the six 64-byte copies
HERO_GFX_VRAM   equ $8680   ; tiles $68-$7F
HERO_LOAD_RET   equ $3D5E   ; return address of 0:$3D5B call $6FC7 (then six COPY64 to $8680)
HERO_DIRECT_RET equ $71B1   ; return address of 3:$71AE call $6FC7 (then a $180-byte copy to $8680)
HERO_DIRECT_DONE equ $71BA  ; bank 3 after that copy
COPY_BC         equ $01A0   ; copy BC bytes HL -> DE
NAT_LY          equ 96      ; NatPrep9 reallocates only below this line (or in VBlank): Prep8 ends before VBlank
PARADE_LISTS    equ $7CA6   ; bank 7: the parade's five 4-graphic lists ($FF-terminated, 5 bytes each)
PARADE_LEN      equ 25
PARADE_RET      equ $4854   ; return address of the parade's LCD-on site 7:$4853 (rst $28)
PARADE_LOAD     equ $49EE   ; bank 7: load the graphics of list DE into tiles $80+8k (k = list index)
DIGIT_VRAM      equ $8E80   ; tile $E8 (signed tile data); LUT_GAME gives $E8-$F1 attribute bit 3
DIGIT_LEN       equ 160
HR_CARD         equ $FF8F   ; title card (bank 7 $4608): dungeon number shown on the card
TITLE_BANK      equ 7       ; ROM bank of the title and picture LCD-on sites
AREA_ID         equ $D12F   ; WRAM bank 1: current area/map id
HERO_ID         equ $D133   ; WRAM bank 1: champion 0 Mariah, 1 Iolo, 2 Dupre, 3 Shamino (also the select cursor)
HERO_BG         equ $DD00   ; WRAM2, in unused LUT_GAME $00-$1F: champion-select portrait colours (BG palettes 1-4)

; ======================================================== bank 0 free space
section bank0_a, $0003, $0003          ; $0003-$001F (29 bytes)
Far8Term:                               ; bank1:$4B3C -> writes terminator
        push af
        xor a
        jr Far8
Far8SlotInner:
        push af
        ld a, 1
Far8:                                   ; A = routine index, caller AF on stack
        ldh [HR_DISPATCH], a
        ld a, 8
        ld [MBC_BANK], a
        pop af
        call BANK8_ORG
        push af
        ld a, 1                         ; both callers live in bank 1
        ld [MBC_BANK], a
        pop af
        ret

section wait_ly_go, $001D, $001D       ; tail of bank0_a ($001D-$001F): jump to $02DC
WaitNextLy91Go:
        jp $02DC

section rst20, $0020, $0020            ; rst $20: logo dissolve copy (bank7:$4BD1)
        jp DissolveCopy
section rst20b, $0023, $0023           ; rst $20 padding
PrepWait:                               ; 0:$175A (animated-tile copy): prep,
        call PrepTramp                  ; then the original wait for LY 145
        jr PrepWait2
section rst28, $0028, $0028            ; rst $28: LCD on (game screens)
        jp LcdOnGame
section rst28b, $002B, $002B           ; rst $28 padding
PrepWait2:
        jp $02DC                        ; wait for LY 145
section rst30, $0030, $0030            ; rst $30: LCD on (title screens)
LcdOnTitle:                             ; A = new LCDC value; LUT mode from it:
        push af                         ; $81 (castle, map $9800) -> 1
        and $09                         ; $89 (logo, map $9C00)   -> 9
        jr LcdOnCommon
HudExit:                                ; $0035: back from W2Hud (A = 1)
        ldh [rSVBK], a
        ret

section rst38, $0038, $0038             ; $0038-$003F: wait for NEXT LY == $91 (CGB double-speed fix)
WaitNextLy91:
        ldh a, [rLY]
        cp $91
        jr z, WaitNextLy91
        jr WaitNextLy91Go

; Idle-wait hook: the main loop's halt wait ($1EE7 `xor a; ldh [$FF8E],a`)
; and $02EA (wait for the VBlank flag: `ldh a,[rLCDC]; or a`, its `ret z`
; stays) call PrepTramp. Every exit clears HR_VBLANK (the halt wait needs it;
; $02EA clears it on its own) and returns A / Z of the LCDC test. The wait
; for LY 145 ($02DC) itself is not hooked: the title code calls it
; back-to-back inside line 145, where the original returns at once; any hook
; overhead misses LY 145 and waits a whole frame (title sequence ~13%
; slower). Only its call in the animated-tile copy (0:$175A, then DMA and
; the VRAM copy) goes through PrepWait. Lives in interrupt-vector filler
; the game never executes: the timer and joypad interrupts are never enabled
; (IE = $0B), and the VBlank / STAT / serial vectors are 3-byte jumps
; followed by $FF padding.
section vec_prep_lcd, $0043, $0043     ; VBlank vector padding
PrepLcd:                                ; DMG
        xor a
        ldh [HR_VBLANK], a
        jr PrepLcd2
section vec_prep_lcd2, $004B, $004B    ; STAT vector padding
PrepLcd2:                               ; the replaced test (A = LCDC, Z = off)
        ldh a, [rLCDC]
        or a
        ret
section vec_prep, $0051, $0051         ; timer vector (never enabled), after its reti
PrepTramp:
        ldh a, [HR_CGB]                 ; 1 = CGB
        add a                           ; A = 2, Z = DMG
        jr z, PrepLcd
        jr PrepTramp2
section vec_prep_b, $005B, $005B       ; serial vector padding (after jp $C550)
PrepTramp2:
        ldh [rSVBK], a                  ; 2 (main code runs with SVBK = 1)
        jp W2Prep                       ; returns through HudExit (SVBK = 1)

section bank0_c, $0061, $0061           ; $0061-$00FF (159 bytes)
AttrRun:                                ; end of tile program (SP = VRAM, DI)
        ld a, 1
        ldh [rVBK], a
        inc a
        ldh [rSVBK], a
        jp ATTR_PROG

DmaHook:                                ; HRAM $FF80 now jumps here (all DMA sites)
        di                              ; original: di; DMA; wait; ei; ret
        ld a, $C0
        call HRAM_DMA_CORE
        ei
        ldh a, [HR_CGB]
        or a
        ret z                           ; DMG: done
        ldh a, [rSVBK]
        push af
        ld a, 2
        ldh [rSVBK], a
        call W2AfterDma                 ; (saves BC, DE, HL itself)
        pop af
        ldh [rSVBK], a
        ret

LcdOnGame:                              ; rst $28: A = new LCDC value
        push af
        xor a
LcdOnCommon:
        ldh [HR_LCDMODE], a
        ldh a, [HR_CGB]
        add a
        jr z, .dmg
        ldh [rSVBK], a
        call W2LcdOn                    ; (saves BC, DE, HL itself)
        ld a, 1
        ldh [rSVBK], a
.dmg:
        pop af
        ldh [rLCDC], a
        ret

MetaHook:                               ; $066B: A = tile, HL = map address
        call .orig
        push af
        ldh a, [HR_CGB]
        add a
        jr z, .skip
        ldh [rSVBK], a
        call W2MetaW                    ; (saves BC, DE, HL itself)
        ld a, 1
        ldh [rSVBK], a
.skip:
        pop af
        ret
.orig:
        ld [hl+], a
        add $02
        jp META_CONT

Delay256:                               ; 0:$0739 CPU delay: 2x iterations on CGB double speed
        ldh a, [HR_CGB]
        or a
        jr z, .one
        call .one
.one:
        xor a
.d:
        dec a
        jr nz, .d
        ret

BkGfx0:                                 ; 0:$2969 sprite copy: Black Knight visor fill on CGB
        ld a, d
        cp high(BK_GFX_SRC)             ; $5F only occurs in bank 1 PEOPLE_GFX
        jr nz, .go
        ld a, 9
        ld [MBC_BANK], a
        call BkGfx9
.go:
        jp COPY64

AttrDone:                               ; end of translated attribute program
        xor a
        ldh [rVBK], a
        inc a
        ldh [rSVBK], a
        jp EXEC_RETURN

HudTramp:                               ; tail of $04C1 (A = 1 on entry)
        ld [MBC_BANK], a
        ldh a, [HR_CGB]
        add a
        ret z
        ld hl, $D125
        ld e, [hl]                      ; E = B item, D = A item
        inc l
        ld d, [hl]
        ldh [rSVBK], a
        jp W2Hud                        ; returns through HudExit

Boot:                                   ; $0150: A = $11 on CGB
        cp $11
        jr nz, .dmg
        ld a, 8                         ; GAME_INIT selects its own banks
        ld [MBC_BANK], a
        jp Bank8Boot
.dmg:
        xor a
        ldh [HR_CGB], a
        jp GAME_INIT
Bank0End:

; ======================================================== patches in game code
section patch_boot, $0150, $0150
        jp Boot
section patch_hram_dma, $F35C, $735C    ; bank3:$735C, copied to $FF80 at init
        jp DmaHook                      ; $FF80
        ldh [$46], a                    ; $FF83 = HRAM_DMA_CORE (A = $C0)
        ld a, $28
.w:     dec a
        jr nz, .w
        ret
        nop
section patch_meta, $066B, $066B
        jp MetaHook
section patch_term, $4B3C, $4B3C        ; bank1:$4B3C (9 bytes)
        call Far8Term
        jr $4B45
        nop
        nop
        nop
        nop
; bank1:$544E (36 bytes): copy one metatile from the shadow map (HL =
; $C1xx-$C4xx, VRAM = HL - $2900) after the wait for LY $91. The original
; tile writes are kept byte for byte and in order; the rewrite (rows by
; `set 5`: metatiles start on even rows) frees room for the CGB attribute
; call. Used while sailing: the ship voyage redraws the map one metatile per
; frame with the LCD on, and those cells kept the old (water) palette.
section patch_cell, $544E, $544E
        call $0680                      ; HL = shadow map cell of [$FF91]
        call $02DC                      ; wait for LY $91
        call .c
        set 5, l
        call .c
        ldh a, [HR_CGB]
        or a
        ret z
        ld a, 2
        ldh [rSVBK], a
        jp W2Cell                       ; returns through HudExit
.c:
        ld e, l
        ld a, h
        sub $29
        ld d, a
        ld a, [hl+]
        ld [de], a
        inc e
        ld a, [hl-]
        ld [de], a
        ret
section patch_slot, $4F6C, $4F6C        ; bank1:$4F6C
        call Far8Slot
section patch_hud_icons, $04E6, $04E6   ; $04E6: call $01A9; ld a,1; ld [$2100],a; ret
        call COPY64
        ld a, 1
        jp HudTramp
        nop
section patch_dissolve, $1CBD1, $4BD1   ; bank7:$4BD1
        rst $20
        nop
section patch_idle_vbl, $02EA, $02EA    ; wait for the VBlank flag
        call PrepTramp
section patch_anim_wait, $175A, $175A  ; animated tiles: wait LY 145, DMA, copy
        call PrepWait                   ; (was call $02DC)
section patch_idle_halt, $1EE7, $1EE7   ; main loop, before its halt wait
        call PrepTramp                  ; (was xor a; ldh [$FF8E],a)
; Attract-loop parade (bank 7 $47D6, "YOUR FRIENDS" / "YOUR FOES"): both
; calls of its graphics loader ($49EE, DE = list of 4 graphic bytes) go
; through ParadeLoad, which notes the list in HRAM (harmless on DMG).
section patch_parade_first, $1C7F7, $47F7   ; ld de,$7ca6; call $49ee (first page)
        call ParadeLoad
section patch_parade_page, $1C8D4, $48D4    ; pop de; call $49ee (next pages)
        call ParadeLoad
section patch_delay256, $0739, $0739        ; 0:$0739 pure CPU delay (256x dec a)
        jp Delay256
        nop
        nop
section patch_ly_137c, $137C, $137C         ; frame-delay $02DC callers (CGB 2x fix)
        call WaitNextLy91
section patch_ly_1506, $1506, $1506
        call WaitNextLy91
section patch_ly_1867, $1867, $1867
        call WaitNextLy91
section patch_ly_19fd, $19FD, $19FD
        call WaitNextLy91
section patch_ly_5367, $5367, $5367         ; bank 1 $5367 scroll loop
        call WaitNextLy91
section patch_ly_540e, $540E, $540E         ; bank 1 $540E scroll loop
        call WaitNextLy91
section patch_bk_gfx, $2969, $2969          ; 0:$2968 sprite loader: Black Knight visor fill
        call BkGfx0
section bank1_slot, $7ED5, $7ED5            ; bank 1 $FF padding (8B)
Far8Slot:                                   ; bank1:$4F6C replaces call $01A9
        call Far8SlotInner
        jp COPY64
section bank7_dissolve, $1D4EB, $54EB       ; bank 7 $FF padding (27B)
DissolveCopy:                               ; bank7:$4BD1 `ld a,[hl]; ld [de],a`
        ld a, [hl]                          ; copies map $98xx -> $9Cxx (LCD on,
        ld [de], a                          ; in VBlank); mirror the attribute
        ldh a, [HR_CGB]
        or a
        ret z
        ld a, 1                             ; (KEY1 reads $80/$FE: never assume)
        ldh [rVBK], a
        ld a, [hl]
        ld [de], a
        xor a
        ldh [rVBK], a
        ret
section bank7_parade, $1FFF8, $7FF8         ; bank 7 $FF padding after the ending text
ParadeLoad:
        ld a, e
        ldh [PARADE_LIST], a
        jp PARADE_LOAD

; ======================================================== bank 8 (ROM)
section bank8, $20000, $4000
Dispatch:
        ldh a, [HR_DISPATCH]
        or a
        jp z, Term
        jp Slot

; -- write the tile-program terminator and build the attribute program.
; In: HL = tile program write pointer, BC/DE = fill registers (live).
; Preserves BC, DE.
Term:
        ldh a, [HR_CGB]
        or a
        jr nz, .cgb
        ld a, $C3                       ; DMG: original terminator jp $4B8F
        ld [hl+], a
        ld a, low(EXEC_RETURN)
        ld [hl+], a
        ld [hl], high(EXEC_RETURN)
        ret
.cgb:
        ld a, $C3
        ld [hl+], a
        ld a, low(AttrRun)
        ld [hl+], a
        ld [hl], high(AttrRun)
        push bc
        push de
        ld a, 2
        ldh [rSVBK], a
        ld h, high(LUT)
        ld l, c
        ld a, [hl]
        ld [ATTR_PROG+1], a
        ld l, b
        ld a, [hl]
        ld [ATTR_PROG+2], a
        ld l, e
        ld a, [hl]
        ld [ATTR_PROG+4], a
        ld l, d
        ld a, [hl]
        ld [ATTR_PROG+5], a
        ld a, $01
        ld [ATTR_PROG], a
        ld a, $11
        ld [ATTR_PROG+3], a
        ld de, ATTR_PROG+6
        ld hl, TILE_PROG
.loop:
        ld a, h                         ; safety: never read past $DB00
        cp $DB
        jr nc, .end
        ld a, 1
        ldh [rSVBK], a
        ld a, [hl+]
        cp $C5
        jr z, .one
        cp $D5
        jr z, .one
        cp $31
        jr z, .sp
        cp $01
        jr z, .bc
.end:                                   ; terminator (or unknown opcode)
        ld a, 2
        ldh [rSVBK], a
        ld a, $C3
        ld [de], a
        inc de
        ld a, low(AttrDone)
        ld [de], a
        inc de
        ld a, high(AttrDone)
        ld [de], a
        ld a, 1
        ldh [rSVBK], a
        pop de
        pop bc
        ret
.one:
        ld b, a
        ld a, 2
        ldh [rSVBK], a
        ld a, b
        ld [de], a
        inc de
        jr .loop
.sp:
        ld a, [hl+]
        ld c, a
        ld a, [hl+]
        ld b, a
        ld a, 2
        ldh [rSVBK], a
        ld a, $31
        ld [de], a
        inc de
        ld a, c
        ld [de], a
        inc de
        ld a, b
        ld [de], a
        inc de
        jr .loop
.bc:
        ld a, [hl+]
        ld c, a
        ld a, [hl+]
        ld b, a
        ld a, 2
        ldh [rSVBK], a
        ld a, $01
        ld [de], a
        inc de
        push hl
        ld h, high(LUT)
        ld l, c
        ld a, [hl]
        ld [de], a
        inc de
        ld l, b
        ld a, [hl]
        ld [de], a
        inc de
        pop hl
        jr .loop

; -- metatile slot loaded: DE = graphic source (bank 1), HL = $9000+s*64.
; Records the palette of the graphic for slot s. Preserves BC, DE, HL.
Slot:
        ldh a, [HR_CGB]
        or a
        ret z
        call HeroObj                    ; champion colours in OBJ palette 0 (cached)
        push bc
        push de
        push hl
        ld a, e                         ; DE -= $689B
        sub $9B
        ld e, a
        ld a, d
        sbc $68
        ld d, a
        ld a, e                         ; g = DE >> 6
        rlca
        rlca
        and $03
        ld e, a
        ld a, d
        add a
        add a
        or e
        and $7F
        ldh [HR_SLOTG], a
        ld a, [AREA_ID]                 ; ROM theme of the current area
        ld l, a
        ld h, high(AREA_THEME)
        ld a, [AREA_FLAG]               ; second area set: second half
        or a
        jr z, .t
        inc h
.t:
        ld a, [hl]
        push af
        add low(MP_IDX)                 ; B = metatile palette set of the theme
        ld l, a
        ld h, high(MP_IDX)
        ld a, [hl]
        ld b, a                         ; HL = METAPAL + set*128 + g
        rrca
        and $80
        ld c, a
        ld a, b
        srl a
        add high(METAPAL)
        ld h, a
        ldh a, [HR_SLOTG]
        or c
        ld l, a
        ld c, [hl]                      ; C = palette
        ld a, 2
        ldh [rSVBK], a
        pop af
        call MapTheme                   ; ROM theme -> WRAM slot (dungeon colours cached in SLOT_MAP)
        ld [MAP_THEME], a
        call SetTheme                   ; (WRAM2) new area theme -> BASE_BG
        pop hl
        push hl
        ld a, l                         ; s = (HL - $9000) >> 6
        rlca
        rlca
        and $03
        ld e, a
        ld a, h
        sub $90
        add a
        add a
        or e
        and $0F
        ld e, a
        ld a, 2
        ldh [rSVBK], a
        ld a, e
        or low(SLOTPAL)
        ld l, a
        ld h, high(SLOTPAL)
        ld [hl], c
        ld a, l                         ; debug: SLOTG[s] = graphic index
        sub $10
        ld l, a
        ldh a, [HR_SLOTG]
        ld [hl], a
        ld a, [LCD_MODE]
        or a
        jr nz, .done
        ld a, e
        add a
        add a
        ld l, a
        ld h, high(LUT)
        ld a, c
        ld [hl+], a
        ld [hl+], a
        ld [hl+], a
        ld [hl], a
        ldh a, [rLCDC]                  ; LCD on: cells already on the map keep
        bit 7, a                        ; the old palette -> sweep them
        jr z, .done
        xor a
        ld [SWEEP_LO], a
        ld a, $98
        ld [SWEEP_HI], a
.done:
        ld a, 1
        ldh [rSVBK], a
        pop hl
        pop de
        pop bc
        ret

; -- CGB boot: double speed + WRAM2 runtime image. Entered (jp) with ROM bank 8.
Bank8Boot:
        di
        ld hl, W2_BASE                  ; confirm working WRAM banking (the
        ld a, 2                         ; runtime lives in WRAM bank 2): write
        ldh [rSVBK], a                  ; $A5 in bank 2, $5A in bank 1, read
        ld [hl], $A5                    ; bank 2 back. Some emulators report
        dec a                           ; A=$11 or echo VBK in DMG mode.
        ldh [rSVBK], a
        ld [hl], $5A
        inc a
        ldh [rSVBK], a
        ld a, [hl]
        cp $A5
        jr nz, .notcgb1
        ld a, 1
        ldh [rSVBK], a
        xor a                           ; no parade yet (HRAM is random at power-on)
        ldh [PARADE_ON], a
        ldh [NAT_DIRTY], a
        jr .wait
.notcgb1:
        ld a, 1
        ldh [rSVBK], a
.notcgb:
        xor a
        ldh [HR_CGB], a
        jp GAME_INIT
.wait:                                  ; LCD off (boot ROM leaves it on)
        ldh a, [rLCDC]
        bit 7, a
        jr z, .off
        ldh a, [rLY]
        cp 145
        jr nz, .wait
        xor a
        ldh [rLCDC], a
.off:
        ld a, 1
        ldh [HR_CGB], a
        xor a
        ldh [rIE], a
        ld a, $30
        ldh [rP1], a
        ld a, 1
        ldh [rKEY1], a
        stop
        ld a, 2
        ldh [rSVBK], a
        ld hl, W2_IMAGE_ROM
        ld de, W2_BASE
        ld bc, W2_IMAGE_LEN
.copy:
        ld a, [hl+]
        ld [de], a
        inc de
        dec bc
        ld a, b
        or c
        jr nz, .copy
        ld a, 1
        ldh [rSVBK], a
        jp GAME_INIT

; A = ROM theme of the area being loaded (bank 8 mapped, SVBK = 2).
; Returns the WRAM theme slot in A. Surface, entrance and UI themes have
; fixed slots; a dungeon theme is copied into SLOT_MAP (BG base colours)
; unless it is already there, and CUR_THEME is
; invalidated so SetTheme reloads it. Keeps C.
MapTheme:
        ld e, a
        add low(RT_SLOT)
        ld l, a
        ld h, high(RT_SLOT)
        ld a, [hl]
        cp SLOT_MAP
        ret nz
        ld hl, MAP_CACHED
        ld a, e
        cp [hl]
        ld a, SLOT_MAP
        ret z
        ld [hl], e
        ld a, $FF
        ld [CUR_THEME], a
        ld a, e                         ; HL = THEME_BG_ROM + theme*64
        rrca
        rrca
        ld b, a
        and $C0
        ld l, a
        ld a, b
        and $3F
        add high(THEME_BG_ROM)
        ld h, a
        push de
        ld de, BG_THEMES + SLOT_MAP * 64
        ld b, 64
.bg:
        ld a, [hl+]
        ld [de], a
        inc e
        dec b
        jr nz, .bg
        pop de
        ld a, SLOT_MAP
        ret

; Every metatile slot load (area entry), SVBK = 1: OBJ palette 0 (the player,
; its attack pose and the entrance-cutscene champion) takes the colours of
; the champion in HERO_ID, resynced at the next OAM DMA. Preserves all.
HeroObj:
        push af
        push bc
        push de
        push hl
        ld a, [HERO_ID]
        and $03
        ld e, a
        ld a, 2
        ldh [rSVBK], a
        ld hl, HERO_CACHED
        ld a, e
        cp [hl]
        jr z, .done
        ld [hl], a
        add a
        add a
        add a
        add low(HERO_OBJ_ROM)
        ld l, a
        ld h, high(HERO_OBJ_ROM)
        ld de, BASE_OBJ + PLAYER_PAL * 8
        ld b, 8
.c:
        ld a, [hl+]
        ld [de], a
        inc e
        dec b
        jr nz, .c
        ld a, [LAST_OBP0]
        cpl
        ld [LAST_OBP0], a
.done:
        ld a, 1
        ldh [rSVBK], a
        pop hl
        pop de
        pop bc
        pop af
        ret
; Logo screen (LCD_MODE 9, LCD off, bank 8 mapped): copy the branding tiles
; into VRAM and place their cells in the $9800 map; the dissolve copies them
; to $9C00 with the rest of the logo. Attributes follow from the logo LUT.
Brand:
        ld a, [LCD_MODE]
        cp 9
        ret nz
        xor a
        ldh [rVBK], a
        ld hl, BRAND_TILES
        ld de, BRAND_VRAM
        ld bc, BRAND_TILES_LEN
.t:
        ld a, [hl+]
        ld [de], a
        inc de
        dec bc
        ld a, b
        or c
        jr nz, .t
        ld hl, BRAND_CELLS
.c:
        ld e, [hl]
        inc hl
        ld a, [hl+]
        or a
        ret z
        ld d, a
        ld a, [hl+]
        ld [de], a
        jr .c

; Bank 8 mapped, SVBK = 2, HL = return address of a game LCD-on site (its
; mode byte), B = byte at $4001 of the caller's bank. A SCENES entry (lo, hi,
; ROM theme, LUT, OBJ) for that site replaces the screen's BG colours with
; the theme, the live LUT with SCENE_LUTS[LUT] ($FF: keep) and OBJ palette 0
; with SCENE_OBJ[OBJ] ($FF: keep; the champion's colours come back with the
; next area). Returns A = the caller's bank (from BANK_SIG).
SceneHook:
        push bc
        push hl
        ld d, h
        ld e, l
        ld hl, ThroneObj9
        call Far9                       ; ending throne room: steel sword palette in OBJ pal 1
        pop hl
        call DlgPortrait8               ; talk dialog: per-speaker portrait colours
        ld a, h                         ; the attract-loop parade: its sprites
        cp high(PARADE_RET)             ; take their gameplay colours
        jr nz, .np
        ld a, l
        cp low(PARADE_RET)
        call z, ParadeOn8
.np:
        ld a, [LCD_MODE]                ; map screens: gold side-panel digits in
        or a                            ; VRAM bank 1 (LCD off; nothing else
        jr nz, .nodig                   ; uses bank-1 tile data)
        push hl
        ld hl, GOLD_DIGITS
        ld de, DIGIT_VRAM
        ld b, DIGIT_LEN
        inc a
        ldh [rVBK], a
.dg:
        ld a, [hl+]
        ld [de], a
        inc de
        dec b
        jr nz, .dg
        xor a
        ldh [rVBK], a
        pop hl
.nodig:
        ld de, SCENES
.l:
        ld a, [de]
        ld c, a
        inc de
        ld a, [de]
        inc de
        or a
        jp z, .done                     ; hi = 0: end of table
        cp h
        jr nz, .next
        ld a, c
        cp l
        jr z, .hit
.next:
        inc de
        inc de
        inc de
        jr .l
.hit:
        ld a, [de]                      ; ROM theme -> BASE_BG
        inc de
        push de
        cp $FF
        jr z, .tint                     ; $FF: keep the theme, tint the card
        rrca
        rrca
        ld b, a
        and $C0
        ld l, a
        ld a, b
        and $07
        add high(THEME_BG_ROM)
        ld h, a
        ld de, BASE_BG
        ld b, 64
.bg:
        ld a, [hl+]
        ld [de], a
        inc e
        dec b
        jr nz, .bg
.reload:
        ld a, $FE                       ; no theme: the next screen reloads its own
        ld [CUR_THEME], a
        ld a, [LAST_BGP]
        cpl
        ld [LAST_BGP], a
        pop de
        ld a, [de]                      ; LUT
        inc de
        cp $FF
        jr z, .obj
        add high(SCENE_LUTS)
        ld h, a
        ld l, 0
        push de
        ld de, LUT
.lut:
        ld a, [hl+]
        ld [de], a
        inc e
        jr nz, .lut
        pop de
.obj:
        ld a, [de]                      ; OBJ palette 0
        cp $FF
        jr z, .done
        add a
        add a
        add a
        add low(SCENE_OBJ)
        ld l, a
        ld h, high(SCENE_OBJ)
        ld de, BASE_OBJ + PLAYER_PAL * 8
        ld b, 8
.o:
        ld a, [hl+]
        ld [de], a
        inc e
        dec b
        jr nz, .o
        ld a, $FF
        ld [HERO_CACHED], a
        ld a, [LAST_OBP0]
        cpl
        ld [LAST_OBP0], a
        jr .done
.tint:                                  ; title card: UI palette of this dungeon + red hearts in BG pal 6
        ldh a, [HR_CARD]
        and $0F
        add a
        add a
        add a
        ld l, a
        ld h, high(CARD_TINT)
        ld a, [CARD_UI]
        ld e, a
        ld d, high(BASE_BG)
        ld b, 8
.tn:
        ld a, [hl+]
        ld [de], a
        inc e
        dec b
        jr nz, .tn
        call CardHearts8
        jr .reload
.done:
        pop bc
; B = signature byte read at $4001 before bank 8 was mapped: A = that bank.
SigBank:
        ld a, [$4001]                   ; bank 8 itself (nested call from a
        cp b                            ; bank-8 routine interrupted by VBlank)
        ld a, 8
        ret z
        ld a, BANK9_SIG                 ; bank-9 creature colours (NatAssign9)
        cp b                            ; interrupted by VBlank
        ld a, 9
        ret z
        ld hl, BANK_SIG
        ld c, 1
.s:
        ld a, [hl+]
        cp b
        jr z, .f
        inc c
        ld a, c
        cp 8
        jr nz, .s
        ld c, TITLE_BANK                ; not found (never): the picture bank
.f:
        ld a, c
        ret

; Rebuild ENTRY_TIER from the object records (WRAM1 [record+3] = shadow-OAM
; offset of its two 8x16 entries; free records hold $FF). Entered from the
; WRAM2 routine TierFar with SVBK = 2, B = caller's $4001 signature, C = mode:
; 0 (after the DMA): entries without a record are tier 0 if visible in the
; shadow OAM now, else unknown (0, TierPal rebuilds when one shows up);
; $80 (TierPal): every entry known. Known = bit 7, tier = bits 0-1.
; Returns A = caller's bank, SVBK = 2.
TierScan8:
        bit 0, c
        jp nz, HeroMenu8
        bit 1, c
        jp nz, Prep8
        bit 2, c
        jp nz, FillAttrs8
        bit 3, c
        jp nz, SyncDirtyX
        ld a, [LCD_MODE]
        or a
        jp nz, ThroneOam8
        call TierCore
        jp SigBank

; SYNC_MODE: the re-ordered OAM (XPrio9) goes in first, right after the DMA.
SyncDirtyX:
        ld hl, XApply9
        call Far9
        jp SyncDirty8
; Prep8: palette bits, then the DMG sprite order of the coloured shadow OAM.
OamPassX:
        call OamPass
        ld hl, XPrio9
        jp Far9
TierCore:
        push bc
        ld hl, ENTRY_TIER
        ld de, $C000
.c:
        ld a, c
        or a
        jr nz, .f
        ld a, [de]                      ; Y = 0: slot empty
        or a
        jr z, .f
        ld a, $80
.f:
        ld [hl+], a
        ld a, e
        add 4
        ld e, a
        cp $A0
        jr nz, .c
        ld hl, $D003
        ld de, REC_TIER
.r:
        ld a, 1
        ldh [rSVBK], a
        ld b, [hl]                      ; [record+3]
        inc a
        ldh [rSVBK], a
        ld a, b
        or a
        jr z, .n                        ; not drawn
        cp $A0
        jr nc, .n                       ; free ($FF)
        and $FC                         ; (not always a multiple of 4 while
        rrca                            ; the record is being set up)
        rrca
        add low(ENTRY_TIER)
        ld c, a
        ld a, [de]
        or $80
        push hl
        ld l, c
        ld h, high(ENTRY_TIER)
        ld [hl+], a
        ld [hl], a
        pop hl
.n:
        inc e
        ld a, l
        add 16
        ld l, a
        jr nc, .r
        pop bc
        ret
; C = 1 (SetThemeM): BG palette PORTRAIT_PAL = HERO_BG colours of the
; champion in INV+$33 (= WRAM1 $D133, ReadInv just ran). CUR_THEME = $FF:
; the next screen reloads its theme, so the change stays in the menu.
HeroMenu8:
        call NatLcd8                    ; (every LCD-on: creature colours, LCD off)
        ld a, [LCD_BYTE]                ; only on the start menu's LCD-on
        cp $64
        jp nz, SigBank
        ld a, [INV+$33]
        and 3
        add a
        add a
        add a
        add low(HERO_BG)
        ld e, a
        ld d, high(HERO_BG)
        ld hl, BASE_BG + PORTRAIT_PAL * 8
        ld c, 8
.l:
        ld a, [de]
        ld [hl+], a
        inc e
        dec c
        jr nz, .l
        jp RunePalInit                  ; refresh WRAM indices, then RuneMenu8

; SceneHook at the parade's LCD-on (SVBK = 2, TierClear just ran):
; PARADE_TAB = PARADE_PAL_ROM, PARADE_ON = 1 until the next LCD-on, OBJ
; palettes 1-6 = the first page's creature colours (SyncOBJ follows).
; Preserves HL.
ParadeOn8:
        push hl
        ld hl, PARADE_PAL_ROM
        ld de, PARADE_TAB
        ld b, PARADE_LEN
.c:
        ld a, [hl+]
        ld [de], a
        inc e
        dec b
        jr nz, .c
        ld a, 1
        ldh [PARADE_ON], a
        ld hl, ParadePage9
        call Far9
        xor a                           ; (the LCD-on SyncOBJ writes them)
        ldh [NAT_DIRTY], a
        pop hl
        ret

Bank8CodeEnd:

; bank 8 $5400-$55FF (between the WRAM2 image and PICTURE_LUT)
section bank8b, $21400, $5400

; C = 2 (W2Prep: the game's idle waits $1EE7 / $02EA, main code, outside
; VBlank, shadow OAM final for the next DMA): the sprite palette bits go into
; the shadow OAM, so the DMA itself carries them and the VBlank hook skips
; its OAM pass (the game's own VBlank VRAM work keeps its time). Map screens
; first rebuild every entry's tier from the records (no unknown entries) and
; colour dropped floor items. Skipped when it could run into VBlank (the
; hook then colours OAM as before).
Prep8:
        push bc
        xor a
        ldh [HR_VBLANK], a
        ldh a, [rLCDC]
        add a
        jr nc, .x                       ; LCD off
        ldh a, [rLY]
        cp PREP_LY
        jr c, .go
        cp 146
        jr c, .x                        ; too close to VBlank / LY 145 target
.go:
        ld hl, $C003                    ; clear the palette bits: all recomputed
        ld b, 40
.z:
        ld a, [hl]
        and $F8
        ld [hl+], a
        inc l
        inc l
        inc l
        dec b
        jr nz, .z
        ld a, [LCD_MODE]
        or a
        jr nz, .pal
        ld c, $80
        call TierCore
        call LiveFloor
        ld hl, NatPrep9                 ; creature colours: sprite slots changed?
        call Far9
.pal:
        ld hl, $C000
        call OamPassX
        ld a, 1
        ld [PREP_DONE], a
.x:
        pop bc
        jp SigBank
; C = 4 (SetTheme, LCD off): recompute attributes of both BG maps from
; their tile ids.
FillAttrs8:
        xor a                           ; full recompute: no sweep needed
        ld [SWEEP_HI], a
        ld hl, $9800
        ld d, high(LUT)
.loop:
        xor a
        ldh [rVBK], a
        ld e, [hl]
        inc a
        ldh [rVBK], a
        ld a, [de]
        ld [hl+], a
        ld a, h
        cp $A0
        jr nz, .loop
        ld a, [LCD_MODE]
        cp 3
        jr nz, .fixed
; Picture: map cells whose tile id is shared by two regions get their own
; attribute (PICTURE_FIX); SigBank maps the caller's bank 7 back.
        ld hl, PICTURE_FIX
.fix:
        ld e, [hl]
        inc hl
        ld a, [hl+]
        or a
        jr z, .fixed
        ld d, a
        ld a, [hl+]
        ld [de], a
        jr .fix
.fixed:
        xor a
        ldh [rVBK], a
        jp SigBank

; Every LCD-on (LCD off, HeroMenu8; SyncOBJ follows and writes all of CRAM,
; so no palette is left dirty): map screens get their creature colours
; (bank 9 NatLcd9). Other screens keep the last map's colours (dialogs show
; its sprites); the parade sets its own (ParadeOn8). Preserves BC, HL.
NatLcd8:
        push bc
        push hl
        ld a, [LCD_MODE]
        or a
        jr nz, .d
        ld hl, NatLcd9
        call Far9
.d:
        xor a
        ldh [NAT_DIRTY], a
        pop hl
        pop bc
        ret
; TierFar mode SYNC_MODE (W2Pal, right after the OAM DMA, when NAT_DIRTY or
; PARADE_ON): a new parade page loads its colours first (ParadeStep9, one
; palette per frame). Then
; the dirty OBJ palettes go to CRAM through OBP0, lowest first, only while
; LY is still at the start of VBlank (144-145 on maps, the side-panel
; refresh's window; 144-147 in the parade, whose hook starts at LY 146); the
; rest stay dirty for the next DMA. B = caller's bank signature.
SyncDirty8:
        push bc
        ldh a, [PARADE_ON]
        or a
        jr z, .s
        ld hl, ParadeStep9              ; preload the next page's colours
        call Far9
.s:
        ldh a, [rLY]                    ; window: LY 144-147 on maps (past XApply9's
        sub 144                         ; second DMA) and in the parade (1 pal/frame)
        cp 4
        jr nc, .x
        ldh a, [NAT_DIRTY]
        or a
        jr z, .x
        ld c, 0                         ; C = lowest dirty palette, B = its bit
        ld b, 1
.f:
        rrca
        jr c, .g
        inc c
        sla b
        jr .f
.g:
        ldh a, [NAT_DIRTY]
        xor b
        ldh [NAT_DIRTY], a
        ld a, c
        add a
        add a
        add a
        ld e, a
        or $80
        ldh [rOCPS], a
        ld a, e
        add low(BASE_OBJ)
        ld l, a
        ld h, high(BASE_OBJ)
        ld a, [LAST_OBP0]
        ld d, a
        ld bc, $0100 | rOCPD
        call SyncGroup
        jr .s
.x:
        pop bc
        jp SigBank

; From SceneHook (bank 8, SVBK = 2, LCD off, after BuildLut + SetTheme and
; before SyncBG / FillAttrs8), HL = return address of the LCD-on site. At the
; talk dialog 0:$1323 (HL = DLG_RET) the speaker's portrait byte (first byte
; of its text record, notes/menu.md "Talk dialog portraits") is on the game's
; stack as D of the pair pushed at 0:$12B8. Stack here: [SceneHook][bc]
; [SceneTramp][W2LcdOnBody][W2LcdOn][hl][de][bc][LcdOnGame][af][rst ret]
; [game DE] (+ our HL). A PORTRAIT_TAB entry for that byte (portrait byte,
; base, extra 1, extra 2 = PORTRAIT_POOL palettes or $FF, 4 tile-map bytes)
; gives the portrait up to three BG palettes: the base goes into PORTRAIT_PAL
; (`earth`), the extras into two UI palettes that the dialog screen does not
; show, PORTRAIT_SLOTS[A icon palette * 8 + B icon palette] (the side-panel
; A/B item icons keep theirs). The tile map gives each of the 16 portrait
; tiles $D4-$E3 (row-major) its palette, 2 bits per tile from bit 7 (0 base,
; 1 extra 1, 2 extra 2), written into the live LUT, so FillAttrs8 and the
; dialog's own attribute writes use it. CUR_THEME = $FE: the next screen
; reloads its theme (restores the borrowed palettes) and rebuilds the LUT.
; Other speakers keep `earth`. Preserves HL; BC, DE clobbered (SceneHook
; saved BC and reloads DE).
DlgPortrait8:
        ld a, h
        cp high(DLG_RET)
        ret nz
        ld a, l
        cp low(DLG_RET)
        ret nz
        push hl
        ld hl, sp+DLG_PORTRAIT_SP
        ld c, [hl]                      ; portrait byte
        ld hl, PORTRAIT_TAB
        ld a, [hl+]                     ; entry count
        or a
        jr z, .x
        ld b, a
.l:
        ld a, [hl+]
        cp c
        jr z, .hit
        ld de, 7
        add hl, de
        dec b
        jr nz, .l
        jr .x
.hit:
        push hl                         ; D, E = the two borrowed palettes
        ld a, [INV+$26]                 ; (A icon, B icon: HudItemsLut)
        call ItemPal
        and 7
        add a
        add a
        add a
        ld e, a
        ld a, [INV+$25]
        call ItemPal
        and 7
        add e
        add a
        add low(PORTRAIT_SLOTS)
        ld l, a
        ld h, high(PORTRAIT_SLOTS)
        ld d, [hl]
        inc l
        ld e, [hl]
        pop hl
        ld a, [hl+]                     ; base
        ld c, PORTRAIT_PAL
        call .pal
        ld a, [hl+]                     ; extra 1
        ld c, d
        call .pal
        ld a, [hl+]                     ; extra 2
        ld c, e
        call .pal
        ld bc, LUT + $D4
.m:
        ld a, [hl+]                     ; 4 tiles per byte
        push hl
        ld h, a
        ld l, 4
.t:
        ld a, h
        rlca
        rlca
        ld h, a
        and 3
        jr z, .s0
        dec a
        ld a, d
        jr z, .st
        ld a, e
        jr .st
.s0:
        ld a, PORTRAIT_PAL
.st:
        ld [bc], a
        inc c
        dec l
        jr nz, .t
        pop hl
        ld a, c
        cp low(LUT + $E4)
        jr nz, .m
        ld a, $FE
        ld [CUR_THEME], a
.x:
        pop hl
        ret
; A = PORTRAIT_POOL palette ($FF: none), C = BG palette: its colours 1-3
; (colour 0 stays the theme's paper). Advances nothing; keeps DE, HL.
.pal:
        cp $FF
        ret z
        push hl
        ld l, a
        add a
        add l
        add a                           ; 6 bytes per palette
        ld l, a
        ld h, high(PORTRAIT_POOL)
        ld a, c
        add a
        add a
        add a
        add low(BASE_BG) + 2
        ld c, a
        ld b, high(BASE_BG)
        ld a, [hl+]
        ld [bc], a
        inc c
        ld a, [hl+]
        ld [bc], a
        inc c
        ld a, [hl+]
        ld [bc], a
        inc c
        ld a, [hl+]
        ld [bc], a
        inc c
        ld a, [hl+]
        ld [bc], a
        inc c
        ld a, [hl]
        ld [bc], a
        pop hl
        ret

; Start-menu collected-rune icons (0:$0F5B): first five are OBJ sprites
; (tiles $08,$10,$18,$24,$28), last three are BG tiles $C0-$CB. Called at
; the end of HeroMenu8 (LCD off, SVBK=2, bank 8). Sets OBJ pals 1-5, the
; optional BG retint, LUT[$C0-$CB], and the CGB palette bits in OAM
; ($C000 and $FE00) so OamPass keeps them (attr already nonzero).
RuneMenu8:
        ld hl, RUNE_OBJ_COLS
        ld de, BASE_OBJ + 8
        ld c, 40
.ro:
        ld a, [hl+]
        ld [de], a
        inc e
        dec c
        jr nz, .ro
        ld a, [RUNE_BG_SLOT]
        cp $FF
        jr z, .lut
        add a
        add a
        add a
        add low(BASE_BG)
        ld e, a
        ld d, high(BASE_BG)
        ld hl, RUNE_BG_COL
        ld c, 8
.rb:
        ld a, [hl+]
        ld [de], a
        inc e
        dec c
        jr nz, .rb
.lut:
        ld hl, LUT + $C0
        ld de, RUNE_BG_PAL
        ld c, 3
.l1:
        ld a, [de]
        inc de
        ld b, 4
.l2:
        ld [hl+], a
        dec b
        jr nz, .l2
        dec c
        jr nz, .l1
        ld hl, $C000
        call .oam
        ld hl, $FE00
        call .oam
        ld a, $FF
        ld [CUR_THEME], a
        ld a, [LAST_BGP]
        cpl
        ld [LAST_BGP], a
        jp SigBank
.oam:
        ld b, 40
.o:
        inc l
        inc l
        ld a, [hl+]
        cp $08
        jr c, .next
        cp $2C
        jr nc, .next
        rrca
        rrca
        rrca
        and 7
        dec a
        cp 5
        jr nc, .next
        push hl
        push bc
        add low(RUNE_OBJ_PAL)
        ld l, a
        ld h, high(RUNE_OBJ_PAL)
        ld a, [hl]
        pop bc
        pop hl
        ld c, a
        ld a, [hl]
        and $F8
        or c
        ld [hl], a
.next:
        inc l
        dec b
        jr nz, .o
        ret
Bank8bEnd:

; $7CB9-$7CFF sits between RUNE_BG_SLOT and GOLD_DIGITS ($7D00). bank8b is
; full (Bank8bEnd $55FE, PICTURE_LUT $5600). HeroMenu8 jumps here (LCD off,
; bank 8) so a 2ca3353 save state, which leaves $DFF8-$DFFF as $FF, cannot
; paint the rune icons with VRAM bank 1 and flips (blank boxes).
section bank8_rune, $23CC1, $7CC1
ThroneOam8:
        ld hl, ThroneOam9
        call Far9
        jp SigBank
RunePalInit:
        ld hl, RUNE_PAL_ROM
        ld de, RUNE_OBJ_PAL
        ld c, 8
.cp:
        ld a, [hl+]
        and 7                           ; palette only, never bank/flip bits
        ld [de], a
        inc e
        dec c
        jr nz, .cp
        jp RuneMenu8
CardHearts8:
        ld a, [CARD_UI]
        ld e, a
        ld hl, CardHearts9
        jp Far9
RunePalInitEnd:

; ======================================================== WRAM bank 2 image

section wram2, $20400, $D000

; -- after every OAM DMA (VBlank): palette sync on DMG-register change,
; then OBJ palette bits in OAM.
W2AfterDma:
        push bc
        push de
        push hl
        call W2AfterDmaBody
        ld hl, PREP_DONE
        ld a, [hl]
        ld [hl], 0
        or a
        call z, W2AfterDmaT             ; not prepped: the OAM entry tiers here
        pop hl
        pop de
        pop bc
        ret
W2AfterDmaBody:
        call W2Pal
        ld a, [LCD_MODE]                ; live refresh of attributes that the
        or a                            ; game changes with the LCD on: side
        jr z, .live                     ; panel (hearts/stars/equipped items)
        cp 4                            ; and start-menu item slots
        jr z, .live
        cp 5
        ret nz
.live:
        ldh a, [rLCDC]
        bit 7, a
        ret z
        ldh a, [rLY]
        cp 144
        ret c                           ; not in VBlank: try next frame
        cp 146                          ; a late DMA (bank 0 $1717 at LY 145:
        ret nc                          ; its tile copy follows) keeps the time
        di
        call HelperOn
        ld hl, $D125
        call HELPER
        ld [INV+$25], a
        call HELPER
        ld [INV+$26], a
        ld a, [LIVE_K]
        inc a
        ld [LIVE_K], a
        and $0F
        add a
        ld c, a                         ; menu: slots c, c+1
        ld l, a
        ld h, $D1
        call HELPER
        ld e, a
        call HELPER
        ld d, a
        push de
        call HelperOff
        pop de
        ei
        ld a, [LCD_MODE]
        cp 4
        jr nz, .hud
        ld h, high(INV)
        ld a, c
        add low(INV)
        ld l, a
        ld [hl], e
        inc l
        ld [hl], d
        ld a, c
        call SlotLut
        ld a, c
        call SlotCells
        inc c
        ld a, c
        call SlotLut
        ld a, c
        call SlotCells
.hud:
        call HudItemsLut
        ld a, [SWEEP_HI]                ; map attribute sweep pending (slots
        or a                            ; reloaded with the LCD on): it takes
        jp nz, Sweep                    ; the side-panel refresh's VBlank time
; 4 side-panel cells per frame (36 cells: rows 0-17, 2 columns)
        ld a, [LIVE_R]
        ld c, a
        ld b, 4
.n:
        push bc
        ld a, c
        call HudCellLy                  ; HudCell while still in VBlank
        pop bc
        inc c
        ld a, c
        cp 36
        jr c, .k
        ld c, 0
.k:
        dec b
        jr nz, .n
        ld a, c
        ld [LIVE_R], a
        ret

; palette sync on DMG-register change, then OBJ palette bits in OAM.
W2Pal:
        ldh a, [rBGP]
        ld hl, LAST_BGP
        cp [hl]
        call nz, SyncBG
        ldh a, [rOBP0]
        ld hl, LAST_OBP0
        cp [hl]
        jr nz, .obj
        ldh a, [rOBP1]
        inc hl
        cp [hl]
.obj:
        call nz, SyncOBJ
.knight:
        ldh a, [PARADE_ON]              ; creature colours changed with the LCD
        ld c, a                         ; on (Prep8, parade page): those CRAM
        ldh a, [NAT_DIRTY]              ; palettes, in bank 8
        or c
        jr z, .oam
        ld c, SYNC_MODE
        call TierFar
.oam:
        ld a, [PREP_DONE]               ; Prep8 coloured the shadow OAM at the
        or a                            ; game's idle wait: the DMA carried it
        ret nz
        ld c, FB_SYNC_MODE              ; fallback: XApply9 hides the map hit
        call TierFar                    ; flash in OAM first (FbHide9)
        ld hl, $FE00
; HL = OAM page: $FE00 after the DMA (fallback), $C000 from Prep8 (which
; clears the palette bits first). An entry whose palette bits are already
; set came from Prep8 through the DMA and is kept.
OamPass:
        ld b, 40
.o:
        ld a, [hl+]                     ; Y
        or a
        jr z, .hide
        inc l                           ; skip X
        inc l
        ld a, [hl-]                     ; attribute; HL -> tile
        and 7
        jr nz, .kept
        ld a, [hl+]                     ; tile; HL -> attribute
        sub $80
        jr c, .player
        rrca
        rrca
        rrca
        and $0F
        ld e, a                         ; slot at or past the loaded count ($C539):
        call SlotCount                  ; not a monster. The champion's attack
        cp e                            ; pose uses tiles $E0-$EF (slots 12-13),
        jr c, .unl                      ; the sailing ship $B8-$BF (slot 7)
        jr z, .unl
        ld a, e
        or low(SPRITE_IDS)
        ld e, a
        ld d, high(SPRITE_IDS)
.back:
        ld a, [de]
        cp $FF
        jr nz, .got
        dec e
        bit 7, e
        jr nz, .back
        xor a
.got:
        and $7F
        ld e, a
        ld d, high(OBJPAL)
        ld a, [de]
        jp TierPal                      ; creature palette (+ the entry's tier)
.unl:
        call UnloadedPal
        jr .apply
.player:
        add $80                         ; E = tile (A = tile - $80, carry)
        ld e, a
        ld a, [LCD_MODE]
        cp 4
        jr z, .menu
        or a
        jr nz, .pl
        ld a, e                         ; map: weapon sprites (tiles below the
        and $F8                         ; body $68-$7F: arrows, bolts, whip,
        cp SWORD_TILES                  ; hit puff, wand fire, boomerang, axe)
        jr z, .pl                       ; share the projectile palette; the
        cp BODY_TILES                   ; sword blade ($10-$17, attack pose)
        jr nc, .pl                      ; stays with the champion
.fire:
        ld a, FIRE_PAL                  ; (= CURSOR_PAL)
        jr .apply
.menu:
        ld a, e                         ; start menu: cursor (tiles 0-3) gets
        cp 4                            ; its own palette
        jr c, .fire
.pl:
        xor a                           ; PLAYER_PAL
.apply:
        ld c, a
        ld a, [hl]
        bit 4, a
        jr z, .p0
        ld c, OBP1_PAL
.p0:
        and $F0
        or c
        ld [hl+], a
        dec b
        jr nz, .o
        ret
.hide:
        inc l
.kept:
        inc l
        inc l
        dec b
        jr nz, .o
        ret

; A = BGP. Rebuild the 8 BG palettes.
SyncBG:
        ld [LAST_BGP], a
        ld d, a
        ld a, $80
        ldh [rBCPS], a
        ld hl, BASE_BG
        ld b, 8
        ld c, rBCPD
        jr SyncGroup

; Rebuild OBJ palettes 0-6 from OBP0 and 7 from OBP1.
SyncOBJ:
        ldh a, [rOBP1]
        ld [LAST_OBP1], a
        ldh a, [rOBP0]
        ld [LAST_OBP0], a
        ld d, a
        ld a, $80
        ldh [rOCPS], a
        ld hl, BASE_OBJ
        ld b, 7
        ld c, rOCPD
        call SyncGroup
        ld a, [LAST_OBP1]
        ld d, a
        ld b, 1
        ld a, [LCD_MODE]                ; start menu: palette 7 = cursor colours,
        cp 4                            ; map: fireball colours, both mapped
        jr z, .menu                     ; through OBP0
        or a
        jr nz, SyncGroup
        ld hl, FIRE_OBJ
        jr .o0
.menu:
        ld hl, MENU_OBJ
.o0:
        ld a, [LAST_OBP0]
        ld d, a
; HL = base colours (4 per palette, index = DMG shade), B = count,
; D = DMG palette register value, C = data port. Advances HL.
SyncGroup:
        ld a, d                         ; all four shades alike (blank/fade)?
        rrca
        rrca
        cp d
        jr z, .flat
.pal:
        ld e, d
        push bc
        ld b, 4
.col:
        ld a, e
        and $03
        add a
        push hl
        add l
        ld l, a
        ld a, [hl+]
        ldh [c], a
        ld a, [hl]
        ldh [c], a
        pop hl
        srl e
        srl e
        dec b
        jr nz, .col
        pop bc
        ld a, l
        add 8
        ld l, a
        dec b
        jr nz, .pal
        ret
.flat:                                  ; every colour of B palettes = FLAT_BG[shade]
        push hl
        ld a, d
        and $03
        add a
        add low(FLAT_BG)
        ld l, a
        ld h, high(FLAT_BG)
        ld a, [hl+]
        ld e, a
        ld d, [hl]
        pop hl
.fp:
        push bc
        ld b, 4
.fc:
        ld a, e
        ldh [c], a
        ld a, d
        ldh [c], a
        dec b
        jr nz, .fc
        pop bc
        ld a, l
        add 8
        ld l, a
        dec b
        jr nz, .fp
        ret

; -- LCD about to be switched on (HR_LCDMODE: 0 game, 1 title).
; Game sites are patched `rst $28` + one mode byte that is also a harmless
; opcode: $00 (nop) = map screen, $40 (ld b,b) = text screen, $49 (ld c,c) =
; dungeon title card (text + entrance theme), $52 (ld d,d) = entrance
; cutscene picture (PICTURE_LUT + entrance theme, bank-7 site only),
; $5B (ld e,e) = blank screen (text + surface theme). Stack here:
; [ret][hl][de][bc][af][rst return -> mode byte].
; LCD_MODE: 0 map, 1 castle title, 2 text, 3 picture, 9 logo.
W2LcdOn:
        push bc
        push de
        push hl
        call W2LcdOnBody
        pop hl
        pop de
        pop bc
        ret
W2LcdOnBody:
        ldh a, [rLCDC]
        bit 7, a
        ret nz                          ; already on: nothing safe to do
        xor a
        ld [LCD_BYTE], a
        ldh a, [HR_LCDMODE]
        or a
        jr nz, .have
        ld hl, sp+12                    ; [ret][hl][de][bc][ret][af][rst ret]
        ld a, [hl+]
        ld h, [hl]
        ld l, a
        ld a, [hl]                      ; mode byte (caller's ROM bank is mapped)
        ld [LCD_BYTE], a
        or a
        jr z, .have
        ld b, 3                         ; picture
        cp $52
        jr z, .b
        inc b                           ; 4 start menu
        cp $64
        jr z, .b
        inc b                           ; 5 dialog
        cp $6D
        jr z, .b
        ld b, 2                         ; text screen
.b:
        ld a, b
.have:
        ld [LCD_MODE], a
        call BuildLutT                  ; forget OAM entry tiers, BuildLut
        ld a, [LCD_MODE]                ; theme for the new screen
        or a
        jr z, .map                      ; map: the area theme
        cp 1
        jr z, .t0                       ; title screens: surface theme
        cp 9
        jr z, .t0
        cp 3
        jr z, .ent
        cp 2
        jr nz, .ui                      ; menu, dialog: UI theme
        ld a, [LCD_BYTE]
        cp $49
        jr z, .ent
        cp $5B
        jr z, .t0
.ui:
        ld a, [UI_THEME]
        jr .set
.map:
        ld a, [MAP_THEME]
        jr .set
.t0:
        xor a
        jr .set
.ent:
        ld a, [ENTRANCE_THEME]
.set:
        call SetTheme
        ld c, 1                         ; start-menu portrait colours (bank 8
        call TierFar                    ; HeroMenu8 checks LCD_BYTE $64)
        ld a, [LCD_BYTE]                ; champion select: BG palettes 1-4 =
        cp $7F                          ; the four portraits (HERO_BG); the
        jr nz, .synced                  ; next screen reloads its theme
        ld hl, HERO_BG
        ld de, BASE_BG + 8
        ld b, 32
.hb:
        ld a, [hl+]
        ld [de], a
        inc e
        dec b
        jr nz, .hb
        ld a, $FF
        ld [CUR_THEME], a
.synced:
        call SceneTramp
        ldh a, [rBGP]
        call SyncBG
        call SyncOBJ
        ld a, [LCD_BYTE]                ; blank screen: UI colour 0 -> flat white,
        cp $5B                          ; matching the LCD-off frames around it
        jr nz, .attrs
        ld a, $80
        ldh [rBCPS], a
        ld a, [FLAT_BG]
        ldh [rBCPD], a
        ld a, [FLAT_BG+1]
        ldh [rBCPD], a
.attrs:
        ld c, 4                         ; FillAttrs8 (bank 8; picture fixups too)
        jp TierFar

; OamPass, E = sprite slot of the entry's tile ($80+8E): A = loaded slot
; count ($C539). On the attract-loop parade (PARADE_ON) the slots hold the
; graphics of list PARADE_LIST instead: the entry gets PARADE_TAB[list
; offset + E], the gameplay OBJ palette of that graphic (monsters: base
; tier), and OamPass goes on at .apply (HL = attribute byte).
SlotCount:
        ldh a, [PARADE_ON]
        or a
        jr nz, .parade
        ld a, [LCD_MODE]                ; off the map no slot holds a monster:
        or a                            ; the rune shrine's champion walks with
        ld a, [SPRITE_COUNT]            ; tiles $80-$8F, which the dungeon's
        ret z                           ; stale count made creature colours
        xor a                           ; (rune flash, Carmelo 2026-10-11): 0
        ret
.parade:
        pop af                          ; not back into the slot lookup
        ldh a, [PARADE_LIST]
        add e
        add (low(PARADE_TAB) - low(PARADE_LISTS)) & $FF
        ld e, a
        ld d, high(PARADE_TAB)
        ld a, [de]
        and 7
        jp OamPass.apply

; A = area theme. Loads its BG base colours and forces a CRAM resync at
; the next OAM DMA (VBlank) if it differs from the current one. SVBK = 2.
SetTheme:
        ld hl, CUR_THEME
        cp [hl]
        ret z
        ld [hl], a
        rrca                            ; DE = BG_THEMES + theme*64
        rrca
        ld b, a
        and $C0
        ld e, a
        ld a, b
        and $07
        add high(BG_THEMES)
        ld d, a
        ld hl, BASE_BG
        ld b, 64
.c:
        ld a, [de]
        ld [hl+], a
        inc e
        dec b
        jr nz, .c
        ld a, [LAST_BGP]
        cpl
        ld [LAST_BGP], a
        ret                             ; (OBJ palette 5 no longer follows the theme: royal everywhere)

; Rebuild the live LUT for LCD_MODE.
BuildLut:
        ld a, [LCD_MODE]
        or a
        jr nz, .ng
.game:
        ld hl, LUT_GAME + $40
        ld de, LUT + $40
.g:
        ld a, [hl+]
        ld [de], a
        inc e
        jr nz, .g
        ld hl, SLOTPAL
        ld de, LUT
.s:
        ld a, [hl+]
        ld [de], a
        inc e
        ld [de], a
        inc e
        ld [de], a
        inc e
        ld [de], a
        inc e
        bit 6, e                        ; E = $40: done
        jr z, .s
        call ReadInv
        jp MapItemsLut                  ; side-panel A/B icons + floor items by type
.ng:
        dec a
        jr z, .castle
        dec a
        jr z, .text
        dec a
        jr z, .pic
        dec a
        jr z, .menu
        dec a
        jr z, .dialog
        ld hl, LUT_LOGO_ROM             ; 9: logo
        jr .rom
.castle:
        ld hl, LUT_TITLE_ROM
        jr .rom
.pic:                                   ; entrance cutscene
        ld hl, PICTURE_LUT
.rom:                                   ; LUT from bank 8; bank-7 sites only
        ld a, 8
        ld [MBC_BANK], a
        ld de, LUT
.t:
        ld a, [hl+]
        ld [de], a
        inc e
        jr nz, .t
        call Brand                      ; logo: DX plate + credit (bank 8 mapped)
        ld a, TITLE_BANK
        ld [MBC_BANK], a
        ret
.menu:                                  ; start menu: base LUT + item icons
        ld hl, LUT_MENU
        ld de, LUT
.m:
        ld a, [hl+]
        ld [de], a
        inc e
        jr nz, .m
        call ReadInv
        call HudItemsLut
        ld c, 0
.ms:
        ld a, c
        call SlotLut
        inc c
        ld a, c
        cp 32
        jr nz, .ms
        ld a, [INV+$34]                 ; armour icon, tiles $BC-$BF
        call ItemPal
        ld hl, LUT+$BC
        ld [hl+], a
        ld [hl+], a
        ld [hl+], a
        ld [hl], a
        ret
.dialog:                                ; dialog: UI palette + side panel
        call .text
        ld hl, LUT_MENU+$E4
        ld de, LUT+$E4
.d:
        ld a, [hl+]
        ld [de], a
        inc e
        jr nz, .d
        call ReadInv
        jp HudItemsLut
.text:                                  ; text screens: UI palette, then box frames and
        ld a, [LUT_GAME + $FF]          ; portraits from TEXT_RANGES (champion select:
        ld hl, LUT                      ; its own ranges on top)
.x:
        ld [hl], a
        inc l
        jr nz, .x
        ld hl, TEXT_RANGES
        call TileRanges
        ld a, [LCD_BYTE]
        cp $7F
        ret nz
                                        ; falls into TileRanges (champion select)

; HL = count, (first, last, palette)*: LUT[first..last] = palette. Advances HL.
TileRanges:
        ld a, [hl+]
        or a
        ret z
        ld b, a
.r:
        ld a, [hl+]
        ld e, a
        ld a, [hl+]
        ld c, a
        ld a, [hl+]
        push hl
        ld h, high(LUT)
        ld l, e
.f:
        ld [hl], a
        ld d, a
        ld a, l                         ; A = this tile (flags from cp, not inc)
        inc l
        cp c
        ld a, d
        jr nz, .f
        pop hl
        dec b
        jr nz, .r
        ret

; ---- inventory helpers. WRAM2 code cannot see WRAM bank 1 ($D1xx), so a
; 12-byte reader is placed in HRAM while needed (the bytes under it are
; saved and put back).
HelperOn:
        ld hl, HELPER
        ld de, HR_BACKUP
        ld bc, HelperCode
.l:
        ld a, [hl]
        ld [de], a
        ld a, [bc]
        ld [hl+], a
        inc de
        inc bc
        ld a, l
        cp $FF
        jr nz, .l
        ret
HelperOff:
        ld hl, HELPER
        ld de, HR_BACKUP
.l:
        ld a, [de]
        ld [hl+], a
        inc de
        ld a, l
        cp $FF
        jr nz, .l
        ret
HelperCode:                             ; A = B = [HL+] of WRAM bank 1
        ld a, 1
        ldh [rSVBK], a
        ld a, [hl+]
        ld b, a
        ld a, 2
        ldh [rSVBK], a
        ld a, b
        ret
; INV = WRAM1 $D100-$D13F (LCD off: no VBlank interrupt can nest).
ReadInv:
        call HelperOn
        ld hl, $D100
        ld de, INV
.r:
        call HELPER
        ld [de], a
        inc e
        ld a, l
        cp $40
        jr nz, .r
        jr HelperOff
; A = item id -> A = BG palette. Clobbers HL.
ItemPal:
        cp $FF
        jr z, .none
        and $3F
        add low(ITEM_PAL)
        ld l, a
        ld h, high(ITEM_PAL)
        ld a, [hl]
        ret
.none:
        ld a, [LUT_GAME + $FF]
        ret
; LUT[$F8-$FB] = palette of the A item, LUT[$FC-$FF] = B item.
HudItemsLut:
        ld a, [INV+$26]
        call IconPal                    ; ItemPal, on the panel's colour 0
        ld hl, LUT+$F8
        ld [hl+], a
        ld [hl+], a
        ld [hl+], a
        ld [hl+], a
        push hl
        ld a, [INV+$25]
        call IconPal
        pop hl
        ld [hl+], a
        ld [hl+], a
        ld [hl+], a
        ld [hl], a
        ret
; A = inventory slot c (0-31): LUT[4*(c+3)..+3] = palette of INV[c]. Keeps C.
SlotLut:
        ld b, a
        add low(INV)
        ld l, a
        ld h, high(INV)
        ld a, [hl]
        call ItemPal
        ld e, a
        ld a, b
        add 3
        add a
        add a
        ld l, a
        ld h, high(LUT)
        ld a, e
        ld [hl+], a
        ld [hl+], a
        ld [hl+], a
        ld [hl], a
        ret
; A = slot c: rewrite the attributes of its 2x2 cells at $9C25 + (c&7)*2
; + (c&$18)*8 (bank 0 $1027-$108C layout). Keeps C.
SlotCells:
        ld b, a
        and $07
        add a
        add $25
        ld l, a
        ld a, b
        and $18
        add a
        add a
        add a
        add l
        ld l, a
        ld h, $9C
        call Cell
        inc hl
        call Cell
        ld a, l
        add 31
        ld l, a
        ld a, h
        adc 0
        ld h, a
        call Cell
        inc hl
; HL = map cell: attribute = LUT[tile]. Keeps HL; clobbers A, DE.
Cell:
        xor a
        ldh [rVBK], a
        ld e, [hl]
        ld d, high(LUT)
        ld a, [de]
        ld d, a
        ld a, 1
        ldh [rVBK], a
        ld [hl], d
        xor a
        ldh [rVBK], a
        ret
; A = side-panel cell r (0-35: row r/2, column r&1). The panel is the
; window (LCDC bit 5, WX < 160) at its column 0, else BG columns
; SCX/8+18.. (start menu, dialogs).
HudCell:
        ld b, a
        ldh a, [rLCDC]
        ld d, a
        and $20
        jr z, .bg
        ldh a, [rWX]
        cp 160
        jr nc, .bg
        ld e, 0
        ld a, d
        and $40
        jr .map
.bg:
        ldh a, [rSCX]
        rrca
        rrca
        rrca
        and $1F
        add 18
        ld e, a
        ld a, d
        and $08
.map:
        ld h, $98
        jr z, .h
        ld h, $9C
.h:
        ld a, b
        and 1
        add e
        and $1F
        ld e, a
        ld a, b
        srl a
        ld c, a
        and $07
        swap a
        add a
        or e
        ld l, a
        ld a, c
        rrca
        rrca
        rrca
        and $03
        add h
        ld h, a
        jr Cell

; -- $04C1 copied the A/B item icons (bank 0 HudTramp; D = A item, E = B
; item). Right after the copy we are in VBlank or the LCD is off: recolour
; the icon cells now. In the start menu (no OAM DMA while idle) also the
; slot under the cursor, whose item was just swapped. Exits via HudExit.
W2Hud:
        push bc
        ld a, e
        ld [INV+$25], a
        ld a, d
        ld [INV+$26], a
        ldh a, [rLCDC]
        bit 7, a
        jr z, .ok
        ldh a, [rLY]
        cp 144
        jr c, .out
.ok:
        ld a, [LCD_MODE]
        or a
        jr z, .go
        cp 5
        jr z, .go
        cp 4
        jr nz, .out
        call HelperOn                   ; menu: no DMA from the VBlank ISR
        ldh a, [$FF8F]                  ; cursor slot (bank 0 $10AB)
        and $1F
        ld c, a
        ld l, a
        ld h, $D1
        call HELPER
        push af
        call HelperOff
        pop af
        ld b, a
        ld h, high(INV)
        ld a, c
        add low(INV)
        ld l, a
        ld [hl], b
        ld a, c
        call SlotLut
        ld a, c
        call SlotCells
.go:
        call HudItemsLut
        ld c, 2                         ; side-panel rows 1-5 (A and B icons)
.h:
        ld a, c
        push bc
        call HudCell
        pop bc
        inc c
        ld a, c
        cp 12
        jr nz, .h
.out:
        pop bc
        ld a, 1
        jp HudExit

W2CodeEnd:

; ======================================================== WRAM bank 2, $DF00-$DFFF
section wram2b, $21300, $DF00

; Bank-9 call from bank-8 code (SVBK = 2): HL = routine, back in bank 8.
; Clobbers A. A VBlank inside bank 9 maps it back through SigBank.
Far9:
        ld a, 9
        ld [MBC_BANK], a
        call .hl
        ld a, 8
        ld [MBC_BANK], a
        ret
.hl:
        jp hl

; A = OBJ palette of a sprite tile in a slot the loader has not filled
; ($C539 count), E = slot: the projectile palette for slot 10 ($D0-$D7: the
; wand's cast spark $D0/$D2, the Lightning Amulet's bolt $D4/$D6), else the
; champion (attack pose), or the ship while sailing.
UnloadedPal:
        ld a, e
        cp SPELL_SLOT
        ld a, FIRE_PAL
        ret z
        ldh a, [STAND_G]
        cp SHIP_G
        ld a, PLAYER_PAL
        ret nz
        ld a, [SHIP_PAL]
        ret

; Map attributes after metatile slots were reloaded with the LCD on (ship
; voyage into a new area, bank 8 Slot): the whole $9800 area map still
; carries the old slots' palettes. Rewrites SWEEP_CELLS cells per frame from
; the LUT while in VBlank (A = SWEEP_HI on entry). About one second per sweep.
Sweep:
        ld h, a
        ld a, [SWEEP_LO]
        ld l, a
        ld d, high(LUT)
        ld c, SWEEP_CELLS
.c:
        ldh a, [rLY]                    ; VBlank over: stop, resume next frame
        cp 144
        jr c, .save
        xor a
        ldh [rVBK], a
        ld e, [hl]
        ld a, [de]
        ld b, a
        ld a, 1
        ldh [rVBK], a
        ld [hl], b
        inc hl
        ld a, h
        cp $9C
        jr z, .done
        dec c
        jr nz, .c
.save:
        xor a
        ldh [rVBK], a
        ld a, l
        ld [SWEEP_LO], a
        ld a, h
        ld [SWEEP_HI], a
        ret
.done:
        ld h, 0                         ; SWEEP_HI = 0: idle
        jr .save

W2MetaW:
        push hl
        push bc
        push de
        call W2Meta
        pop de
        pop bc
        pop hl
        ret
; -- single metatile written by $066B. HL = map address + $21,
; stack: [ret][de][bc][hl][ret][af: A = tile + 4].
W2Meta:
        ld a, l
        sub $21
        ld e, a
        ld a, h
        sbc $98
        cp 8                            ; BG map $9800-$9FFF only
        ret nc
        add $98
        ld d, a                         ; DE = map address
        ld hl, sp+11
        ld a, [hl]
        sub 4
        ld c, a                         ; C = tile
        sub FLOOR_TILES                 ; floor item tile: a slot just filled by
        cp 4 * FLOOR_SLOTS              ; the live drop (0:$145E) is drawn in its
        call c, FloorItems              ; colour now, not the slot's stale one
.attr:                                  ; DE = map cell, C = top-left tile
        ld h, high(LUT)
        ld a, 1
        ldh [rVBK], a
        ld l, c
        ld a, [hl]
        ld [de], a
        inc de
        inc c
        inc c
        ld l, c
        ld a, [hl]
        ld [de], a
        ld a, e
        add $1F
        ld e, a
        jr nc, .row
        inc d
.row:
        dec c
        ld l, c
        ld a, [hl]
        ld [de], a
        inc de
        inc c
        inc c
        ld l, c
        ld a, [hl]
        ld [de], a
        xor a
        ldh [rVBK], a
        ret

; Metatile copied by bank1 $544E (SVBK = 2, from patch_cell): HL = shadow
; map cell (bottom row), VRAM = HL - $2900. Map metatiles are t, t+2 / t+1,
; t+3, so W2Meta's attribute writes apply. Keeps BC.
W2Cell:
        push bc
        res 5, l
        ld c, [hl]                      ; C = top-left tile
        ld e, l
        ld a, h
        sub $29
        ld d, a                         ; DE = VRAM cell
        call W2Meta.attr
        pop bc
        jr W2Prep.exit                  ; A = 1, back through HudExit (flags unused)

; Scene LCD-on (game sites, SVBK = 2): bank-8 SceneHook may replace the
; theme, LUT and OBJ palette 0 for the screen being switched on (SCENES
; table, keyed by the site's return address); the caller's ROM bank is
; found again from its signature byte at $4001 (BANK_SIG).
SceneTramp:
        ldh a, [HR_LCDMODE]
        or a
        ret nz                          ; title sites: no scenes
        ld hl, sp+14                    ; [ret][ret][hl][de][bc][ret][af][rst ret]
        ld a, [hl+]
        ld h, [hl]
        ld l, a
        ld a, [$4001]
        ld b, a
        ld a, 8
        ld [MBC_BANK], a
        call SceneHook                  ; A = caller's bank
        ld [MBC_BANK], a
        ret

; LCD-on, after BuildLut: SetTheme, then on the start menu ($64) the current
; champion's portrait colours in BG palette PORTRAIT_PAL (bank 8 HeroMenu8;
; BuildLut's ReadInv has refreshed INV+$33 = WRAM1 $D133).
; Side-panel refresh step (from the 4-cell loop, stack: [loop][bc]): draw
; cell A only while LY is still in VBlank, else end the batch here and
; resume from this cell next frame (VRAM writes in mode 3 are lost).
HudCellLy:
        ld e, a
        ldh a, [rLY]
        cp 144
        ld a, e
        jp nc, HudCell
        pop hl
        pop bc
        ld a, c
        ld [LIVE_R], a
        ret
; PrepTramp (idle waits, SVBK = 2): Prep8 in bank 8, then the original
; LCDC test for the caller's `ret z`; back to SVBK 1 through HudExit.
; The LY window test comes first, so a wait entered just before VBlank
; costs only a few cycles more than the original.
W2Prep:
        ldh a, [rLY]
        sub PREP_LY                     ; LY in [PREP_LY, 146): skip
        cp 146 - PREP_LY
        jr c, .skip
        push bc                         ; (TierFar keeps DE)
        push hl
        ld c, 2
        call TierFar
        pop hl
        pop bc
.skip:
        xor a
        ldh [HR_VBLANK], a
        ldh a, [rLCDC]
        or a
.exit:
        ld a, 1
        jp HudExit
W2bEnd:

; ======================================================== WRAM bank 2, $DB40-$DBFF
; Monster tiers and floor-item colours (reverse_engineering/notes/monsters.md).
; $DB40 is past the longest translated attribute program (TILE_PROG reads stop
; at $DB00; the output is at most 9 bytes longer).
section wram2c, $20F40, W2C_ORG

; BuildLut, map screens: side-panel A/B icons, then every floor item.
MapItemsLut:
        call HudItemsLut
        ld hl, ITEM_CACHE               ; forget the cache: all slots recoloured
        ld a, $FE
        ld b, FLOOR_SLOTS
.i:
        ld [hl+], a
        dec b
        jr nz, .i
; LUT[$40+4k..$43+4k] = BG palette of the item in floor slot k (ITEM_IDS,
; item_palettes) for each slot whose id changed since the last call; empty
; slots keep their entry. NZ if a slot was recoloured.
FloorItems:
        push bc                         ; W2Meta keeps its map cell and tile
        push de
        ld de, ITEM_IDS
        ld c, 0
.k:
        ld a, e
        add low(ITEM_CACHE) - low(ITEM_IDS)
        ld l, a
        ld h, high(ITEM_CACHE)
        ld a, [de]
        cp [hl]
        jr z, .n
        ld [hl], a
        cp $FF
        jr z, .n
        call ItemPal                    ; A = palette (clobbers HL)
        ld b, a
        ld a, e                         ; (e - low(ITEM_IDS)) * 4 + FLOOR_TILES
        add a
        add a
        add (FLOOR_TILES - 4 * low(ITEM_IDS)) & $FF
        ld l, a
        ld h, high(LUT)
        ld a, b
        ld [hl+], a
        ld [hl+], a
        ld [hl+], a
        ld [hl], a
        inc c
.n:
        inc e
        ld a, e
        cp low(ITEM_IDS) + FLOOR_SLOTS
        jr nz, .k
        pop de
        ld a, c
        pop bc
        or a
        ret

; Map screens, after every DMA (outside the VBlank-critical live refresh:
; no VRAM access): an item dropped with the LCD on (bank 0 $145E fills a
; free ITEM_IDS slot) gets its colour: the LUT changes and the attribute
; sweep rewrites the map from it.
LiveFloor:
        call FloorItems
        ret z
        ld hl, SWEEP_LO
        ld [hl], 0
        inc l
        ld [hl], $98                    ; SWEEP_HI
        ret

; W2Pal, per OAM entry whose sprite id has OBJPAL value A: a creature with
; tougher variants in this area (TIERED) owns a block of palettes, one per
; tier, and gets its first palette + the entry's tier. HL = attribute byte.
TierPal:
        bit 7, a
        jp z, OamPass.apply
        and 7
        ld c, a
        ld a, l
        rrca
        rrca
        and $3F
        add low(ENTRY_TIER)
        ld e, a
        ld d, high(ENTRY_TIER)
        ld a, [de]
        bit 7, a
        jr nz, .k
        push hl                         ; unknown: the entry's record just got
        push bc                         ; this OAM slot (spawned, back on screen,
        ld c, $80                       ; moved): rebuild from the records now
        call TierFar
        pop bc
        pop hl
        ld a, [de]
.k:
        and 3
        add c
        jp OamPass.apply

; A = item id: A = BG palette of its side-panel A/B icon. ItemPal, unless
; that palette's colour 0 differs from the panel's (palette 0) on this
; screen (water / grass items on the overworld): then the panel palette,
; so the icon never sits on a tinted square. Clobbers DE, HL.
IconPal:
        call ItemPal
        ld e, a
        add a
        add a
        add a
        or low(BASE_BG)
        ld l, a
        ld h, high(BASE_BG)
        ld a, [hl+]
        ld d, [hl]
        ld l, low(BASE_BG)
        cp [hl]
        jr nz, .r
        inc l
        ld a, d
        cp [hl]
.r:
        ld a, e
        ret z
        xor a
        ret

; C = TierScan8 mode: run it in bank 8 and map the caller's bank back.
TierFar:
        push de
        ld a, [$4001]
        ld b, a
        ld a, 8
        ld [MBC_BANK], a
        call TierScan8
        ld [MBC_BANK], a
        pop de
        ret

; After every DMA: W2AfterDmaBody, then (map screens) rebuild ENTRY_TIER
; (TierScan8, bank 8), which W2Pal uses right after the next DMA. Runs on
; every exit of the body: its live refresh is skipped whenever W2Pal ends
; after VBlank (busy screens), the tiers must not be. An entry whose slot
; is empty now is left unknown: if a monster shows up in it next frame,
; TierPal rebuilds the table first, so no frame shows the base colour.
W2AfterDmaT:
        ld a, [LCD_MODE]
        or a
        call z, LiveFloor
        ld c, 0
        jr TierFar

; LCD-on: no stale tiers on the new screen.
BuildLutT:
        call TierClear
        jp BuildLut
TierClear:
        ld hl, ENTRY_TIER
        xor a
        ldh [PARADE_ON], a              ; every screen but the parade (SceneHook sets it again)
        ld b, 40
.c:
        ld [hl+], a
        dec b
        jr nz, .c
        ret
W2cEnd:

; ======================================================== bank 2 hooks
; bank 2 $5FE6 (object record allocator, both callers run with bank 2
; mapped): ld bc,$d000 -> jp AllocHook.
section patch_alloc, $9FE6, $5FE6
        jp AllocHook

; Free bank-2 space ($7F33-$7FFF is $FF padding in the original; $7F34 on).
; On success (Z, BC = new record) the record's colour tier goes to
; REC_TIER: from the template when the spawner called (its stack holds the
; template pointer + 1), copied from the source record when the cloner did
; (monster splitting). Returns like the original: Z and A = $FF, or NZ.
; Preserves DE and HL.
section bank2_alloc, $BF34, $7F34
AllocHook:
        call .alloc
        ret nz
        ldh a, [HR_CGB]
        or a
        jr z, .ok
        push hl
        push de
        ld a, 2                         ; REC_TIER is in WRAM bank 2 (the stack
        ldh [rSVBK], a                  ; is not in $D000-$DFFF)
        ld hl, sp+4
        ld a, [hl+]
        ld e, a
        ld a, [hl+]
        ld d, a                         ; DE = caller's return, HL = caller's stack
        ld a, e
        cp low(SPAWN_RET)
        jr nz, .clone
        ld a, d
        cp high(SPAWN_RET)
        jr nz, .done
        ld hl, sp+10                    ; caller's [bc][bc][template + 1]
        ld a, [hl+]
        ld h, [hl]
        ld l, a
        ld de, $10000 - (TEMPLATE_BASE + 1)
        add hl, de                      ; HL = 9 * U
        ld d, $FF
.div:
        inc d
        ld a, l
        sub 9
        ld l, a
        ld a, h
        sbc 0
        ld h, a
        jr nc, .div                     ; D = U
        ld a, d
        srl a
        ld e, a
        ld a, 0
        rla
        ld d, a                         ; D = U & 1, E = U / 2
        ld a, e
        add low(TIER_TAB)
        ld l, a
        ld a, high(TIER_TAB)
        adc 0
        ld h, a
        ld a, [hl]
        bit 0, d
        jr z, .lo
        swap a
.lo:
        and $0F
        jr .store
.clone:
        ld a, d
        cp high(CLONE_RET)
        jr nz, .done
        ld a, e
        cp low(CLONE_RET)
        jr nz, .done
        ld a, [hl]                      ; source record (low byte)
        swap a
        and $0F
        add low(REC_TIER)
        ld l, a
        ld h, high(REC_TIER)
        ld a, [hl]
.store:
        ld d, a
        ld a, c
        swap a
        and $0F
        add low(REC_TIER)
        ld l, a
        ld h, high(REC_TIER)
        ld [hl], d
.done:
        ld a, 1
        ldh [rSVBK], a
        pop de
        pop hl
.ok:
        ld a, $FF
        cp a
        ret
.alloc:
        ld bc, $D000
        jp ALLOC_REST
Bank2End:

; ======================================================== bank 9: creature colours
; Natural creature colours (creatures.py is the Python model, monsters.md
; "Colours"). Entered through Far9 with SVBK = 2 and left with SVBK = 2
; (Far9 returns into WRAM bank 2); scratch in WRAM bank 3 (NAT_*: NEED, PH
; and SZ share page $D1, indexed by class), tables in this bank (builder).
section bank9, $24000, BANK9_ORG
        db $00, BANK9_SIG               ; $4001: tells bank 9 apart (SigBank)

; Prep8 (map screens, every idle wait): reallocate only when the sprite
; slots or the area changed since the last allocation (ship voyage into a
; new area with the LCD on); changed palettes are synced in VBlank.
; A full reallocation late in the frame could run Prep8 into VBlank, so
; past NAT_LY (and before VBlank) it waits a frame: the signature is spoilt
; ($EE is no slot count) so the next idle wait sees the change again.
NatPrep9:
        call NatSig
        ret z
        ldh a, [rLY]
        cp NAT_LY
        jr c, NatAssign9
        cp 144
        jr nc, NatAssign9
        ld a, 3
        ldh [rSVBK], a
        ld a, $EE
        ld [NAT_SIG], a
        ld a, 2
        ldh [rSVBK], a
        ret
; Map LCD-on (LCD off): always reallocate.
NatLcd9:
        call NatSig
; OBJ palettes NAT_FIRST..NAT_LAST for the loaded sprite slots ($C539 count,
; $C580 ids): one class per creature / folk / royal / item in slot order
; (plus folk for the ship on surface maps, MAP_THEME 0), then the named NPCs
; (folk first if they overflow); a creature or shared-graphic NPC with
; tougher templates in the area list ($C5C0) is widened to one palette per
; tier while palettes are left; classes past NAT_LAST share the palette of
; their nearest-coloured loaded class (NAT_FB). Writes BASE_OBJ (NAT_DIRTY
; bit per changed palette), OBJPAL of the loaded keys and SHIP_PAL.
NatAssign9:
        call NatSurf                    ; Z = surface map (the ship's own palette)
        push af
        ld a, 3
        ldh [rSVBK], a
        ld hl, NAT_NEED                 ; NEED, PH, SZ = 0
        xor a
        ld b, 192 / 4
.z:
        ld [hl+], a
        ld [hl+], a
        ld [hl+], a
        ld [hl+], a
        dec b
        jr nz, .z
; classes of the loaded slots, in slot order: creatures and the shared
; classes first, then the named NPCs (NAT_NPC); if they do not all fit,
; folk goes in before the NPCs, so the ones left over share folk (NAT_FB)
        ld de, NAT_ORD
        ld c, low(NAT_NPCS)
        call NatCount
        jr z, .nos
        ld b, a
        ld hl, SPRITE_IDS
.sl:
        ld a, [hl+]
        cp $FF                          ; continuation of a large sprite
        jr z, .sn
        push hl
        call NatKey                     ; A = class of id A
        ld l, a
        ld h, high(NAT_NPC)
        bit 0, [hl]
        jr z, .cre
        ld h, high(NAT_NPCS)            ; named NPC: later
        ld l, c
        ld [hl], a
        inc c
        jr .spo
.cre:
        call NatAdd
.spo:
        pop hl
.sn:
        dec b
        jr nz, .sl
.nos:
        pop af
        or a
        jr nz, .nf
        ld a, [NAT_SHIP]                ; surface map: the ship's palette
        call NatAdd
.nf:
        ld a, c
        or a
        jr z, .fits                     ; no NPC loaded
        push de                         ; first NPC position
        ld b, c
        ld hl, NAT_NPCS
.nl:
        ld a, [hl+]
        push hl
        call NatAdd
        pop hl
        dec b
        jr nz, .nl
        pop hl
        ld a, e                         ; (low(NAT_ORD) = 0: E = count)
        cp NAT_LAST - NAT_FIRST + 2
        jr c, .fits
        ld a, [NAT_FOLK]
        ld c, a
        push hl
        ld l, a
        ld h, high(NAT_NEED)
        ld a, [hl]
        or a
        pop hl
        jr nz, .fits                    ; folk already loaded
        push hl
        ld l, c
        ld h, high(NAT_NEED)
        ld [hl], 1
        pop hl
        push de
.ins:                                   ; NAT_ORD[L..E-1] -> [L+1..E]
        dec e
        ld a, [de]
        inc e
        ld [de], a
        dec e
        ld a, e
        cp l
        jr nz, .ins
        ld [hl], c
        pop de
        inc e
.fits:
        ld a, e
        ld [NAT_N], a
; tiers wanted: the highest tier of each loaded creature in the area list
        ld a, [AREA_ALT]
        ld c, a
        ld hl, AREA_LIST
.ls:
        inc l
        ld a, [hl+]                     ; type; HL = next pair
        or a
        jr z, .le
        and $7F
        cp FLOOR_TYPES
        jr nc, .lnext
        ld b, a
        ld a, l
        sub 2                           ; this pair's address (low byte)
        cp c
        ld a, b
        jr c, .grp
        add NORMAL_TYPES                ; alt group
.grp:
        push hl
        ld l, a
        ld h, high(NAT_TPL)
        ld a, [hl]
        or a
        jr z, .lp                       ; tier 0 / not a tiered creature
        ld b, a
        and $3F
        ld l, a
        ld h, high(NAT_NEED)
        ld a, [hl]
        or a
        jr z, .lp                       ; not loaded
        ld a, b
        rlca
        rlca
        and 3
        ld b, a                         ; B = tier
        inc a
        cp [hl]
        jr c, .lm
        ld [hl], a
.lm:
        ld a, 1
        inc b
.lb:
        dec b
        jr z, .lt
        add a
        jr .lb
.lt:
        set 6, l
        set 7, l                        ; L = TM
        or [hl]
        ld [hl], a
.lp:
        pop hl
.lnext:
        ld a, l
        or a
        jr nz, .ls                      ; up to $C600
.le:
        ld a, [NAT_N]
        or a
        jp z, .objpal
; a shared-graphic NPC whose area lists one named variant only: TM = that
; tier (its colours, one palette, NEED = 1); every other class TM = 0
        ld b, a
        ld de, NAT_ORD
.so:
        ld a, [de]
        inc e
        ld l, a
        ld h, high(NAT_NPC)
        ld a, [hl]
        ld h, high(NAT_TM)
        set 6, l
        set 7, l
        or a
        jr z, .s0
        ld a, [hl]
        ld c, 1
        cp 2
        jr z, .s1
        inc c
        cp 4
        jr z, .s1
        inc c
        cp 8
        jr z, .s1
.s0:
        ld [hl], 0
        jr .s2
.s1:
        ld [hl], c
        res 6, l
        res 7, l
        ld [hl], 1
.s2:
        dec b
        jr nz, .so
        ld a, [NAT_N]
; sizes: 1 each, a creature widened to its tiers while palettes are left
        ld b, a
        ld a, NAT_LAST - NAT_FIRST + 1
        sub b
        jr nc, .sp
        xor a
.sp:
        ld c, a                         ; C = spare palettes
        ld de, NAT_ORD
        ld h, high(NAT_NEED)            ; (NEED / PH / SZ page)
.sz:
        ld a, [de]
        inc e
        ld l, a
        ld a, [hl]                      ; tiers wanted
        set 7, l                        ; L = SZ (low(NAT_SZ) = $80)
        ld [hl], 1
        dec a                           ; extra palettes
        jr z, .szn
        cp c
        jr z, .fit
        jr nc, .szn
.fit:
        inc a
        ld [hl], a
        dec a
        cpl
        inc a
        add c
        ld c, a                         ; spare -= extra
.szn:
        dec b
        jr nz, .sz
; place from NAT_FIRST in order: PH = first palette | TIERED (block > 1);
; a block past NAT_LAST gets SZ = 0 (shares, below)
        ld a, [NAT_N]
        ld b, a
        ld de, NAT_ORD
        ld c, NAT_FIRST                 ; next free palette
.pl:
        ld a, [de]
        inc e
        or low(NAT_SZ)
        ld l, a
        ld a, [hl]                      ; size
        dec a
        add c
        cp NAT_LAST + 1
        jr nc, .ov
        ld a, [hl]
        cp 2
        ld a, c
        jr c, .one
        or TIERED
.one:
        res 7, l
        set 6, l                        ; L = PH ($40 + class)
        ld [hl], a
        res 6, l
        set 7, l
        ld a, [hl]
        add c
        ld c, a
        jr .pn
.ov:
        ld [hl], 0
.pn:
        dec b
        jr nz, .pl
; shared classes: the palette of the first loaded class in NAT_FB
        ld a, [NAT_N]
        ld b, a
        ld de, NAT_ORD
.sh:
        ld a, [de]
        inc e
        or low(NAT_PH)
        ld l, a
        ld a, [hl]
        or a
        jr nz, .shn
        push de
        ld a, l
        and $3F
        ld e, a
        add a
        add e
        ld e, a                         ; 3 x class
        ld d, high(NAT_FB)
        ld c, 3
        push hl
.fb:
        ld a, [de]
        inc e
        or low(NAT_PH)
        ld l, a
        ld a, [hl]
        and 7
        jr nz, .fbg
        dec c
        jr nz, .fb
        ld a, NAT_FIRST
.fbg:
        pop hl
        ld [hl], a
        pop de
.shn:
        dec b
        jr nz, .sh
; colours: each block into BASE_OBJ (WRAM2), dirty bit per changed palette
        ld a, [NAT_N]
        ld b, a
        ld de, NAT_ORD
.cl:
        ld a, [de]
        inc e
        push de
        push bc
        ld c, a                         ; class
        or low(NAT_SZ)
        ld l, a
        ld h, high(NAT_SZ)
        ld a, [hl]
        or a
        jr z, .cn                       ; shares another class's palette
        ld b, a                         ; B = palettes
        res 7, l
        set 6, l
        ld a, [hl]
        and 7
        push af                         ; first palette
        ld a, c
        or low(NAT_TM)
        ld l, a
        ld h, high(NAT_TM)
        ld a, [hl]                      ; solo NPC variant
        add c
        ld l, a
        ld h, 0
        add hl, hl
        add hl, hl
        add hl, hl
        ld de, NAT_COL
        add hl, de                      ; HL = its colours (tiers follow)
        pop af
        ld c, a
.blk:
        push bc
        ld a, c
        add a
        add a
        add a
        add low(BASE_OBJ)
        ld e, a
        ld d, high(BASE_OBJ)
        ld a, 2
        ldh [rSVBK], a
        call NatCopy8                   ; Z = unchanged
        ld a, 3
        ldh [rSVBK], a
        pop bc
        call nz, NatDirty
        inc c
        dec b
        jr nz, .blk
.cn:
        pop bc
        pop de
        dec b
        jr nz, .cl
; OBJPAL of every loaded key, SHIP_PAL
.objpal:
        call NatCount
        jr z, .ship
        ld b, a
        ld hl, SPRITE_IDS
.ol:
        ld a, [hl+]
        cp $FF
        jr z, .on
        push hl
        and $7E
        ld e, a
        call NatKey
        or low(NAT_PH)
        ld l, a
        ld h, high(NAT_PH)
        ld c, [hl]
        ld d, high(OBJPAL)
        ld a, 2
        ldh [rSVBK], a
        ld a, c
        ld [de], a                      ; (id | 1: same graphic, OamPass
        inc e                           ; reads OBJPAL[id & $7F])
        ld [de], a
        ld a, 3
        ldh [rSVBK], a
        pop hl
.on:
        dec b
        jr nz, .ol
.ship:
        ld a, [NAT_SHIP]
        or low(NAT_PH)
        ld l, a
        ld h, high(NAT_PH)
        ld a, [hl]
        and 7
        ld c, a
        ld a, 2
        ldh [rSVBK], a
        ld a, c
        or a
        ret z
        ld [SHIP_PAL], a
        ret

; A = 0 on a surface map (SVBK = 2): MAP_THEME is the surface slot, or the
; dungeon-cache slot holding a ROM theme marked surface (NAT_SURF: the
; overworld has its own theme, so MAP_THEME 0 alone missed it and the ship
; kept a stale palette, blue after a voyage). Else A != 0.
NatSurf:
        ld a, [MAP_THEME]
        or a
        ret z
        cp SLOT_MAP
        ret nz
        ld a, [MAP_CACHED]
        and ROM_THEMES - 1
        add low(NAT_SURF)
        ld l, a
        ld h, high(NAT_SURF)
        ld a, [hl]
        xor 1
        ret

; Sprite-slot signature (count, area, flag, 16 ids) against the last one
; (WRAM3 NAT_SIG), updated. NZ = changed. Returns with SVBK = 2.
NatSig:
        ld a, 1
        ldh [rSVBK], a
        ld a, [AREA_ID]
        ld d, a
        ld a, [AREA_FLAG]
        ld e, a
        ld a, 3
        ldh [rSVBK], a
        ld c, 0
        ld hl, NAT_SIG
        call NatCount
        call .put
        ld a, d
        call .put
        ld a, e
        call .put
        ld de, SPRITE_IDS
        ld b, 16
.s:
        ld a, [de]
        inc e
        call .put
        dec b
        jr nz, .s
        ld a, 2
        ldh [rSVBK], a
        ld a, c
        or a
        ret
.put:
        cp [hl]
        jr z, .same
        ld [hl], a
        ld c, 1
.same:
        inc l
        ret

; A = loaded slot count (at most 16), Z = none.
NatCount:
        ld a, [SPRITE_COUNT]
        cp 17
        jr c, .n
        ld a, 16
.n:
        or a
        ret
; A = sprite id: A = its base class. Clobbers HL.
NatKey:
        and $7E
        rrca
        ld l, a
        ld h, high(NAT_KEY_CLASS)
        ld a, [hl]
        ret
; A = class: appended to NAT_ORD (DE) unless already there. Clobbers HL.
NatAdd:
        ld l, a
        ld h, high(NAT_NEED)
        ld a, [hl]
        or a
        ret nz
        ld [hl], 1
        ld a, l
        ld [de], a
        inc e
        or low(NAT_TM)
        ld l, a
        ld [hl], 0                      ; no tiers seen yet
        ret
; 8 bytes HL -> DE (WRAM2 BASE_OBJ, SVBK = 2); NZ if any changed. HL += 8.
; Clobbers BC.
NatCopy8:
        ld bc, $0800
.c:
        ld a, [de]
        cp [hl]
        jr z, .s
        ld a, [hl]
        ld [de], a
        ld c, 1
.s:
        inc hl
        inc e
        dec b
        jr nz, .c
        ld a, c
        or a
        ret
; NAT_DIRTY |= 1 << C (C = 1-7). Preserves BC, DE, HL.
NatDirty:
        push bc
        ld b, c
        ld a, 1
.sh:
        add a
        dec b
        jr nz, .sh
        ld b, a
        ldh a, [NAT_DIRTY]
        or b
        ldh [NAT_DIRTY], a
        pop bc
        ret

; Attract-loop parade (SVBK = 2). The builder gives each page of four
; graphics its own OBJ palettes, none of them used by the page before it
; (creatures.parade_plan; the parade shows no player or OBP1 sprite, so 0 and
; 7 are free too): page k+1's colours go into CRAM while page k is still up
; and are in place when its sprites appear. NAT_PLIST + 16 x page = the
; palettes the page loads ($FF-terminated), NAT_PARADE + 64 x page + 8 x p =
; their colours. PARADE_CUR = the last page fully loaded.
;
; ParadePage9 (the parade's LCD-on, LCD off, ParadeOn8): page PARADE_LIST
; (palettes 1-6 only) into BASE_OBJ; SyncOBJ writes CRAM.
ParadePage9:
        ldh a, [PARADE_LIST]
        ldh [PARADE_CUR], a
        ldh [PARADE_TGT], a
        ld c, a
        xor a
        ldh [PARADE_STEP], a
        call NatPage
        ret nc
        swap a
        ld e, a
        ld d, high(NAT_PLIST)
.l:
        ld a, [de]
        cp $FF
        ret z
        push de
        call NatParadeSrc
        call NatBase
        pop de
        inc e
        jr .l
; VBlank (SyncDirty8, LY 144-147): one palette of the page after PARADE_LIST
; per frame, straight into CRAM (palettes 1-6 also into BASE_OBJ, so a resync
; keeps them; 0 and 7 only in CRAM, the next LCD-on restores them).
ParadeStep9:
        ldh a, [PARADE_LIST]
        ld c, a
        ldh a, [PARADE_CUR]
        cp c
        jr nz, .other
        ld a, c                         ; this page loaded: the next one
        add 5
        cp low(PARADE_LISTS) + PARADE_LEN
        ret nc                          ; (the last page)
        ld c, a
        jr .t
.other:
        ld b, a
        ld a, c
        add 5
        cp b
        ret z                           ; the next page is loaded already
.t:
        ldh a, [PARADE_TGT]             ; C = the page to load
        cp c
        jr z, .same
        ld a, c
        ldh [PARADE_TGT], a
        xor a
        ldh [PARADE_STEP], a
.same:
        ldh a, [rLY]
        sub 144
        cp 4
        ret nc
        call NatPage
        ret nc
        swap a
        ld e, a
        ldh a, [PARADE_STEP]
        add e
        ld e, a
        ld d, high(NAT_PLIST)
        ld a, [de]
        cp $FF
        jr z, .done
        ld a, e                         ; STEP + 1
        and $0F
        inc a
        ldh [PARADE_STEP], a
        ld a, [de]
        push af
        call NatParadeSrc               ; HL = colours, A = palette
        add a
        add a
        add a
        or $80
        ldh [rOCPS], a
        ld a, [LAST_OBP0]
        ld d, a
        ld bc, $0100 | rOCPD
        push hl
        call SyncGroup
        pop hl
        pop af
        jp NatBase
.done:
        ld a, c
        ldh [PARADE_CUR], a
        ret
; C = parade list byte: A = B = page, carry set (clear: not a list).
NatPage:
        ld a, c
        sub low(PARADE_LISTS)
        cp PARADE_LEN
        ret nc
        ld b, $FF
.d:
        inc b
        sub 5
        jr nc, .d
        ld a, b
        scf
        ret
; A = palette, B = page: HL = NAT_PARADE + 64 x page + 8 x palette. Keeps A, BC.
NatParadeSrc:
        push af
        ld l, b
        ld h, 0
        add hl, hl
        add hl, hl
        add hl, hl
        add hl, hl
        add hl, hl
        add hl, hl
        add a
        add a
        add a
        add l
        ld l, a
        ld a, h
        adc high(NAT_PARADE)
        ld h, a
        pop af
        ret
; A = palette, HL = its colours: BASE_OBJ = them if palette 1-6 (dirty bit
; if changed). Keeps BC.
NatBase:
        cp NAT_FIRST
        ret c
        cp NAT_LAST + 1
        ret nc
        push bc
        ld c, a
        add a
        add a
        add a
        add low(BASE_OBJ)
        ld e, a
        ld d, high(BASE_OBJ)
        push bc
        call NatCopy8
        pop bc
        call nz, NatDirty
        pop bc
        ret
Bank9End:

; ======================================================== DMG sprite priority
; The DMG draws overlapping sprites by X (the smaller X on top; equal X: the
; lower OAM entry), the CGB by OAM entry only, and the CGB's DMG-order mode
; (OPRI) is set by the boot ROM alone. The game keeps the champion in entries
; 0-1, so on CGB he covered every monster and boulder that the DMG draws over
; him. XPrio9 (Prep8, after the palette pass, SVBK = 2) re-orders a copy of
; the coloured shadow OAM by X in WRAM bank 4 when two overlapping entries are
; out of DMG order; XApply9 DMAs that copy over OAM right after the game's
; own DMA (VBlank). On map screens the DMG hit flash (OBP1 = $00: the whole
; sprite in shade 0, the floor colour) hides the entry in the copy, as the
; flash shows the floor on the DMG; DX used to draw it in the fire palette.
; The copy is skipped (CGB order) when an 8-line band holds more than 10
; entries: the DMG picks a line's 10 sprites in OAM order, a re-ordered OAM
; could pick others.
section bank9_xprio, $25000, $5000
XPrio9:

        push bc
        ld a, [LCD_MODE]
        ld b, a
        ld a, X_BANK
        ldh [rSVBK], a
        ld a, b
        ld [X_MODE], a
        xor a
        ld [X_PEND], a
        ld [X_FLAGS], a
        ld hl, X_L
        ld de, $C000
        ld c, 0
.g:
        ld a, [de]                      ; Y: 1-159 = on a line
        or a
        jr z, .gn
        cp 160
        jr nc, .gn
        ld [hl], e
        inc l
        inc c
        ld a, [X_MODE]
        or a
        jr nz, .gn
        inc e
        inc e
        inc e
        ld a, [de]
        dec e
        dec e
        dec e
        bit 4, a                        ; map: OBP1 = the hit flash
        jr z, .gn
        ld a, [X_FLAGS]
        or 2
        ld [X_FLAGS], a
.gn:
        ld a, e
        add 4
        ld e, a
        cp 160
        jr nz, .g
        ld a, [X_FLAGS]                 ; X_FLASH: FLASH_HOLD while the map
        and 2                           ; hit flash is on, then counts down
        ld a, FLASH_HOLD
        jr nz, .fl
        ld a, [X_FLASH]
        or a
        jr z, .fl
        dec a
.fl:
        ld [X_FLASH], a
        ld a, c
        ld [X_N], a
        cp 11
        jr c, .sort
; more than 10 entries: count them per 8-line band (conservative per line)
        ld hl, X_BANDS
        ld b, 22
        xor a
.z:
        ld [hl+], a
        dec b
        jr nz, .z
        ld hl, X_L
        ld d, $C0
.bl:
        ld e, [hl]
        inc l
        ld a, [de]                      ; Y = top line + 16
        ld b, a
        add 15
        srl a
        srl a
        srl a
        ld e, a                         ; last band
        ld a, b
        srl a
        srl a
        srl a                           ; first band
.bb:
        push hl
        add low(X_BANDS)
        ld l, a
        ld h, high(X_BANDS)
        inc [hl]
        ld b, [hl]
        sub low(X_BANDS)
        pop hl
        push af
        ld a, b
        cp 11
        jr nc, .full
        pop af
        cp e
        inc a
        jr c, .bb
        dec c
        jr nz, .bl
        jr .sort
.full:
        pop af
        jr .decide
; stable insertion sort of X_L by X; X_FLAGS bit 0 when an entry passes one it
; overlaps (8x16 objects)
.sort:
        ld a, [X_N]
        cp 2
        jr c, .decide
        dec a
        ld c, a
        ld hl, X_L + 1
        ld d, $C0
.i:
        push bc
        push hl
        ld b, [hl]                      ; key entry
        ld e, b
        ld a, [de]
        ld [X_KY], a
        inc e
        ld a, [de]
        ld c, a                         ; key X
.j:
        ld a, l
        cp low(X_L)
        jr z, .put
        dec l
        ld e, [hl]
        inc e
        ld a, [de]                      ; X of entry j
        cp c
        jr z, .stop
        jr c, .stop
        sub c
        cp 8
        jr nc, .mv
        dec e
        ld a, [de]
        push hl
        ld hl, X_KY
        sub [hl]
        jr nc, .p
        cpl
        inc a
.p:
        pop hl
        cp 16
        jr nc, .mv
        ld a, [X_FLAGS]
        or 1
        ld [X_FLAGS], a
.mv:
        ld a, [hl]
        inc l
        ld [hl], a
        dec l
        jr .j
.stop:
        inc l
.put:
        ld [hl], b
        pop hl
        pop bc
        inc l
        dec c
        jr nz, .i
.decide:
        ld a, [X_FLAGS]
        or a
        jr z, .done
        ld a, [X_N]
        ld c, a
        ld de, X_L
        ld hl, X_OAM
        or a
        jr z, .rest
.cv:
        ld a, [de]
        inc e
        push de
        ld e, a
        ld d, $C0
        call XCopy4
        pop de
        dec c
        jr nz, .cv
.rest:
        ld de, $C000
.r:
        ld a, [de]
        or a
        jr z, .rc
        cp 160
        jr c, .rs
.rc:
        call XCopy4
        jr .rn
.rs:
        inc e
        inc e
        inc e
        inc e
.rn:
        ld a, e
        cp 160
        jr nz, .r
        ld a, 1
        ld [X_PEND], a
        ldh a, [NAT_DIRTY]
        or X_TRIGGER
        ldh [NAT_DIRTY], a
.done:
        ld a, 2
        ldh [rSVBK], a
        pop bc
        ret
; [DE] (4 bytes) -> [HL+]; map: an OBP1 entry gets Y = 0.
XCopy4:
        ld a, [de]
        ld [hl+], a
        inc e
        ld a, [de]
        ld [hl+], a
        inc e
        ld a, [de]
        ld [hl+], a
        inc e
        ld a, [de]
        ld [hl+], a
        inc e
        bit 4, a
        ret z
        ld a, [X_MODE]
        or a
        ret nz
        ld a, l
        sub 4
        ld l, a
        ld [hl], 0
        add 4
        ld l, a
        ret
; SyncDirtyX (W2Pal right after the DMA, SVBK = 2): the copy replaces OAM
; when Prep8 built it for this DMA and LY is still in VBlank. Keeps BC, DE.
XApply9:
        bit 4, c
        jr nz, FbHide9
        ld a, [PREP_DONE]
        or a
        ret z
        ldh a, [rLY]
        sub 144
        cp 8
        ret nc
        ld a, X_BANK
        ldh [rSVBK], a
        ld a, [X_PEND]
        or a
        jr z, .x
        xor a
        ld [X_PEND], a
        di
        ld a, high(X_OAM)
        call HRAM_DMA_CORE
        ei
.x:
        ld a, 2
        ldh [rSVBK], a
        ret
; Fallback (W2Pal, C = FB_SYNC_MODE: Prep8 was skipped because the game's
; idle wait came at LY PREP_LY-145, so no XPrio9 copy exists for this DMA and
; W2Pal colours OAM itself): on map screens an OBP1 entry is the DMG hit flash
; (OBP1 = $00 there, the floor colour), which OamPass would draw in OBP1_PAL =
; the fire palette (a one-frame orange flash). Hide it (Y = 0) in OAM, as
; XCopy4 does in the copy; OamPass then skips it. SVBK = 2, in VBlank right
; after the game's DMA. Scans only while X_FLASH says a flash is on (it lasts
; many frames), so fallback frames without one keep their VBlank time for
; OamPass. Keeps BC, DE.
FbHide9:
        ld a, [LCD_MODE]
        or a
        ret nz
        ld a, X_BANK                    ; only while a flash is recent (XPrio9 of
        ldh [rSVBK], a                  ; the prepped frames before): the scan
        ld a, [X_FLASH]                 ; costs ~4 lines of this VBlank
        ld l, a
        ld a, 2
        ldh [rSVBK], a
        ld a, l
        or a
        ret z
        xor a
        push bc
        push de
        ld hl, $FE03
        ld de, 4
        ld b, 40
.l:
        bit 4, [hl]
        jr z, .n
        dec l
        dec l
        dec l
        ld [hl], a
        inc l
        inc l
        inc l
.n:
        add hl, de
        dec b
        jr nz, .l
        pop de
        pop bc
        ret
; Ending throne room (7:$4AE3): DE = LCD-on return address (SVBK = 2).
; Build OBJ palette 1 = champion palette 0 with steel-grey shade 2 (#8890A0).
ThroneOam9:                             ; #11 ending_throne: sword ($2E) + Mariah's staff ($2A/$2E) -> OBJ pal 1
        ld a, [THRONE_ON]
        or a
        ret z
        ld b, a
        ld hl, $FE02
        ld c, 40
.th:
        ld a, [hl+]
        cp $2E
        jr z, .ths
        bit 1, b                        ; THRONE_ON == 2 (Mariah): upper staff tile $2A too
        jr z, .thn
        cp $2A
        jr nz, .thn
.ths:
        ld a, [hl]
        and $F8
        or 1
        ld [hl], a
.thn:
        inc l
        inc l
        inc l
        dec c
        jr nz, .th
        ret
ThroneObj9:
        xor a
        ld [THRONE_ON], a
        ld a, d
        cp high(THRONE_RET)
        ret nz
        ld a, e
        cp low(THRONE_RET)
        ret nz
        ld hl, BASE_OBJ
        ld de, BASE_OBJ + 8
        ld b, 8
.thc:
        ld a, [hl+]
        ld [de], a
        inc e
        dec b
        jr nz, .thc
        ld hl, BASE_OBJ + 8 + 4
        ld a, [HERO_CACHED]
        or a
        jr z, .thm
        ld a, 1                         ; Iolo/Dupre/Shamino: steel-grey sword (#8890A0) on $2E
        ld [THRONE_ON], a
        ld a, $51
        ld [hl+], a
        ld a, $52
        ld [hl], a
        jr .thd
.thm:
        ld a, 2                         ; Mariah: warm wood-brown mage staff (#986838) on $2A + $2E
        ld [THRONE_ON], a
        ld a, $B3
        ld [hl+], a
        ld a, $1D
        ld [hl], a
.thd:
        ld a, [LAST_OBP0]
        cpl
        ld [LAST_OBP0], a
        ret
; Bank 9 helper for BkGfx0 (D == high(BK_GFX_SRC), bank 1 was mapped).
; If DE == BK_GFX_SRC ($5F12 = Black Knight), point DE at BK_DX in bank 9;
; otherwise restore bank 1 through 0:$2990 (bank 0 stays mapped after the
; bank switch, so the ret runs in bank 0; a ret inside bank 9 would execute bank 1 code).
; #15 dungeon title cards (7:$4619): map full heart ($F4) to BG palette 6
; (unused on title cards) with the card's own dark background (E = CARD_UI)
; and red heart colours so side-panel hearts stay red on every dungeon card.
CardHearts9:
        ld a, 6
        ld [LUT + $F4], a
        ld l, e
        ld h, high(BASE_BG)
        ld de, BASE_BG + 6 * 8
        ld a, [hl+]                     ; colour 0 = this dungeon title card's dark background
        ld [de], a
        inc e
        ld a, [hl]
        ld [de], a
        inc e
        ld hl, .cols
        ld b, 6
.hc:
        ld a, [hl+]
        ld [de], a
        inc e
        dec b
        jr nz, .hc
        ret
.cols:  db $11, $3E, $BD, $10, $4F, $08 ; #888078 grey, #E82820 red heart, #781414 ruby outline
BkGfx9:
        ldh a, [HR_CGB]
        or a
        jr z, .orig
        ld a, e
        cp low(BK_GFX_SRC)
        jr nz, .orig
        ld de, BK_DX
        ret
.orig:
        jp $2990                        ; bank 0: ld a,1; ld [$2100],a; ret (a ret here would run in bank 1)
XPrioEnd:

; ======================================================== champion faces
; The walk tiles leave the face (and Dupre's visor) in shade 0, which is
; transparent: on the DMG's white floor it reads as a white face, on a DX
; floor it is a hole showing whatever is under the champion. CGB: the six
; 64-byte copies of bank 0 $3D60 come from HERO_DX in bank 9 instead, the
; same tiles with the enclosed face holes in shade 1 (the champion's light
; colour); dx_patch.hero_faces builds them. The other caller, bank 3 $71AE
; (LCD off), copies $180 bytes at once: done here from bank 9 as well. The code sits at the same
; address in banks 3 and 9: the write to $2100 switches banks under it.
section patch_hero_gfx, $EFC7, $6FC7     ; bank 3 $6FC7: ld hl,$4300
        jp HeroGfx3
section patch_atk_gfx, $1989, $1989     ; bank 0 $1989: call COPY64 (attack-pose frame)
        call AtkGfx3
section bank3_hero, $FF60, $7F60
HeroGfx3:
        ldh a, [HR_CGB]
        or a
        jr z, .dmg
        ld a, 9
        ld [MBC_BANK], a                ; from here on: bank 9's copy
        ld a, [HERO_ID]
        ld hl, HERO_DX
        ld de, $0180
.m:
        or a
        jr z, .c
        add hl, de
        dec a
        jr .m
.c:
        pop de                          ; the caller's copy is done here
        ld a, d
        cp high(HERO_LOAD_RET)
        jr nz, .n1
        ld a, e
        cp low(HERO_LOAD_RET)
        jr z, .vbl
.n1:
        ld a, d
        cp high(HERO_DIRECT_RET)
        jr nz, .orig
        ld a, e
        cp low(HERO_DIRECT_RET)
        jr z, .direct
.orig:                                  ; unknown caller: the original tiles
        push de
        ld a, 3
        ld [MBC_BANK], a                ; bank 3 again (same code)
.dmg:
        ld hl, HERO_GFX_SRC
        jp HERO_GFX_CONT
.vbl:                                   ; 0:$3D5B: six 64-byte copies in VBlank
        ld d, h
        ld e, l
        ld hl, HERO_GFX_VRAM
        ld b, 6
.l:
        call COPY64
        dec b
        jr nz, .l
        jp HERO_GFX_DONE                ; sets bank 1
.direct:                                ; 3:$71AE (LCD off): one $180-byte copy
        ld de, HERO_GFX_VRAM
        ld bc, $0180
        call COPY_BC
        ld a, 3
        ld [MBC_BANK], a                ; bank 3 again (same code)
        jp HERO_DIRECT_DONE

; Attack poses (tile $E0 group): bank 0 $1926 picks the champion's 64-byte frame
; in bank 3 ($4000 + $C0 x champion + $40 x facing), maps bank 3 and calls
; COPY64 at 0:$1989 (to $8E00, 2P $8BC0). CGB: the same frame from HERO_ATK_DX
; in bank 9, face holes in shade 1 (dx_patch.hero_faces). DMG: COPY64 as before.
AtkGfx3:
        ldh a, [HR_CGB]
        or a
        jp z, COPY64
        ld a, 9
        ld [MBC_BANK], a                ; from here on: bank 9's copy
        ld a, d
        add high(HERO_ATK_DX - HERO_ATK_SRC)
        ld d, a
        call COPY64
        ld a, 3
        ld [MBC_BANK], a                ; bank 3 again (same code), as the caller left it
        ret
HeroGfx3End:
