"""RV1126B master 05fe4c6 的局域网业务子集。所有操作仅作用于内存样例。"""
import argparse
import ipaddress
import json
import shutil
import subprocess
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlsplit

from .server import PHOTO_BYTES, _sample_records


def now():
    return time.time_ns() // 1_000_000


def clip_cover(clip):
    """所有模拟录像复用同一段样片，服务启动时只取一次封面。"""
    if not clip or not shutil.which("ffmpeg"):
        return None
    try:
        result = subprocess.run([
            "ffmpeg", "-nostdin", "-loglevel", "error", "-i", str(clip),
            "-frames:v", "1", "-vf", "scale=480:-2", "-f", "image2pipe",
            "-vcodec", "mjpeg", "pipe:1"],
            capture_output=True, check=True, timeout=8)
        return result.stdout or None
    except (OSError, subprocess.SubprocessError):
        return None


class Simulator(ThreadingHTTPServer):
    def __init__(self, address, product, clip=None, rtp_target=None, *, client_ip=None, live_count=False):
        super().__init__(address, Routes)
        self.product = product
        self.clip = clip
        self.cover = clip_cover(clip)
        self.rtp_target = rtp_target
        self.client_ip = client_ip
        self.live_count = live_count
        self.player = None
        self.lock = threading.RLock()
        self.started = None
        self.sn = "SC-018" if product != "wool" else "WA-SIM-018"
        self.history = []
        self.synced = set()
        self.records = _sample_records()
        self.finish(now() - 8000)

    def verify_request(self, request, client_address):
        return self.client_ip is None or client_address[0] == self.client_ip

    def count_at(self, start, stamp):
        # 验收时用 8 秒模拟一轮过羊。默认仍返回固定样例，便于协议回归。
        return min(27, max(0, stamp - start) * 27 // 8000) if self.live_count else 27

    def finish(self, start):
        stamp = now()
        data_only = self.product == "collector"
        total = 0 if data_only else self.count_at(start, stamp)
        reverse = total * 4 // 27
        self.history.insert(0, dict(
            session_id=start, started_at_ms=0 if data_only else start,
            ended_at_ms=0 if data_only else stamp, duration_ms=0 if data_only else stamp-start,
            total=total, left_to_right=total-reverse, right_to_left=reverse, result_state="DONE",
            video_count=int(bool(self.clip)), video_kept_count=int(bool(self.clip))))
        self.started = None

    def status(self):
        if self.product == "collector":
            return dict(recording=self.started is not None, streaming=self.player is not None)
        with self.lock:
            count = self.history[0]["total"] if self.started is None else self.count_at(self.started, now())
            return dict(device_sn=self.sn, sku_id="rv1126b-sheep", temperature=39,
                        battery_percent=84, counter_running=self.started is not None,
                        counter_session_id=self.started or 0, counter_total=count)

    def stop_preview(self):
        if self.player is not None:
            self.player.terminate()
            self.player.wait(timeout=5)
            self.player = None

    def preview(self, peer, port):
        if not self.clip or not shutil.which("ffmpeg"):
            return None
        with self.lock, tempfile.TemporaryDirectory() as temp:
            self.stop_preview()
            sdp = Path(temp, "preview.sdp")
            host, target = self.rtp_target or (peer, port)
            self.player = subprocess.Popen([
                "ffmpeg", "-loglevel", "error", "-nostdin", "-re", "-stream_loop", "-1",
                "-i", str(self.clip), "-t", "600", "-an", "-c:v", "copy", "-bsf:v",
                "h264_mp4toannexb", "-f", "rtp", "-sdp_file", str(sdp), f"rtp://{host}:{target}"],
                stdout=subprocess.DEVNULL)
            for _ in range(80):
                if sdp.exists() and "a=rtpmap:" in sdp.read_text():
                    lines = sdp.read_text().splitlines()
                    lines = [f"c=IN IP4 {peer}" if v.startswith("c=")
                             else f"m=video {port} RTP/AVP 96" if v.startswith("m=")
                             else v for v in lines]
                    return ("\r\n".join(lines) + "\r\na=recvonly\r\na=rtcp-mux\r\n").encode()
                if self.player.poll() is not None:
                    break
                time.sleep(.025)
            self.stop_preview()
            return None

    def server_close(self):
        self.stop_preview()
        super().server_close()


class Routes(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def send(self, value, status=200, kind="application/json"):
        payload = value if isinstance(value, bytes) else json.dumps(value).encode()
        self.send_response(status)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        self.wfile.write(payload)

    def do_GET(self):
        sim = self.server
        parsed = urlsplit(self.path)
        path, args = parsed.path, parse_qs(parsed.query)
        if path == "/api/ping":
            return self.send({"ok": True})
        if path == "/api/info":
            sku = {"wool": "micrometer", "sheep": "rv1126b-sheep",
                   "collector": "rv1126b-datacollector"}[sim.product]
            return self.send(dict(ok=True, device_sn=sim.sn, sku_id=sku,
                                  status=sim.status() if sim.product != "wool" else {}))
        try:
            limit, offset = int(args.get("limit", [50])[0]), int(args.get("offset", [0])[0])
            if not 1 <= limit <= 1000 or offset < 0:
                raise ValueError
            if sim.product == "wool":
                return self.wool(path, args, offset, limit)
            if path == "/api/preview.sdp":
                port = int(args.get("port", [5601])[0])
                if not 1 <= port <= 65535:
                    raise ValueError
                body = sim.preview(self.client_address[0], port)
                return self.send(body, 200, "application/sdp") if body else self.send({"error": "preview unavailable"}, 503)
            if path == "/api/events" and sim.product == "sheep":
                self.send_response(200)
                self.send_header("Content-Type", "text/event-stream")
                self.end_headers()
                try:
                    while True:
                        payload = dict(event="STATUS_REPORT", timestamp=now(), data=sim.status())
                        self.wfile.write(f"event: STATUS_REPORT\ndata: {json.dumps(payload)}\n\n".encode())
                        self.wfile.flush()
                        time.sleep(1)
                except OSError:
                    return
            if path == "/api/files":
                result = sim.history[offset:offset+limit]
                return self.send(dict(ok=True, sessions=result, count=len(result), offset=offset,
                                      limit=limit, storage=dict(total_bytes=32000000000, free_bytes=24000000000)))
            for s in sim.history:
                sid = s["session_id"]
                if path == f"/api/files/session/{sid}":
                    videos = [] if not sim.clip else [dict(id=sid, session_id=sid,
                        file_deleted=not s["video_kept_count"], file_name=f"{sid}.mp4",
                        duration_ms=s["duration_ms"], count_total=s["total"],
                        file_size_bytes=sim.clip.stat().st_size, download_url=f"/api/files/download/{sid}")]
                    if videos and sim.cover and s["video_kept_count"]:
                        videos[0]["thumbnail_url"] = f"/api/files/thumbnail/{sid}"
                    return self.send(dict(ok=True, session=s, videos=videos))
                if path == f"/api/files/thumbnail/{sid}" and sim.cover and s["video_kept_count"]:
                    return self.send(sim.cover, kind="image/jpeg")
                if path == f"/api/files/download/{sid}" and s["video_kept_count"]:
                    self.send_response(200)
                    self.send_header("Content-Type", "video/mp4")
                    self.send_header("Content-Length", str(sim.clip.stat().st_size))
                    self.end_headers()
                    with sim.clip.open("rb") as stream:
                        shutil.copyfileobj(stream, self.wfile)
                    return
        except (ValueError, IndexError):
            return self.send({"error": "invalid query"}, 400)
        self.send({"error": "not found"}, 404)

    def wool(self, path, args, offset, limit):
        sim = self.server
        records = []
        for sample in sim.records:
            stats = sample["stats"]
            rid = sample["record_id"]
            if path == "/api/detections/unsynced":
                if rid not in sim.synced:
                    records.append(dict(detection_id=rid, detection_cycle_id=rid,
                        detection_batch_code=str(sample["batch_id"]), ear_tag_id=sample["animal_id"],
                        is_quick_mode=sample["mode"] == 1, image_rel_path=f"{rid}.jpg",
                        mean_value=stats["mean"], stddev_value=stats["stddev"], cv_value=stats["cv"],
                        measurement_points=stats["points"], max_value=stats["maximum"],
                        min_value=stats["minimum"], median_value=stats["median"],
                        created_at=sample["time"], is_synced=False))
            if path == f"/api/detections/image/{rid}":
                return self.send(PHOTO_BYTES, 200, "image/jpeg")
            if path in ("/api/record", "/api/records", "/api/run", "/api/runs"):
                row = {k: v for k, v in sample.items() if k not in
                       ("record_id", "distribution", "batch_id", "measured_at", "retest_group", "elapsed_seconds")}
                row.update(id=rid, details_available=True, original_count=1)
                if path == "/api/record" and args.get("id") == [rid]:
                    return self.send(dict(row, photos=[dict(index=0, original_available=True,
                        preview_available=True, details_available=True, stats=stats)]))
                records.append(row)
        if path == "/api/detections/unsynced":
            return self.send(dict(ok=True, device_sn=sim.sn, sku_id="micrometer", records=records[:limit]))
        if path == "/api/records":
            return self.send(dict(total=len(records), offset=offset, records=records[offset:offset+limit]))
        if path in ("/api/runs", "/api/run"):
            runs = [dict(id=str(key), records=[r for r, s in zip(records, sim.records) if s["batch_id"] == key])
                    for key in sorted({s["batch_id"] for s in sim.records})]
            if path == "/api/runs":
                return self.send(dict(total=len(runs), offset=offset, runs=runs[offset:offset+limit]))
            for run in runs:
                if args.get("id") == [run["id"]]:
                    return self.send(run)
        self.send({"error": "not found"}, 404)

    def do_POST(self):
        try:
            length = int(self.headers.get("Content-Length", 0))
            if not 0 <= length <= 65536:
                raise ValueError
            body = self.rfile.read(length).decode()
            sim = self.server
            with sim.lock:
                if sim.product == "wool":
                    if self.path == "/api/detections/mark_synced":
                        ids = json.loads(body).get("detection_ids")
                        if not isinstance(ids, list) or not ids:
                            raise ValueError
                        accepted = {v["record_id"] for v in sim.records if v["record_id"] in ids}
                        count = len(accepted-sim.synced)
                        sim.synced.update(accepted)
                        return self.send(dict(ok=True, updated_count=count))
                elif self.path == "/api/preview/stop":
                    sim.stop_preview()
                    return self.send(dict(ok=True))
                elif self.path == "/api/op":
                    op = json.loads(body).get("op")
                    if op == "counter_start" and sim.started is None:
                        sim.started = now()
                    elif op == "counter_stop" and sim.started is not None:
                        sim.finish(sim.started)
                    else:
                        return self.send(dict(ok=False), 409)
                    return self.send(dict(ok=True))
                elif self.path == "/api/files/video/delete":
                    video = int(parse_qs(body)["video_id"][0])
                    for session in sim.history:
                        if session["session_id"] == video:
                            session["video_kept_count"] = 0
                            return self.send(dict(ok=True))
        except (ValueError, KeyError, AttributeError):
            return self.send({"error": "invalid request"}, 400)
        self.send({"error": "not found"}, 404)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("product", choices=("sheep", "collector", "wool"))
    parser.add_argument("--bind", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=8080)
    parser.add_argument("--client-ip", type=ipaddress.IPv4Address, help="仅接受指定手机的 IPv4 地址")
    parser.add_argument("--live-count", action="store_true", help="录像时模拟计数从零逐步增长到 27")
    parser.add_argument("--clip", type=Path, help="本机 H.264 MP4 样片，预览还需要 ffmpeg")
    parser.add_argument("--avd-rtp-port", type=int, help="AVD 的 UDP 转发宿主端口")
    args = parser.parse_args()
    if args.clip and not args.clip.is_file():
        parser.error("样片不存在")
    target = ("127.0.0.1", args.avd_rtp_port) if args.avd_rtp_port else None
    with Simulator((args.bind, args.port), args.product, args.clip, target,
                   client_ip=str(args.client_ip) if args.client_ip else None,
                   live_count=args.live_count) as server:
        server.serve_forever()
