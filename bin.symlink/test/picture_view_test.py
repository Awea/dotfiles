# Tests of picture-view: the view model, the PNG cache, the Kitty frames and the input.
# Run: picture-view-python -I bin.symlink/test/picture_view_test.py
# (python3 with Pillow also works).

import base64
import importlib.machinery
import importlib.util
import io
import json
import os
import shutil
import stat
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from PIL import Image

SCRIPT = Path(__file__).resolve().parent.parent / "picture-view"
_loader = importlib.machinery.SourceFileLoader("picture_view", str(SCRIPT))
_spec = importlib.util.spec_from_loader("picture_view", _loader)
pv = importlib.util.module_from_spec(_spec)
_loader.exec_module(pv)

IMG = (1568, 4762)
AREA = (1000, 600)


def args(*extra):
    return (*IMG, *AREA, *extra)


class ViewTest(unittest.TestCase):
    def test_start_view_fits_width(self):
        self.assertEqual(pv.start_view(*IMG, *AREA), pv.View(1000 / 1568, 0, 0))

    def test_start_view_small_picture_is_native_and_centred(self):
        v = pv.start_view(400, 300, *AREA)
        self.assertEqual(v.scale, 1)
        self.assertEqual((v.x, v.y), (-300, -150))

    def test_zoom_at_keeps_the_point(self):
        v = pv.start_view(*IMG, *AREA)
        before = (v.x + 500 / v.scale, v.y + 300 / v.scale)
        w = pv.zoom_at(v, 1.25, 500, 300, *IMG, *AREA)
        after = (w.x + 500 / w.scale, w.y + 300 / w.scale)
        self.assertAlmostEqual(w.scale, v.scale * 1.25)
        self.assertAlmostEqual(before[0], after[0], delta=1e-6)
        self.assertAlmostEqual(before[1], after[1], delta=1e-6)

    def test_zoom_limits(self):
        v = pv.start_view(*IMG, *AREA)
        for _ in range(50):
            v = pv.zoom_at(v, 1.25, 500, 300, *IMG, *AREA)
        self.assertEqual(v.scale, 4)
        for _ in range(50):
            v = pv.zoom_at(v, 1 / 1.25, 500, 300, *IMG, *AREA)
        self.assertAlmostEqual(v.scale, 600 / 4762)
        self.assertAlmostEqual(pv.min_scale(*IMG, *AREA), 600 / 4762)

    def test_pan_stops_at_the_edges(self):
        v = pv.start_view(*IMG, *AREA)
        s = v.scale
        far = pv.pan(v, 10**6, 10**6, *IMG, *AREA)
        self.assertAlmostEqual(far.x, 1568 - 1000 / s)
        self.assertAlmostEqual(far.y, 4762 - 600 / s)
        back = pv.pan(far, -(10**6), -(10**6), *IMG, *AREA)
        self.assertEqual((back.x, back.y), (0, 0))

    def test_crop_box_at_start(self):
        v = pv.start_view(*IMG, *AREA)
        box, dest, offset = pv.crop_box(v, *IMG, *AREA)
        self.assertEqual(box, (0, 0, 1568, round(600 / v.scale)))
        self.assertEqual(dest, (1000, 600))
        self.assertEqual(offset, (0, 0))

    def test_crop_box_of_a_centred_picture(self):
        v = pv.start_view(400, 300, *AREA)
        box, dest, offset = pv.crop_box(v, 400, 300, *AREA)
        self.assertEqual((box, dest, offset), ((0, 0, 400, 300), (400, 300), (300, 150)))

    def test_whole_view_shows_all(self):
        v = pv.whole_view(*IMG, *AREA)
        self.assertAlmostEqual(v.scale, 600 / 4762)
        self.assertAlmostEqual(v.y, 0)


def size_of(path):
    with Image.open(path) as im:
        return im.size


def fake(path, body):
    path.write_text("#!/bin/sh\n" + body)
    path.chmod(path.stat().st_mode | stat.S_IEXEC)
    return str(path)


