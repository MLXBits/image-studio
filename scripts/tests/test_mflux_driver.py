"""Tests for Resources/mflux_driver.py's FLUX adapters, using a fake mflux package.

The fake records what the driver asks of mflux, so the tests pin the CLI parity the
driver promises (model resolution, per-mode generate kwargs) and the one-resident-model
class switch, without weights or MLX.
"""

from __future__ import annotations

import importlib.util
import os
import shutil
import sys
import tempfile
import unittest
from pathlib import Path

DRIVER = Path(__file__).resolve().parents[2] / "Resources" / "mflux_driver.py"

FILES = {
    "cli/defaults/defaults.py": '''
def model_choices():
    from mflux.models.common.config.model_config import AVAILABLE_MODELS
    return tuple(AVAILABLE_MODELS)
''',
    "models/common/config/__init__.py": '''
class ModelConfig:
    @staticmethod
    def from_name(model_name):
        return {"from_name": model_name}
''',
    "models/common/config/model_config.py": '''
AVAILABLE_MODELS = {key: object() for key in [
    "flux2-klein-4b", "flux2-klein-9b", "flux2-klein-base-4b", "flux2-klein-base-9b",
    "flux3-image-klein", "flux3-image-klein-base", "qwen-image-2.1",
]}
''',
    "models/common/resolution/config_resolution.py": '''
class ConfigResolution:
    calls = []

    @staticmethod
    def resolve_restricted(model_name, registry_key, model_path=None, extra_keys=(), base_model=None):
        call = {"model_name": model_name, "registry_key": registry_key, "model_path": model_path,
                "extra_keys": tuple(extra_keys), "base_model": base_model}
        ConfigResolution.calls.append(call)
        return call
''',
}

VARIANTS = '''
class _Base:
    def __init__(self, model_config=None, model_path=None, **kwargs):
        self.model_config = model_config
        self.model_path = model_path
        self.kwargs = kwargs
        self.text_encoder = object()
        self.prompt_cache = {{}}

    def generate_image(self, **kwargs):
        return (type(self).__name__, kwargs)

    def {encode}(self, *args, **kwargs):
        return (type(self).__name__, "encoded")


class {txt2img}(_Base):
    pass


class {edit}(_Base):
    pass
'''


def write_fake_mflux(site: Path) -> None:
    files = dict(FILES)
    files["models/flux2/variants/__init__.py"] = VARIANTS.format(
        txt2img="Flux2Klein", edit="Flux2KleinEdit", encode="_encode_prompt_pair"
    )
    files["models/flux3/variants/__init__.py"] = VARIANTS.format(
        txt2img="Flux3Klein", edit="Flux3KleinEdit", encode="_encode_prompt"
    )
    root = site / "mflux"
    for path, source in files.items():
        target = root / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(source)
    for folder in [root, *[p for p in root.rglob("*") if p.is_dir()]]:
        init = folder / "__init__.py"
        if not init.exists():
            init.touch()


def import_driver():
    # The driver re-points fd 1 at stderr when imported; put stdout back for the runner.
    saved = os.dup(1)
    try:
        spec = importlib.util.spec_from_file_location("mflux_driver_under_test", DRIVER)
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        return module
    finally:
        os.dup2(saved, 1)
        os.close(saved)
        sys.stdout = sys.__stdout__


class FluxDriverTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.site = Path(tempfile.mkdtemp())
        write_fake_mflux(cls.site)
        cls.saved_path = list(sys.path)
        cls.saved_modules = {name: mod for name, mod in sys.modules.items() if name.split(".")[0] == "mflux"}
        for name in cls.saved_modules:
            del sys.modules[name]
        sys.path.insert(0, str(cls.site))
        cls.driver = import_driver()
        from mflux.models.common.resolution.config_resolution import ConfigResolution

        cls.resolution = ConfigResolution

    @classmethod
    def tearDownClass(cls):
        sys.path[:] = cls.saved_path
        for name in [n for n in sys.modules if n.split(".")[0] == "mflux"]:
            del sys.modules[name]
        sys.modules.update(cls.saved_modules)
        shutil.rmtree(cls.site)

    def setUp(self):
        self.resolution.calls.clear()

    def construct(self, family, model, base_model):
        return self.driver._construct_model(
            {"family": family, "model": model, "base_model": base_model, "lora_paths": [], "lora_scales": []}
        )

    # MARK: - Model resolution matches each FLUX CLI

    def test_a_repo_resolves_against_the_generation_with_the_named_base(self):
        cases = [
            ("flux2", "org/my-klein-tune", "flux2-klein-9b", "flux2-klein-4b", "Flux2Klein",
             ("flux2-klein-9b", "flux2-klein-base-4b", "flux2-klein-base-9b")),
            ("flux3", "mflux-community/flux-3-image-klein-mflux-q8", "flux3-image-klein", "flux3-image-klein",
             "Flux3Klein", ("flux3-image-klein-base",)),
        ]
        for family, repo, base, default_key, cls, siblings in cases:
            with self.subTest(family=family):
                self.resolution.calls.clear()
                model = self.construct(family, repo, base)
                self.assertEqual(type(model).__name__, cls)
                self.assertEqual(model.model_path, repo)
                self.assertEqual(self.resolution.calls, [{
                    "model_name": repo, "registry_key": default_key, "model_path": repo,
                    "extra_keys": siblings, "base_model": base,
                }])

    def test_a_builtin_name_loads_with_no_model_path(self):
        model = self.construct("flux2", "flux2-klein-9b", "flux2-klein-9b")
        self.assertIsNone(model.model_path)
        self.assertIsNone(self.resolution.calls[0]["model_path"])

    def test_an_mflux_with_no_named_base_loads_flux2_by_name_as_before(self):
        # Before 0.19.2, resolve_restricted takes no base_model; FLUX.2 must keep running warm there.
        original = self.resolution.resolve_restricted
        self.resolution.resolve_restricted = staticmethod(lambda model_name, registry_key, model_path=None: None)
        try:
            model = self.construct("flux2", "mflux-community/flux2-klein-9b-mflux-q4", "flux2-klein-9b")
        finally:
            self.resolution.resolve_restricted = original
        self.assertEqual(type(model).__name__, "Flux2Klein")
        self.assertEqual(model.model_config, {"from_name": "mflux-community/flux2-klein-9b-mflux-q4"})
        self.assertIsNone(model.model_path)

    # MARK: - One resident model serves both modes

    def test_the_resident_model_takes_the_class_of_each_requests_mode(self):
        for family, txt2img, edit in [("flux2", "Flux2Klein", "Flux2KleinEdit"), ("flux3", "Flux3Klein", "Flux3KleinEdit")]:
            with self.subTest(family=family):
                model = self.construct(family, f"org/{family}", f"{family}-x")
                run = self.driver._generate_image(model, {"family": family, "image_paths": ["/ref.png"]})
                self.assertEqual(run()[0], edit)
                run = self.driver._generate_image(model, {"family": family})
                self.assertEqual(run()[0], txt2img)

    def test_the_encode_wrapper_survives_a_class_switch_and_restore_uncovers_the_class_method(self):
        model = self.construct("flux3", "org/flux3", "flux3-image-klein")
        warm = self.driver.WarmModel(model, "fp", "flux3", "org/flux3")
        self.assertIn("_encode_prompt", vars(model))
        self.driver._generate_image(model, {"family": "flux3", "image_paths": ["/ref.png"]})
        self.assertIs(model._encode_prompt.__func__, self.driver.WarmModel._native_cache_encode)
        self.assertEqual(model._encode_prompt("a panda"), ("Flux3KleinEdit", "encoded"))
        warm.restore_encode()
        self.assertNotIn("_encode_prompt", vars(model))
        self.assertEqual(model._encode_prompt("a panda"), ("Flux3KleinEdit", "encoded"))

    def test_each_wrapped_family_installs_and_removes_its_wrapper(self):
        for family, (method, wrapper) in self.driver._ENCODE_WRAPPERS.items():
            with self.subTest(family=family):
                model = type("Model", (), {method: lambda self, *a, **k: "orig", "prompt_cache": {}})()
                warm = self.driver.WarmModel(model, "fp", family, "repo")
                self.assertEqual(getattr(model, method), getattr(warm, wrapper))
                warm.restore_encode()
                self.assertNotIn(method, vars(model))

    def test_a_native_cache_miss_after_eviction_reloads_the_encoder_once(self):
        calls = []

        class Model:
            text_encoder = None
            prompt_cache = {}

            def _encode_prompt(self, prompt):
                calls.append(prompt)
                if self.text_encoder is None:
                    raise AttributeError("text encoder evicted")
                return "encoded"

        model = Model()
        warm = self.driver.WarmModel(model, "fp", "flux3", "repo")
        warm.ensure_text_encoder = lambda: setattr(model, "text_encoder", object())
        self.assertEqual(model._encode_prompt("a panda"), "encoded")
        self.assertEqual(calls, ["a panda", "a panda"])

    def test_a_native_prompt_cache_keeps_only_the_most_recently_used_prompts(self):
        limit = self.driver.EMBED_CACHE_LIMIT
        for family in ["flux3", "krea2"]:
            with self.subTest(family=family):
                model = type("Model", (), {"_encode_prompt": lambda s, p: p, "_encode_prompts": lambda s, **k: k})()
                model.prompt_cache = {"kept from load": 0}
                self.driver.WarmModel(model, "fp", family, "repo")
                cache = model.prompt_cache
                self.assertEqual(cache["kept from load"], 0)
                for i in range(limit + 2):
                    cache[f"p{i}"] = i
                    _ = cache["p0"]  # read on every job: stays
                self.assertEqual(len(cache), limit)
                self.assertIn("p0", cache)
                self.assertNotIn("kept from load", cache)
                self.assertNotIn("p1", cache)

    # MARK: - Generate kwargs match each CLI's call

    def kwargs(self, family, **req):
        base = {"family": family, "steps": 4, "height": 512, "width": 768, "guidance": 3.5}
        return self.driver._generate_kwargs({**base, **req}, 7, "a panda")

    def test_a_flux2_text_to_image_run_takes_its_init_image_and_pid(self):
        kwargs = self.kwargs("flux2", image_path="/init.png", image_strength=0.4, pid_decode=True)
        self.assertEqual(kwargs["image_path"], "/init.png")
        self.assertEqual(kwargs["image_strength"], 0.4)
        self.assertTrue(kwargs["pid_decode"])
        self.assertEqual(kwargs["scheduler"], "flow_match_euler_discrete")
        self.assertNotIn("image_paths", kwargs)

    def test_an_edit_takes_its_references_and_no_init_image_or_pid(self):
        for family in ["flux2", "flux3"]:
            with self.subTest(family=family):
                kwargs = self.kwargs(family, image_paths=["/a.png", "/b.png"], image_path="/stale.png", pid_decode=True)
                self.assertEqual(kwargs["image_paths"], ["/a.png", "/b.png"])
                self.assertNotIn("image_path", kwargs)
                self.assertNotIn("image_strength", kwargs)
                self.assertNotIn("pid_decode", kwargs)
                self.assertEqual(kwargs["guidance"], 3.5)

    def test_a_flux3_edit_without_a_size_follows_its_first_reference(self):
        # FLUX 3 edits on the reference whose grid matches the canvas, so the app sends no size and mflux
        # takes the first reference's.
        base = {"family": "flux3", "steps": 4, "guidance": 3.5, "image_paths": ["/a.png", "/b.png"]}
        kwargs = self.driver._generate_kwargs(base, 7, "a panda")
        self.assertIsNone(kwargs["width"])
        self.assertIsNone(kwargs["height"])
        self.assertEqual(kwargs["image_paths"], ["/a.png", "/b.png"])

    def test_a_flux3_run_takes_no_scheduler_init_image_or_pid(self):
        kwargs = self.kwargs("flux3", image_path="/stale.png", pid_decode=True)
        self.assertEqual(
            kwargs,
            {"seed": 7, "prompt": "a panda", "num_inference_steps": 4, "height": 512, "width": 768, "guidance": 3.5},
        )


if __name__ == "__main__":
    unittest.main()
