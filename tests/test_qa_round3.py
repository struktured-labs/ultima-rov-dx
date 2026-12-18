"""Playtest QA round 3 (player bot issues #12-#15 + #11 Mariah throne-room staff).

#12 Parade Skeletons ($1A) & Wisps ($08): crisp DMG-contrast shade 2/3 against pale sky.
#13 Abyss 1_64 sea-serpents (snake A3A): dark teal-slate sea-serpent palette matching DMG contrast.
#14 Character Select & Start Menu portraits: natural warm skin tones + crisp dark outlines for Mariah & Iolo.
#15 Dungeon title card (7:$4619): side-panel hearts ($F4) stay red in BG pal 6 on every dungeon card.
#11 note: Mariah's throne-room staff ($2A + $2E) uses warm wood-brown OBJ pal 1; Iolo's sword ($2E) stays steel grey.
"""
import sys
import tempfile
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


def _luma(hex_col: str) -> float:
    h = hex_col.lstrip("#")
    r, g, b = int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16)
    return 0.299 * r + 0.587 * g + 0.114 * b


def _inputs():
    load = lambda n: yaml.safe_load((ROOT / "palettes" / n).read_text())  # noqa: E731
    return load("rov_palettes.yaml"), load("obj_categories.yaml")


@unittest.skipUnless(ROM.is_file() and yaml is not None, "original ROM not present")
class Round3TablesTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.pal, cls.cat = _inputs()
        cls.temps = M.templates(ROM.read_bytes())
        cls.cr = CR.build(cls.pal, cls.cat, cls.temps)

    def test_12_skeleton_and_wisp_contrast_for_parade(self):
        sk = self.pal["creatures"]["skeleton"]["colors"]
        wi = self.pal["creatures"]["wisp"]["colors"]
        # Both sprites draw their main body/rays in shade 2 -> must match DMG shade-2 darkness (~85)
        self.assertLess(_luma(sk[2]), 115, f"skeleton shade 2 too washed out: {sk[2]}")
        self.assertLess(_luma(sk[3]), 40, f"skeleton shade 3 not dark enough: {sk[3]}")
        self.assertLess(_luma(wi[2]), 115, f"wisp shade 2 too washed out: {wi[2]}")
        self.assertEqual(self.cr.class_of_key(0x08), self.cr.cls("wisp"))
        self.assertNotIn(0x08, self.cat["ids"]["item"])
        plan = CR.parade_plan(self.cr, GL.PARADE_LIST_BYTES)
        self.assertIn("skeleton", plan.pages[3])
        self.assertIn("wisp", plan.pages[4])

    def test_13_abyss_1_64_sea_serpent_contrast(self):
        a3a = self.pal["creatures"]["snake"]["variants"][0]["colors"]
        # Must not be bright orange; shades 1/2/3 must preserve DMG brightness and dark outline
        self.assertLess(_luma(a3a[1]), 190, f"serpent shade 1 too bright: {a3a[1]}")
        self.assertLess(_luma(a3a[2]), 105, f"serpent shade 2 too bright: {a3a[2]}")
        self.assertLess(_luma(a3a[3]), 35, f"serpent shade 3 outline not dark: {a3a[3]}")

    def test_14_hero_portraits_natural_skin_tones(self):
        heroes = {h["name"]: h["portrait"] for h in self.pal["heroes"]}
        for name in ("Mariah", "Iolo", "Dupre", "Shamino"):
            p = heroes[name]
            # Shade 1 = warm natural skin (R > G > B), shade 3 = strong dark outline
            r1, g1, b1 = (int(p[1][i:i + 2], 16) for i in (1, 3, 5))
            self.assertGreater(r1, g1, f"{name} skin shade 1 not warm: {p[1]}")
            self.assertGreater(g1, b1, f"{name} skin shade 1 not warm: {p[1]}")
            self.assertLess(_luma(p[3]), 45, f"{name} portrait outline too light: {p[3]}")
        # Iolo's outline/beard must not be green-dominant
        r3, g3, b3 = (int(heroes["Iolo"][3][i:i + 2], 16) for i in (1, 3, 5))
        self.assertGreater(r3, g3, f"Iolo portrait outline still green: {heroes['Iolo'][3]}")