class PngTest(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.tmp)
        self.cache = self.tmp / "cache"
        self.log = self.tmp / "log"
        self.png = self.tmp / "made.png"
        Image.new("RGB", (8, 4), "white").save(self.png)
        self.env = dict(os.environ)
        os.environ["PICTURE_VIEW_CACHE"] = str(self.cache)
        self.said = []

    def tearDown(self):
        os.environ.clear()
        os.environ.update(self.env)

    def status(self, text):
        self.said.append(text)

    def mmd(self, name="flow.mmd"):
        p = self.tmp / name
        p.write_text("flowchart TD\n  a --> b\n")
        return p

    def test_a_transparent_picture_is_put_on_white(self):
        clear = self.tmp / "clear.png"
        Image.new("RGBA", (4, 2), (0, 0, 0, 0)).save(clear)
        img = pv.load(clear)
        self.addCleanup(img.close)
        self.assertEqual(img.mode, "RGB")
        self.assertEqual(img.getpixel((0, 0)), (255, 255, 255))

    def test_a_picture_with_no_alpha_keeps_its_colours(self):
        red = self.tmp / "red.png"
        Image.new("RGB", (4, 2), (200, 10, 10)).save(red)
        img = pv.load(red)
        self.addCleanup(img.close)
        self.assertEqual(img.getpixel((1, 1)), (200, 10, 10))

    def test_png_passes_through(self):
        self.assertEqual(pv.png_for(self.png, self.status), self.png)
        self.assertFalse(self.cache.exists() and any(self.cache.iterdir()))

    def test_jpeg_opens_without_conversion(self):
        jpg = self.tmp / "photo.JPEG"
        Image.new("RGB", (8, 4), "red").save(jpg, format="JPEG")
        os.environ["MMDC_BIN"] = fake(self.tmp / "mmdc", f'echo mmdc >> "{self.log}"\n')
        os.environ["MCAT_BIN"] = fake(self.tmp / "mcat", f'echo mcat >> "{self.log}"\n')
        self.assertEqual(pv.png_for(jpg, self.status), jpg)
        self.assertFalse(self.log.exists())

    def test_mmd_uses_mmdc_and_caches(self):
        os.environ["MMDC_BIN"] = fake(
            self.tmp / "mmdc",
            f'echo "$@" >> "{self.log}"\n'
            'while [ $# -gt 0 ]; do [ "$1" = -o ] && out=$2; shift; done\n'
            f'cp "{self.png}" "$out"\n',
        )
        src = self.mmd()
        first = pv.png_for(src, self.status)
        second = pv.png_for(src, self.status)
        self.assertEqual(first, second)
        self.assertEqual(first.parent, self.cache)
        self.assertTrue(first.name.endswith("-mmdc.png"))
        self.assertEqual(size_of(first), (8, 4))
        lines = self.log.read_text().splitlines()
        self.assertEqual(len(lines), 1)
        self.assertIn("-s 3 -b white", lines[0])
        self.assertEqual(self.said[0], "Rendering the diagram")

    def test_mmd_falls_back_to_mcat(self):
        os.environ["MMDC_BIN"] = str(self.tmp / "no-such-mmdc")
        os.environ["MCAT_BIN"] = fake(
            self.tmp / "mcat", f'echo "$@" >> "{self.log}"\ncat "{self.png}"\n'
        )
        src = self.mmd()
        out = pv.png_for(src, self.status)
        self.assertTrue(out.name.endswith("-mcat.png"))
        self.assertEqual(size_of(out), (8, 4))
        self.assertEqual(self.log.read_text().split(), ["-o", "image", str(src)])

    def test_svg_goes_to_mcat(self):
        os.environ["MCAT_BIN"] = fake(self.tmp / "mcat", f'cat "{self.png}"\n')
        svg = self.tmp / "logo.svg"
        svg.write_text("<svg/>")
        self.assertTrue(pv.png_for(svg, self.status).name.endswith("-mcat.png"))

    def test_failed_render_leaves_no_cache_file(self):
        os.environ["MMDC_BIN"] = fake(
            self.tmp / "mmdc",
            'while [ $# -gt 0 ]; do [ "$1" = -o ] && out=$2; shift; done\n'
            'printf half > "$out"\necho "Parse error on line 2" >&2\nexit 1\n',
        )
        with self.assertRaises(pv.ConvertError) as caught:
            pv.png_for(self.mmd(), self.status)
        self.assertIn("Parse error on line 2", str(caught.exception))
        self.assertEqual(list(self.cache.glob("*.png")), [])

    def test_a_failed_render_shows_the_error_with_no_stack_trace(self):
        os.environ["MMDC_BIN"] = fake(
            self.tmp / "mmdc",
            "cat >&2 <<'E'\n"
            "\n"
            "Error: Parse error on line 3:\n"
            "...raph TD  A-->  B[[[\n"
            "---------------------^\n"
            "Expecting 'TAGEND', 'STR', got 'SQS'\n"
            "Parser.parseError (https://x.invalid/mermaid/chunk.mjs:1523:21)\n"
            "    at #evaluate (file:///nix/store/x/ExecutionContext.js:402:19)\n"
            "    at async renderMermaid (file:///nix/store/x/index.js:480:22)\n"
            "E\nexit 1\n",
        )
        with self.assertRaises(pv.ConvertError) as caught:
            pv.png_for(self.mmd(), self.status)
        self.assertEqual(
            str(caught.exception).splitlines(),
            ["mmdc could not render flow.mmd:", "Error: Parse error on line 3:", "...raph TD  A-->  B[[[",
             "---------------------^", "Expecting 'TAGEND', 'STR', got 'SQS'"],
        )

    def test_a_kill_during_a_render_leaves_no_temp_file(self):
        os.environ["MMDC_BIN"] = fake(self.tmp / "mmdc", "exit 0\n")

        def killed(cmd, **kw):
            Path(cmd[cmd.index("-o") + 1]).write_bytes(b"half")
            raise SystemExit(1)

        with mock.patch.object(pv.subprocess, "run", killed), self.assertRaises(SystemExit):
            pv.png_for(self.mmd(), self.status)
        self.assertEqual(list(self.cache.iterdir()), [])

    def test_a_phone_jpeg_turns_as_its_exif_says(self):
        jpg = self.tmp / "phone.jpg"
        exif = Image.Exif()
        exif[0x0112] = 6  # Orientation: turn 90 degrees clockwise to show.
        Image.new("RGB", (8, 4), "red").save(jpg, format="JPEG", exif=exif)
        self.assertEqual(pv.load(jpg).size, (4, 8))

    def test_a_heic_with_no_heif_plugin_tells_what_to_install(self):
        heic = self.tmp / "photo.heic"
        heic.write_bytes(b"\0\0\0\x18ftypheic")
        with mock.patch.object(pv, "HEIF", False), self.assertRaises(ValueError) as caught:
            pv.load(heic)
        self.assertIn("pillow-heif", str(caught.exception))

    def test_a_missing_file_is_a_message_in_the_pane(self):
        with self.assertRaises(pv.ConvertError) as caught:
            pv.prepare(self.tmp / "gone.png", RenderScreen())
        self.assertEqual(str(caught.exception), f"no such file: {self.tmp / 'gone.png'}")

    def test_prepare_measures_the_pane_again_after_the_render(self):
        os.environ["MMDC_BIN"] = fake(
            self.tmp / "mmdc",
            'while [ $# -gt 0 ]; do [ "$1" = -o ] && out=$2; shift; done\n'
            f'cp "{self.png}" "$out"\n',
        )
        screen = RenderScreen()
        pv.prepare(self.mmd(), screen)
        self.assertEqual(screen.said, ["text Rendering the diagram …", "measure"])


