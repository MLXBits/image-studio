"""Warm-model generation driver for MLXBits Image Studio.

Runs inside the mflux tool venv (interpreter discovered from the
mflux-generate-flux2 shim's shebang) and keeps one model resident between
jobs so back-to-back generations skip the model load. Supports the flux2,
flux3, krea2, ideogram4, z_image, and qwen21 families (one warm model at a
time, fingerprint-keyed).

Protocol: newline-delimited JSON. Requests on stdin (hello, generate, cancel,
unload, ping, quit); events on the *original* stdout (ready, loading, loaded,
progress, image, done, error, unloaded, pong, fatal). fd 1 is re-pointed at
stderr at startup so mflux's own prints and progress bars can never corrupt
the protocol stream — the app shows stderr in the job log instead.
"""

import gc
import json
import os
import queue
import sys
import threading
import time
from collections import OrderedDict
from typing import NamedTuple

# Protocol stream = a private dup of the original stdout. Everything else that
# writes to fd 1 (mflux prints, HF download bars) lands on stderr instead.
_protocol = os.fdopen(os.dup(1), "w", buffering=1)
os.dup2(2, 1)
sys.stdout = sys.stderr

_emit_lock = threading.Lock()
_cancel = threading.Event()
_requests: "queue.Queue[dict]" = queue.Queue()

# Id of the in-flight generate, or None between jobs. A cancel is honoured only
# when it names the running job, so one arriving just after its job finished
# can't abort the next one off the queue.
_state_lock = threading.Lock()
_current_id = None

EMBED_CACHE_LIMIT = 8

# Each family's encode wrapper (see WarmModel): the model method it replaces and the
# WarmModel method that replaces it. Families not listed keep their text encoder
# resident and need no wrapper.
_ENCODE_WRAPPERS = {
    "flux2": ("_encode_prompt_pair", "_flux2_cached_encode"),
    "flux3": ("_encode_prompt", "_native_cache_encode"),
    "krea2": ("_encode_prompts", "_native_cache_encode"),
    "qwen21": ("_encode_prompt", "_qwen21_cached_encode"),
}


class _RecentCache(OrderedDict):
    """A prompt_cache that keeps only the EMBED_CACHE_LIMIT most recently used
    entries. mflux's own is a plain dict that grows by one entry per distinct
    prompt, and a warm model never drops it. A read or a write counts as use; an
    evicted prompt is encoded again through the reload-on-miss wrapper."""

    def __init__(self, entries=()):
        self.limit = EMBED_CACHE_LIMIT
        super().__init__(entries)

    def __getitem__(self, key):
        value = super().__getitem__(key)
        self.move_to_end(key)
        return value

    def __setitem__(self, key, value):
        super().__setitem__(key, value)
        self.move_to_end(key)
        while len(self) > self.limit:
            self.popitem(last=False)


class _FluxFamily(NamedTuple):
    """A FLUX generation's text-to-image and edit classes, and the registry entry its
    CLIs run when --model is omitted. The two classes are built by one initializer, so
    an instance of either holds the same state and only the methods differ (see
    _generate_image). Each pair encodes prompts identically, so the encode wrapper,
    bound to the class that loaded the model, serves both modes."""

    module: str
    txt2img: str
    edit: str
    default_key: str

    def model_class(self, edit):
        import importlib

        return getattr(importlib.import_module(self.module), self.edit if edit else self.txt2img)


_FLUX_FAMILIES = {
    "flux2": _FluxFamily("mflux.models.flux2.variants", "Flux2Klein", "Flux2KleinEdit", "flux2-klein-4b"),
    "flux3": _FluxFamily("mflux.models.flux3.variants", "Flux3Klein", "Flux3KleinEdit", "flux3-image-klein"),
}


def _describe(err):
    """The exception as a traceback's last line names it: `pkg.mod.SomeError: text`.
    The app reads the class name to tell a gated repo or a full disk from the rest."""
    cls = type(err)
    name = cls.__qualname__
    if cls.__module__ not in ("builtins", "__main__"):
        name = f"{cls.__module__}.{name}"
    text = str(err)
    return f"{name}: {text}" if text else name


