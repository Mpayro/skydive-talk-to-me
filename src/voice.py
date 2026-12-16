"""One local Kokoro session. Only playback states go back to the Mac app."""

import io
from contextlib import contextmanager
from pathlib import Path
import re
import subprocess
import sys
import tempfile


@contextmanager
def load(folder, voice_id="af_heart"):
    if not re.fullmatch(r"[abe][fm]_[a-z]+", voice_id):
        raise ValueError("Choose a local English or Spanish voice ID")
    voice = folder / f"{voice_id}.pt"
    if not all(path.is_file() for path in (folder / "config.json", folder / "kokoro-v1_0.pth", voice)):
        raise ValueError("The selected voice or local Kokoro model is missing")
    language = voice_id[0]
    if language in "ab":
        import spacy
        # Misaki downloads this model if absent. Check before initializing it.
        if not spacy.util.is_package("en_core_web_sm"):
            raise ValueError("English requires the installed en_core_web_sm package; automatic download is disabled")
    from kokoro import KModel, KPipeline
    import soundfile as sf
    import espeakng_loader
    from phonemizer.backend.espeak.wrapper import EspeakWrapper

    repo = "hexgrad/Kokoro-82M"
    model = KModel(repo_id=repo, config=str(folder / "config.json"),
                   model=str(folder / "kokoro-v1_0.pth")).to("cpu").eval()
    # eSpeak truncates long data paths. Keep a short, private alias for this session.
    with tempfile.TemporaryDirectory(dir="/tmp") as short:
        (Path(short) / "espeak-ng-data").symlink_to(espeakng_loader.get_data_path())
        EspeakWrapper.set_data_path(short)
        pipeline = KPipeline(lang_code=language, repo_id=repo, model=model, device="cpu")

        def render(text):
            if language == "e":
                phonemes, _ = pipeline.g2p(text)
                if len(phonemes) > 510:
                    raise ValueError("Split the sentence")
            buffer = io.BytesIO()
            with sf.SoundFile(buffer, "w", samplerate=24000, channels=1,
                              format="WAV", subtype="PCM_16") as out:
                for _, _, audio in pipeline(text, voice=str(voice)):
                    if audio is not None:
                        out.write(audio.detach().cpu().numpy())
                if out.tell() == 0:
                    raise ValueError("Empty audio")
            return buffer.getvalue()

        render("Hola." if language == "e" else "Hello.")
        yield render


def play(audio):
    with tempfile.TemporaryDirectory() as folder:
        path = Path(folder) / "voice.wav"
        path.write_bytes(audio)
        subprocess.run(["/usr/bin/afplay", str(path)], check=True, timeout=120)


def serve(lines, render, player=play):
    print("READY", flush=True)
    for raw in lines:
        try:
            text = raw.decode("utf-8").strip()
            if not text or len(text) > 350 or not text.isprintable():
                raise ValueError("Invalid sentence")
            audio = render(text)
            print("START", flush=True)
            player(audio)
            print("DONE", flush=True)
        except Exception:
            print("ERROR", flush=True)


def main(args=None):
    args = sys.argv[1:] if args is None else args
    try:
        if len(args) not in (1, 2):
            raise ValueError("Usage: voice.py <folder> [<voice_id>]")
        with load(Path(args[0]), args[1] if len(args) == 2 else "af_heart") as render:
            serve(sys.stdin.buffer, render)
        return 0
    except Exception as error:
        print("ERROR", flush=True)
        # Initialization errors describe prerequisites, without input text.
        print(str(error) if isinstance(error, ValueError) else "Local Kokoro initialization failed", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
