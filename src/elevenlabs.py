"""One explicit ElevenLabs request. The local app never imports this module."""

import getpass
import http.client
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import warnings

HOST = "api.elevenlabs.io"
PATH = "/v1/text-to-speech/JBFqnCBsd6RMkjVDRZzb?output_format=mp3_44100_128"
LIMIT = 8 * 1024 * 1024


def synthesize(text, key):
    if not text.strip() or len(text) > 350 or not text.isprintable():
        raise ValueError("Usa una frase de hasta 350 caracteres.")
    if not key or not key.isascii() or not key.isprintable() or " " in key:
        raise ValueError("Clave vacía o inválida.")
    body = json.dumps({"text": text, "model_id": "eleven_multilingual_v2"})
    connection = http.client.HTTPSConnection(HOST, timeout=30)
    try:
        connection.request("POST", PATH, body, {
            "xi-api-key": key, "Content-Type": "application/json", "Accept": "audio/mpeg"
        })
        response = connection.getresponse()
        if response.status != 200:
            raise ValueError(f"ElevenLabs respondió con HTTP {response.status}.")
        size = response.length
        audio = response.read(LIMIT + 1)
        mime = response.getheader("Content-Type", "").partition(";")[0].strip().lower()
        if (mime != "audio/mpeg" or len(audio) > LIMIT or len(audio) < 4
                or (size is not None and size != len(audio))
                or not (audio.startswith(b"ID3") or (audio[0] == 255 and audio[1] & 224 == 224))):
            raise ValueError("Audio inválido o incompleto.")
        return audio
    finally:
        connection.close()


def main():
    if not all(stream.isatty() for stream in (sys.stdin, sys.stdout, sys.stderr)):
        sys.exit("Usa una terminal interactiva.")
    text = input("Frase para ElevenLabs [Aquí estoy]: ").strip() or "Aquí estoy"
    print(f"Se enviará a ElevenLabs y puede consumir créditos: {text!r}")
    if input("Escribe sí para enviar una vez: ").strip().lower() != "sí":
        return
    with warnings.catch_warnings():
        warnings.simplefilter("error", getpass.GetPassWarning)
        audio = synthesize(text, getpass.getpass("Clave de ElevenLabs (oculta): "))
    with tempfile.TemporaryDirectory() as folder:
        path = Path(folder) / "voice.mp3"
        path.write_bytes(audio)
        subprocess.run(["/usr/bin/afplay", str(path)], check=True, timeout=120)


if __name__ == "__main__":
    try:
        main()
    except (KeyboardInterrupt, EOFError, getpass.GetPassWarning):
        sys.exit("Cancelado.")
    except ValueError as error:
        sys.exit(str(error))
    except (OSError, http.client.HTTPException, subprocess.SubprocessError):
        sys.exit("Falló la conexión o la reproducción. Comprueba el consumo antes de repetir.")