class RenderScreen:
    def __init__(self):
        self.said = []

    def text(self, lines):
        self.said.append("text " + " ".join(lines))

    def measure(self):
        self.said.append("measure")


class TerminalTest(unittest.TestCase):
    def test_kitty_frame_chunks(self):
        payload = bytes(range(256)) * 40
        frame = pv.kitty_frame(payload, 80, 23)
        self.assertTrue(frame.startswith(b"\x1b[?2026h"))
        self.assertTrue(frame.endswith(b"\x1b[?2026l"))
        parts = frame.split(b"\x1b_G")[1:]
        self.assertEqual(len(parts), 4)
        self.assertTrue(parts[0].startswith(b"a=T,f=100,i=1,q=2,C=1,c=80,r=23,m=1;"))
        self.assertTrue(parts[1].startswith(b"m=1;"))
        self.assertTrue(parts[3].startswith(b"m=0;"))
        data = b"".join(p.split(b";", 1)[1].split(b"\x1b\\")[0] for p in parts)
        self.assertEqual(base64.b64decode(data), payload)
        self.assertTrue(all(len(p.split(b";", 1)[1].split(b"\x1b\\")[0]) <= 4096 for p in parts))

    def test_kitty_frame_replaces_the_other_image_after_it_shows(self):
        frame = pv.kitty_frame(b"png", 80, 23, image_id=2, drop=1, extra=b"STATUS")
        self.assertIn(b"\x1b_Ga=T,f=100,i=2,q=2,C=1,c=80,r=23,m=0;", frame)
        self.assertTrue(frame.endswith(b"\x1b_Ga=d,d=I,i=1,q=2\x1b\\STATUS\x1b[?2026l"))
        self.assertLess(frame.index(b"i=2"), frame.index(b"a=d"))

    def test_parse_input_mouse_and_keys(self):
        data = b"\x1b[<64;10;5M\x1b[<65;1;1M\x1b[<0;3;4M\x1b[<32;4;4M\x1b[<0;4;4mq\x1b[A"
        self.assertEqual(
            pv.parse_input(data)[0],
            [
                ("scroll_up", 9, 4),
                ("scroll_down", 0, 0),
                ("press", 2, 3),
                ("drag", 3, 3),
                ("release", 3, 3),
                ("key", ord("q"), 0),
                ("up", 0, 0),
            ],
        )

    def test_parse_input_other_keys(self):
        self.assertEqual(
            pv.parse_input(b"\x1b[B\x1b[C\x1b[D+-=0fgGhjklx")[0],
            [("down", 0, 0), ("right", 0, 0), ("left", 0, 0)]
            + [("key", ord(c), 0) for c in "+-=0fgGhjkl"],
        )

    def test_parse_input_wheel_with_modifiers(self):
        data = b"\x1b[<68;1;1M\x1b[<69;1;1M\x1b[<66;1;1M\x1b[<67;1;1M\x1b[<72;5;6M\x1b[<73;5;6M\x1b[<80;5;6M"
        self.assertEqual(
            [e[0] for e in pv.parse_input(data)[0]],
            ["scroll_left", "scroll_right", "scroll_left", "scroll_right", "zoom_in", "zoom_out", "zoom_in"],
        )
        self.assertEqual(pv.parse_input(b"\x1b[<72;5;6M")[0][0][1:], (4, 5))

    def test_parse_input_lone_escape_is_quit(self):
        self.assertEqual(pv.parse_input(b"\x1b", final=True), ([("key", 27, 0)], b""))

    def test_parse_input_keeps_a_lone_escape_at_the_end_for_the_next_read(self):
        self.assertEqual(pv.parse_input(b"q\x1b"), ([("key", ord("q"), 0)], b"\x1b"))

    def test_parse_input_keeps_a_split_mouse_sequence(self):
        events, rest = pv.parse_input(b"\x1b[<32;40;1")
        self.assertEqual((events, rest), ([], b"\x1b[<32;40;1"))
        self.assertEqual(pv.parse_input(rest + b"0M"), ([("drag", 39, 9)], b""))
        events, rest = pv.parse_input(b"\x1b[")
        self.assertEqual((events, rest), ([], b"\x1b["))
        self.assertEqual(pv.parse_input(rest + b"A"), ([("up", 0, 0)], b""))

    def test_parse_input_drops_a_cut_sequence_when_nothing_follows(self):
        self.assertEqual(pv.parse_input(b"\x1b[<32;4", final=True), ([], b""))

    def test_restore_sequence(self):
        self.assertEqual(
            pv.restore(),
            b"\x1b[?2026l\x1b_Ga=d,d=I,i=1,q=2\x1b\\\x1b_Ga=d,d=I,i=2,q=2\x1b\\"
            b"\x1b[?1002l\x1b[?1006l\x1b[?25h\x1b[?1049l",
        )

    def test_cell_size_from_the_pixels_of_the_pane(self):
        self.assertEqual(pv.cell_size(0, ioctl=lambda fd: (30, 100, 1000, 630), ask=lambda fd: None), (10, 21))

    def test_cell_size_asks_the_terminal(self):
        got = pv.cell_size(0, ioctl=lambda fd: (24, 80, 0, 0), ask=lambda fd: b"\x1b[6;22;11t")
        self.assertEqual(got, (11, 22))

    def test_cell_size_fallback(self):
        self.assertEqual(pv.cell_size(0, ioctl=lambda fd: (24, 80, 0, 0), ask=lambda fd: None), (10, 20))

    def test_a_pane_with_no_pixel_size_asks_the_cell_size_once(self):
        asked = []

        def ask(fd):
            asked.append(fd)
            return b"\x1b[6;22;11t"

        screen = pv.Screen(0, "a.png", ioctl=lambda fd: (24, 80, 0, 0), ask=ask)
        screen.measure()
        self.assertEqual((screen.cw, screen.ch, len(asked)), (11, 22, 1))


