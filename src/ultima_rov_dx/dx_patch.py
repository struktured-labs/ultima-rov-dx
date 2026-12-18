"""Build the CGB colorization patch for Ultima: Runes of Virtue.

Pure function of (original ROM bytes, palette YAML data, category YAML
data). Assembles ``asm/dx.asm`` with the in-repo SM83 assembler, verifies
every overwritten byte against the preimages in ``game_layout``, places
the generated tables and fixes the header.
"""

from __future__ import annotations

from dataclasses import dataclass
from importlib import resources
from typing import Any

from . import branding as BR
from . import game_layout as GL
from . import creatures as CR
from . import monsters as MON
from . import palettes as P
from . import rom_utils
from .sm83asm import assemble

DX_SIZE = 0x40000
RST28, RST30 = 0xEF, 0xF7
MAX_THEMES = 4    # dx.asm MAX_THEMES: WRAM theme slots (BG_THEMES)
ROM_THEMES = 32   # dx.asm ROM_THEMES: themes stored in bank 8
MAX_SCENE_LUTS = 4   # dx.asm SCENE_LUTS: 4 x 256 bytes before LUT_TITLE_ROM
MP_SETS = 16      # dx.asm MP_SETS: distinct metatile palette maps (METAPAL), shared via MP_IDX
SLOT_SURFACE, SLOT_MAP, SLOT_ENTRANCE, SLOT_UI = 0, 1, 2, 3   # WRAM slots (dx.asm SLOT_MAP = 1)

# Windows that assembled sections may occupy (file offsets, inclusive-exclusive).
FREE_WINDOWS = [(0x0003, 0x0040), (0x0043, 0x0048), (0x004B, 0x0050), (0x0051, 0x0058), (0x005B, 0x0060), (0x0061, 0x0100), GL.BANK2_FREE,
                (0x7ED5, 0x7EDD), (0x1D4EB, 0x1D506), GL.BANK7_FREE, GL.BANK3_FREE,
                (0x20000, 0x40000)]


class PatchError(Exception):
    pass


@dataclass
class Tables:
    objpal: bytes      # 128
    base_bg: bytes     # 64
    base_obj: bytes    # 64
    lut_title: bytes   # 256
    lut_game: bytes    # 256
    lut_logo: bytes    # 256
    metapal: bytes     # 128 per metatile palette set (MP_SETS)
    area_theme: bytes  # 512: ROM theme per area id ($D12F), $D13E = 0 then $D13E = 1
    bg_themes: bytes   # MAX_THEMES x 64: BG base colours per WRAM slot
    picture_lut: bytes = bytes(256)   # entrance cutscene tile -> palette
    entrance_theme: int = 0           # theme index of title cards + cutscene
    flat_bg: bytes = bytes(8)         # colours for blank/flat DMG palettes
    picture_fix: bytes = b"\0\0"      # entrance cutscene attribute fixups: (lo, hi, attr)*, 0, 0
    lut_menu: bytes = bytes(256)      # start menu tile -> palette (items overlaid at run time)
    item_pal: bytes = bytes(64)       # BG palette per item id (inventory + side-panel icons)
    ui_theme: int = 0                 # theme of text screens, dialogs and the start menu
    menu_obj: bytes = bytes(8)        # start-menu cursor colours (OBJ palette 7 in menu mode)
    fire_obj: bytes = bytes(8)        # wand fireball colours (OBJ palette 7 on map screens)
    ship_pal: int = 0                 # OBJ palette of the sailing ship (sprite in an unloaded slot)
    text_ranges: bytes = b"\0\0"   # text screens, then champion select: count, (first, last, pal)*
    theme_bg_rom: bytes = bytes(64 * ROM_THEMES)   # BG base colours per ROM theme (bank 8)
    rt_slot: bytes = bytes(ROM_THEMES)             # WRAM slot per ROM theme
    theme_names: tuple = ()                        # ROM theme names, index = theme
    first_map: int = 0                             # ROM theme initially in WRAM slot SLOT_MAP
    mp_idx: bytes = bytes(ROM_THEMES)              # METAPAL set per ROM theme
    hero_obj: bytes = bytes(32)                    # OBJ palette 0 per champion (HERO_ID order)
    hero_bg: bytes = bytes(32)                     # champion-select portrait colours: BG palettes 1-4
    scenes: bytes = b"\0\0"                         # (ret lo, ret hi, ROM theme, LUT, OBJ)*, 0, 0 (bank 8 SCENES)
    scene_luts: bytes = b""                        # 256 per scene picture (bank 8 SCENE_LUTS)
    scene_obj: bytes = b""                         # 8 per scene OBJ palette 0 (bank 8 SCENE_OBJ)
    scene_names: tuple = ()                        # scene name per SCENES entry (site order)
    card_tint: bytes = bytes(128)                  # 16 x 8: title-card UI palette per dungeon (bank 8 CARD_TINT)
    card_ui: int = 0                               # BG palette index of the UI palette (CARD_TINT target)
    digit_pal: int = -1                            # BG palette of the gold side-panel digits (-1: off)
    dlg_portraits: bytes = b"\0"                   # talk-dialog portraits: count, (portrait byte, base, extra 1, extra 2, tile map 4)* (bank 8 PORTRAIT_TAB)
    portrait_pal: int = -1                         # BG palette of the dialog portrait tiles $D4-$E3 (text_screen ranges)
    portrait_pool: bytes = b""                     # 6 per portrait palette: colours 1-3 (bank 8 PORTRAIT_POOL)
    portrait_slots: bytes = bytes([0xFF]) * 128    # 64 x 2: borrowed UI palettes per (A icon palette, B icon palette) (bank 8 PORTRAIT_SLOTS)
    portrait_borrow: tuple = ()                    # UI palettes no dialog-screen tile uses (besides the A/B icons)
    rune_obj_pal: bytes = bytes(5)                 # OBJ pal index of start-menu rune sprites (Honesty..Sacrifice)
    rune_bg_pal: bytes = bytes(3)                  # BG pal index of start-menu rune tiles $C0,$C4,$C8
    rune_obj_cols: bytes = bytes(40)               # 5 x 8: colours for OBJ pals 1-5
    rune_bg_col: bytes = bytes(8)                  # optional BG pal retint (domino)
    rune_bg_slot: int = 0xFF                       # pal index to retint ($FF = none)



def _index(names: list[str], name: str, what: str) -> int:
    if name not in names:
        raise PatchError(f"{what}: unknown palette {name!r} (have {names})")
    return names.index(name)


def _outside(rows: list[int]) -> list[int]:
    """Per row, the bitmask of empty pixels of an 8x8 glyph reachable from outside the tile
    (4-connected flood fill from every empty pixel on the tile border): the inside of counters
    (0, 4, 6, 8, 9) and the gap of the slash in the zero are not."""
    seen = [0] * 8
    stack = [(y, x) for y in range(8) for x in range(8) if (y in (0, 7) or x in (0, 7))
             and not (rows[y] >> (7 - x)) & 1]
    while stack:
        y, x = stack.pop()
        if not (0 <= y < 8 and 0 <= x < 8) or (rows[y] >> (7 - x)) & 1 or (seen[y] >> (7 - x)) & 1:
            continue
        seen[y] |= 1 << (7 - x)
        stack += [(y + 1, x), (y - 1, x), (y, x + 1), (y, x - 1)]
    return seen


def gold_digits(original: bytes) -> bytes:
    """Side-panel digits $E8-$F1 redrawn for VRAM bank 1: the font's solid
    colour-3 glyphs become colour 1 (bright gold) with a colour-3 drop shadow
    one pixel right and down (the glyphs leave column 7 and row 7 free).
    The shadow is only drawn on the outside of the glyph: inside a counter or in
    the gap of the zero's slash it filled the light gap with dark pixels, so at 1x
    the "0" read as a solid dark "9" (QA round 1, issue 6)."""
    off = GL.file_offset(*GL.DIGIT_FONT)
    src = original[off:off + 16 * len(GL.DIGIT_TILES)]
    out = bytearray()
    for t in range(len(GL.DIGIT_TILES)):
        tile = src[16 * t:16 * t + 16]
        rows = []
        for y in range(8):
            lo, hi = tile[2 * y], tile[2 * y + 1]
            if lo != hi:
                raise PatchError(f"digit font tile {t}: not a solid colour-3 glyph")
            rows.append(lo)
        if rows[7] or any(r & 1 for r in rows):
            raise PatchError(f"digit font tile {t}: no room for the shadow")
        outside = _outside(rows)
        for y in range(8):
            body = rows[y]
            shadow = ((rows[y - 1] >> 1) if y else 0) & ~body & outside[y] & 0xFF
            out += bytes([body | shadow, shadow])   # colour 1 = lo only, colour 3 = both planes
    return bytes(out)


def parade_plan(original: bytes, cr: CR.Creatures) -> CR.ParadePlan:
    """Attract-loop parade (bank 7 $7CA6, verified): per page of four graphics
    the OBJ palette of each list byte (PARADE_PAL_ROM, the $FF terminators
    PLAYER_PAL 0), the palettes it loads and their colours (bank 9 NAT_PLIST /
    NAT_PARADE; creatures.parade_plan)."""
    off = GL.file_offset(*GL.PARADE_LISTS)
    got = bytes(original[off:off + len(GL.PARADE_LIST_BYTES)])
    if got != GL.PARADE_LIST_BYTES:
        raise PatchError(f"parade lists at 7:{GL.PARADE_LISTS[1]:04x}: expected {GL.PARADE_LIST_BYTES.hex()} got {got.hex()}")
    try:
        plan = CR.parade_plan(cr, got)
    except CR.CreatureError as e:
        raise PatchError(f"parade: {e}") from None
    for k, load in enumerate(plan.loads):        # preloaded while the page before is up
        if k and set(load) & set(plan.pages[k - 1].values()):
            raise PatchError(f"parade page {k} loads a palette page {k - 1} shows")
    return plan


