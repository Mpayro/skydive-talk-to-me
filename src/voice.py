"""One local Kokoro session. Only playback states go back to the Mac app."""

import io
from contextlib import contextmanager
from pathlib import Path
import subprocess
import sys
import tempfile


@contextmanager
def load(folder):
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
        pipeline = KPipeline(lang_code="e", repo_id=repo, model=model, device="cpu")
        voice = str(folder / "ef_dora.pt")

        def render(text):
            phonemes, _ = pipeline.g2p(text)
            if len(phonemes) > 510:
                raise ValueError("Split the sentence")
            buffer = io.BytesIO()
            with sf.SoundFile(buffer, "w", samplerate=24000, channels=1,
                              format="WAV", subtype="PCM_16") as out:
                for _, _, audio in pipeline(text, voice=voice):
                    if audio is not None:
                        out.write(audio.detach().cpu().numpy())
                if out.tell() == 0:
                    raise ValueError("Empty audio")
            return buffer.getvalue()

        render("Hola.")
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


if __name__ == "__main__":
    with load(Path(sys.argv[1])) as render:
        serve(sys.stdin.buffer, render)