class Screen:
    cw, ch, area = 10, 20, AREA


class ApplyTest(unittest.TestCase):
    def setUp(self):
        self.img = Image.new("RGB", IMG)
        self.addCleanup(self.img.close)
        self.view = pv.zoom_at(pv.start_view(*IMG, *AREA), 2, 500, 300, *IMG, *AREA)

    def test_a_drag_moves_the_picture_with_the_pointer(self):
        v, drag = pv.apply(("press", 10, 10), self.view, self.img, Screen, None)
        v, drag = pv.apply(("drag", 5, 7), v, self.img, Screen, drag)
        self.assertAlmostEqual(v.x, self.view.x + 50 / v.scale)
        self.assertAlmostEqual(v.y, self.view.y + 60 / v.scale)
        self.assertEqual(drag, (5, 7, True))
        self.assertEqual(pv.apply(("release", 5, 7), v, self.img, Screen, drag), (v, None))

    def test_a_press_and_a_release_in_one_cell_is_a_click(self):
        v, drag = pv.apply(("press", 10, 10), self.view, self.img, Screen, None)
        self.assertEqual(v, self.view)
        self.assertTrue(pv.is_click(("release", 10, 10), drag))

    def test_the_end_of_a_drag_is_not_a_click(self):
        v, drag = pv.apply(("press", 10, 10), self.view, self.img, Screen, None)
        v, drag = pv.apply(("drag", 11, 10), v, self.img, Screen, drag)
        v, drag = pv.apply(("drag", 10, 10), v, self.img, Screen, drag)
        self.assertFalse(pv.is_click(("release", 10, 10), drag))

    def test_a_release_with_no_press_is_not_a_click(self):
        self.assertFalse(pv.is_click(("release", 10, 10), None))
        self.assertFalse(pv.is_click(("key", ord("q"), 0), (10, 10, False)))

    def test_the_wheel_scrolls_three_rows(self):
        down = pv.apply(("scroll_down", 5, 5), self.view, self.img, Screen, None)[0]
        self.assertEqual(down.scale, self.view.scale)
        self.assertAlmostEqual(down.y, self.view.y + 60 / self.view.scale)
        up = pv.apply(("scroll_up", 5, 5), down, self.img, Screen, None)[0]
        self.assertAlmostEqual(up.y, self.view.y)
        right = pv.apply(("scroll_right", 5, 5), self.view, self.img, Screen, None)[0]
        self.assertAlmostEqual(right.x, self.view.x + 60 / self.view.scale)

    def test_alt_wheel_zooms_at_the_pointer(self):
        v = pv.apply(("zoom_in", 30, 10), self.view, self.img, Screen, None)[0]
        self.assertEqual(v, pv.zoom_at(self.view, 1.25, 305, 210, *IMG, *AREA))
        w = pv.apply(("zoom_out", 30, 10), self.view, self.img, Screen, None)[0]
        self.assertEqual(w, pv.zoom_at(self.view, 1 / 1.25, 305, 210, *IMG, *AREA))

    def test_a_drag_without_a_press_does_nothing(self):
        self.assertEqual(pv.apply(("drag", 5, 7), self.view, self.img, Screen, None), (self.view, None))

    def test_q_and_esc_quit(self):
        for key in (ord("q"), 27):
            self.assertIsNone(pv.apply(("key", key, 0), self.view, self.img, Screen, None)[0])

    def test_g_and_shift_g_go_to_the_top_and_the_bottom(self):
        top = pv.apply(("key", ord("g"), 0), self.view, self.img, Screen, None)[0]
        bottom = pv.apply(("key", ord("G"), 0), self.view, self.img, Screen, None)[0]
        self.assertEqual(top.y, 0)
        self.assertAlmostEqual(bottom.y, IMG[1] - AREA[1] / self.view.scale)

    def test_zero_and_f(self):
        self.assertEqual(pv.apply(("key", ord("0"), 0), self.view, self.img, Screen, None)[0], pv.start_view(*IMG, *AREA))
        self.assertEqual(pv.apply(("key", ord("f"), 0), self.view, self.img, Screen, None)[0], pv.whole_view(*IMG, *AREA))