def creatures(original: bytes, pal_data: dict[str, Any], obj_cat: dict[str, Any]) -> CR.Creatures:
    try:
        return CR.build(pal_data, obj_cat, MON.templates(original))
    except CR.CreatureError as e:
        raise PatchError(f"creatures: {e}") from None


def build_tables(pal_data: dict[str, Any], bg_cat: dict[str, Any], obj_cat: dict[str, Any]) -> Tables:
    enc = P.encode(pal_data)
    bg_names = P.names(pal_data, "bg_palettes")
    obj_names = P.names(pal_data, "obj_palettes")

    metapal = bytearray([_index(bg_names, bg_cat.get("default_metatile_palette", bg_names[0]), "default")] * 128)
    seen: dict[int, str] = {}
    for name, ids in (bg_cat.get("metatile_palettes") or {}).items():
        idx = _index(bg_names, name, "metatile_palettes")
        for g in ids:
            if not 0 <= g < 128:
                raise PatchError(f"metatile graphic {g:#x} out of range")
            if g in seen:
                raise PatchError(f"metatile graphic {g:#x} in both {seen[g]} and {name}")
            seen[g] = name
            metapal[g] = idx

    ui = _index(bg_names, bg_cat.get("ui_palette", bg_names[0]), "ui_palette")
    lut_game = bytearray([ui] * 256)
    for tile, name in (bg_cat.get("ui_overrides") or {}).items():
        lut_game[int(tile)] = _index(bg_names, name, "ui_overrides")

    def title_lut_from(spec: dict[str, Any], key: str) -> bytes:
        lut = bytearray([_index(bg_names, spec.get("default", bg_names[0]), key)] * 256)
        for rng in spec.get("ranges") or []:
            idx = _index(bg_names, rng["palette"], f"{key}.ranges")
            for t in range(rng["first"], rng["last"] + 1):
                lut[t] = idx
        return bytes(lut)

    def title_lut(key: str) -> bytes:
        return title_lut_from((bg_cat.get("title_screens") or {}).get(key) or {}, key)

    lut_title, lut_logo = title_lut("castle"), title_lut("logo")

    objpal = bytearray([_index(obj_names, obj_cat.get("default", obj_names[1]), "obj default")] * 128)
    for name, ids in (obj_cat.get("ids") or {}).items():
        idx = _index(obj_names, name, "obj ids")
        for i in ids:
            if not 0 <= i < 128 or i & 1:
                raise PatchError(f"sprite id {i:#x} must be even and < $80")
            objpal[i] = objpal[i | 1] = idx
    for name, ent in (pal_data.get("creatures") or {}).items():
        for i in ent.get("ids") or []:          # (creatures.build validates)
            if 0 <= i < 128:
                objpal[i] = objpal[i | 1] = 1   # until the first map LCD-on (NatLcd9)
    for k in ("tier_palettes", "knight_borrow"):
        if obj_cat.get(k) is not None:
            raise PatchError(f"obj_categories `{k}` is gone: creature colours are rov_palettes.yaml `creatures`")
    player = _index(obj_names, obj_cat.get("player", obj_names[0]), "player")
    if player != 0:
        raise PatchError("the player palette must be OBJ palette 0 (PLAYER_PAL in dx.asm)")
    # area themes: theme 0 = base palettes/metatile map, then bg_tile_categories.area_themes in order
    metapals, bg_sets = [bytes(metapal)], [enc["bg"]]
    area_theme = bytearray(512)      # [flag * 256 + area], flag = $D13E (second area set)
    color_themes = pal_data.get("bg_themes") or {}
    surface_claimed: set[int] = set()   # surface-atlas areas given a theme marked `surface: true`
    for tname, spec in (bg_cat.get("area_themes") or {}).items():
        t = len(metapals)
        if t >= ROM_THEMES:
            raise PatchError(f"at most {ROM_THEMES - 1} area themes")
        mp = bytearray(metapal)
        seen_t: dict[int, str] = {}
        for name, ids in (spec.get("metatile_palettes") or {}).items():
            idx = _index(bg_names, name, f"area_themes.{tname}")
            for g in ids:
                if not 0 <= g < 128:
                    raise PatchError(f"metatile graphic {g:#x} out of range")
                if g in seen_t:
                    raise PatchError(f"area theme {tname}: graphic {g:#x} in both {seen_t[g]} and {name}")
                seen_t[g] = name
                mp[g] = idx
        metapals.append(bytes(mp))
        colors = color_themes.get(tname) or {}
        overrides = {k: v for k, v in colors.items()}
        for k in overrides:
            _index(bg_names, k, f"bg_themes.{tname}")
        merged = {n: overrides.get(n, pal_data["bg_palettes"][n]) for n in bg_names}
        bg_sets.append(P.encode({"bg_palettes": merged, "obj_palettes": pal_data["obj_palettes"]})["bg"])
        for key, half in (("areas", 0), ("areas_alt", 256)):
            for area in spec.get(key) or []:
                if not 0 <= area < 256:
                    raise PatchError(f"area id {area:#x} out of range")
                if area_theme[half + area]:
                    raise PatchError(f"area {area:#x} ({key}) in two themes")
                area_theme[half + area] = t
                if spec.get("surface"):
                    surface_claimed.add(half + area)
    # every area the game draws from the dungeon atlas (not in surface_areas)
    # and not listed above gets dungeon_theme
    dungeon = bg_cat.get("dungeon_theme")
    if dungeon is not None:
        names_t = ["base"] + list((bg_cat.get("area_themes") or {}).keys())
        if dungeon not in names_t[1:]:
            raise PatchError(f"dungeon_theme {dungeon!r} is not an area_themes entry")
        surface = set(bg_cat.get("surface_areas") or [])
        surface_alt = set(bg_cat.get("surface_areas_alt") or [])
        if not surface:
            raise PatchError("dungeon_theme needs surface_areas")
        for half, surf in ((0, surface), (256, surface_alt)):
            for area in range(256):
                if area not in surf and not area_theme[half + area]:
                    area_theme[half + area] = names_t.index(dungeon)
    for half, key in ((0, "surface_areas"), (256, "surface_areas_alt")):
        for area in bg_cat.get(key) or []:
            if area_theme[half + area] and half + area not in surface_claimed:
                raise PatchError(f"{key}: area {area:#x} is also in an area theme (mark the theme `surface: true`)")
    for i in surface_claimed:
        surf = set(bg_cat.get("surface_areas_alt" if i >= 256 else "surface_areas") or [])
        if i % 256 not in surf:
            raise PatchError(f"area {i % 256:#x}: `surface: true` themes may only list surface_areas")
    for name in color_themes:
        if name not in (bg_cat.get("area_themes") or {}):
            raise PatchError(f"bg_themes.{name} has no area_themes entry")
    theme_names = ["base"] + list((bg_cat.get("area_themes") or {}).keys())
    entrance = bg_cat.get("entrance_theme")
    entrance_theme = 0
    if entrance is not None:
        if entrance not in theme_names[1:]:
            raise PatchError(f"entrance_theme {entrance!r} is not an area_themes entry")
        entrance_theme = theme_names.index(entrance)
    pic_spec = (bg_cat.get("pictures") or {}).get("entrance") or {}
    picture_lut = bytes(title_lut_from(pic_spec, "pictures.entrance"))
    fix = bytearray()
    for f in pic_spec.get("fixups") or []:
        if not (0 <= f["row"] < 32 and 0 <= f["col"] < 32):
            raise PatchError(f"pictures.entrance fixup {f} outside the 32x32 map")
        addr = 0x9800 + 32 * f["row"] + f["col"]
        fix += bytes([addr & 0xFF, addr >> 8, _index(bg_names, f["palette"], "pictures.entrance.fixups")])
    fix += b"\0\0"
    if len(fix) > 256:
        raise PatchError("too many pictures.entrance fixups")
    flat = pal_data.get("flat_bg") or ["#FFFFFF", "#B0B0B0", "#606060", "#000000"]
    if len(flat) != 4:
        raise PatchError("flat_bg needs 4 colours")
    flat_bg = b"".join(P.bgr555(c).to_bytes(2, "little") for c in flat)
    ui_name = bg_cat.get("ui_theme")
    ui_theme = 0
    if ui_name is not None:
        if ui_name not in theme_names[1:]:
            raise PatchError(f"ui_theme {ui_name!r} is not an area_themes entry")
        ui_theme = theme_names.index(ui_name)
    lut_menu = title_lut_from(bg_cat.get("menu_screen") or {}, "menu_screen")
    item_pal = bytearray([ui] * 64)
    seen_i: dict[int, str] = {}
    for name, ids in (bg_cat.get("item_palettes") or {}).items():
        idx = _index(bg_names, name, "item_palettes")
        for i in ids:
            if not 0 <= i < 64:
                raise PatchError(f"item id {i:#x} out of range (0-$3F)")
            if i in seen_i:
                raise PatchError(f"item {i:#x} in both {seen_i[i]} and {name}")
            seen_i[i] = name
            item_pal[i] = idx
    text_ranges = bytearray()
    for key in ("text_screen", "champion_screen"):
        rngs = (bg_cat.get(key) or {}).get("ranges") or []
        text_ranges.append(len(rngs))
        for rng in rngs:
            if not 0 <= rng["first"] <= rng["last"] <= 0xFF:
                raise PatchError(f"{key}: bad tile range {rng}")
            text_ranges += bytes([rng["first"], rng["last"], _index(bg_names, rng["palette"], f"{key}.ranges")])
    cursor = pal_data.get("menu_cursor") or ["#FFFFFF", "#F8E080", "#F09838", "#D83020"]
    if len(cursor) != 4:
        raise PatchError("menu_cursor needs 4 colours")
    menu_obj = b"".join(P.bgr555(c).to_bytes(2, "little") for c in cursor)
    fire = pal_data.get("wand_fire") or cursor
    if len(fire) != 4:
        raise PatchError("wand_fire needs 4 colours")
    fire_obj = b"".join(P.bgr555(c).to_bytes(2, "little") for c in fire)
    if pal_data.get("obj_themes"):
        raise PatchError("obj_themes: creatures keep their natural colour in every area (rov_palettes.yaml `creatures`)")
    # WRAM slots: 0 surface (theme 0), 1 the current dungeon (cache filled by
    # bank-8 MapTheme; starts with the first map theme), 2 entrance, 3 UI.
    if entrance_theme and entrance_theme == ui_theme:
        raise PatchError("entrance_theme and ui_theme must differ")
    rt_slot = bytearray([SLOT_MAP] * ROM_THEMES)
    rt_slot[0] = SLOT_SURFACE
    if entrance_theme:
        rt_slot[entrance_theme] = SLOT_ENTRANCE
    if ui_theme:
        rt_slot[ui_theme] = SLOT_UI
    for t in (entrance_theme, ui_theme):
        if t and t in area_theme:
            raise PatchError(f"theme {theme_names[t]!r} (entrance/UI) cannot be an area theme")
    first_map = next((t for t in range(1, len(theme_names)) if rt_slot[t] == SLOT_MAP), 0)
    slot_theme = [0, first_map, entrance_theme, ui_theme]
    bg_themes = b"".join(bg_sets[t] for t in slot_theme)
    pad = ROM_THEMES - len(theme_names)
    theme_bg_rom = b"".join(bg_sets) + bytes(64 * pad)
    sets: list[bytes] = []
    mp_idx = bytearray(ROM_THEMES)
    for t, mp in enumerate(metapals):
        if mp not in sets:
            sets.append(mp)
        mp_idx[t] = sets.index(mp)
    if len(sets) > MP_SETS:
        raise PatchError(f"at most {MP_SETS} distinct metatile palette maps (have {len(sets)})")
    metapals = sets + [bytes(128)] * (MP_SETS - len(sets))
    ship_cat = obj_cat.get("ship", obj_cat.get("player", obj_names[0]))
    ship_pal = _index(obj_names, ship_cat if ship_cat in obj_names else "folk", "ship")   # until NatAssign9 runs
    # champions (WRAM1 $D133: 0 Mariah, 1 Iolo, 2 Dupre, 3 Shamino): player sprite colours
    # (OBJ palette 0) and the matching portrait on the champion select (BG palettes 1-4)
    def enc4(cols: list[str], what: str) -> bytes:
        if len(cols) != 4:
            raise PatchError(f"{what} needs 4 colours")
        return b"".join(P.bgr555(c).to_bytes(2, "little") for c in cols)
    heroes = pal_data.get("heroes") or []
    if heroes:
        if len(heroes) != 4:
            raise PatchError("heroes: need the 4 champions in $D133 order (Mariah, Iolo, Dupre, Shamino)")
        hero_obj = b"".join(enc4(h["sprite"], f"heroes.{h.get('name')}.sprite") for h in heroes)
        hero_bg = b"".join(enc4(h["portrait"], f"heroes.{h.get('name')}.portrait") for h in heroes)
        if any(hero_obj[8 * i:8 * i + 2] != enc["obj"][:2] for i in range(4)):
            raise PatchError("heroes: sprite colour 0 must match the player palette's (transparent/white)")
    else:
        hero_obj = enc["obj"][:8] * 4
        hero_bg = bytes(32)
    dlg_portraits, portrait_pal, portrait_pool, portrait_slots, portrait_borrow = dialog_portraits(
        pal_data, obj_cat, text_ranges, bg_sets[ui_theme], lut_menu, bytes(item_pal), bytes(lut_game))
    # scenes (bg_tile_categories.yaml `scenes`): LCD-on sites whose screen gets its own
    # theme, picture LUT and OBJ palette 0 (ending, credits, death screen...)
    scene_entries, scene_luts, scene_obj, scene_names = bytearray(), bytearray(), bytearray(), []
    obj_specs = pal_data.get("scene_obj") or {}
    obj_order: list[str] = []
    seen_sites: dict[tuple[int, int], str] = {}
    card_tint = bytearray(theme_bg_rom[64 * entrance_theme + 8 * ui:64 * entrance_theme + 8 * ui + 8] * 16)
    tints = pal_data.get("card_tints") or {}
    for key, spec in tints.items():
        if not isinstance(key, int) or not 0 <= key < 16:
            raise PatchError(f"card_tints: key {key!r} must be a card number 0-15")
        card_tint[8 * key:8 * key + 8] = enc4(spec.get("colors"), f"card_tints.{key}")
    tint_sites = 0
    for sname, spec in (bg_cat.get("scenes") or {}).items():
        if spec.get("tint"):
            # title card: the entrance theme stays, the UI palette comes from card_tints
            if any(spec.get(k) is not None for k in ("theme", "picture", "obj")):
                raise PatchError(f"scenes.{sname}: a tint scene takes no theme, picture or obj")
            if not entrance_theme:
                raise PatchError(f"scenes.{sname}: tint needs entrance_theme")
            for bank, addr in spec.get("sites") or []:
                if (bank, addr) not in GL.CARD_LCD_ON_SITES:
                    raise PatchError(f"scenes.{sname}: {bank}:{addr:04x} is not a title-card LCD-on site")
                ret = addr + 1
                scene_entries += bytes([ret & 0xFF, ret >> 8, 0xFF, 0xFF, 0xFF])
                scene_names.append(sname)
                tint_sites += 1
            continue
        tname = spec.get("theme")
        if tname not in theme_names[1:]:
            raise PatchError(f"scenes.{sname}: theme {tname!r} is not an area_themes entry")
        theme = theme_names.index(tname)
        if area_theme.count(theme):
            raise PatchError(f"scenes.{sname}: theme {tname!r} is also an area theme")
        lut = 0xFF
        if spec.get("picture") is not None:
            lut = len(scene_luts) // 256
            if lut >= MAX_SCENE_LUTS:
                raise PatchError(f"at most {MAX_SCENE_LUTS} scene pictures")
            scene_luts += title_lut_from(spec["picture"], f"scenes.{sname}.picture")
        obj = 0xFF
        if spec.get("obj") is not None:
            oname = spec["obj"]
            if oname not in obj_specs:
                raise PatchError(f"scenes.{sname}: obj {oname!r} is not a scene_obj entry")
            if oname not in obj_order:
                obj_order.append(oname)
                scene_obj += enc4(obj_specs[oname], f"scene_obj.{oname}")
            obj = obj_order.index(oname)
        sites = spec.get("sites") or []
        if not sites:
            raise PatchError(f"scenes.{sname}: no sites")
        for bank, addr in sites:
            site = (bank, addr)
            if site not in GL.GAME_LCD_ON_SITES or site in GL.MAP_LCD_ON_SITES:
                raise PatchError(f"scenes.{sname}: {bank}:{addr:04x} is not a non-map game LCD-on site")
            if site in seen_sites:
                raise PatchError(f"scenes: site {bank}:{addr:04x} in {seen_sites[site]} and {sname}")
            if any(a == addr and b != bank for b, a in GL.GAME_LCD_ON_SITES):
                raise PatchError(f"scenes.{sname}: address {addr:04x} is used by sites in two banks")
            seen_sites[site] = sname
            ret = addr + 1    # rst $28 sits at the site; it returns to the mode byte
            scene_entries += bytes([ret & 0xFF, ret >> 8, theme, lut, obj])
            scene_names.append(sname)
    if len(obj_order) * 8 > 0xF0:
        raise PatchError("too many scene_obj palettes")
    scene_entries += b"\0\0"
    if len(scene_entries) > 256:
        raise PatchError("too many scene sites")
    for oname in obj_specs:
        if oname not in obj_order:
            raise PatchError(f"scene_obj.{oname} is not used by any scene")
    if tints and not tint_sites:
        raise PatchError("card_tints given but no tint scene uses them")
    digit_pal = -1
    if bg_cat.get("panel_digits") is not None:
        digit_pal = _index(bg_names, bg_cat["panel_digits"], "panel_digits")
        for tile in GL.DIGIT_TILES:
            lut_game[tile] = digit_pal | 0x08        # attribute bit 3: tile data from VRAM bank 1
    rune_obj_pal = bytearray(5)          # default: player pal 0 (legacy)
    rune_bg_pal = bytearray(3)           # default: ui pal 0
    rune_obj_cols = bytearray(40)
    rune_bg_col = bytearray(8)
    rune_bg_slot = 0xFF
    rune_menu = pal_data.get("rune_menu") or {}
    if rune_menu:
        slots = rune_menu.get("obj_slots") or [1, 1, 1, 1, 1]
        if len(slots) != 5 or any(not (1 <= int(s) <= 5) for s in slots):
            raise PatchError("rune_menu.obj_slots needs 5 OBJ palette indices in 1-5")
        rune_obj_pal = bytearray(int(s) for s in slots)
        bg_names_list = list(bg_names)
        bg_runes = rune_menu.get("bg") or {}
        order = ("honor", "spirituality", "humility")
        for i, key in enumerate(order):
            if key in bg_runes:
                rune_bg_pal[i] = _index(bg_names_list, bg_runes[key], f"rune_menu.bg.{key}")
        cols = rune_menu.get("obj_palettes") or {}
        obj_order = ("honesty", "compassion", "valor", "justice", "sacrifice")
        for i, key in enumerate(obj_order):
            colors = cols.get(key)
            if not colors:
                continue
            if len(colors) != 4:
                raise PatchError(f"rune_menu.obj_palettes.{key} needs 4 colours")
            rune_obj_cols[i * 8:(i + 1) * 8] = b"".join(
                P.bgr555(c).to_bytes(2, "little") for c in colors
            )
        retint = rune_menu.get("bg_retint")
        if retint:
            rune_bg_slot = _index(bg_names_list, retint["palette"], "rune_menu.bg_retint.palette")
            colors = retint.get("colors") or []
            if len(colors) != 4:
                raise PatchError("rune_menu.bg_retint.colors needs 4 colours")
            rune_bg_col = b"".join(P.bgr555(c).to_bytes(2, "little") for c in colors)
            # every BG rune uses the retinted palette unless bg: overrode it
            if not bg_runes:
                rune_bg_pal = bytearray([rune_bg_slot, rune_bg_slot, rune_bg_slot])

    return Tables(bytes(objpal), enc["bg"], enc["obj"], lut_title, bytes(lut_game), lut_logo,
                  b"".join(metapals), bytes(area_theme), bg_themes, picture_lut, SLOT_ENTRANCE if entrance_theme else 0,
                  flat_bg, bytes(fix),
                  lut_menu, bytes(item_pal), SLOT_UI if ui_theme else 0, menu_obj, fire_obj, ship_pal,
                  bytes(text_ranges), theme_bg_rom, bytes(rt_slot), tuple(theme_names), first_map,
                  bytes(mp_idx), hero_obj, hero_bg, bytes(scene_entries), bytes(scene_luts), bytes(scene_obj),
                  tuple(scene_names), bytes(card_tint), ui, digit_pal, dlg_portraits, portrait_pal,
                  portrait_pool, portrait_slots, portrait_borrow,
                  bytes(rune_obj_pal), bytes(rune_bg_pal), bytes(rune_obj_cols),
                  bytes(rune_bg_col), rune_bg_slot)


