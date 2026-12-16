import json
import tempfile
import threading
import unittest
from unittest.mock import patch
from pathlib import Path
from urllib.error import HTTPError
from urllib.request import Request, urlopen

from tools.board_simulator.rv1126b import Simulator


class FirmwareRoutes(unittest.TestCase):
    def test_phone_preview_count_freezes_on_stop(self):
        with Simulator(("127.0.0.1", 0), "sheep", client_ip="192.168.1.5", live_count=True) as sim:
            self.assertTrue(sim.verify_request(None, ("192.168.1.5", 2000)))
            self.assertFalse(sim.verify_request(None, ("192.168.1.6", 2000)))
            sim.started = 1000
            with patch("tools.board_simulator.rv1126b.now", return_value=5000):
                self.assertEqual(sim.status()["counter_total"], 13)
                sim.finish(sim.started)
            self.assertEqual(sim.status()["counter_total"], 13)
            self.assertEqual(sim.history[0]["total"], 13)
            self.assertEqual(sim.count_at(1000, 12000), 27)

    def start(self, product):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        clip = Path(tmp.name, "fixture.mp4")
        clip.write_bytes(b"test-video")
        sim = Simulator(("127.0.0.1", 0), product, clip)
        self.addCleanup(sim.server_close)
        self.addCleanup(sim.shutdown)
        threading.Thread(target=sim.serve_forever, daemon=True).start()
        self.base = f"http://127.0.0.1:{sim.server_port}/api/"

    def call(self, path, body=None):
        payload = json.dumps(body).encode() if isinstance(body, dict) else body
        with urlopen(Request(self.base + path, data=payload), timeout=4) as result:
            return json.load(result)

    def test_sheep_record_and_delete_keeps_counts(self):
        self.start("sheep")
        self.call("op", {"op": "counter_start"})
        self.assertTrue(self.call("info")["status"]["counter_running"])
        self.call("op", {"op": "counter_stop"})
        first = self.call("files?limit=1&offset=0")["sessions"][0]
        sid = first["session_id"]
        path = f"files/session/{sid}"
        with urlopen(self.base + f"files/download/{sid}", timeout=4) as r:
            self.assertEqual(r.read(), b"test-video")
        self.call("files/video/delete", f"video_id={sid}&keep_record=true&delete_file=true".encode())
        self.assertTrue(self.call(path)["videos"][0]["file_deleted"])
        self.assertEqual(self.call(path)["session"]["total"], 27)
        with self.assertRaises(HTTPError) as err:
            self.call(f"files/download/{sid}")
        self.assertEqual(err.exception.code, 404)

    def test_collector_has_no_real_clock(self):
        self.start("collector")
        self.assertEqual(self.call("info")["sku_id"], "rv1126b-datacollector")
        self.assertEqual(self.call("files")["sessions"][0]["started_at_ms"], 0)

    def test_cover_is_available_before_download_and_removed_with_video(self):
        with patch("tools.board_simulator.rv1126b.clip_cover", return_value=b"cover"):
            self.start("sheep")
        sid = self.call("files")["sessions"][0]["session_id"]
        video = self.call(f"files/session/{sid}")["videos"][0]
        url = self.base.removesuffix("/api/") + video["thumbnail_url"]
        with urlopen(url, timeout=4) as response:
            self.assertEqual(response.getheader("Content-Type"), "image/jpeg")
            self.assertEqual(response.read(), b"cover")
        self.call("files/video/delete", f"video_id={sid}".encode())
        with self.assertRaises(HTTPError) as err:
            urlopen(url, timeout=4)
        self.assertEqual(err.exception.code, 404)

    def test_wool_legacy_and_web_shapes_do_not_fake_sync_session(self):
        self.start("wool")
        self.assertIn("runs", self.call("runs"))
        sample = self.call("records?limit=1")["records"][0]
        self.assertEqual(self.call("record?id=" + sample["id"])["stats"]["mean"], 19.8)
        unsynced = self.call("detections/unsynced")["records"]
        data = {"detection_ids": [unsynced[0]["detection_id"]]}
        self.assertEqual(self.call("detections/mark_synced", data)["updated_count"], 1)
        self.assertEqual(len(self.call("detections/unsynced")["records"]), len(unsynced)-1)
        with self.assertRaises(HTTPError) as err:
            self.call("sync/session", {})
        self.assertEqual(err.exception.code, 404)