def emit(obj):
    with _emit_lock:
        try:
            _protocol.write(json.dumps(obj) + "\n")
            _protocol.flush()
        except (BrokenPipeError, ValueError):
            os._exit(0)  # parent is gone


class WarmModel:
    """A resident model plus the machinery that makes text-encoder eviction
    safe. flux2 gets a driver-side embedding cache (its encoder has none);
    krea2 and flux3 rely on their native prompt_cache, bounded by _RecentCache,
    with a reload-on-miss wrapper. ideogram4's encoder config is weight-layout-dependent, so its TE
    is never evicted (its native prompt_cache still skips re-encodes). qwen21
    gets a driver-side cache keyed by prompt and reference pixels (mflux caches
    only reference-free prompts), so seed rolls of an edit skip the encoder too."""

    def __init__(self, model, fingerprint, family, model_path):
        self.model = model
        self.fingerprint = fingerprint
        self.family = family
        self.model_path = model_path
        self.embed_cache = OrderedDict()
        # qwen21: drop the encoder as soon as the job's one prompt is encoded.
        self.evict_after_encode = False
        self._encode_method, wrapper = _ENCODE_WRAPPERS.get(family, (None, None))
        if self._encode_method is not None:
            self._orig_encode = getattr(model, self._encode_method)
            setattr(model, self._encode_method, getattr(self, wrapper))
        if wrapper == "_native_cache_encode":
            # The native cache is the only one these families have; keep it bounded.
            model.prompt_cache = _RecentCache(model.prompt_cache)

    def restore_encode(self):
        """Deletes the instance-level encode wrapper, which uncovers the class's
        method again, so no cycle keeps the model (and its weights) alive after the
        driver drops its reference."""
        if self._encode_method is not None:
            delattr(self.model, self._encode_method)

    def _flux2_cached_encode(self, *, prompt, negative_prompt, guidance):
        import mlx.core as mx

        key = (prompt, negative_prompt if (guidance or 0) > 1.0 else None)
        hit = self.embed_cache.get(key)
        if hit is not None:
            self.embed_cache.move_to_end(key)
            return hit
        self.ensure_text_encoder()
        result = self._orig_encode(prompt=prompt, negative_prompt=negative_prompt, guidance=guidance)
        mx.eval(*[r for r in result if r is not None])
        self.embed_cache[key] = result
        while len(self.embed_cache) > EMBED_CACHE_LIMIT:
            self.embed_cache.popitem(last=False)
        return result

    def _native_cache_encode(self, *args, **kwargs):
        """Krea 2's and FLUX 3's encoders check their prompt_cache before
        touching the text encoder, so cached prompts survive eviction for free;
        a cache miss with the encoder gone fails, and we reload + retry."""
        try:
            return self._orig_encode(*args, **kwargs)
        except Exception:
            if self.model.text_encoder is not None:
                raise
            self.ensure_text_encoder()
            return self._orig_encode(*args, **kwargs)

    def _qwen21_cached_encode(self, prompt, images):
        import hashlib

        import mlx.core as mx

        # The edit encoder reads the references, so they are part of the key.
        refs = tuple((im.size, im.mode, hashlib.blake2b(im.tobytes(), digest_size=16).digest()) for im in images)
        key = (prompt, refs)
        hit = self.embed_cache.get(key)
        if hit is not None:
            self.embed_cache.move_to_end(key)
            if self.evict_after_encode:
                self.evict_text_encoder()  # still resident from an earlier keep-policy job
            return hit
        self.ensure_text_encoder()
        result = self._orig_encode(prompt, images)
        # mflux also keeps reference-free prompts in its own unbounded prompt_cache;
        # ours is in front of it and bounded, so drop the duplicate.
        self.model.prompt_cache.pop(prompt, None)
        mx.eval(*result)
        self.embed_cache[key] = result
        while len(self.embed_cache) > EMBED_CACHE_LIMIT:
            self.embed_cache.popitem(last=False)
        if self.evict_after_encode:
            self.evict_text_encoder()
        return result

    def _reload_qwen21_text_encoder(self):
        # Through mflux's own loader: it normalizes the text-encoder keys, which the
        # generic single-component path below does not.
        from mflux.models.common.resolution.path_resolution import PathResolution
        from mflux.models.qwen21.model.qwen21_text_encoder.text_encoder import QwenImage21TextEncoder
        from mflux.models.qwen21.qwen21_initializer import Qwen21Initializer
        from mflux.models.qwen21.weights.qwen_image21_weight_definition import QwenImage21WeightDefinition

        class TextEncoderOnly(QwenImage21WeightDefinition):
            @staticmethod
            def get_components():
                return [c for c in QwenImage21WeightDefinition.get_components() if c.name == "text_encoder"]

        root = PathResolution.resolve(self.model_path, QwenImage21WeightDefinition.get_download_patterns())
        self.model.text_encoder = QwenImage21TextEncoder(self.model._component_configs["text_encoder"])
        bits = self.model.bits  # load_components resets it
        Qwen21Initializer.load_components(self.model, root, TextEncoderOnly, None)
        self.model.bits = bits

    def _te_definition_and_encoder(self):
        if self.family in _FLUX_FAMILIES:
            from mflux.models.flux2.model.flux2_text_encoder.qwen3_text_encoder import Qwen3TextEncoder

            # Both FLUX generations encode with Qwen3; the definition says how to load it.
            encoder = Qwen3TextEncoder(**self.model.model_config.text_encoder_overrides)
            if self.family == "flux3":
                from mflux.models.flux3.flux3_initializer import Flux3Initializer

                # Klein and Klein Base differ only in the transformer; the definition carries
                # the text encoder's layer cap and Qwen3-VL key transform either way.
                return Flux3Initializer.weight_definition(self.model.model_config), encoder
            from mflux.models.flux2.weights.flux2_weight_definition import Flux2KleinWeightDefinition

            return Flux2KleinWeightDefinition, encoder
        if self.family == "krea2":
            from mflux.models.krea2.model.krea2_text_encoder.text_encoder import Krea2TextEncoder
            from mflux.models.krea2.weights.krea2_weight_definition import Krea2WeightDefinition

            return Krea2WeightDefinition, Krea2TextEncoder()
        raise RuntimeError(f"text-encoder reload unsupported for family {self.family}")

    def ensure_text_encoder(self):
        """Reloads just the text_encoder component after an eviction."""
        if getattr(self.model, "text_encoder", None) is not None:
            return
        emit({"event": "loading", "component": "text_encoder"})
        if self.family == "qwen21":
            self._reload_qwen21_text_encoder()
            return
        from mflux.models.common.resolution.path_resolution import PathResolution
        from mflux.models.common.weights.loading.loaded_weights import LoadedWeights, MetaData
        from mflux.models.common.weights.loading.weight_applier import WeightApplier
        from mflux.models.common.weights.loading.weight_loader import WeightLoader

        from mflux.models.common.weights.loading.weight_definition import ComponentDefinition

        definition, encoder = self._te_definition_and_encoder()
        components = definition.get_components()
        component = next(c for c in components if c.name == "text_encoder")
        # The saved subdirs, as WeightLoader.load passes them: an mflux-community repo is an
        # mflux-save upload, and Krea 2's keeps its transformer at the root, where the download
        # patterns name only turbo.safetensors. Without them its cached snapshot doesn't count
        # and the reload goes back to the Hub.
        saved_subdirs = list(ComponentDefinition.save_subdirs(components).values())
        root = PathResolution.resolve(
            path=self.model_path, patterns=definition.get_download_patterns(), saved_subdirs=saved_subdirs
        )
        raw, q_level, version = WeightLoader._load_component(root, component)
        loaded = LoadedWeights(
            components={"text_encoder": raw},
            meta_data=MetaData(quantization_level=q_level, mflux_version=version),
        )
        WeightApplier.apply_and_quantize_single(
            weights=loaded,
            model=encoder,
            component=component,
            quantize_arg=self.model.bits,
            quantization_predicate=definition.quantization_predicate,
        )
        self.model.text_encoder = encoder

    def evict_text_encoder(self):
        import mlx.core as mx

        if self.family in ("ideogram4", "z_image"):
            return  # no encode wrapper / reload path wired — keep the TE resident
        if getattr(self.model, "text_encoder", None) is None:
            return
        self.model.text_encoder = None
        gc.collect()
        mx.clear_cache()