ME = "block:me"
SRC = "block:src"
ME_RECT = [0.5, 0, 0.5, 1]
SRC_RECT = [0, 0, 0.5, 1]


def session_view(*leaves):
    """A session.view JSON: one window with another pane, and one window with the leaves."""

    def window(items):
        return {"layers": [{"layout": {"split": "h", "children": [{"block_id": b, "rect": r} for b, r in items]}}]}

    return {"windows": [window([("block:far", [0, 0, 1, 1])]), window(leaves)]}


class LayoutTest(unittest.TestCase):
    def test_wide_picture_wants_bottom(self):
        self.assertTrue(pv.wants_bottom(4000, 1000, *AREA, ME_RECT, SRC_RECT))

    def test_tall_picture_stays_on_the_side(self):
        self.assertFalse(pv.wants_bottom(*IMG, *AREA, ME_RECT, SRC_RECT))

    def test_near_tie_stays_on_the_side(self):
        # The bottom fit 0.3 is larger than the side fit 0.294, by less than 10 %.
        self.assertFalse(pv.wants_bottom(3400, 1000, *AREA, ME_RECT, SRC_RECT))

    def test_source_pane_is_the_left_neighbour(self):
        view = session_view((SRC, SRC_RECT), (ME, ME_RECT))
        self.assertEqual(pv.source_pane(view, ME), (SRC, SRC_RECT, ME_RECT))

    def test_source_pane_in_a_stack_matches_top_and_height(self):
        me = [0.5, 0.4, 0.5, 0.6]
        view = session_view(("block:top", [0, 0, 1, 0.4]), (SRC, [0, 0.4, 0.5, 0.6]), (ME, me))
        self.assertEqual(pv.source_pane(view, ME), (SRC, [0, 0.4, 0.5, 0.6], me))

    def test_no_source_when_left_pane_has_another_height(self):
        view = session_view((SRC, [0, 0, 0.5, 0.5]), ("block:low", [0, 0.5, 0.5, 0.5]), (ME, ME_RECT))
        self.assertIsNone(pv.source_pane(view, ME))

    def test_no_source_when_alone_or_unknown(self):
        self.assertIsNone(pv.source_pane(session_view((ME, [0, 0, 1, 1])), ME))
        self.assertIsNone(pv.source_pane(session_view((SRC, SRC_RECT), (ME, ME_RECT)), "block:none"))
        self.assertIsNone(pv.source_pane({}, ME))