MAX_DIALOG_PORTRAITS = 31   # PORTRAIT_TAB: 1 + 8 * n bytes in bank 8 $7F00-$7FFF


def sprite_colors(pal_data: dict[str, Any], obj_cat: dict[str, Any], key: int) -> list[str]:
    """The 4 map colours of sprite graphic ``key`` (id & $7E): its `creatures`
    entry (base colour), else its obj_categories class (or `default`)."""
    for sec in ("creatures", "npcs"):
        for ent in (pal_data.get(sec) or {}).values():
            if key in (ent.get("ids") or []):
                return list(ent["colors"])
    cls = next((c for c, ids in (obj_cat.get("ids") or {}).items() if key in ids), obj_cat.get("default"))
    spec = (pal_data.get("obj_palettes") or {}).get(cls)
    if spec is None:
        raise PatchError(f"sprite {key:#04x}: class {cls!r} has no obj_palettes entry")
    return list(spec["colors"])


def npc_colors(pal_data: dict[str, Any], name: str) -> list[str] | None:
    """Colours of `npcs` entry ``name`` or of the variant called ``name``."""
    for ename, ent in (pal_data.get("npcs") or {}).items():
        if ename == name:
            return list(ent["colors"])
        for v in ent.get("variants") or []:
            if v.get("name") == name:
                return list(v["colors"])
    return None