@unittest.skipUnless(ROM.is_file() and yaml is not None, "original ROM not present")
class Round3RomTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        import build_dx
        from ultima_rov_dx import dx_patch
        from ultima_rov_dx.sm83asm import assemble
        cls.original = ROM.read_bytes()
        cls.out = build_dx.build(cls.original, build_dx.load_inputs())
        _, cls.syms = assemble([("dx.asm", dx_patch._asm_source())])

    def test_15_and_throne_symbols_present(self):
        for sym in ("CardHearts8", "CardHearts9", "ThroneOam9", "ThroneObj9"):
            self.assertIn(sym, self.syms)

    def _boot_to_game(self, cgb, hero_idx=3):
        try:
            from pyboy import PyBoy
        except ImportError:
            self.skipTest("pyboy not installed")
        d = tempfile.mkdtemp(dir=ROOT / "tmp")
        rom = Path(d) / "dx.gbc"
        rom.write_bytes(self.out)
        pb = PyBoy(str(rom), window="null", cgb=cgb, sound_emulated=False)
        pb.set_emulation_speed(0)
        m = pb.memory
        # Advance to char select
        for f in range(4000):
            pb.tick(1, False)
            if f % 120 == 0:
                pb.button("start", 6)
            if f > 300 and (m[0xFF40] & 0x80):
                if any(0x10 in [m[0x9800 + r * 32 + c] for c in range(20)] and
                       0x20 in [m[0x9800 + r * 32 + c] for c in range(20)] for r in range(18)):
                    break
        for _ in range(8):
            if m[0xD133] == hero_idx:
                break
            pb.button("right", 6)
            for _ in range(20):
                pb.tick(1, False)
        pb.button("start", 8)
        gf = 0
        for f in range(6000):
            pb.tick(1, False)
            if f % 150 == 0 and gf == 0:
                pb.button("start", 6)
            gf = gf + 1 if m[0xFF40] == 0xE7 else 0
            if gf > 200:
                break
        self.assertGreater(gf, 200)
        return pb

    def _bg_pal(self, pb, p):
        m = pb.memory
        cols = []
        for c in range(4):
            m[0xFF68] = p * 8 + c * 2
            lo = m[0xFF69]
            m[0xFF68] = p * 8 + c * 2 + 1
            hi = m[0xFF69]
            v = lo | hi << 8
            cols.append(((v & 31), ((v >> 5) & 31), ((v >> 10) & 31)))
        return cols

    def test_15_hatred_title_card_hearts_are_red(self):
        pb = self._boot_to_game(True, hero_idx=3)
        try:
            m = pb.memory
            hit = False
            for d, fr in (("right", 140), ("up", 220), ("left", 160), ("up", 220)):
                pb.button_press(d)
                for _ in range(fr):
                    pb.tick(1, False)
                    if m[0xFF40] == 0x8F:
                        hit = True
                        break
                pb.button_release(d)
                if hit:
                    break
            self.assertTrue(hit, "Cavern of Hatred title card not reached")
            for _ in range(20):
                pb.tick(1, False)
            # Check BG pal 6 has card bg in color 0 and red in color 2 (R >> G, B)
            pal0 = self._bg_pal(pb, 0)
            pal6 = self._bg_pal(pb, 6)
            self.assertEqual(pal6[0], pal0[0], "heart bg must match title card bg")
            r, g, b = pal6[2]
            self.assertGreater(r, 24)
            self.assertLess(g, 8)
            self.assertLess(b, 8)
            # Check side-panel heart tile ($F4) uses attr pal 6 in VRAM bank 1
            bg_base = 0x9C00 if (m[0xFF40] & 0x08) else 0x9800
            scx, scy = m[0xFF43], m[0xFF42]
            rr = (13 + (scy >> 3)) & 31
            cc = (18 + (scx >> 3)) & 31
            self.assertEqual(m[bg_base + rr * 32 + cc], 0xF4)
            old_vbk = m[0xFF4F]
            m[0xFF4F] = 1
            attr = m[bg_base + rr * 32 + cc] & 7
            m[0xFF4F] = old_vbk
            self.assertEqual(attr, 6)
        finally:
            pb.stop(save=False)

    def test_mariah_throne_staff_uses_obj_pal_1(self):
        pb = self._boot_to_game(True, hero_idx=0)
        try:
            m = pb.memory
            self.assertEqual(m[0xD133], 0)
            m[0xD135] = 0xFF
            # Warp to 0_00
            p = m[0xFF91]
            nb = [(p + 1) & 0xFF, (p - 1) & 0xFF, (p + 16) & 0xFF, (p - 16) & 0xFF]
            warped = False
            for d in ("right", "left", "down", "up"):
                for i in range(16):
                    m[0xC560 + 2 * i] = nb[i % 4]
                    m[0xC561 + 2 * i] = 0x00
                m[0xD13E] = 0
                pb.button_press(d)
                for i in range(300):
                    if i == 20:
                        pb.button_release(d)
                    pb.tick(1, False)
                    if m[0xD12F] == 0x00 and (m[0xFF40] & 0x80) and i > 30:
                        warped = True
                        break
                pb.button_release(d)
                if warped:
                    break
            self.assertTrue(warped)
            for _ in range(60):
                pb.tick(1, False)
            pb.button_press("up")
            for _ in range(150):
                pb.tick(1, False)
            pb.button_release("up")
            reached = False
            for f in range(4000):
                pb.tick(1, False)
                if f % 30 == 0:
                    pb.button("a", 4)
                if m[0xFF40] == 0x87 and f > 200:
                    for _ in range(350):
                        pb.tick(1, False)
                    reached = True
                    break
            self.assertTrue(reached, "ending throne room not reached")
            oam_pals = {m[0xFE02 + 4 * i]: (m[0xFE03 + 4 * i] & 7)
                        for i in range(40) if 0 < m[0xFE00 + 4 * i] < 160}
            self.assertEqual(oam_pals.get(0x2A), 1, "Mariah upper staff tile $2A must use OBJ pal 1")
            self.assertEqual(oam_pals.get(0x2E), 1, "Mariah lower staff tile $2E must use OBJ pal 1")
        finally:
            pb.stop(save=False)

    def test_dmg_abyss_1_64_loads_cleanly(self):
        pb = self._boot_to_game(False, hero_idx=3)
        try:
            m = pb.memory
            p = m[0xFF91]
            nb = [(p + 1) & 0xFF, (p - 1) & 0xFF, (p + 16) & 0xFF, (p - 16) & 0xFF]
            warped = False
            for d in ("right", "left", "down", "up"):
                for i in range(16):
                    m[0xC560 + 2 * i] = nb[i % 4]
                    m[0xC561 + 2 * i] = 0x64
                m[0xD13E] = 1
                pb.button_press(d)
                for i in range(300):
                    if i == 20:
                        pb.button_release(d)
                    pb.tick(1, False)
                    if m[0xD12F] == 0x64 and m[0xD13E] == 1 and (m[0xFF40] & 0x80) and i > 30:
                        warped = True
                        break
                pb.button_release(d)
                if warped:
                    break
            self.assertTrue(warped, "DMG load of Abyss 1_64 failed")
        finally:
            pb.stop(save=False)


if __name__ == "__main__":
    unittest.main()
