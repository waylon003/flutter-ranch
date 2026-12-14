import contextlib
import hashlib
import io
import json
import threading
import unittest
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch

from PIL import Image

from tools.board_simulator.server import BoardSimulatorState, create_server, generate_assets
from tools.contract_validation import load_contract, validate_board_record


class BoardSimulatorHttpTests(unittest.TestCase):
    def setUp(self):
        self.state = BoardSimulatorState.demo()
        self.server = create_server(self.state, "127.0.0.1", 0)
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()
        self.base = f"http://127.0.0.1:{self.server.server_port}"
        self.device_session = self.exchange_session()

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()
        self.thread.join(timeout=2)

    def request(self, path, method="GET", body=None, token=None):
        headers = {}
        data = None
        if body is not None:
            headers["Content-Type"] = "application/json"
            data = json.dumps(body).encode()
        if token:
            headers["X-Device-Session"] = token
        request = urllib.request.Request(self.base + path, data=data, headers=headers, method=method)
        try:
            with urllib.request.urlopen(request) as response:
                return response.status, response.headers, response.read()
        except urllib.error.HTTPError as error:
            return error.code, error.headers, error.read()

    def exchange_session(self):
        status, _, body = self.request(
            "/api/sync/session",
            "POST",
            {
                "device_sn": self.state.device_sn,
                "token": self.state.qr_token,
                "client_id": "e3844797-3c0d-47f1-b43c-3665b9dbba0f",
                "protocol_version": "1.0",
            },
        )
        self.assertEqual(status, 200, body)
        return json.loads(body)["session_token"]

    def get_page(self, path):
        status, _, body = self.request(path, token=self.device_session)
        self.assertEqual(status, 200, body)
        return json.loads(body)

    def acknowledge(self, items):
        return self.request(
            "/api/sync/ack",
            "POST",
            {"client_id": "e3844797-3c0d-47f1-b43c-3665b9dbba0f", "items": items},
            self.device_session,
        )

    def test_session_token_is_required_and_scoped_to_the_board(self):
        status, _, body = self.request("/api/sync/unsynced")
        self.assertEqual(status, 401)
        self.assertEqual(json.loads(body)["code"], "UNAUTHORIZED")
        self.assertGreaterEqual(len(self.device_session), 32)

        unauthorized, _, _ = self.request("/api/sync/unsynced", token="x" * 43)
        self.assertEqual(unauthorized, 401)

    def test_cursor_retry_returns_the_same_page_after_process_work_is_interrupted(self):
        first = self.get_page("/api/sync/unsynced?limit=1")
        cursor_path = "/api/sync/unsynced?limit=1&cursor=" + urllib.parse.quote(first["next_cursor"])
        resumed = self.get_page(cursor_path)
        retried = self.get_page(cursor_path)
        self.assertEqual(resumed, retried)
        self.assertNotEqual(first["items"][0]["record"]["record_id"], resumed["items"][0]["record"]["record_id"])

    def test_cursor_cannot_be_reused_with_different_filters(self):
        first = self.get_page("/api/sync/unsynced?limit=1")
        path = "/api/sync/unsynced?limit=2&cursor=" + urllib.parse.quote(first["next_cursor"])
        status, _, body = self.request(path, token=self.device_session)
        self.assertEqual(status, 400)
        self.assertEqual(json.loads(body)["code"], "VALIDATION_FAILED")

    def test_empty_cursor_is_rejected_instead_of_restarting_the_snapshot(self):
        status, _, body = self.request("/api/sync/unsynced?cursor=", token=self.device_session)
        self.assertEqual(status, 400)
        self.assertEqual(json.loads(body)["code"], "VALIDATION_FAILED")

    def test_cursor_keeps_later_records_visible_after_ack(self):
        first = self.get_page("/api/sync/unsynced?limit=2")
        self.assertEqual(len(first["items"]), 2)
        acknowledgements = [
            {"record_id": item["record"]["record_id"], "batch_id": item["record"]["batch_id"]}
            for item in first["items"]
        ]
        status, _, body = self.acknowledge(acknowledgements)
        self.assertEqual(status, 200, body)

        second = self.get_page("/api/sync/unsynced?limit=2&cursor=" + urllib.parse.quote(first["next_cursor"]))
        first_ids = {item["record"]["record_id"] for item in first["items"]}
        second_ids = {item["record"]["record_id"] for item in second["items"]}
        self.assertEqual(len(second["items"]), 2)
        self.assertTrue(first_ids.isdisjoint(second_ids))
        self.assertIsNotNone(second["next_cursor"])

    def test_ack_is_idempotent_and_reimport_includes_delivered_records(self):
        page = self.get_page("/api/sync/unsynced?limit=1")
        item = page["items"][0]
        acknowledgement = [{"record_id": item["record"]["record_id"], "batch_id": item["record"]["batch_id"], "payload_sha256": item["payload_sha256"]}]
        first_status, _, first_body = self.acknowledge(acknowledgement)
        second_status, _, second_body = self.acknowledge(acknowledgement)
        self.assertEqual((first_status, second_status), (200, 200))
        self.assertEqual(json.loads(first_body)["items"][0]["status"], "delivered")
        self.assertEqual(json.loads(second_body)["items"][0]["status"], "already_delivered")

        reimport = self.get_page("/api/sync/unsynced?include_delivered=true&limit=10")
        repeated = next(entry for entry in reimport["items"] if entry["record"]["record_id"] == acknowledgement[0]["record_id"])
        self.assertEqual(repeated["delivery_state"], "MC_SYNC_DELIVERED")
        self.assertEqual(repeated["record"], item["record"])
        self.assertEqual(repeated["payload_sha256"], item["payload_sha256"])
        validate_board_record(repeated["record"], load_contract())

    def test_ack_rejects_fields_outside_the_compact_contract(self):
        record = self.state.records[0]
        status, _, body = self.acknowledge([{"record_id": record["record_id"], "batch_id": record["batch_id"], "distribution": []}])
        self.assertEqual(status, 400)
        self.assertEqual(json.loads(body)["code"], "VALIDATION_FAILED")

    def test_photo_manifest_and_binary_hash_match_exact_bytes(self):
        record_id = self.state.records[0]["record_id"]
        status, _, manifest_body = self.request(
            "/api/photo/manifest?" + urllib.parse.urlencode({"record_id": record_id}),
            token=self.device_session,
        )
        self.assertEqual(status, 200, manifest_body)
        photo = json.loads(manifest_body)["photos"][0]
        self.assertTrue(photo["available"])

        query = urllib.parse.urlencode({"record_id": record_id, "photo_index": photo["photo_index"], "variant": photo["variant"]})
        status, headers, image = self.request("/api/photo?" + query, token=self.device_session)
        self.assertEqual(status, 200)
        self.assertEqual(int(headers["Content-Length"]), len(image))
        self.assertEqual(headers["X-Content-SHA256"], hashlib.sha256(image).hexdigest())
        self.assertEqual(headers["Content-Type"], "image/jpeg")

    def test_photo_manifest_rejects_non_uuid_record_ids(self):
        status, _, body = self.request("/api/photo/manifest?record_id=not-a-uuid", token=self.device_session)
        self.assertEqual(status, 400)
        self.assertEqual(json.loads(body)["code"], "VALIDATION_FAILED")

    def test_removed_photo_is_reported_as_photo_gone(self):
        record_id = self.state.records[0]["record_id"]
        self.state.remove_photo(record_id, 0, "original")
        status, _, manifest_body = self.request(
            "/api/photo/manifest?" + urllib.parse.urlencode({"record_id": record_id}),
            token=self.device_session,
        )
        self.assertEqual(status, 200)
        self.assertFalse(json.loads(manifest_body)["photos"][0]["available"])

        query = urllib.parse.urlencode({"record_id": record_id, "photo_index": 0, "variant": "original"})
        status, _, body = self.request("/api/photo?" + query, token=self.device_session)
        self.assertEqual(status, 410)
        self.assertEqual(json.loads(body)["code"], "PHOTO_GONE")

    def test_each_sample_record_passes_the_openapi_board_record_validator(self):
        contract = load_contract()
        for record in self.state.records:
            with self.subTest(record_id=record["record_id"]):
                validate_board_record(record, contract)

    def test_http_access_never_logs_the_qr_query_or_short_token(self):
        output = io.StringIO()
        qr_url = f"/?mode=sync&sn={self.state.device_sn}&token={self.state.qr_token}"
        with contextlib.redirect_stderr(output):
            self.request(qr_url)
        self.assertNotIn(self.state.qr_token, output.getvalue())

    def test_startup_generates_separate_lan_and_android_emulator_qr_codes(self):
        with TemporaryDirectory() as temporary:
            with patch("tools.board_simulator.server.discover_private_lan_ip", return_value="192.168.1.20"):
                paths = generate_assets(self.state, Path(temporary), 8080)
            self.assertEqual(set(paths), {"lan_qr", "avd_qr", "photo"})
            for path in paths.values():
                self.assertTrue(path.is_file())
                self.assertGreater(path.stat().st_size, 100)
            with open(paths["lan_qr"], "rb") as image:
                self.assertEqual(image.read(8), b"\x89PNG\r\n\x1a\n")
            with Image.open(paths["photo"]) as photo:
                self.assertEqual((photo.format, photo.size), ("JPEG", (640, 400)))
            self.assertEqual(paths["photo"].read_bytes(), self.state.photos[(self.state.records[0]["record_id"], 0, "original")])

    def test_qr_override_rejects_public_and_non_ipv4_addresses(self):
        with TemporaryDirectory() as temporary:
            for address in ("8.8.8.8", "fd00::1"):
                with self.subTest(address=address), self.assertRaises(ValueError):
                    generate_assets(self.state, Path(temporary), 8080, address)


if __name__ == "__main__":
    unittest.main()
