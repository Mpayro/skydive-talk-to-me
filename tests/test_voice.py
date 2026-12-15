"""Offline tests. No credentials, synthesis, or speaker required."""

import contextlib
import io
import json
import unittest
from unittest.mock import Mock, patch

from src import elevenlabs, voice


class LocalTests(unittest.TestCase):
    def test_order_and_recovery(self):
        audio = []
        states = io.StringIO()
        lines = [b"Uno", b"\xff", b" ", b"x" * 351, b"Dos"]
        with contextlib.redirect_stdout(states):
            voice.serve(lines, str.encode, audio.append)
        self.assertEqual(audio, [b"Uno", b"Dos"])
        self.assertEqual(states.getvalue().split(), [
            "READY", "START", "DONE", "ERROR", "ERROR", "ERROR", "START", "DONE"
        ])

    def test_playback_failure_does_not_print_text_or_stop_queue(self):
        player = Mock(side_effect=[RuntimeError("test message"), None])
        states = io.StringIO()
        with contextlib.redirect_stdout(states):
            voice.serve([b"Uno", b"Dos"], str.encode, player)
        self.assertEqual(states.getvalue().split(), ["READY", "START", "ERROR", "START", "DONE"])


@patch("src.elevenlabs.http.client.HTTPSConnection")
class ElevenLabsTests(unittest.TestCase):
    def test_request(self, connect):
        conn = connect.return_value
        result = conn.getresponse.return_value
        result.status, result.length = 200, 7
        result.getheader.return_value = "audio/mpeg"
        result.read.return_value = b"ID3test"
        self.assertEqual(elevenlabs.synthesize("Aquí estoy", "example"), b"ID3test")
        connect.assert_called_once_with("api.elevenlabs.io", timeout=30)
        method, path, body, headers = conn.request.call_args.args
        self.assertEqual(method, "POST")
        self.assertTrue(path.startswith("/v1/text-to-speech/"))
        self.assertEqual(json.loads(body), {"text": "Aquí estoy", "model_id": "eleven_multilingual_v2"})
        self.assertEqual(headers["xi-api-key"], "example")
        conn.close.assert_called_once()

    def test_no_redirect_or_retry(self, connect):
        for code in (302, 401, 429):
            connect.reset_mock()
            conn = connect.return_value
            conn.getresponse.return_value.status = code
            with self.assertRaisesRegex(ValueError, str(code)):
                elevenlabs.synthesize("Hola", "example")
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
                elevenlabs.synthesize("Hola", "example")

    def test_cancel_and_empty_key(self, connect):
        with patch("builtins.input", side_effect=["", "no"]), patch("builtins.print"), \
                patch("sys.stdin.isatty", return_value=True), patch("sys.stdout.isatty", return_value=True), \
                patch("sys.stderr.isatty", return_value=True), patch("getpass.getpass") as prompt:
            elevenlabs.main()
            prompt.assert_not_called()
        with self.assertRaises(ValueError):
            elevenlabs.synthesize("Hola", "")
        connect.assert_not_called()
