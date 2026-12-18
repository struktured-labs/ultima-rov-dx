"""Playtest QA round 2 (player bot issues #5, #7-#11).

#5  CGB double speed: the 256-iteration CPU delay and the frame-delay callers of the
    LY-145 wait run at original speed again.
#7  trolls in three colours: intended variant tiers (checked against the templates).
#8  the ghost ($04) in 1_5C: $12/$3E are dragon tails, not thrown blades.
#9  both 3-part Abyss dragons ($00/$06 heads, $10/$3C body, $12/$3E tails) are red.
#10 Black Knight visor holes filled on CGB; the DMG path must restore bank 1 from bank 0.
#11 ending throne room: the kneeling champion's sword is steel grey.
"""
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "src"))
sys.path.insert(0, str(ROOT / "scripts"))

try:
    import yaml
except ImportError:  # pragma: no cover
    yaml = None

from ultima_rov_dx import creatures as CR  # noqa: E402
from ultima_rov_dx import game_layout as GL  # noqa: E402
from ultima_rov_dx import monsters as M  # noqa: E402

ROM = ROOT / "rom" / "Ultima - Runes of Virtue (USA).gb"


def _inputs():
    load = lambda n: yaml.safe_load((ROOT / "palettes" / n).read_text())  # noqa: E731
    return load("rov_palettes.yaml"), load("obj_categories.yaml")


@unittest.skipUnless(ROM.is_file() and yaml is not None, "original ROM not present")
class Round2TablesTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.pal, cls.cat = _inputs()
        cls.temps = M.templates(ROM.read_bytes())
        cls.cr = CR.build(cls.pal, cls.cat, cls.temps)

    def test_7_troll_three_colours_are_rom_variant_tiers(self):
        trolls = [t for t in self.temps if t.key == 0x22]
        by_tier = {}
        for t in trolls:
            by_tier.setdefault(self.cr.tpl[t.index] & 0x3F and (self.cr.tpl[t.index] >> 6), []).append(t.damage)
        self.assertEqual(len(self.pal["creatures"]["troll"]["variants"]), 2)
        tiers = {t.name: self.cr.tpl[t.index] >> 6 for t in trolls}
        for name in ("A24", "B1A", "B1E", "A1E", "B1F"):
            self.assertEqual(tiers[name], 0, name)            # 1-2 damage: mossy green-grey
        for name in ("B1D", "B17", "A13"):
            self.assertEqual(tiers[name], 1, name)            # 15-17 damage: slate blue
        for name in ("A12", "A41", "B16"):
            self.assertEqual(tiers[name], 2, name)            # 25 damage: rust red

    def test_8_9_dragon_parts_share_the_dragon_class(self):
        cr = self.cr
        dragon = cr.cls("dragon")
        for k in (0x00, 0x06, 0x10, 0x12, 0x3C, 0x3E):
            self.assertEqual(cr.class_of_key(k), dragon, hex(k))
        items = set(self.cat["ids"]["item"])
        self.assertFalse(items & {0x10, 0x12, 0x3C, 0x3E})
        self.assertNotIn("sea_serpent", self.pal["creatures"])
        # $12 / $3E are missile templates like the dragon body parts $10 / $3C (HP 1, damage 7)
        parts = {t.key: (t.hp, t.damage) for t in self.temps if t.key in (0x10, 0x12, 0x3C, 0x3E)}
        self.assertEqual(set(parts.values()), {(1, 7)})


