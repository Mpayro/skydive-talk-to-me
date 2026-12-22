"""Offline Kokoro worker. The Mac app owns audio playback."""

import base64
from contextlib import contextmanager, redirect_stderr, redirect_stdout
import io
import json
import os
from pathlib import Path
import sys
import tempfile
import unicodedata

VOICES = ("af_heart", "am_michael", "ef_dora", "em_alex")


@contextmanager
def _silent():
    with open(os.devnull, "w") as sink:
        saved = [os.dup(fd) for fd in (1, 2)]
        try:
            for fd in (1, 2):
                os.dup2(sink.fileno(), fd)
            with redirect_stdout(sink), redirect_stderr(sink):
                yield
        finally:
            for fd, original in zip((1, 2), saved):
                os.dup2(original, fd)
                os.close(original)


def _text(text):
    if not isinstance(text, str):
        raise ValueError("Invalid sentence")
    text = " ".join(text.split())
    if not text or len(text) > 350 or any(
        unicodedata.category(c).startswith("C") and c not in "\u200c\u200d" for c in text
    ):
        raise ValueError("Invalid sentence")
    return text


def _voice(folder, voice_id):
    if voice_id not in VOICES:
        raise ValueError("Choose a supported local voice ID")
    path = folder / f"{voice_id}.pt"
    if not path.is_file():
        raise ValueError("The selected local voice is missing")
    return path


def _lead(samples):
    """Index that skips the model's opening silence but keeps 50 ms for soft onsets."""
    onset = next((i for i, sample in enumerate(samples) if abs(sample) > 0.003), 0)
    return max(0, onset - 1200)


def _no_download(*args, **kwargs):
    raise ValueError("Automatic model downloads are disabled")


class _Engine:
    def __init__(self, folder):
        self.folder, self.pipelines = folder, {}
        if not all((folder / name).is_file() for name in ("config.json", "kokoro-v1_0.pth")):
            raise ValueError("The local Kokoro model is missing")
        # Set before importing the model libraries, without consulting credentials.
        for name in ("HF_HUB_OFFLINE", "TRANSFORMERS_OFFLINE", "HF_HUB_DISABLE_IMPLICIT_TOKEN",
                     "HF_HUB_DISABLE_TELEMETRY"):
            os.environ[name] = "1"
        from kokoro import KModel
        self.model = KModel(repo_id="hexgrad/Kokoro-82M", config=str(folder / "config.json"),
                            model=str(folder / "kokoro-v1_0.pth")).to("cpu").eval()

    def pipeline(self, language):
        if language not in self.pipelines:
            if language == "a":
                import spacy
                # Misaki otherwise downloads the English model during initialization.
                spacy.cli.download = _no_download
                if not spacy.util.is_package("en_core_web_sm"):
                    raise ValueError("English requires the installed en_core_web_sm package; automatic download is disabled")
            from kokoro import KPipeline
            self.pipelines[language] = KPipeline(lang_code=language, repo_id="hexgrad/Kokoro-82M",
                                                  model=self.model, device="cpu")
        return self.pipelines[language]

    def render(self, text, voice_id="af_heart"):
        text, voice = _text(text), _voice(self.folder, voice_id)
        pipeline = self.pipeline(voice_id[0])
        if voice_id[0] == "e":
            phonemes, _ = pipeline.g2p(text)
            if len(phonemes) > 510:
                raise ValueError("Split the sentence")
        import soundfile as sf
        buffer = io.BytesIO()
        with sf.SoundFile(buffer, "w", samplerate=24000, channels=1,
                          format="WAV", subtype="PCM_16") as out:
            for _, _, audio in pipeline(text, voice=str(voice)):
                if audio is not None:
                    samples = audio.detach().cpu().numpy()
                    out.write(samples[_lead(samples):] if out.tell() == 0 else samples)
            if out.tell() == 0:
                raise ValueError("Empty audio")
        return buffer.getvalue()


@contextmanager
def _engine(folder):
    # eSpeak truncates long data paths. Keep a short, private alias for this session.
    with tempfile.TemporaryDirectory(dir="/tmp") as short:
        with _silent():
            engine = _Engine(folder)
            import espeakng_loader
            from phonemizer.backend.espeak.wrapper import EspeakWrapper
            (Path(short) / "espeak-ng-data").symlink_to(espeakng_loader.get_data_path())
            EspeakWrapper.set_data_path(short)
        yield engine


@contextmanager
def load(folder, voice_id="af_heart"):
    """Warm one selected local voice and yield a synthesis function for scripts."""
    _voice(folder, voice_id)
    with _engine(folder) as engine:
        def render(text):
            with _silent():
                return engine.render(text, voice_id)
        render("Hola." if voice_id[0] == "e" else "Hello.")
        yield render


def serve(lines, render):
    print("READY", flush=True)
    for raw in lines:
        try:
            request = json.loads(raw)
            if not isinstance(request, dict) or request.get("voice") not in VOICES:
                raise ValueError("Invalid request")
            text = _text(request.get("text"))
            with _silent():
                audio = render(text, request["voice"])
            print("AUDIO " + base64.b64encode(audio).decode("ascii"), flush=True)
        except Exception:
            print("ERROR", flush=True)


def main(args=None):
    args = sys.argv[1:] if args is None else args
    try:
        if len(args) not in (1, 2):
            raise ValueError("Usage: voice.py <folder> [--worker | <voice_id>]")
        folder = Path(args[0])
        if args[1:] == ["--worker"]:
            with _engine(folder) as engine:
                with _silent():
                    engine.render("Hello.", "af_heart")
                    engine.render("Hola.", "ef_dora")
                serve(sys.stdin.buffer, engine.render)
        else:
            with load(folder, args[1] if len(args) == 2 else "af_heart"):
                pass
        return 0
    except Exception as error:
        print("ERROR", flush=True)
        print(str(error) if isinstance(error, ValueError) else "Local Kokoro initialization failed", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