class _ProgressEmitter:
    """Per-step progress events; also the cancellation point — raising from the
    in-loop callback aborts the denoise without killing the warm process.

    The before/after-loop callbacks bracket the denoise loop, which is the only
    stretch where the cancel flag can be observed. The app uses them to decide
    whether Cancel can be cooperative (model survives) or has to be a SIGTERM:
    prompt encode runs strictly before `before_loop` and VAE decode strictly
    after `after_loop`, and neither can be interrupted."""

    def __init__(self, total_steps):
        self.total_steps = total_steps

    def call_before_loop(self, **kwargs):
        emit({"event": "phase", "phase": "denoise"})

    def call_after_loop(self, **kwargs):
        emit({"event": "phase", "phase": "decode"})

    def call_in_loop(self, t, seed, prompt, latents, config, time_steps):
        import mlx.core as mx

        # The in-loop callback fires before the generation loop's own
        # mx.eval — force the step's compute here so "step N" means N steps
        # actually finished (matches the CLI path's tqdm-derived counter).
        mx.eval(latents)
        emit({"event": "progress", "seed": seed, "step": t + 1, "total": config.num_inference_steps})
        if _cancel.is_set():
            from mflux.utils.exceptions import StopImageGenerationException

            raise StopImageGenerationException("cancelled by app")


