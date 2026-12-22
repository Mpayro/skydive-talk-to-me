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
    def test_json_protocol_and_recovery(self):
        render = Mock(return_value=b"RIFFtest")
        states = io.StringIO()
        requests = [b'{"voice":"af_heart","text":"One"}', b"\xff", b"[]",
                    b'{"voice":"missing","text":"Two"}',
                    b'{"voice":"ef_dora","text":"Three"}']
        with contextlib.redirect_stdout(states):
            voice.serve(requests, render)
        self.assertEqual(states.getvalue().splitlines(), [
            "READY", "AUDIO UklGRnRlc3Q=", "ERROR", "ERROR", "ERROR", "AUDIO UklGRnRlc3Q="
        ])
        self.assertEqual(render.call_args_list, [unittest.mock.call("One", "af_heart"),
                                                unittest.mock.call("Three", "ef_dora")])

    def test_synthesis_failure_does_not_print_text_or_stop_queue(self):
        render = Mock(side_effect=[RuntimeError("private sentence"), b"audio"])
        states = io.StringIO()
        requests = [json.dumps({"voice": "af_heart", "text": text}) for text in ("One", "Two")]
        with contextlib.redirect_stdout(states):
            voice.serve(requests, render)
        self.assertEqual(states.getvalue().splitlines(), ["READY", "ERROR", "AUDIO YXVkaW8="])

    def test_unicode_joiners_and_control_whitespace(self):
        self.assertEqual(voice._text("  Hello\t\n family 👨‍👩‍👧‍👦  "), "Hello family 👨‍👩‍👧‍👦")
        for text in ("", "x" * 351, "hidden\x00value", "hidden\u202evalue", None):
            with self.subTest(text=text), self.assertRaises(ValueError):
                voice._text(text)

    def test_opening_silence_is_trimmed_without_touching_the_voice(self):
        self.assertEqual(voice._lead([0.001] * 6000 + [0.2, -0.4]), 4800)
        self.assertEqual(voice._lead([0.0] * 6000 + [-0.2]), 4800)
        for untouched in ([], [0.0] * 5000, [0.5] * 10, [0.0] * 1000 + [0.5]):
            self.assertEqual(voice._lead(untouched), 0)

    def test_cli_default_is_english_and_folder_only_exits_after_warmup(self):
        for args, selected in ((["models"], "af_heart"), (["models", "ef_dora"], "ef_dora")):
            with patch.object(voice, "load") as load, patch.object(voice, "serve") as serve:
                self.assertEqual(voice.main(args), 0)
                load.assert_called_once_with(Path("models"), selected)
                serve.assert_not_called()

    def test_worker_warms_two_languages_then_serves_with_one_engine(self):
        with patch.object(voice, "_engine") as context, patch.object(voice, "serve") as serve:
            engine = context.return_value.__enter__.return_value
            self.assertEqual(voice.main(["models", "--worker"]), 0)
        context.assert_called_once_with(Path("models"))
        self.assertEqual(engine.render.call_args_list,
                         [unittest.mock.call("Hello.", "af_heart"), unittest.mock.call("Hola.", "ef_dora")])
        self.assertEqual(serve.call_args.args[1], engine.render)

    def test_invalid_voice_ids_are_rejected_before_loading(self):
        for selected in ("../af_heart", "af_heart.pt", "jf_alpha", "bf_emma", "AF_HEART"):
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
        engine = voice._Engine.__new__(voice._Engine)
        engine.pipelines = {}
        with patch.dict("sys.modules", {"spacy": spacy}), \
             self.assertRaisesRegex(ValueError, "en_core_web_sm.*automatic download is disabled"):
            engine.pipeline("a")
        with self.assertRaisesRegex(ValueError, "downloads are disabled"):
            spacy.cli.download("model")
        self.assertEqual(engine.pipelines, {})

    def test_one_model_and_cached_pipelines(self):
        kokoro = SimpleNamespace(KModel=Mock(), KPipeline=Mock())
        spacy = SimpleNamespace(util=SimpleNamespace(is_package=Mock(return_value=True)),
                                cli=SimpleNamespace(download=Mock()))
        with tempfile.TemporaryDirectory() as directory:
            folder = Path(directory)
            for name in ("config.json", "kokoro-v1_0.pth"):
                (folder / name).touch()
            with patch.dict("sys.modules", {"kokoro": kokoro, "spacy": spacy}):
                engine = voice._Engine(folder)
                engine.pipeline("a")
                engine.pipeline("e")
                engine.pipeline("a")
                engine.pipeline("e")
        kokoro.KModel.assert_called_once()
        self.assertEqual(kokoro.KPipeline.call_count, 2)
        self.assertTrue(all(call.kwargs["model"] is engine.model for call in kokoro.KPipeline.call_args_list))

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
