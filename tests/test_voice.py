"""Offline tests. No credentials, synthesis, or speaker required."""

import contextlib
import io
import json
from pathlib import Path
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

from src import elevenlabs, voice


class LocalTests(unittest.TestCase):
    def test_order_and_recovery(self):
        audio = []
        states = io.StringIO()
        lines = [b"One", b"\xff", b" ", b"x" * 351, b"Two"]
        with contextlib.redirect_stdout(states):
            voice.serve(lines, str.encode, audio.append)
        self.assertEqual(audio, [b"One", b"Two"])
        self.assertEqual(states.getvalue().split(), [
            "READY", "START", "DONE", "ERROR", "ERROR", "ERROR", "START", "DONE"
        ])

    def test_playback_failure_does_not_print_text_or_stop_queue(self):
        player = Mock(side_effect=[RuntimeError("test message"), None])
        states = io.StringIO()
        with contextlib.redirect_stdout(states):
            voice.serve([b"One", b"Two"], str.encode, player)
        self.assertEqual(states.getvalue().split(), ["READY", "START", "ERROR", "START", "DONE"])

    def test_cli_defaults_to_american_english_and_accepts_selection(self):
        for args, selected in ((["models"], "af_heart"), (["models", "ef_dora"], "ef_dora"),
                               (["models", "em_alex"], "em_alex"), (["models", "am_michael"], "am_michael"),
                               (["models", "bf_emma"], "bf_emma")):
            with patch.object(voice, "load") as load, patch.object(voice, "serve"):
                self.assertEqual(voice.main(args), 0)
                load.assert_called_once_with(Path("models"), selected)

    def test_invalid_voice_ids_are_rejected_before_loading(self):
        for selected in ("../af_heart", "af_heart.pt", "jf_alpha", "en", "AF_HEART", "a_f"):
            with self.subTest(selected=selected), self.assertRaisesRegex(ValueError, "voice ID"):
                with voice.load(Path("unused"), selected):
                    self.fail("Invalid ID was accepted")

    def test_missing_local_assets_fail_before_pipeline_initialization(self):
        with tempfile.TemporaryDirectory() as directory, self.assertRaisesRegex(ValueError, "missing"):
            with voice.load(Path(directory), "ef_dora"):
                self.fail("Missing assets were accepted")

    def test_missing_english_package_fails_without_spacy_download(self):
        spacy = SimpleNamespace(util=SimpleNamespace(is_package=Mock(return_value=False)),
                                cli=SimpleNamespace(download=Mock()))
        with tempfile.TemporaryDirectory() as directory:
            folder = Path(directory)
            for name in ("config.json", "kokoro-v1_0.pth", "af_heart.pt"):
                (folder / name).touch()
            with patch.dict("sys.modules", {"spacy": spacy}), \
                 self.assertRaisesRegex(ValueError, "en_core_web_sm.*automatic download is disabled"):
                with voice.load(folder):
                    self.fail("Missing English model was accepted")
        spacy.util.is_package.assert_called_once_with("en_core_web_sm")
        spacy.cli.download.assert_not_called()

    def test_cli_initialization_failure_uses_error_protocol(self):
        states, errors = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(states), contextlib.redirect_stderr(errors):
            self.assertEqual(voice.main([]), 1)
        self.assertEqual(states.getvalue(), "ERROR\n")
        self.assertIn("Usage:", errors.getvalue())


@patch("src.elevenlabs.http.client.HTTPSConnection")
class ElevenLabsTests(unittest.TestCase):
    def test_request(self, connect):
        conn = connect.return_value
        result = conn.getresponse.return_value
        result.status, result.length = 200, 7
        result.getheader.return_value = "audio/mpeg"
        result.read.return_value = b"ID3test"
        self.assertEqual(elevenlabs.synthesize("Here I am", "example"), b"ID3test")
        connect.assert_called_once_with("api.elevenlabs.io", timeout=30)
        method, path, body, headers = conn.request.call_args.args
        self.assertEqual(method, "POST")
        self.assertTrue(path.startswith("/v1/text-to-speech/"))
        self.assertEqual(json.loads(body), {"text": "Here I am", "model_id": "eleven_multilingual_v2"})
        self.assertEqual(headers["xi-api-key"], "example")
        conn.close.assert_called_once()

    def test_no_redirect_or_retry(self, connect):
        for code in (302, 401, 429):
            connect.reset_mock()
            conn = connect.return_value
            conn.getresponse.return_value.status = code
            with self.assertRaisesRegex(ValueError, str(code)):
                elevenlabs.synthesize("Hello", "example")
            conn.request.assert_called_once()
            conn.close.assert_called_once()

    def test_reject_invalid_audio(self, connect):
        result = connect.return_value.getresponse.return_value
        result.status = 200
        for mime, data, length in (("text/plain", b"ID3test", 7),
                                   ("audio/mpeg", b"ID3", 7),
                                   ("audio/mpeg", b"abcd", 4)):
            result.getheader.return_value, result.read.return_value, result.length = mime, data, length
            with self.assertRaises(ValueError):
                elevenlabs.synthesize("Hello", "example")

    def test_cancel_and_empty_key(self, connect):
        with patch("builtins.input", side_effect=["", "no"]), patch("builtins.print"), \
                patch("sys.stdin.isatty", return_value=True), patch("sys.stdout.isatty", return_value=True), \
                patch("sys.stderr.isatty", return_value=True), patch("getpass.getpass") as prompt:
            elevenlabs.main()
            prompt.assert_not_called()
        with self.assertRaises(ValueError):
            elevenlabs.synthesize("Hello", "")
        connect.assert_not_called()