_warm = None  # the single WarmModel, or None


def _memory_gb():
    import mlx.core as mx

    return round(mx.get_active_memory() / 1e9, 2)


def _unload(reason):
    global _warm
    if _warm is None:
        return
    import mlx.core as mx

    _warm.restore_encode()
    _warm = None
    gc.collect()
    mx.clear_cache()
    emit({"event": "unloaded", "reason": reason})


def _construct_model(req):
    """Mirrors each family CLI's model construction, including the parser's
    builtin-name vs model-path split."""
    family = req.get("family", "flux2")
    kwargs = {
        "quantize": req.get("quantize"),
        "lora_paths": req.get("lora_paths") or None,
        "lora_scales": req.get("lora_scales") or None,
    }
    from mflux.models.common.config import ModelConfig

    flux = _FLUX_FAMILIES.get(family)
    if flux is not None:
        import inspect

        from mflux.models.common.resolution.config_resolution import ConfigResolution

        resolve = getattr(ConfigResolution, "resolve_restricted", None)
        if resolve is None or "base_model" not in inspect.signature(resolve).parameters:
            # mflux before 0.19.2 takes no named base here: load by name, as this driver
            # always did for FLUX.2. FLUX 3 needs 0.23, so only FLUX.2 reaches this.
            return flux.model_class(edit=False)(model_config=ModelConfig.from_name(model_name=req["model"]), **kwargs)

        from mflux.cli.defaults import defaults as ui_defaults
        from mflux.models.common.config.model_config import AVAILABLE_MODELS

        # Both FLUX CLIs' resolution: the parser's builtin-name vs path split, then a
        # restricted resolve over the generation's registry entries with the named base.
        # The app always sends one: FLUX 3's community repos and a repo override match
        # no alias mflux can infer from.
        model_path = None if req["model"] in ui_defaults.model_choices() else req["model"]
        siblings = tuple(k for k in AVAILABLE_MODELS if k.startswith(f"{family}-") and k != flux.default_key)
        config = ConfigResolution.resolve_restricted(
            req["model"],
            flux.default_key,
            model_path=model_path,
            extra_keys=siblings,
            base_model=req.get("base_model"),
        )
        return flux.model_class(edit=False)(model_config=config, model_path=model_path, **kwargs)
    if family == "krea2":
        from mflux.models.krea2.variants.txt2img.krea2 import Krea2

        # The app always sends a repo ID or saved-weights path here.
        return Krea2(model_config=ModelConfig.krea2(), model_path=req["model"], **kwargs)
    if family == "ideogram4":
        from mflux.models.ideogram4.variants.txt2img.ideogram4 import Ideogram4
        from mflux.models.ideogram4.weights.ideogram4_weight_definition import Ideogram4WeightDefinition

        if Ideogram4WeightDefinition.is_builtin_name(req["model"]):
            return Ideogram4(model_config=ModelConfig.from_name(req["model"]), model_path=None, **kwargs)
        return Ideogram4(model_config=ModelConfig.ideogram4_fp8(), model_path=req["model"], **kwargs)
    if family == "z_image":
        from mflux.models.z_image.variants.z_image import ZImage

        # Turbo vs base is selected from the app's model_variant_raw; the app always
        # sends a repo ID or saved-weights path as the model.
        variant = req.get("model_variant_raw", "z-image-turbo")
        config = ModelConfig.z_image_turbo() if "turbo" in variant else ModelConfig.z_image()
        return ZImage(model_config=config, model_path=req["model"], **kwargs)
    if family == "qwen21":
        from mflux.models.common.resolution.config_resolution import ConfigResolution
        from mflux.models.common.vae.tiling_config import TilingConfig
        from mflux.models.qwen21.variants.edit.qwen_image_21_edit import QwenImage21Edit

        # The CLI's resolution for a repo or path: weights from it, config from the
        # named base (the app always sends one; mflux before 0.25 has no alias for the
        # published Turbo repos and would otherwise pick the base model's config).
        config = ConfigResolution.resolve_restricted(
            req["model"],
            "qwen-image-2.1",
            model_path=req["model"],
            extra_keys=("qwen-image-2.1-turbo",),
            base_model=req.get("base_model"),
        )
        model = QwenImage21Edit(model_config=config, model_path=req["model"], **kwargs)
        # Tiled decode, as the CLI's --vae-tiling, for a Custom Python with mflux before
        # 0.25: its fp32 VAE otherwise needs ~14 GB at 1344x768, more than the Q4 weights.
        # Later versions decode in row strips and don't read this.
        model.tiling_config = TilingConfig(vae_decode_tile_size=512)
        return model
    raise RuntimeError(f"unknown family: {family}")