class FakeRex:
    """Records each argv, and answers like rex: session.view gives the layout, block
    inspect gives the session. fail is an exception to raise once, at the first call."""

    def __init__(self, fail=None):
        self.calls = []
        self.fail = fail

    def __call__(self, argv, **kw):
        self.calls.append(argv)
        if self.fail:
            e, self.fail = self.fail, None
            raise e
        out = "{}"
        if argv[2:4] == ["api", "call"]:
            out = json.dumps(session_view((SRC, SRC_RECT), (ME, ME_RECT)))
        elif argv[2:4] == ["block", "inspect"]:
            out = json.dumps({"session_id": "session:from-block"})
        return subprocess.CompletedProcess(argv, 0, out, "")


ENV = {"REX_BLOCK": ME, "REX_SESSION": "session:s"}


class PlaceTest(unittest.TestCase):
    def test_place_moves_a_wide_picture_below(self):
        rex = FakeRex()
        self.assertTrue(pv.place((4000, 1000), AREA, ENV, rex))
        self.assertEqual(rex.calls[-1], ["rex", "--autostart=false", "block", "move", ME, "below", SRC, "-s", "session:s"])

    def test_place_keeps_a_tall_picture(self):
        rex = FakeRex()
        self.assertFalse(pv.place(IMG, AREA, ENV, rex))
        self.assertFalse(any("move" in argv for argv in rex.calls))

    def test_place_without_rex_block_does_nothing(self):
        rex = FakeRex()
        self.assertFalse(pv.place((4000, 1000), AREA, {}, rex))
        self.assertEqual(rex.calls, [])

    def test_place_reads_the_session_of_the_block(self):
        rex = FakeRex()
        self.assertTrue(pv.place((4000, 1000), AREA, {"REX_BLOCK": ME, "REX_BIN": "/x/rex"}, rex))
        self.assertEqual(rex.calls[0], ["/x/rex", "--autostart=false", "block", "inspect", ME, "--json"])
        self.assertEqual(json.loads(rex.calls[1][-1]), {"session_id": "session:from-block"})
        self.assertEqual(rex.calls[-1][-2:], ["-s", "session:from-block"])

    def test_place_survives_rex_failure(self):
        for err in (FileNotFoundError("rex"), subprocess.TimeoutExpired("rex", 2)):
            self.assertFalse(pv.place((4000, 1000), AREA, ENV, FakeRex(fail=err)))

    def test_place_survives_a_failed_call(self):
        def failing(argv, **kw):
            self.assertTrue(kw.get("check"))
            raise subprocess.CalledProcessError(1, argv, "", "boom")

        self.assertFalse(pv.place((4000, 1000), AREA, ENV, failing))