PORTRAIT_LINE = "#301808"      # natural dark brown the `line` mix darkens a portrait's outline toward


def remap_tiles(orig: bytes, table: dict[int, int], keep: frozenset) -> bytes:
    """2bpp tiles with shade v -> table.get(v, v), except the (tile, row, col) pixels in keep
    (GL.PORTRAIT_REMAPS)."""
    out = bytearray(orig)
    for t in range(len(orig) // 16):
        for r in range(8):
            lo, hi = orig[16 * t + 2 * r], orig[16 * t + 2 * r + 1]
            nlo = nhi = 0
            for c in range(8):
                b = 7 - c
                v = (lo >> b & 1) | (hi >> b & 1) << 1
                if (t, r, c) not in keep:
                    v = table.get(v, v)
                nlo |= (v & 1) << b
                nhi |= (v >> 1) << b
            out[16 * t + 2 * r], out[16 * t + 2 * r + 1] = nlo, nhi
    return bytes(out)


def portrait_npc_colors(cols: list[str], spec: dict[str, Any], name: str) -> list[str]:
    """A face portrait from its NPC's map colours: `mid` replaces shade 2 (the
    portrait's face shading, where a clothing / hair colour would tint the
    skin); `line` replaces shade 3 (outline, eyes, hair): a colour (the map
    body hue at portrait-line darkness) or 0-1 = mix toward PORTRAIT_LINE."""
    cols = list(cols)
    if "mid" in spec:
        P.bgr555(spec["mid"])
        cols[2] = spec["mid"]
    t = spec.get("line", 0)
    if isinstance(t, str):                    # explicit dark line colour (same hue family as the map)
        P.bgr555(t)
        cols[3] = t
        return cols
    if not isinstance(t, (int, float)) or not 0 <= t <= 1:
        raise PatchError(f"dialog_portraits.{name}: line must be 0-1 or a colour")
    if t:
        a, b = (tuple(int(c[i:i + 2], 16) for i in (1, 3, 5)) for c in (cols[3], PORTRAIT_LINE))
        cols[3] = "#%02X%02X%02X" % tuple(round(x * (1 - t) + y * t) for x, y in zip(a, b))
    return cols


MAX_PORTRAIT_POOL = 42     # PORTRAIT_POOL: 6 bytes per palette, bank 8 $7A00-$7AFF


def _portrait_cols(pal_data: dict[str, Any], c: Any, what: str) -> list[str]:
    """4 colours: a list, or the name of a `portrait_palettes` entry."""
    if isinstance(c, str):
        named = (pal_data.get("portrait_palettes") or {}).get(c)
        if named is None:
            raise PatchError(f"{what}: {c!r} is not a portrait_palettes entry")
        c = named.get("colors") if isinstance(named, dict) else named
    if not isinstance(c, list) or len(c) != 4:
        raise PatchError(f"{what} needs 4 colours")
    for x in c:
        P.bgr555(x)
    return list(c)


def dialog_portraits(pal_data: dict[str, Any], obj_cat: dict[str, Any], text_ranges: bytes,
                     ui_bg: bytes, lut_menu: bytes = bytes(256), item_pal: bytes = bytes(64),
                     lut_game: bytes = bytes(256)) -> tuple[bytes, int, bytes, bytes, tuple[int, ...]]:
    """PORTRAIT_TAB, PORTRAIT_POOL and PORTRAIT_SLOTS for rov_palettes.yaml
    `dialog_portraits`, the BG palette of the dialog portrait tiles
    (GL.PORTRAIT_TILES, text_screen ranges) and the UI palettes a portrait may
    borrow.

    The talk dialog (0:$1323) draws the speaker's 4x4 portrait into tiles
    $D4-$E3 (row-major); its portrait byte is the first byte of the speaker's
    text record (GL.DIALOG_PORTRAITS). An entry gives the portrait a base
    palette (in the portrait tiles' palette): `colors` (4, or a
    `portrait_palettes` name), `sprite` = the speaker's map graphic id (its
    colours 1-3, sprite_colors), or `npc` = a named NPC's map colours
    (`mid` / `line` override shades 2 / 3). `tiles` (4 rows of 4 letters,
    '.' = base) and `pals` (letter -> 4 colours or a `portrait_palettes`
    name, at most 2 letters) colour single tiles from up to two more
    palettes: UI palettes that no dialog-screen tile uses (DlgPortrait8
    borrows two that the side-panel A/B icons do not use). Colour 0 is always
    the UI theme's paper; an explicit colour 0 must equal it."""
    n = text_ranges[0]
    pals = set()
    for t in GL.PORTRAIT_TILES:
        hit = [text_ranges[1 + 3 * i + 2] for i in range(n)
               if text_ranges[1 + 3 * i] <= t <= text_ranges[1 + 3 * i + 1]]
        pals.add(hit[-1] if hit else -1)
    portrait_pal = pals.pop() if len(pals) == 1 else -2
    specs = pal_data.get("dialog_portraits") or {}
    if not specs:
        return b"\0", portrait_pal, b"", bytes([0xFF]) * 128, ()
    if portrait_pal < 0:
        raise PatchError("dialog_portraits: the text_screen ranges must give tiles $D4-$E3 one palette")
    if len(specs) > MAX_DIALOG_PORTRAITS:
        raise PatchError(f"dialog_portraits: at most {MAX_DIALOG_PORTRAITS} entries")
    paper = ui_bg[8 * portrait_pal:8 * portrait_pal + 2]
    # dialog screen (BuildLut .dialog): UI palette, text_screen ranges, start-menu
    # entries $E4-$F7 (side panel), A/B icons $F8-$FF = item palettes (or the UI's)
    shown = {lut_game[0xFF] & 7, portrait_pal}
    shown |= {text_ranges[1 + 3 * i + 2] for i in range(n)}
    shown |= {lut_menu[t] & 7 for t in range(0xE4, 0xF8)}
    icons = {p & 7 for p in item_pal} | {lut_game[0xFF] & 7, 0}
    borrow = tuple(p for p in range(8) if p not in shown and ui_bg[8 * p:8 * p + 2] == paper)
    slots = bytearray()
    for i1 in range(8):
        for i2 in range(8):
            free = [p for p in borrow if p not in (i1, i2)] + [0xFF, 0xFF]
            slots += bytes(free[:2])
    pool: list[bytes] = []

    def pool_idx(cols: list[str]) -> int:
        enc = b"".join(P.bgr555(c).to_bytes(2, "little") for c in cols[1:])
        if enc not in pool:
            pool.append(enc)
        return pool.index(enc)

    out = bytearray([len(specs)])
    seen: dict[int, str] = {}
    max_extra = 0
    for name, spec in specs.items():
        pid = spec.get("portrait") if isinstance(spec, dict) else None
        if not isinstance(pid, int) or not 0 <= pid <= 0xFF:
            raise PatchError(f"dialog_portraits.{name}: portrait must be a byte (first byte of the text record)")
        if pid in seen:
            raise PatchError(f"dialog_portraits: portrait {pid:#04x} in both {seen[pid]} and {name}")
        seen[pid] = name
        if sum(k in spec for k in ("colors", "sprite", "npc")) != 1:
            raise PatchError(f"dialog_portraits.{name}: give one of `colors`, `sprite`, `npc`")
        if "npc" in spec:
            cols = npc_colors(pal_data, spec["npc"])
            if cols is None:
                raise PatchError(f"dialog_portraits.{name}: npc {spec['npc']!r} is not an `npcs` entry or variant")
            cols = portrait_npc_colors(cols, spec, name)
        elif "sprite" in spec:
            key = spec["sprite"]
            if not isinstance(key, int) or key & 0x81:
                raise PatchError(f"dialog_portraits.{name}: sprite must be a graphic id (even, < $80)")
            cols = sprite_colors(pal_data, obj_cat, key)
        else:
            cols = _portrait_cols(pal_data, spec["colors"], f"dialog_portraits.{name}.colors")
            if P.bgr555(cols[0]).to_bytes(2, "little") != paper:
                raise PatchError(f"dialog_portraits.{name}: colour 0 must be the UI theme's paper colour")
        rows = spec.get("tiles") or ["...."] * 4
        tp = spec.get("pals") or {}
        if (not isinstance(rows, list) or len(rows) != 4
                or any(not isinstance(r, str) or len(r) != 4 for r in rows)):
            raise PatchError(f"dialog_portraits.{name}.tiles: 4 rows of 4 letters")
        letters = sorted({ch for r in rows for ch in r} - {"."})
        if set(letters) != set(tp) or len(letters) > 2:
            raise PatchError(f"dialog_portraits.{name}: `tiles` letters {letters} must be the `pals` keys (at most 2)")
        extra = [0xFF, 0xFF]
        for k, ch in enumerate(letters):
            c = _portrait_cols(pal_data, tp[ch], f"dialog_portraits.{name}.pals.{ch}")
            if P.bgr555(c[0]).to_bytes(2, "little") != paper:
                raise PatchError(f"dialog_portraits.{name}.pals.{ch}: colour 0 must be the UI theme's paper colour")
            extra[k] = pool_idx(c)
        max_extra = max(max_extra, len(letters))
        tmap = bytearray(4)
        for t in range(16):
            ch = rows[t // 4][t % 4]
            v = 0 if ch == "." else 1 + letters.index(ch)
            tmap[t // 4] |= v << (6 - 2 * (t % 4))
        out += bytes([pid, pool_idx(cols), *extra]) + tmap
    if len(pool) > MAX_PORTRAIT_POOL:
        raise PatchError(f"dialog_portraits: {len(pool)} distinct palettes > {MAX_PORTRAIT_POOL}")
    for i1 in icons:
        for i2 in icons:
            if sum(p not in (i1, i2) for p in borrow) < max_extra:
                raise PatchError(f"dialog_portraits: a portrait uses {max_extra} extra palettes but with "
                                 f"A/B icons in palettes {i1}, {i2} only {sorted(set(borrow) - {i1, i2})} are free "
                                 f"on the dialog screen")
    return bytes(out), portrait_pal, b"".join(pool), bytes(slots), borrow


def nat_surf(bg_cat: dict[str, Any]) -> bytes:
    """NAT_SURF (bank 9): 1 per ROM theme drawn from the surface atlas (theme 0 = base
    and every area theme marked `surface: true`, e.g. the overworld). NatAssign9 reserves
    the folk palette for the sailing ship on those maps."""
    out = bytearray(ROM_THEMES)
    out[0] = 1
    for t, spec in enumerate((bg_cat.get("area_themes") or {}).values(), 1):
        if t < ROM_THEMES and spec.get("surface"):
            out[t] = 1
    return bytes(out)


def hero_faces(original: bytes, gfx: tuple[int, int] = GL.HERO_GFX, length: int = GL.HERO_GFX_LEN,
               boxes: tuple = GL.HERO_FACE_BOX) -> bytes:
    """The four champions' 16x16 frames (default: the walk tiles GL.HERO_GFX, length
    bytes per champion) with the face holes in shade 1: transparent regions enclosed
    by the sprite inside the champion's box (rows, cols)."""
    base = GL.file_offset(*gfx)
    out = bytearray(original[base:base + len(boxes) * length])
    for hero, ((r0, r1), (c0, c1)) in enumerate(boxes):
        for frame in range(length // 64):
            t0 = hero * length + frame * 64

            def at(y: int, x: int) -> int:
                a = t0 + (x // 8) * 32 + y * 2
                b = 7 - x % 8
                return ((out[a] >> b) & 1) | (((out[a + 1] >> b) & 1) << 1)
            seen: set[tuple[int, int]] = set()
            for y in range(16):
                for x in range(16):
                    if at(y, x) or (y, x) in seen:
                        continue
                    stack, region = [(y, x)], []
                    seen.add((y, x))
                    while stack:
                        cy, cx = stack.pop()
                        region.append((cy, cx))
                        for ny, nx in ((cy + 1, cx), (cy - 1, cx), (cy, cx + 1), (cy, cx - 1)):
                            if 0 <= ny < 16 and 0 <= nx < 16 and (ny, nx) not in seen and not at(ny, nx):
                                seen.add((ny, nx))
                                stack.append((ny, nx))
                    if any(cy in (0, 15) or cx in (0, 15) for cy, cx in region):
                        continue
                    if not all(r0 <= cy <= r1 and c0 <= cx <= c1 for cy, cx in region):
                        continue
                    for cy, cx in region:
                        out[t0 + (cx // 8) * 32 + cy * 2] |= 0x80 >> (cx % 8)
    return bytes(out)


def _asm_source() -> str:
    return resources.files("ultima_rov_dx").joinpath("asm/dx.asm").read_text(encoding="utf-8")


def build(original: bytes, pal_data: dict[str, Any], bg_cat: dict[str, Any], obj_cat: dict[str, Any],
          brand: dict[str, Any] | None = None) -> tuple[bytes, dict[str, int]]:
    if len(original) != GL.ROM_BANKS * 0x4000:
        raise PatchError(f"expected a {GL.ROM_BANKS * 16} KiB ROM, got {len(original)} bytes")
    if original[0x147] != GL.CARTRIDGE_TYPE:
        raise PatchError(f"cartridge type {original[0x147]:#04x} != MBC2+battery")
    rom = bytearray(original) + bytearray([0xFF] * (DX_SIZE - len(original)))
    touched = bytearray(DX_SIZE)

    def put(off: int, data: bytes, what: str) -> None:
        for i in range(len(data)):
            if touched[off + i]:
                raise PatchError(f"{what}: overlaps earlier patch at {off + i:#x}")
            touched[off + i] = 1
        rom[off:off + len(data)] = data

    # 1. hooks: verify preimages
    for hook in GL.HOOKS:
        got = bytes(original[hook.offset:hook.offset + len(hook.preimage)])
        if got != hook.preimage:
            raise PatchError(f"hook {hook.name} at {hook.offset:#x}: expected {hook.preimage.hex()} got {got.hex()}")

    # 2. assemble
    sections, syms = assemble([("dx.asm", _asm_source())])
    hook_ranges = [(h.offset, h.offset + len(h.preimage)) for h in GL.HOOKS]
    for sec in sections:
        if sec.rom_offset is None:
            continue
        lo, hi = sec.rom_offset, sec.rom_offset + len(sec.data)
        in_free = any(a <= lo and hi <= b for a, b in FREE_WINDOWS)
        in_hook = any(a <= lo and hi <= b for a, b in hook_ranges)
        if not (in_free or in_hook):
            raise PatchError(f"section {sec.name} [{lo:#x},{hi:#x}) is neither free space nor a verified hook")
        if in_free and lo < len(original) and any(b != 0xFF for b in original[lo:hi]):
            raise PatchError(f"section {sec.name} overwrites non-free bytes")
        put(lo, bytes(sec.data), sec.name)

    # layout limits
    if syms["Bank8CodeEnd"] > syms["W2_IMAGE_ROM"]:
        raise PatchError("bank 8 code overlaps the WRAM2 image")
    if syms["Bank8bEnd"] > syms["PICTURE_LUT"]:
        raise PatchError("bank 8 section bank8b overlaps PICTURE_LUT")
    if syms["MAX_THEMES"] != MAX_THEMES:
        raise PatchError("MAX_THEMES mismatch between dx.asm and dx_patch.py")
    if syms["ROM_THEMES"] != ROM_THEMES or syms["SLOT_MAP"] != SLOT_MAP or syms["MP_SETS"] != MP_SETS:
        raise PatchError("ROM_THEMES / SLOT_MAP mismatch between dx.asm and dx_patch.py")
    if (syms["AREA_THEME"] & 0xFF or syms["METAPAL"] & 0xFF or syms["THEME_BG_ROM"] & 0xFF
            or syms["PORTRAIT_POOL"] & 0xFF or (syms["RT_SLOT"] & 0xFF) + ROM_THEMES > 0x100
            or (syms["MP_IDX"] & 0xFF) + ROM_THEMES > 0x100 or syms["METAPAL"] & 0x7F):
        raise PatchError("bank 8 theme tables must be page aligned (MapTheme / Slot index them by low byte)")
    if (syms["W2_IMAGE_ROM"] + syms["W2_IMAGE_LEN"] > syms["PICTURE_LUT"]
            or syms["PICTURE_LUT"] + 256 > syms["PICTURE_FIX"] or syms["PICTURE_FIX"] + 256 > syms["LUT_TITLE_ROM"]
            or syms["LUT_TITLE_ROM"] + 256 > syms["LUT_LOGO_ROM"]
            or syms["LUT_LOGO_ROM"] + 256 > syms["BRAND_TILES"]
            or syms["BRAND_TILES"] + syms["BRAND_TILES_LEN"] > syms["BRAND_CELLS"] or syms["BRAND_CELLS"] + 256 > syms["AREA_THEME"]
            or syms["AREA_THEME"] + 512 > syms["METAPAL"] or syms["METAPAL"] + 128 * MP_SETS > syms["THEME_BG_ROM"]
            or syms["THEME_BG_ROM"] + 64 * ROM_THEMES > syms["PORTRAIT_POOL"]
            or syms["PORTRAIT_POOL"] + 6 * MAX_PORTRAIT_POOL > syms["RT_SLOT"] or syms["MAX_PORTRAIT_POOL"] != MAX_PORTRAIT_POOL or syms["RT_SLOT"] + ROM_THEMES > syms["MP_IDX"] or syms["MP_IDX"] + ROM_THEMES > syms["HERO_OBJ_ROM"]
            or (syms["HERO_OBJ_ROM"] & 0xFF) + 32 > 0x100 or syms["HERO_OBJ_ROM"] + 32 > 0x8000):
        raise PatchError("bank 8 table layout overlap")
    if (syms["CARD_TINT"] & 0xFF or syms["HERO_OBJ_ROM"] + 32 > syms["CARD_TINT"] or syms["CARD_TINT"] + 128 > syms["CARD_UI"]
            or syms["CARD_UI"] >= syms["RUNE_OBJ_COLS"]
            or syms["RUNE_OBJ_COLS"] + 40 > syms["RUNE_BG_COL"]
            or syms["RUNE_BG_COL"] + 8 > syms["RUNE_BG_SLOT"]
            or syms["RUNE_BG_SLOT"] + 1 > syms["RUNE_PAL_ROM"]
            or syms["RUNE_PAL_ROM"] + 8 > syms["RunePalInit"] or syms["RunePalInitEnd"] > syms["GOLD_DIGITS"]
            or syms["GOLD_DIGITS"] + syms["DIGIT_LEN"] > 0x8000
            or syms["DIGIT_LEN"] != 16 * len(GL.DIGIT_TILES)
            or syms["DIGIT_VRAM"] != 0x9000 + 16 * (GL.DIGIT_TILES[0] - 0x100)
            or (syms["BASE_BG"] & 0xFF) + 64 > 0x100 or syms["HR_CARD"] != GL.CARD_NUMBER_HRAM):
        raise PatchError("bank 8 card tint / gold digit layout")
    if (syms["SCENE_LUTS"] & 0xFF or syms["PICTURE_FIX"] + 256 > syms["SCENE_LUTS"]
            or syms["SCENE_LUTS"] + 256 * MAX_SCENE_LUTS > syms["LUT_TITLE_ROM"]
            or syms["LUT_LOGO_ROM"] + 256 > syms["SCENES"] or syms["SCENES"] + 256 > syms["SCENE_OBJ"]
            or syms["SCENE_OBJ"] + 0xF0 > syms["BANK_SIG"] or syms["BANK_SIG"] + 7 > syms["BRAND_TILES"]):
        raise PatchError("bank 8 scene table layout overlap")
    if syms["W2bEnd"] > syms["FIRE_OBJ"] or syms["BG_THEMES"] + 64 * MAX_THEMES > syms["UnloadedPal"]:
        raise PatchError(f"WRAM2 section wram2b overlaps BG_THEMES or ends past $E000 ({syms['W2bEnd']:#x})")
    if not (syms["FIRE_OBJ"] + 8 <= syms["RUNE_OBJ_PAL"] and syms["RUNE_OBJ_PAL"] + 8 <= 0xE000):
        raise PatchError("RUNE_OBJ_PAL/RUNE_BG_PAL must sit in $DFF8-$DFFF after FIRE_OBJ")
    if syms["W2CodeEnd"] > syms["OBJPAL"]:
        raise PatchError(f"WRAM2 code too large (ends {syms['W2CodeEnd']:#x})")
    if (syms["ENTRY_TIER"] < syms["ATTR_PROG"] + 0x300 + 6 + 3 or syms["ENTRY_TIER"] + 40 + 1 > syms["W2C_ORG"]
            or (syms["ENTRY_TIER"] & 0xFF) + 41 > 0x100 or syms["W2cEnd"] > syms["LUT_MENU"]):
        raise PatchError(f"WRAM2 section wram2c must sit between the attribute program and LUT_MENU (ends {syms['W2cEnd']:#x})")
    if (syms["REC_TIER"] < syms["INV"] + 64 or syms["REC_TIER"] + 16 > syms["ITEM_CACHE"]
            or syms["ITEM_CACHE"] + syms["FLOOR_SLOTS"] > syms["SLOTG"]
            or (syms["ITEM_CACHE"] & 0xFF) != (syms["ITEM_IDS"] & 0xFF) + 0x20
            or syms["FLOOR_TILES"] + 4 * syms["FLOOR_SLOTS"] > 0x80
            or syms["TIERED"] != 0x80 or syms["TEMPLATE_BASE"] != MON.TEMPLATE_ADDR):
        raise PatchError("REC_TIER / TIERED / TEMPLATE_BASE layout")
    tier_len = (MON.COUNT + 1) // 2
    if syms["Bank2End"] > syms["TIER_TAB"] or syms["TIER_TAB"] + tier_len > 0x8000:
        raise PatchError(f"bank 2 hook ({syms['Bank2End']:#x}) and TIER_TAB overlap or overflow")

    parade_site = GL.PARADE_LCD_ON
    if (parade_site not in GL.GAME_LCD_ON_SITES or parade_site in GL.MAP_LCD_ON_SITES
            or any(a == parade_site[1] and b != parade_site[0] for b, a in GL.GAME_LCD_ON_SITES)
            or syms["PARADE_RET"] != parade_site[1] + 1
            or syms["PARADE_LISTS"] != GL.PARADE_LISTS[1] or syms["PARADE_LEN"] != len(GL.PARADE_LIST_BYTES)
            or (syms["PARADE_LISTS"] + syms["PARADE_LEN"] - 1) >> 8 != syms["PARADE_LISTS"] >> 8
            or syms["PARADE_TAB"] != syms["ENTRY_TIER"]
            or (syms["PARADE_TAB"] & 0xFF) + syms["PARADE_LEN"] + 15 > (syms["ENTRY_TIER"] & 0xFF) + 40
            or syms["PARADE_PAL_ROM"] < syms["GOLD_DIGITS"] + syms["DIGIT_LEN"]
            or syms["PARADE_PAL_ROM"] + syms["PARADE_LEN"] > 0x8000):
        raise PatchError("parade layout: PARADE_RET / PARADE_LISTS / PARADE_TAB / PARADE_PAL_ROM")
    if syms["PICTURE_BANK"] != syms["TITLE_BANK"] or any(b != syms["TITLE_BANK"] for b, _ in GL.TITLE_LCD_ON_SITES):
        raise PatchError("title/picture LCD-on sites must all be in TITLE_BANK (LUTs are copied from bank 8)")
    if (syms["INV"] + 64 > syms["SLOTG"] or syms["ITEM_PAL"] + 64 > syms["INV"] or syms["HR_BACKUP"] + 12 > syms["TEXT_RANGES"]
            or syms["TEXT_RANGES"] + syms["TEXT_RANGES_LEN"] > syms["ITEM_PAL"]):
        raise PatchError("WRAM2 variable layout overlap")

    # 3. LCD-on sites
    unknown = GL.MAP_LCD_ON_SITES - set(GL.GAME_LCD_ON_SITES)
    if unknown:
        raise PatchError(f"MAP_LCD_ON_SITES not in GAME_LCD_ON_SITES: {sorted(unknown)}")
    for sites, rst in ((GL.GAME_LCD_ON_SITES, RST28), (GL.TITLE_LCD_ON_SITES, RST30)):
        for bank, addr in sites:
            # rst $28 is followed by a mode byte that is also a no-op opcode:
            # $00 nop = map screen, $40 ld b,b = text screen (see W2LcdOn)
            if rst == RST30 or (bank, addr) in GL.MAP_LCD_ON_SITES:
                mode = 0x00                  # nop: map screen
            elif (bank, addr) in GL.CARD_LCD_ON_SITES:
                mode = 0x49                  # ld c,c: title card
            elif (bank, addr) in GL.PICTURE_LCD_ON_SITES:
                if bank != syms["PICTURE_BANK"]:
                    raise PatchError("picture LCD-on sites must be in PICTURE_BANK")
                mode = 0x52                  # ld d,d: entrance cutscene
            elif (bank, addr) in GL.BLANK_LCD_ON_SITES:
                mode = 0x5B                  # ld e,e: blank screen
            elif (bank, addr) in GL.MENU_LCD_ON_SITES:
                mode = 0x64                  # ld h,h: start menu
            elif (bank, addr) in GL.DIALOG_LCD_ON_SITES:
                mode = 0x6D                  # ld l,l: dialog (text + side panel)
            elif (bank, addr) in GL.CHAMPION_LCD_ON_SITES:
                mode = 0x7F                  # ld a,a: champion select (text + portraits)
            else:
                mode = 0x40                  # ld b,b: text screen
            off = GL.file_offset(bank, addr)
            pre = original[off - 2:off + 2]
            if not (pre[0] == 0x3E and pre[1] & 0x80 and pre[2:] == b"\xE0\x40"):
                raise PatchError(f"LCD-on site {bank}:{addr:04x}: unexpected bytes {bytes(pre).hex()}")
            put(off, bytes([rst, mode]), f"lcd_on {bank}:{addr:04x}")

    # 4. tables
    t = build_tables(pal_data, bg_cat, obj_cat)
    w2_rom = GL.file_offset(GL.DX_RUNTIME_BANK, syms["W2_IMAGE_ROM"])

    def w2(addr: int, data: bytes, what: str) -> None:
        put(w2_rom + (addr - syms["W2_BASE"]), data, what)

    w2(syms["OBJPAL"], t.objpal, "OBJPAL")
    w2(syms["ENTRY_TIER"], bytes(41), "ENTRY_TIER")
    w2(syms["REC_TIER"], bytes(16) + bytes([0xFE] * syms["FLOOR_SLOTS"]), "REC_TIER/ITEM_CACHE")
    # creature colour tiers per template (bank 2, read by AllocHook): only
    # creatures with variants (rov_palettes.yaml `creatures`)
    cr = creatures(original, pal_data, obj_cat)
    temps = MON.templates(original)
    tier_tab = MON.tier_table(temps, cr.tiers)
    tier_off = GL.file_offset(2, syms["TIER_TAB"])
    if any(b != 0xFF for b in original[tier_off:tier_off + len(tier_tab)]):
        raise PatchError("TIER_TAB overwrites non-free bytes")
    put(tier_off, tier_tab, "TIER_TAB")
    w2(syms["BASE_BG"], t.base_bg, "BASE_BG")
    w2(syms["BASE_OBJ"], t.base_obj, "BASE_OBJ")
    w2(syms["LAST_BGP"], bytes([0xFF, 0xFF, 0xFF, 0xFF, 0x00, t.entrance_theme, 0x00, 0x00]), "vars")   # force first sync + LUT build; CUR_THEME 0, MAP_THEME 0
    w2(syms["UI_THEME"], bytes([t.ui_theme, 0, 0]), "UI_THEME/LIVE")
    w2(syms["SHIP_PAL"], bytes([t.ship_pal, 0, 0, t.first_map, 0xFF]), "SHIP_PAL/SWEEP/MAP_CACHED/HERO_CACHED")
    if syms["HERO_CACHED"] != syms["MAP_CACHED"] + 1:
        raise PatchError("HERO_CACHED must follow MAP_CACHED")
    w2(syms["MENU_OBJ"], t.menu_obj, "MENU_OBJ")
    w2(syms["FIRE_OBJ"], t.fire_obj, "FIRE_OBJ")
    if syms["RUNE_BG_PAL"] != syms["RUNE_OBJ_PAL"] + 5:
        raise PatchError("RUNE_BG_PAL must follow RUNE_OBJ_PAL")
    w2(syms["RUNE_OBJ_PAL"], t.rune_obj_pal + t.rune_bg_pal, "RUNE_OBJ_PAL/RUNE_BG_PAL")
    put(GL.file_offset(GL.DX_RUNTIME_BANK, syms["RUNE_OBJ_COLS"]), t.rune_obj_cols, "RUNE_OBJ_COLS")
    put(GL.file_offset(GL.DX_RUNTIME_BANK, syms["RUNE_BG_COL"]), t.rune_bg_col, "RUNE_BG_COL")
    put(GL.file_offset(GL.DX_RUNTIME_BANK, syms["RUNE_BG_SLOT"]), bytes([t.rune_bg_slot]), "RUNE_BG_SLOT")
    put(GL.file_offset(GL.DX_RUNTIME_BANK, syms["RUNE_PAL_ROM"]), t.rune_obj_pal + t.rune_bg_pal, "RUNE_PAL_ROM")
    if len(t.text_ranges) > syms["TEXT_RANGES_LEN"]:
        raise PatchError(f"text_screen + champion_screen ranges: {len(t.text_ranges)} bytes > {syms['TEXT_RANGES_LEN']}")
    w2(syms["TEXT_RANGES"], t.text_ranges, "TEXT_RANGES")
    w2(syms["ITEM_PAL"], t.item_pal, "ITEM_PAL")
    w2(syms["LUT_MENU"], t.lut_menu, "LUT_MENU")
    w2(syms["FLAT_BG"], t.flat_bg, "FLAT_BG")
    put(GL.file_offset(GL.DX_RUNTIME_BANK, syms["PICTURE_LUT"]), t.picture_lut, "PICTURE_LUT")
    put(GL.file_offset(GL.DX_RUNTIME_BANK, syms["PICTURE_FIX"]), t.picture_fix, "PICTURE_FIX")
    w2(syms["BG_THEMES"], t.bg_themes, "BG_THEMES")
    put(GL.file_offset(GL.DX_RUNTIME_BANK, syms["AREA_THEME"]), t.area_theme, "AREA_THEME")
    put(GL.file_offset(GL.DX_RUNTIME_BANK, syms["THEME_BG_ROM"]), t.theme_bg_rom, "THEME_BG_ROM")
    put(GL.file_offset(GL.DX_RUNTIME_BANK, syms["RT_SLOT"]), t.rt_slot, "RT_SLOT")
    put(GL.file_offset(GL.DX_RUNTIME_BANK, syms["MP_IDX"]), t.mp_idx, "MP_IDX")
    # scenes: per-site theme / picture LUT / OBJ palette 0, and the bank signatures
    # SceneHook uses to map the caller's bank back (byte at $4001 of banks 1-7)
    if syms["MAX_SCENE_LUTS"] != MAX_SCENE_LUTS:
        raise PatchError("MAX_SCENE_LUTS mismatch between dx.asm and dx_patch.py")
    if t.scene_luts:
        put(GL.file_offset(GL.DX_RUNTIME_BANK, syms["SCENE_LUTS"]), t.scene_luts, "SCENE_LUTS")
    put(GL.file_offset(GL.DX_RUNTIME_BANK, syms["SCENES"]), t.scenes, "SCENES")
    if t.scene_obj:
        put(GL.file_offset(GL.DX_RUNTIME_BANK, syms["SCENE_OBJ"]), t.scene_obj, "SCENE_OBJ")
    sig = bytes(original[b * 0x4000 + 1] for b in range(1, 8))
    if len(set(sig)) != 7:
        raise PatchError(f"ROM banks 1-7 are not told apart by their byte at $4001 ({sig.hex()})")
    put(GL.file_offset(GL.DX_RUNTIME_BANK, syms["BANK_SIG"]), sig, "BANK_SIG")
    put(GL.file_offset(GL.DX_RUNTIME_BANK, syms["HERO_OBJ_ROM"]), t.hero_obj, "HERO_OBJ_ROM")
    # portrait tiles where hair and a hat share a shade: shade remaps (GL.PORTRAIT_REMAPS)
    for h, table, keep in GL.PORTRAIT_REMAPS:
        if bytes(original[h.offset:h.offset + len(h.preimage)]) != h.preimage:
            raise PatchError(f"{h.name} at {h.offset:#x}: unexpected original bytes")
        put(h.offset, remap_tiles(h.preimage, table, keep), h.name)
    # parked ship: its shade-2 edges join the dark outline (shade 3) so the shared surface
    # water palette keeps shade 2 for the waves (GL.SHIP_OUTLINE_REMAPS)
    for h, table, keep in GL.SHIP_OUTLINE_REMAPS:
        if bytes(original[h.offset:h.offset + len(h.preimage)]) != h.preimage:
            raise PatchError(f"{h.name} at {h.offset:#x}: unexpected original bytes")
        put(h.offset, remap_tiles(h.preimage, table, keep), h.name)
    # talk-dialog portrait colours (bank 8 DlgPortrait8 from SceneHook)
    if (syms["PORTRAIT_TAB"] < syms["PARADE_PAL_ROM"] + syms["PARADE_LEN"]
            or syms["PORTRAIT_TAB"] + 1 + 8 * MAX_DIALOG_PORTRAITS > 0x8000
            or syms["HERO_OBJ_ROM"] + 32 > syms["PORTRAIT_SLOTS"] or syms["PORTRAIT_SLOTS"] + 128 > syms["CARD_TINT"]
            or (syms["PORTRAIT_SLOTS"] & 0xFF) + 128 > 0x100
            or syms["DLG_RET"] != GL.TALK_DIALOG_SITE[1] + 1 or GL.TALK_DIALOG_SITE[0] != 0
            or GL.TALK_DIALOG_SITE not in GL.DIALOG_LCD_ON_SITES):
        raise PatchError("PORTRAIT_TAB / DLG_RET layout")
    if len(t.dlg_portraits) > 1 and t.portrait_pal != syms["PORTRAIT_PAL"]:
        raise PatchError("dialog_portraits: the portrait tiles' palette is not PORTRAIT_PAL")
    put(GL.file_offset(GL.DX_RUNTIME_BANK, syms["PORTRAIT_TAB"]), t.dlg_portraits, "PORTRAIT_TAB")
    put(GL.file_offset(GL.DX_RUNTIME_BANK, syms["PORTRAIT_POOL"]), t.portrait_pool, "PORTRAIT_POOL")
    put(GL.file_offset(GL.DX_RUNTIME_BANK, syms["PORTRAIT_SLOTS"]), t.portrait_slots, "PORTRAIT_SLOTS")
    # title-card tints and the gold side-panel digits (bank 8, SceneHook)
    put(GL.file_offset(GL.DX_RUNTIME_BANK, syms["CARD_TINT"]), t.card_tint, "CARD_TINT")
    put(GL.file_offset(GL.DX_RUNTIME_BANK, syms["CARD_UI"]), bytes([(syms["BASE_BG"] + 8 * t.card_ui) & 0xFF]), "CARD_UI")
    put(GL.file_offset(GL.DX_RUNTIME_BANK, syms["GOLD_DIGITS"]), gold_digits(original), "GOLD_DIGITS")
    plan = parade_plan(original, cr)
    put(GL.file_offset(GL.DX_RUNTIME_BANK, syms["PARADE_PAL_ROM"]), plan.pal, "PARADE_PAL_ROM")
    # natural creature colours (bank 9: NatPrep9 / NatLcd9 / ParadePage9, creatures.py model)
    hram_free = {a + i for a, n in GL.FREE_HRAM for i in range(n)}
    hr_used = {syms[k] for k in ("HR_DISPATCH", "HR_LCDMODE", "HR_SLOTG", "HR_CGB", "PARADE_LIST", "PARADE_ON")}
    nat_tabs = [("NAT_KEY_CLASS", cr.key_class), ("NAT_TIERS", cr.class_tiers), ("NAT_TPL", cr.tpl),
                ("NAT_FB", cr.fallback), ("NAT_COL", cr.class_col), ("NAT_PARADE", plan.colors),
                ("NAT_PLIST", plan.plist), ("NAT_FOLK", bytes([cr.folk, cr.ship])), ("NAT_NPC", cr.npc[:64]),
                ("NAT_SURF", nat_surf(bg_cat))]
    nat_hr = [syms[k] for k in ("NAT_DIRTY", "PARADE_CUR", "PARADE_STEP", "PARADE_TGT")]
    sig9 = syms["BANK9_SIG"]
    if (syms["Bank9End"] > syms["NAT_KEY_CLASS"] or any(syms[k] & 0xFF for k, _ in nat_tabs)
            or syms["BANK9_SIG_ADDR"] != 0x4001 or syms["BANK9_ORG"] != 0x4000
            or sig9 in sig or sig9 == rom[0x4000 * 8 + 1] or rom[0x4000 * 9 + 1] != sig9
            or syms["NAT_FIRST"] != CR.FIRST_PAL or syms["NAT_LAST"] != CR.LAST_PAL
            or syms["NORMAL_TYPES"] != MON.NORMAL_TYPES or syms["FLOOR_TYPES"] != CR.FLOOR_TYPES
            or syms["AREA_LIST"] != CR.LIST_ADDR or syms["SYNC_MODE"] != 8
            or set(nat_hr) - hram_free or set(nat_hr) & hr_used or len(set(nat_hr)) != 4 or syms["HELPER"] <= max(nat_hr)
            or syms["NAT_NEED"] != 0xD100 or syms["NAT_PH"] != 0xD140 or syms["NAT_SZ"] != 0xD180
            or syms["NAT_SIG"] + 19 > syms["NAT_NEED"] or syms["NAT_ORD"] + 17 > syms["NAT_N"]
            or len(cr.names) + 1 > 0x40 or len(cr.tpl) > 256 or len(plan.colors) != 64 * 5 or len(plan.plist) != 16 * 5
            or any(p not in range(syms["NAT_FIRST"], syms["NAT_LAST"] + 1) for p in plan.loads[0])):
        raise PatchError("natural colour layout: bank 9 / NAT_* / BANK9_SIG")
    end = syms["NAT_SURF"] + ROM_THEMES
    for (k, data), nxt in zip(nat_tabs, [syms[k] for k, _ in nat_tabs[1:]] + [end]):
        if syms[k] + len(data) > nxt or nxt > 0x8000:
            raise PatchError(f"{k}: {len(data)} bytes overflow")
        put(GL.file_offset(9, syms[k]), data, k)
    # champion faces (bank 3 hook HeroGfx3, mirrored at the same address in bank 9)
    hero3 = next(sec for sec in sections if sec.name == "bank3_hero")
    if (syms["HeroGfx3"] != 0x7F60 or syms["HeroGfx3End"] > 0x8000 or syms["HERO_DX"] + 4 * GL.HERO_GFX_LEN > syms["NAT_KEY_CLASS"]
            or syms["XPrioEnd"] > syms["HERO_DX"] or syms["X_BANK"] in (1, 2, 3)):
        raise PatchError("hero faces / XPrio layout")
    put(GL.file_offset(9, syms["HeroGfx3"]), bytes(hero3.data), "HeroGfx3 (bank 9 mirror)")
    put(GL.file_offset(9, syms["HERO_DX"]), hero_faces(original), "HERO_DX")
    if (syms["HERO_ATK_SRC"] != GL.HERO_ATK_GFX[1] or syms["HERO_ATK_DX"] < syms["HERO_DX"] + 4 * GL.HERO_GFX_LEN
            or syms["HERO_ATK_DX"] + 4 * GL.HERO_ATK_LEN > syms["NAT_KEY_CLASS"] or syms["HERO_ATK_DX"] & 0xFF):
        raise PatchError("HERO_ATK_DX layout")
    put(GL.file_offset(9, syms["HERO_ATK_DX"]),
        hero_faces(original, GL.HERO_ATK_GFX, GL.HERO_ATK_LEN, GL.HERO_ATK_FACE_BOX), "HERO_ATK_DX")
    bk_src = (GL.PEOPLE_GFX[0], GL.PEOPLE_GFX[1] + ((0x52 & 0x3E) >> 1) * 128)
    if (syms["BK_GFX_SRC"] != bk_src[1] or syms["BK_DX"] < syms["HERO_ATK_DX"] + 4 * GL.HERO_ATK_LEN
            or syms["BK_DX"] + 128 > syms["NAT_KEY_CLASS"]):
        raise PatchError("BK_DX layout")
    put(GL.file_offset(9, syms["BK_DX"]),
        hero_faces(original, bk_src, 128, (((0, 10), (5, 11)),)), "BK_DX")
    w2(syms["SLOTPAL"], bytes([t.metapal[0]] * 16), "SLOTPAL")
    put(GL.file_offset(GL.DX_RUNTIME_BANK, syms["LUT_TITLE_ROM"]), t.lut_title, "LUT_TITLE_ROM")
    if syms["HERO_BG"] != syms["LUT_GAME"]:
        raise PatchError("HERO_BG must sit in the unused LUT_GAME entries $00-$1F")
    w2(syms["LUT_GAME"], t.hero_bg + t.lut_game[32:], "LUT_GAME (+HERO_BG in unused $00-$1F)")
    lut_logo = bytearray(t.lut_logo)
    brand_tiles, brand_cells = (b"", [])
    if brand:
        try:
            brand_tiles, brand_cells = BR.build(brand)
        except BR.BrandingError as e:
            raise PatchError(f"branding: {e}") from None
        if int(brand.get("first_tile", 0xA0)) != 0xA0:
            raise PatchError("branding first_tile must be $A0 (dx.asm BRAND_VRAM)")
        if len(brand_tiles) > syms["BRAND_TILES_LEN"]:
            raise PatchError("branding tiles exceed BRAND_TILES_LEN")
        bg_names = P.names(pal_data, "bg_palettes")
        set_by: dict[int, str] = {}
        for _row, _col, tile, pal in brand_cells:
            if set_by.setdefault(tile, pal) != pal:
                raise PatchError(f"branding tile {tile:#x} used with two palettes")
            lut_logo[tile] = _index(bg_names, pal, "branding")
    cells = bytearray()
    for row, col, tile, _pal in brand_cells:
        addr = 0x9800 + 32 * row + col
        cells += bytes([addr & 0xFF, addr >> 8, tile])
    cells += b"\0\0"
    put(GL.file_offset(GL.DX_RUNTIME_BANK, syms["BRAND_TILES"]),
        brand_tiles + bytes(syms["BRAND_TILES_LEN"] - len(brand_tiles)), "BRAND_TILES")
    put(GL.file_offset(GL.DX_RUNTIME_BANK, syms["BRAND_CELLS"]), bytes(cells), "BRAND_CELLS")
    put(GL.file_offset(GL.DX_RUNTIME_BANK, syms["LUT_LOGO_ROM"]), bytes(lut_logo), "LUT_LOGO_ROM")
    w2(syms["LUT"], t.lut_game, "LUT")
    put(GL.file_offset(GL.DX_RUNTIME_BANK, syms["METAPAL"]), t.metapal, "METAPAL")

    # 5. header
    rom[0x143] = 0x80                     # CGB enhanced, DMG compatible
    rom[0x148] = GL.DX_ROM_SIZE_CODE
    out = rom_utils.fix_global_checksum(rom_utils.fix_header_checksum(bytes(rom)))
    return out, syms