def _latent_creator(family):
    if family == "flux3":
        from mflux.models.flux3.latent_creator.flux3_latent_creator import Flux3LatentCreator

        return Flux3LatentCreator
    if family == "krea2":
        from mflux.models.krea2.latent_creator import Krea2LatentCreator

        return Krea2LatentCreator
    if family == "ideogram4":
        from mflux.models.ideogram4.latent_creator import Ideogram4LatentCreator

        return Ideogram4LatentCreator
    if family == "z_image":
        from mflux.models.z_image.latent_creator import ZImageLatentCreator

        return ZImageLatentCreator
    if family == "qwen21":
        from mflux.models.qwen21.latent_creator.qwen_image21_latent_creator import QwenImage21LatentCreator

        return QwenImage21LatentCreator
    from mflux.models.flux2.latent_creator.flux2_latent_creator import Flux2LatentCreator

    return Flux2LatentCreator


def _load_model(req):
    global _warm
    import mlx.core as mx

    fingerprint = req["fingerprint"]
    if _warm is not None and _warm.fingerprint != fingerprint:
        _unload("refingerprint")
    if _warm is not None:
        return _warm

    emit({"event": "loading", "component": "model"})
    started = time.monotonic()
    model = _construct_model(req)
    mx.eval(model.parameters())
    _warm = WarmModel(
        model=model,
        fingerprint=fingerprint,
        family=req.get("family", "flux2"),
        model_path=req["model"],
    )
    emit({
        "event": "loaded",
        "fingerprint": fingerprint,
        "seconds": round(time.monotonic() - started, 2),
        "memory_gb": _memory_gb(),
    })
    return _warm