@unittest.skipUnless(ROM.is_file() and yaml is not None, "original ROM not present")
class Round2RomTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        import build_dx
        from ultima_rov_dx import dx_patch
        from ultima_rov_dx.sm83asm import assemble
        cls.original = ROM.read_bytes()
        cls.out = build_dx.build(cls.original, build_dx.load_inputs())
        _, cls.syms = assemble([("dx.asm", dx_patch._asm_source())])

    def _call(self, off):
        self.assertEqual(self.out[off], 0xCD, hex(off))
        return self.out[off + 1] | self.out[off + 2] << 8

    def test_5_double_speed_timing_hooks(self):
        s = self.syms
        self.assertEqual(self.original[0x0739:0x073E], bytes.fromhex("af3d20fdc9"))
        self.assertEqual(self.out[0x0739], 0xC3)
        self.assertEqual(self.out[0x073A] | self.out[0x073B] << 8, s["Delay256"])
        for off in (0x137C, 0x1506, 0x1867, 0x19FD, GL.file_offset(1, 0x5367), GL.file_offset(1, 0x540E)):
            self.assertEqual(self.original[off:off + 3], bytes.fromhex("cddc02"), hex(off))
            self.assertEqual(self._call(off), s["WaitNextLy91"], hex(off))
        # rst $38 padding: wait while LY == $91, then the original wait
        self.assertEqual(self.out[0x38:0x40], bytes.fromhex("f044fe9128fa") + bytes([0x18]) + bytes([0xDD]))
        self.assertEqual(self.out[0x1D:0x20], bytes.fromhex("c3dc02"))

    def test_10_black_knight_visor_filled_and_dmg_bank_restored_from_bank0(self):
        s = self.syms
        self.assertEqual(self._call(0x2969), s["BkGfx0"])
        src = GL.file_offset(*GL.PEOPLE_GFX) + ((0x52 & 0x3E) >> 1) * 128
        self.assertEqual(s["BK_GFX_SRC"], GL.PEOPLE_GFX[1] + ((0x52 & 0x3E) >> 1) * 128)
        old = self.original[src:src + 128]
        new = self.out[GL.file_offset(9, s["BK_DX"]):GL.file_offset(9, s["BK_DX"]) + 128]
        filled = 0
        for i in range(0, 128, 2):
            self.assertEqual(new[i + 1], old[i + 1])             # hi plane unchanged
            added = new[i] & ~old[i]
            self.assertEqual(new[i] & old[i], old[i])
            self.assertEqual(added & (old[i] | old[i + 1]), 0)   # only transparent pixels filled
            filled += bin(added).count("1")
        self.assertGreater(filled, 0)
        self.assertEqual(self.out[src:src + 128], old)           # original tiles (DMG) untouched
        # bank 9 helper: the non-CGB / non-BK exit must not 'ret' after mapping bank 1
        # (the ret would execute bank 1 code and hang DMG loads of the Black Knight areas)
        b9 = GL.file_offset(9, s["BkGfx9"])
        body = self.out[b9:b9 + 0x20]
        self.assertNotIn(bytes.fromhex("3e01ea0021c9"), body)
        self.assertIn(bytes.fromhex("c39029"), body)             # jp $2990: ld a,1; ld [$2100],a; ret
        self.assertEqual(self.out[0x2990:0x2996], bytes.fromhex("3e01ea0021c9"))

    def test_11_throne_sword_palette(self):
        s = self.syms
        self.assertIn("ThroneOam9", s)
        self.assertIn("ThroneObj9", s)
        self.assertEqual(s["THRONE_RET"], 0x4AE4)

    def _boot_to_game(self, cgb):
        try:
            from pyboy import PyBoy
        except ImportError:
            self.skipTest("pyboy not installed")
        import tempfile
        d = tempfile.mkdtemp(dir=ROOT / "tmp")
        rom = Path(d) / "dx.gbc"
        rom.write_bytes(self.out)                                # cgb=False: the DX ROM in DMG mode
        pb = PyBoy(str(rom), window="null", cgb=cgb, sound_emulated=False)
        pb.set_emulation_speed(0)
        gf = 0
        for i in range(9000):
            pb.tick(1, False)
            if pb.frame_count % 150 == 0 and gf == 0:
                pb.button("start", 6)
            gf = gf + 1 if pb.memory[0xFF40] == 0xE7 else 0
            if gf > 300:
                break
        self.assertGreater(gf, 300)
        return pb

    def _warp(self, pb, flag, dest):
        m = pb.memory
        p = m[0xFF91]
        nb = [(p + 1) & 0xFF, (p - 1) & 0xFF, (p + 16) & 0xFF, (p - 16) & 0xFF]
        for d in ("right", "left", "down", "up"):
            for i in range(16):
                m[0xC560 + 2 * i] = nb[i % 4]
                m[0xC561 + 2 * i] = dest
            m[0xD13E] = flag
            pb.button_press(d)
            for i in range(300):
                if i == 20:
                    pb.button_release(d)
                pb.tick(1, False)
                if m[0xD12F] == dest and m[0xFF40] & 0x80 and i > 30:
                    pb.button_release(d)
                    pb.tick(60, False)
                    return True
            pb.button_release(d)
        return False

    def test_10_dmg_black_knight_areas_load(self):
        for dest in (0x04, 0x0B, 0x36):                   # each from a fresh start (warp routes differ)
            pb = self._boot_to_game(False)
            try:
                self.assertTrue(self._warp(pb, 0, dest), f"DMG load of 0_{dest:02X} hung")
                self.assertEqual(pb.memory[0xD12F], dest)
            finally:
                pb.stop(save=False)

    def _slot_palettes(self, pb):
        slot_pal = {}
        for _ in range(90):
            pb.tick(1, False)
            for sidx in range(40):
                y, x, tile, attr = (pb.memory[0xFE00 + 4 * sidx + k] for k in range(4))
                if 0 < y < 160 and 0 < x < 168 and tile >= 0x80:
                    slot_pal.setdefault(pb.memory[0xC580 + (tile - 0x80) // 8] & 0xFE, set()).add(attr & 7)
        return slot_pal

    def _obj_palettes(self, pb):
        m = pb.memory
        cols = []
        for p in range(8):
            row = []
            for c in range(4):
                m[0xFF6A] = p * 8 + c * 2
                lo = m[0xFF6B]
                m[0xFF6A] = p * 8 + c * 2 + 1
                hi = m[0xFF6B]
                v = lo | hi << 8
                row.append(tuple(((v >> s) & 31) for s in (0, 5, 10)))
            cols.append(row)
        return cols

    def test_8_9_sprite_colours_in_1_5c_and_1_65(self):
        pb = self._boot_to_game(True)
        try:
            def enc(hexs):
                return [(int(h[0:2], 16) >> 3, int(h[2:4], 16) >> 3, int(h[4:6], 16) >> 3) for h in hexs]
            ghost = enc(["E0F0F8", "88A8D0", "283858"])
            dragon = enc(["F8C070", "C83820", "380808"])
            self.assertTrue(self._warp(pb, 1, 0x5C))
            slot_pal = self._slot_palettes(pb)          # also lets the palettes settle after the warp
            pals = self._obj_palettes(pb)
            self.assertIn(0x04, slot_pal, "ghost not on screen in 1_5C")
            for p in slot_pal[0x04]:
                self.assertEqual(pals[p][1:], ghost)
        finally:
            pb.stop(save=False)
        pb = self._boot_to_game(True)
        try:
            self.assertTrue(self._warp(pb, 1, 0x65))
            slot_pal = self._slot_palettes(pb)          # also lets the palettes settle after the warp
            pals = self._obj_palettes(pb)
            loaded = {pb.memory[0xC580 + b] & 0xFE for b in range(8)}
            self.assertTrue({0x00, 0x06, 0x10, 0x12, 0x3C, 0x3E} <= loaded, [hex(k) for k in loaded])
            drawn = [k for k in (0x00, 0x06, 0x10, 0x12, 0x3C, 0x3E) if k in slot_pal]
            self.assertGreaterEqual(len(drawn), 3)
            for k in drawn:
                for p in slot_pal[k]:
                    self.assertEqual(pals[p][1:], dragon, hex(k))
        finally:
            pb.stop(save=False)


if __name__ == "__main__":
    unittest.main()
