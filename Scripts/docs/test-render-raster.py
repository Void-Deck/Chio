#!/usr/bin/env python3
"""Offline regressions for render-raster.py colour blending and cell validation."""

import contextlib
import copy
import importlib.util
import io
import json
from pathlib import Path
import sys
import tempfile
import types
import unittest
from unittest.mock import patch


sys.dont_write_bytecode = True
SCRIPT = Path(__file__).resolve().parent / "render-raster.py"

try:
    import PIL  # noqa: F401
    HAS_PILLOW = True
except ImportError:
    HAS_PILLOW = False
    stub = types.ModuleType("PIL")
    for name in ("Image", "ImageDraw", "ImageFont"):
        setattr(stub, name, types.SimpleNamespace())
    sys.modules["PIL"] = stub


def load_module():
    specification = importlib.util.spec_from_file_location("render_raster", SCRIPT)
    module = importlib.util.module_from_spec(specification)
    specification.loader.exec_module(module)
    return module


raster = load_module()


# Reference OKLab conversion from Bjorn Ottosson's published matrices.
def reference_linear(c):
    return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4


def reference_gamma(c):
    return 12.92 * c if c <= 0.0031308 else 1.055 * c ** (1 / 2.4) - 0.055


def reference_to_lab(rgb):
    r, g, b = (reference_linear(c) for c in rgb)
    l = (0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b) ** (1 / 3)
    m = (0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b) ** (1 / 3)
    s = (0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b) ** (1 / 3)
    return (0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
            1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
            0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)


def reference_from_lab(lab):
    big_l, a, b = lab
    l = (big_l + 0.3963377774 * a + 0.2158037573 * b) ** 3
    m = (big_l - 0.1055613458 * a - 0.0638541728 * b) ** 3
    s = (big_l - 0.0894841775 * a - 1.2914855480 * b) ** 3
    return tuple(reference_gamma(c) for c in (
        4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
        -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
        -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s))


def reference_blend(rgb, backdrop, alpha):
    under, over = reference_to_lab(backdrop), reference_to_lab(rgb)
    return reference_from_lab(tuple(u + (o - u) * alpha for u, o in zip(under, over)))


def color(red, green, blue, **extra):
    return {"red": red, "green": green, "blue": blue, **extra}


def cell(character="x", foreground=None, background=None):
    return {"character": character,
            "foreground": foreground or color(1, 1, 1),
            "background": background or color(0, 0, 0)}


def frame_document(**cell_fields):
    return {"frames": [{"delayMS": 100, "cells": [[cell(**cell_fields)]]}]}


class BlendTests(unittest.TestCase):
    def assertChannels(self, actual, expected, places):
        self.assertEqual(len(actual), 3)
        for got, want in zip(actual, expected):
            self.assertAlmostEqual(got, want, delta=places)

    def test_terminal_background_is_theme_default(self):
        self.assertChannels(raster.TERMINAL_BACKGROUND,
                            (0x1E / 255, 0x22 / 255, 0x2A / 255), 1e-12)

    def test_half_alpha_black_white_is_oklab_midpoint(self):
        # L = 0.5, a = b = 0 gives linear l = m = s = 0.5**3 = 0.125.
        expected = reference_gamma(0.125)
        self.assertAlmostEqual(expected, 0.3889, delta=1e-3)
        for fore, back in (((0, 0, 0), (1, 1, 1)), ((1, 1, 1), (0, 0, 0))):
            result = raster.blended(color(*fore, alpha=0.5), back)
            self.assertChannels(result, (expected,) * 3, 1e-3)

    def test_opaque_returns_channels_exactly(self):
        source = color(0.2, 0.5, 0.9)
        self.assertEqual(tuple(raster.blended(source, (0.7, 0.1, 0.3))), (0.2, 0.5, 0.9))
        self.assertEqual(tuple(raster.blended({**source, "alpha": 1}, (0.7, 0.1, 0.3))),
                         (0.2, 0.5, 0.9))

    def test_transparent_returns_backdrop(self):
        result = raster.blended(color(0.2, 0.5, 0.9, alpha=0), (0.7, 0.1, 0.3))
        self.assertChannels(result, (0.7, 0.1, 0.3), 1e-7)

    def test_red_over_black_is_monotonic_in_alpha(self):
        alphas = (0, 0.1, 0.25, 0.5, 0.75, 0.9, 1)
        reds = [raster.blended(color(1, 0, 0, alpha=a), (0, 0, 0))[0] for a in alphas]
        for lower, higher in zip(reds, reds[1:]):
            self.assertLess(lower, higher)

    def test_matches_published_oklab_reference(self):
        source, backdrop = (0.8, 0.2, 0.1), (0.1, 0.3, 0.6)
        for alpha in (0.3, 0.6):
            result = raster.blended(color(*source, alpha=alpha), backdrop)
            self.assertChannels(result, reference_blend(source, backdrop, alpha), 1e-4)

    def test_is_not_a_linear_srgb_mix(self):
        result = raster.blended(color(0, 0, 0, alpha=0.5), (1, 1, 1))
        self.assertGreater(abs(result[0] - 0.5), 0.05)