def _generate_kwargs(req, seed, prompt):
    """Per-family generate_image kwargs, mirroring each family's CLI call."""
    family = req.get("family", "flux2")
    # PiD decoding, when the resident mflux supports it. Passed only when enabled so
    # this driver keeps working against an mflux whose generate_image has no such
    # parameter -- the app hides the toggle there, but a stale request must not
    # become a TypeError.
    pid = {"pid_decode": True} if req.get("pid_decode") else {}
    # Only send a non-zero degradation, so this keeps working against an mflux that has
    # --pid-decode but not yet the degrade_sigma parameter.
    if pid and req.get("pid_degrade_sigma"):
        pid["pid_degrade_sigma"] = float(req["pid_degrade_sigma"])
    if family in _FLUX_FAMILIES:
        flux2 = family == "flux2"
        # FLUX 3 resolves guidance per checkpoint (the distilled one drops it) and takes
        # no scheduler.
        kwargs = {
            "seed": seed,
            "prompt": prompt,
            "num_inference_steps": req["steps"],
            # A FLUX 3 edit sends no size: the edit class then takes the first reference's.
            "height": req.get("height"),
            "width": req.get("width"),
            "guidance": req.get("guidance", 1.0 if flux2 else None),
            **({"scheduler": "flow_match_euler_discrete"} if flux2 else {}),
        }
        if req.get("image_paths"):
            # An edit, as the edit CLIs call it: references only. No edit class takes an
            # init image or PiD (the FLUX.2 edit CLI parses --pid-decode and ignores it).
            return {**kwargs, "image_paths": req["image_paths"]}
        if flux2:
            # Only FLUX.2's text-to-image class takes an init image and PiD.
            kwargs.update(image_path=req.get("image_path"), image_strength=req.get("image_strength"), **pid)
        return kwargs
    if family == "krea2":
        return {
            "seed": seed,
            "prompt": prompt,
            "num_inference_steps": req["steps"],
            "height": req["height"],
            "width": req["width"],
            "guidance": req.get("guidance", 1.0),
            "negative_prompt": req.get("negative_prompt"),
            "image_path": req.get("image_path"),
            "image_strength": req.get("image_strength"),
            **pid,
        }
    if family == "z_image":
        # generate_image resolves guidance=None → 0 for the guidance-free Turbo
        # variant and picks the scheduler per variant, so both are left implicit.
        return {
            "seed": seed,
            "prompt": prompt,
            "num_inference_steps": req["steps"],
            "height": req["height"],
            "width": req["width"],
            "guidance": req.get("guidance"),
            "negative_prompt": req.get("negative_prompt"),
            "image_path": req.get("image_path"),
            "image_strength": req.get("image_strength"),
            **pid,
        }
    if family == "qwen21":
        # Turbo is guidance-free (guidance 1). With no width/height an edit takes
        # the last reference's aspect ratio, as the CLI does without --width/--height.
        return {
            "seed": seed,
            "prompt": prompt,
            "num_inference_steps": req["steps"],
            "height": req.get("height"),
            "width": req.get("width"),
            "guidance": 1.0,
            "image_paths": req.get("image_paths") or [],
            # Passed only when on, like pid: an mflux without the parameter keeps working.
            **({"enhance_prompt": True} if req.get("enhance_prompt") else {}),
        }
    # ideogram4: the preset defines steps and guidance schedule; prompt is the
    # caption JSON string (or a plain description).
    return {
        "seed": seed,
        "prompt": prompt,
        "height": req["height"],
        "width": req["width"],
        "preset": req.get("preset"),
        "strict_caption_validation": bool(req.get("strict_caption_validation")),
        "cfg_end": req.get("cfg_end"),
        **pid,
    }


def _generate_image(model, req):
    """The generate_image a request runs. A FLUX family keeps one resident model for
    both modes: it takes the class of the request's mode, the edit class when the
    request has references, so switching modes never reloads."""
    flux = _FLUX_FAMILIES.get(req.get("family"))
    if flux is not None:
        model.__class__ = flux.model_class(edit=bool(req.get("image_paths")))
    return model.generate_image