class ResizeTest(unittest.TestCase):
    def test_wait_resize_ends_when_the_size_changes(self):
        sizes = iter([(20, 80, 0, 0), (20, 80, 0, 0), (10, 160, 0, 0)])
        self.assertTrue(pv.wait_resize(0, (20, 80, 0, 0), size=lambda fd: next(sizes), pause=0))

    def test_wait_resize_gives_up(self):
        self.assertFalse(pv.wait_resize(0, (20, 80, 0, 0), size=lambda fd: (20, 80, 0, 0), pause=0))


class FakeClip:
    """A fake subprocess.run: it keeps the argv, the options and the PNG of each call."""

    def __init__(self, fail=None):
        self.calls, self.fail = [], fail

    def __call__(self, argv, **kw):
        png = kw.get("input")
        if argv[0] == "osascript":
            png = Path(argv[-1]).read_bytes()
        self.calls.append((argv, kw, png))
        if self.fail:
            raise self.fail
        return subprocess.CompletedProcess(argv, 0)


def which(*found):
    return lambda name: f"/bin/{name}" if name in found else None


class CopyTest(unittest.TestCase):
    def test_xclip_on_x11(self):
        clip = FakeClip()
        note = pv.copy_png(b"PNG", {"DISPLAY": ":1"}, call=clip, platform="linux", which=which("xclip", "wl-copy"))
        self.assertEqual(note, "Copied the PNG to the clipboard")
        argv, kw, png = clip.calls[0]
        self.assertEqual(argv, ["xclip", "-selection", "clipboard", "-target", "image/png", "-in"])
        self.assertEqual(png, b"PNG")
        # xclip serves the clipboard after picture-view quits, and no pipe waits for it.
        self.assertTrue(kw["start_new_session"])
        self.assertEqual((kw["stdout"], kw["stderr"]), (subprocess.DEVNULL, subprocess.DEVNULL))

    def test_wl_copy_on_wayland(self):
        clip = FakeClip()
        pv.copy_png(b"PNG", {"WAYLAND_DISPLAY": "wayland-0"}, call=clip, platform="linux", which=which("xclip", "wl-copy"))
        self.assertEqual(clip.calls[0][0], ["wl-copy", "--type", "image/png"])
        self.assertTrue(clip.calls[0][1]["start_new_session"])

    def test_xclip_on_wayland_with_no_wl_copy(self):
        clip = FakeClip()
        pv.copy_png(b"PNG", {"WAYLAND_DISPLAY": "wayland-0"}, call=clip, platform="linux", which=which("xclip"))
        self.assertEqual(clip.calls[0][0][0], "xclip")

    def test_osascript_on_macos_reads_a_file(self):
        clip = FakeClip()
        note = pv.copy_png(b"PNG", {}, call=clip, platform="darwin", which=which("osascript"))
        self.assertEqual(note, "Copied the PNG to the clipboard")
        argv, _, png = clip.calls[0]
        self.assertEqual(argv[0], "osascript")
        self.assertIn("«class PNGf»", " ".join(argv))
        self.assertEqual(png, b"PNG")
        self.assertFalse(Path(argv[-1]).exists())

    def test_no_clipboard_tool(self):
        clip = FakeClip()
        note = pv.copy_png(b"PNG", {}, call=clip, platform="linux", which=which())
        self.assertEqual(note, "Cannot copy: install xclip or wl-clipboard")
        self.assertEqual(clip.calls, [])

    def test_a_failed_copy(self):
        for err in (FileNotFoundError("xclip"), subprocess.TimeoutExpired("xclip", 5), subprocess.CalledProcessError(1, "xclip")):
            note = pv.copy_png(b"PNG", {}, call=FakeClip(err), platform="linux", which=which("xclip"))
            self.assertEqual(note, "Cannot copy: xclip failed")

    def test_an_opaque_png_file_goes_as_it_is(self):
        tmp = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, tmp)
        red = tmp / "red.png"
        Image.new("RGB", (4, 2), (200, 10, 10)).save(red)
        with Image.open(red) as img:
            self.assertEqual(pv.png_bytes(red, img), red.read_bytes())

    def test_a_transparent_png_goes_on_white_as_it_shows(self):
        tmp = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, tmp)
        clear = tmp / "clear.png"
        Image.new("RGBA", (4, 2), (0, 0, 0, 0)).save(clear)
        img = pv.load(clear)
        self.addCleanup(img.close)
        with Image.open(io.BytesIO(pv.png_bytes(clear, img))) as copied:
            self.assertEqual(copied.mode, "RGB")
            self.assertEqual(copied.getpixel((0, 0)), (255, 255, 255))

    def test_another_picture_goes_as_a_png_of_the_view(self):
        tmp = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, tmp)
        jpg = tmp / "photo.jpg"
        Image.new("RGB", (8, 4), "red").save(jpg, format="JPEG")
        img = pv.load(jpg)
        self.addCleanup(img.close)
        data = pv.png_bytes(jpg, img)
        self.assertTrue(data.startswith(b"\x89PNG"))
        self.assertEqual(Image.open(io.BytesIO(data)).size, (8, 4))

    def test_the_status_line_shows_the_note_in_place_of_the_help(self):
        self.assertIn("click copy", pv.status_text("a.mmd", 0.5))
        self.assertEqual(pv.status_text("a.mmd", 0.5, "Copied the PNG to the clipboard"), " a.mmd  50%  Copied the PNG to the clipboard")


class MainTest(unittest.TestCase):
    def test_usage_error(self):
        self.assertEqual(pv.main(["picture-view"]), 2)
        self.assertEqual(pv.main(["picture-view", "a.png", "b.png"]), 2)


if __name__ == "__main__":
    unittest.main()