class ValidationTests(unittest.TestCase):
    def rejects(self, **cell_fields):
        with self.assertRaises(ValueError):
            raster.frames_from(frame_document(**cell_fields))

    def test_accepts_opaque_and_translucent_srgb(self):
        for extra in ({}, {"alpha": 0}, {"alpha": 0.5}, {"alpha": 1}, {"profile": "sRGB"}):
            document = frame_document(background=color(0.1, 0.2, 0.3, **extra))
            frames, size = raster.frames_from(document)
            self.assertEqual(size, (1, 1))
            self.assertEqual(len(frames), 1)

    def test_rejects_bad_alpha(self):
        for alpha in (-0.01, 1.01, float("nan"), float("inf"), float("-inf"),
                      "0.5", None, True):
            with self.subTest(alpha=alpha):
                self.rejects(background=color(0, 0, 0, alpha=alpha))
                self.rejects(foreground=color(0, 0, 0, alpha=alpha))

    def test_rejects_non_srgb_profile(self):
        for profile in ("displayP3", "P3", "srgb", "", None, 1):
            with self.subTest(profile=profile):
                self.rejects(background=color(0, 0, 0, profile=profile))
                self.rejects(foreground=color(0, 0, 0, profile=profile))

    def test_main_reports_invalid_documents(self):
        for extra in ({"alpha": 2}, {"profile": "displayP3"}):
            with self.subTest(extra=extra), tempfile.TemporaryDirectory() as directory:
                source = Path(directory) / "in.json"
                source.write_text(json.dumps(frame_document(background=color(0, 0, 0, **extra))))
                arguments = ["render-raster.py", str(source), str(Path(directory) / "out.png")]
                with patch.object(sys, "argv", arguments), \
                        contextlib.redirect_stderr(io.StringIO()):
                    with self.assertRaises(SystemExit) as raised:
                        raster.main()
                self.assertNotEqual(raised.exception.code, 0)
                self.assertFalse((Path(directory) / "out.png").exists())


@unittest.skipUnless(HAS_PILLOW, "Pillow is not installed")
class RenderTests(unittest.TestCase):
    FONT = Path("/System/Library/Fonts/Menlo.ttc")
    SYMBOLS = Path("/System/Library/Fonts/Apple Symbols.ttf")

    def test_opaque_document_renders_exact_background(self):
        if not (self.FONT.exists() and self.SYMBOLS.exists()):
            self.skipTest("default fonts are not available")
        from PIL import Image
        document = frame_document(character=" ", background=color(0.2, 0.4, 0.6))
        with tempfile.TemporaryDirectory() as directory:
            source = Path(directory) / "in.json"
            output = Path(directory) / "out.png"
            source.write_text(json.dumps(document))
            with patch.object(sys, "argv", ["render-raster.py", str(source), str(output)]), \
                    contextlib.redirect_stdout(io.StringIO()):
                raster.main()
            with Image.open(output) as image:
                self.assertEqual(image.size, (12, 24))
                self.assertEqual(image.convert("RGB").getpixel((0, 0)), (51, 102, 153))


if __name__ == "__main__":
    unittest.main()