def _generate_once(req):
    import mlx.core as mx

    from mflux.callbacks.callback_registry import CallbackRegistry
    from mflux.callbacks.instances.stepwise_handler import StepwiseHandler
    from mflux.utils.image_util import ImageUtil

    if req.get("cache_limit_gb"):
        mx.set_cache_limit(int(req["cache_limit_gb"] * 1e9))

    # MLX's peak is process-lifetime; reset it so `done` reports this job's peak.
    mx.reset_peak_memory()
    warm = _load_model(req)
    model = warm.model
    # Evicting mid-job only pays when every output shares one prompt: per-seed
    # wildcard prompts would reload the encoder for each output.
    prompts = {out.get("prompt") or req["prompt"] for out in req["outputs"]}
    warm.evict_after_encode = req.get("te_policy") == "evict" and len(prompts) == 1

    model.callbacks = CallbackRegistry()
    model.callbacks.register(_ProgressEmitter(total_steps=req["steps"]))
    if req.get("stepwise_dir"):
        model.callbacks.register(
            StepwiseHandler(
                model=model,
                output_dir=req["stepwise_dir"],
                latent_creator=_latent_creator(req.get("family", "flux2")),
            )
        )

    generate_image = _generate_image(model, req)
    rewritten = set()
    for out in req["outputs"]:
        prompt = out.get("prompt") or req["prompt"]
        if req.get("enhance_prompt") and prompt not in rewritten:
            # mflux rewrites with the text encoder; evicted, the rewrite fails and it
            # silently keeps the original prompt. Once a prompt is rewritten, mflux's
            # rewrite cache and our encode cache serve its later seeds, so reload only
            # for the first.
            warm.ensure_text_encoder()
            rewritten.add(prompt)
        image = generate_image(**_generate_kwargs(req, out["seed"], prompt))
        ImageUtil.save_image(image=image, path=out["path"], export_json_metadata=False)
        emit({"event": "image", "seed": out["seed"], "path": out["path"]})

    if req.get("te_policy") == "evict":
        warm.evict_text_encoder()
    gc.collect()
    peak_gb = round(mx.get_peak_memory() / 1e9, 2)
    mx.clear_cache()
    emit({"event": "done", "id": req.get("id"), "peak_gb": peak_gb, "memory_gb": _memory_gb()})


def _emit_cancelled(req):
    """Settles an aborted run. The denoise loop's intermediates are dropped, but
    the warm model itself stays resident — that's the whole point of taking the
    cooperative path instead of letting the app kill the process."""
    import mlx.core as mx

    gc.collect()
    mx.clear_cache()
    emit({
        "event": "done",
        "id": req.get("id"),
        "cancelled": True,
        "memory_gb": _memory_gb() if _warm else 0,
    })


def _handle_generate(req):
    global _current_id
    from mflux.utils.exceptions import StopImageGenerationException

    with _state_lock:
        _current_id = req.get("id")
        _cancel.clear()
    try:
        _generate_once(req)
    except StopImageGenerationException:
        _emit_cancelled(req)
    except Exception as first_error:  # noqa: BLE001
        # A warm instance can be stale (e.g. text-encoder component reload
        # failed). Retry exactly once from a cold start before reporting.
        if _warm is None:
            emit({"event": "error", "id": req.get("id"), "message": _describe(first_error)})
            return
        print(f"warm generate failed ({first_error}); retrying cold", file=sys.stderr)
        _unload("refingerprint")
        try:
            _generate_once(req)
        except StopImageGenerationException:
            _emit_cancelled(req)
        except Exception as retry_error:  # noqa: BLE001
            emit({"event": "error", "id": req.get("id"), "message": _describe(retry_error)})
    finally:
        with _state_lock:
            _current_id = None
            _cancel.clear()


def _handle_hello():
    try:
        import importlib.metadata

        import mflux  # noqa: F401 — self-test the import inside the venv

        version = importlib.metadata.version("mflux")
    except Exception as exc:  # noqa: BLE001
        emit({"event": "fatal", "message": f"mflux import failed: {exc}"})
        sys.exit(1)
    emit({
        "event": "ready",
        "mflux_version": version,
        "python": sys.version.split()[0],
    })


def _reader():
    """stdin thread: cancel/ping act immediately, everything else queues
    behind the (possibly long-running) generate on the main thread."""
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            req = json.loads(line)
        except json.JSONDecodeError:
            continue
        cmd = req.get("cmd")
        if cmd == "cancel":
            with _state_lock:
                if _current_id is not None and req.get("id") == _current_id:
                    _cancel.set()
        elif cmd == "ping":
            emit({"event": "pong", "loaded": _warm is not None, "memory_gb": _memory_gb() if _warm else 0})
        else:
            _requests.put(req)
    _requests.put({"cmd": "quit"})  # stdin closed — parent app exited


def main():
    threading.Thread(target=_reader, daemon=True).start()
    while True:
        req = _requests.get()
        cmd = req.get("cmd")
        if cmd == "hello":
            _handle_hello()
        elif cmd == "generate":
            _handle_generate(req)
        elif cmd == "unload":
            _unload(req.get("reason", "eject"))
        elif cmd == "quit":
            return


if __name__ == "__main__":
    main()
