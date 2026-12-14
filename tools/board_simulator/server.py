import argparse
import base64
import copy
import hashlib
import hmac
import ipaddress
import json
import secrets
import socket
import threading
import time
import uuid
from dataclasses import dataclass, field
from datetime import datetime, timedelta, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, quote, urlsplit

DEVICE_SN = "MOXTON-WOOL-SIM-01"
QR_TOKEN_TTL = 600
SESSION_TTL = 3600
CURSOR_TTL = 900
NAMESPACE = uuid.UUID("a6f6707a-d5e3-4e50-97bd-3a588335b79b")
PHOTO_BYTES = base64.b64decode(
    "/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAUDBAQEAwUEBAQFBQUGBwwIBwcHBw8LCwkMEAwSEhEPERETFhwX"
    "ExQaFRERGCEYGh0dHx8fExciJCIeJBweHx7/2wBDAQUFBQcGBw4ICA4eFBEWHh4eHh4eHh4eHh4eHh4e"
    "Hh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh7/wAARCAABAAEDASIAAhEBAxEB/8QAFQAB"
    "AAAAAAAAAAAAAAAAAAAABf/EABQQAQAAAAAAAAAAAAAAAAAAAAD/xAAUAQEAAAAAAAAAAAAAAAAAAAAA/8Q"
    "AFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAwDAQACEQMRAD8AKsN//9k="
)


def _sample_records():
    records = []
    for index, (batch_id, animal_id, mean, cv) in enumerate(
        (
            (12, "001234567890123", 19.8, 16.16),
            (12, "000000000000042", 20.2, 15.4),
            (13, "001234567890123", 19.5, 15.9),
            (13, "000000000000042", 21.1, 14.8),
            (13, "000000000000007", 18.9, 17.1),
        )
    ):
        record_id = str(uuid.uuid5(NAMESPACE, f"record-{index + 1}"))
        time_value = datetime(2026, 1, 15, 10, index, 0)
        records.append(
            {
                "record_id": record_id,
                "batch_id": batch_id,
                "animal_id": animal_id,
                "time": time_value.strftime("%Y-%m-%d %H:%M:%S"),
                "measured_at": time_value.replace(tzinfo=timezone.utc).isoformat(),
                "mode": index % 3,
                "source": index % 3,
                "unit": "μm",
                "stats": {
                    "mean": mean,
                    "stddev": round(mean * cv / 100, 2),
                    "cv": cv,
                    "minimum": 12.4,
                    "maximum": 31.5,
                    "median": mean - 0.3,
                    "points": 2450,
                    "bins": [2450] + [0] * 30,
                },
                "distribution": {"bin_width_um": 2.0, "bins": [2450] + [0] * 255},
                "complete": True,
                "requested": 30,
                "captured": 30,
                "analyzed": 30,
                "light": 50,
                "comparison_id": "",
                "comparison_round": 0,
                "retest_group": f"demo-{animal_id}",
                "retest_number": index + 1,
                "elapsed_seconds": 43.5,
            }
        )
    return records


@dataclass
class BoardSimulatorState:
    records: list[dict]
    batch_names: dict[int, str]
    qr_token: str = field(default_factory=lambda: secrets.token_urlsafe(32))
    qr_expires_at: float = field(default_factory=lambda: time.time() + QR_TOKEN_TTL)
    device_sn: str = DEVICE_SN
    sessions: dict[str, float] = field(default_factory=dict)
    photos: dict[tuple[str, int, str], bytes | None] = field(default_factory=dict)
    cursors: dict[str, tuple[dict, int]] = field(default_factory=dict)
    delivered: set[str] = field(default_factory=set)
    lock: threading.RLock = field(default_factory=threading.RLock)

    @classmethod
    def demo(cls):
        records = _sample_records()
        state = cls(records, {12: "南坡春剪", 13: "北栏复测"})
        for record in records:
            state.photos[(record["record_id"], 0, "preview")] = PHOTO_BYTES
            state.photos[(record["record_id"], 0, "original")] = PHOTO_BYTES
        return state

    def remove_photo(self, record_id, photo_index, variant):
        with self.lock:
            key = (record_id, photo_index, variant)
            if key not in self.photos:
                raise KeyError(key)
            self.photos[key] = None


def discover_private_lan_ip():
    candidates = []
    route = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        route.connect(("192.0.2.1", 80))
        candidates.append(route.getsockname()[0])
    except OSError:
        pass
    finally:
        route.close()
    try:
        candidates.extend(socket.gethostbyname_ex(socket.gethostname())[2])
    except OSError:
        pass
    return next((address for address in dict.fromkeys(candidates) if _is_private_lan_ip(address)), None)


def _is_private_lan_ip(address):
    try:
        parsed = ipaddress.ip_address(address)
    except ValueError:
        return False
    networks = ("10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16")
    return parsed.version == 4 and any(parsed in ipaddress.ip_network(network) for network in networks)


def generate_assets(state, output_directory, port, lan_ip=None):
    import qrcode
    from PIL import Image, ImageDraw

    output_directory.mkdir(parents=True, exist_ok=True)
    addresses = {"avd_qr": "10.0.2.2"}
    private_ip = lan_ip or discover_private_lan_ip()
    if lan_ip is not None and not _is_private_lan_ip(lan_ip):
        raise ValueError("--lan-ip must be an RFC1918 private IPv4 address")
    if private_ip:
        addresses["lan_qr"] = private_ip

    paths = {}
    connection_codes = {}
    for name, address in addresses.items():
        query = f"mode=sync&sn={quote(state.device_sn)}&token={quote(state.qr_token)}&net=lan"
        path = output_directory / f"{name}.png"
        connection_codes[name] = f"http://{address}:{port}/?{query}"
        qrcode.make(connection_codes[name]).save(path)
        paths[name] = path

    # 仅写入调用者指定的本机私有输出目录；不向终端或访问日志输出 token。
    (output_directory / "connection-codes.json").write_text(
        json.dumps(connection_codes), encoding="utf-8"
    )

    photo_path = output_directory / "test-photo.jpg"
    photo = Image.new("RGB", (640, 400), "#ecf0e8")
    drawing = ImageDraw.Draw(photo)
    drawing.rounded_rectangle((22, 22, 618, 378), radius=26, fill="#ffffff", outline="#a7b89f", width=4)
    drawing.ellipse((250, 102, 390, 242), fill="#d7dfd1", outline="#53734b", width=5)
    drawing.ellipse((285, 143, 355, 213), fill="#f6f1e9", outline="#53734b", width=3)
    drawing.text((215, 286), "MOXTON WOOL TEST PHOTO", fill="#345039")
    photo.save(photo_path, format="JPEG", quality=86)
    image_bytes = photo_path.read_bytes()
    with state.lock:
        for photo_key in state.photos:
            state.photos[photo_key] = image_bytes
    paths["photo"] = photo_path
    return paths


class BoardSimulatorHandler(BaseHTTPRequestHandler):
    server_version = "MoxtonBoardSimulator/1.0"
    protocol_version = "HTTP/1.1"

    @property
    def state(self):
        return self.server.state

    def log_message(self, format, *args):
        return

    def _json(self, status, payload):
        body = json.dumps(payload, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def _error(self, status, code, message, field_errors=None):
        error = {"code": code, "message": message, "request_id": str(uuid.uuid4())}
        if field_errors:
            error["field_errors"] = field_errors
        self._json(status, error)

    def _query(self, allowed, required=()):
        values = parse_qs(urlsplit(self.path).query, keep_blank_values=True)
        if set(values) - set(allowed) or any(len(items) != 1 for items in values.values()):
            raise ValueError("Invalid query parameters")
        result = {key: items[0] for key, items in values.items()}
        if any(key not in result for key in required):
            raise ValueError("Required query parameter is missing")
        return result

    def _body(self):
        try:
            length = int(self.headers.get("Content-Length", "0"))
            if length < 1 or length > 2_000_000 or self.headers.get_content_type() != "application/json":
                raise ValueError
            body = json.loads(self.rfile.read(length))
        except (ValueError, json.JSONDecodeError, UnicodeDecodeError):
            raise ValueError("Expected a valid JSON request body") from None
        if not isinstance(body, dict):
            raise ValueError("Expected a JSON object")
        return body

    def _authorized(self):
        token = self.headers.get("X-Device-Session", "")
        expiry = self.state.sessions.get(token, 0)
        if len(token) < 32 or expiry < time.time():
            self._error(401, "UNAUTHORIZED", "A valid device session is required.")
            return False
        return True

    def do_GET(self):
        path = urlsplit(self.path).path
        if path == "/":
            self._browser_page()
            return
        try:
            if path == "/api/sync/unsynced":
                self._list_unsynced()
            elif path == "/api/photo/manifest":
                self._photo_manifest()
            elif path == "/api/photo":
                self._download_photo()
            else:
                self._error(404, "NOT_FOUND", "Endpoint not found.")
        except ValueError as error:
            self._error(400, "VALIDATION_FAILED", str(error))

    def do_POST(self):
        path = urlsplit(self.path).path
        try:
            if path == "/api/sync/session":
                self._create_session()
            elif path == "/api/sync/ack":
                if self._authorized():
                    self._acknowledge()
            else:
                self._error(404, "NOT_FOUND", "Endpoint not found.")
        except ValueError as error:
            self._error(400, "VALIDATION_FAILED", str(error))

    def _browser_page(self):
        query = parse_qs(urlsplit(self.path).query, keep_blank_values=True)
        mode = query.get("mode", [""])[0]
        body = (
            "<!doctype html><meta charset=utf-8><meta name=referrer content=no-referrer>"
            "<title>Moxton 设备同步</title><p>请返回 Moxton Ranch App 完成设备同步。</p>"
            "<script>history.replaceState(null,'',location.pathname)</script>"
            if mode == "sync"
            else "<!doctype html><meta charset=utf-8><title>Moxton 设备仿真器</title><p>设备本地同步服务运行中。</p>"
        ).encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("Referrer-Policy", "no-referrer")
        self.end_headers()
        self.wfile.write(body)

    def _create_session(self):
        body = self._body()
        required = {"device_sn", "token", "client_id", "protocol_version"}
        token = body.get("token")
        if (
            set(body) != required
            or not isinstance(token, str)
            or len(token) < 32
            or len(token) > 512
            or not isinstance(body.get("device_sn"), str)
            or body["device_sn"] != self.state.device_sn
            or body.get("protocol_version") != "1.0"
            or not self._valid_uuid(body.get("client_id"))
            or time.time() > self.state.qr_expires_at
            or not hmac.compare_digest(token, self.state.qr_token)
        ):
            self._error(401, "UNAUTHORIZED", "The device QR code is invalid or expired.")
            return
        session_token = secrets.token_urlsafe(32)
        expiry = datetime.now(timezone.utc) + timedelta(seconds=SESSION_TTL)
        self.state.sessions[session_token] = expiry.timestamp()
        self._json(
            200,
            {
                "session_token": session_token,
                "expires_at": expiry.isoformat().replace("+00:00", "Z"),
                "device_sn": self.state.device_sn,
                "protocol_version": "1.0",
                "retention": {
                    "delivered_retention_seconds": 86400,
                    "cleanup_policy": "delivered_oldest_first_under_capacity_pressure",
                    "capacity_warning": False,
                },
            },
        )

    @staticmethod
    def _valid_uuid(value):
        if not isinstance(value, str):
            return False
        try:
            return str(uuid.UUID(value)) == value.lower()
        except ValueError:
            return False

    def _list_unsynced(self):
        if not self._authorized():
            return
        query = self._query({"cursor", "limit", "include_delivered"})
        try:
            limit = int(query.get("limit", "50"))
        except ValueError:
            raise ValueError("limit must be an integer from 1 through 100") from None
        include = query.get("include_delivered", "false")
        if not 1 <= limit <= 100 or include not in ("true", "false"):
            raise ValueError("limit or include_delivered is invalid")

        cursor = query.get("cursor")
        if cursor is not None and (not cursor or len(cursor) > 2048):
            raise ValueError("cursor must contain 1 to 2048 characters")
        with self.state.lock:
            now = time.monotonic()
            for key, (snapshot, _) in list(self.state.cursors.items()):
                if snapshot["expires"] < now:
                    del self.state.cursors[key]
            if cursor:
                entry = self.state.cursors.get(cursor)
                if not entry:
                    self._error(410, "SYNC_CURSOR_EXPIRED", "This sync snapshot has expired.")
                    return
                snapshot, offset = entry
                if snapshot["limit"] != limit or snapshot["include"] != (include == "true"):
                    raise ValueError("cursor must be reused with its original query parameters")
            else:
                rows = []
                for record in self.state.records:
                    if not include == "true" and record["record_id"] in self.state.delivered:
                        continue
                    original_count = sum(
                        1
                        for (record_id, _, variant), data in self.state.photos.items()
                        if record_id == record["record_id"] and variant == "original" and data is not None
                    )
                    availability = {"details_available": original_count > 0, "original_count": original_count}
                    payload_hash = hashlib.sha256(
                        json.dumps(record, ensure_ascii=False, sort_keys=True, separators=(",", ":")).encode()
                    ).hexdigest()
                    rows.append(
                        {
                            "record": copy.deepcopy(record),
                            "batch_name": self.state.batch_names[record["batch_id"]],
                            "payload_sha256": payload_hash,
                            "availability": availability,
                            "delivery_state": "MC_SYNC_DELIVERED" if record["record_id"] in self.state.delivered else "MC_SYNC_PENDING",
                        }
                    )
                snapshot = {
                    "expires": now + CURSOR_TTL,
                    "limit": limit,
                    "include": include == "true",
                    "rows": rows,
                    "cursor_at": {},
                }
                offset = 0

            items = snapshot["rows"][offset : offset + limit]
            next_offset = offset + len(items)
            next_cursor = None
            if next_offset < len(snapshot["rows"]):
                next_cursor = snapshot["cursor_at"].setdefault(next_offset, secrets.token_urlsafe(32))
                self.state.cursors.setdefault(next_cursor, (snapshot, next_offset))
        self._json(
            200,
            {"protocol_version": "1.0", "device_sn": self.state.device_sn, "items": items, "next_cursor": next_cursor},
        )

    def _acknowledge(self):
        body = self._body()
        if (
            set(body) != {"client_id", "items"}
            or not self._valid_uuid(body.get("client_id"))
            or not isinstance(body.get("items"), list)
            or not 1 <= len(body["items"]) <= 100
        ):
            raise ValueError("ACK requires client_id and 1 to 100 compact record items")

        results = []
        with self.state.lock:
            records = {record["record_id"]: record for record in self.state.records}
            for item in body["items"]:
                if (
                    not isinstance(item, dict)
                    or not {"record_id", "batch_id"}.issubset(item)
                    or not set(item).issubset({"record_id", "batch_id", "payload_sha256"})
                    or not self._valid_uuid(item.get("record_id"))
                    or isinstance(item.get("batch_id"), bool)
                    or not isinstance(item.get("batch_id"), int)
                    or item["batch_id"] < 1
                    or ("payload_sha256" in item and not self._valid_sha256(item["payload_sha256"]))
                ):
                    raise ValueError("ACK items may contain only a UUID, positive batch_id, and optional SHA-256")
                record = records.get(item["record_id"])
                failure = None
                if not record:
                    failure = ("RECORD_NOT_FOUND", "The record is not available on this board.")
                elif record["batch_id"] != item["batch_id"]:
                    failure = ("BATCH_CONTEXT_CONFLICT", "The batch does not match this record.")
                elif "payload_sha256" in item:
                    expected_hash = hashlib.sha256(
                        json.dumps(record, ensure_ascii=False, sort_keys=True, separators=(",", ":")).encode()
                    ).hexdigest()
                    if not hmac.compare_digest(item["payload_sha256"], expected_hash):
                        failure = ("RECORD_CONFLICT", "The record digest does not match.")
                if failure:
                    results.append(
                        {
                            "record_id": item["record_id"],
                            "status": "rejected",
                            "error": {"code": failure[0], "message": failure[1], "request_id": str(uuid.uuid4())},
                        }
                    )
                else:
                    already_delivered = record["record_id"] in self.state.delivered
                    self.state.delivered.add(record["record_id"])
                    results.append(
                        {
                            "record_id": item["record_id"],
                            "status": "already_delivered" if already_delivered else "delivered",
                            "delivery_state": "MC_SYNC_DELIVERED",
                        }
                    )
        self._json(200, {"items": results})

    @staticmethod
    def _valid_sha256(value):
        return isinstance(value, str) and len(value) == 64 and all(character in "0123456789abcdefABCDEF" for character in value)

    def _photo_manifest(self):
        if not self._authorized():
            return
        query = self._query({"record_id"}, required={"record_id"})
        record_id = query["record_id"]
        if not self._valid_uuid(record_id):
            raise ValueError("record_id must be a UUID")
        if record_id not in {record["record_id"] for record in self.state.records}:
            self._error(404, "PHOTO_NOT_AVAILABLE", "The requested record has no photos.")
            return
        photos = []
        for (photo_record_id, photo_index, variant), data in self.state.photos.items():
            if photo_record_id != record_id:
                continue
            photo = {"photo_index": photo_index, "variant": variant, "available": data is not None}
            if data is not None:
                photo.update({"content_type": "image/jpeg", "byte_size": len(data), "sha256": hashlib.sha256(data).hexdigest()})
            photos.append(photo)
        photos.sort(key=lambda entry: (entry["photo_index"], entry["variant"]))
        self._json(200, {"record_id": record_id, "photos": photos})

    def _download_photo(self):
        if not self._authorized():
            return
        query = self._query({"record_id", "photo_index", "variant"}, {"record_id", "photo_index", "variant"})
        if not self._valid_uuid(query["record_id"]):
            raise ValueError("record_id must be a UUID")
        try:
            photo_index = int(query["photo_index"])
        except ValueError:
            raise ValueError("photo_index must be a non-negative integer") from None
        if photo_index < 0 or query["variant"] not in ("preview", "original"):
            raise ValueError("photo_index or variant is invalid")
        data = self.state.photos.get((query["record_id"], photo_index, query["variant"]))
        if data is None:
            code = "PHOTO_GONE" if (query["record_id"], photo_index, query["variant"]) in self.state.photos else "PHOTO_NOT_AVAILABLE"
            status = 410 if code == "PHOTO_GONE" else 404
            self._error(status, code, "The requested photo has been removed." if status == 410 else "The requested photo is not available.")
            return
        self.send_response(200)
        self.send_header("Content-Type", "image/jpeg")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("X-Content-SHA256", hashlib.sha256(data).hexdigest())
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(data)


class BoardSimulatorServer(ThreadingHTTPServer):
    daemon_threads = True

    def __init__(self, address, state):
        self.state = state
        super().__init__(address, BoardSimulatorHandler)


def create_server(state=None, host="0.0.0.0", port=8080):
    return BoardSimulatorServer((host, port), state or BoardSimulatorState.demo())


def main():
    parser = argparse.ArgumentParser(description="Moxton Wool Analyzer local sync contract simulator")
    parser.add_argument("--host", default="0.0.0.0", help="服务监听地址，默认对局域网和 AVD 开放")
    parser.add_argument("--port", type=int, default=8080, help="板端契约端口")
    parser.add_argument("--output", type=Path, default=Path(__file__).parent / "output", help="生成二维码和测试照片的目录")
    parser.add_argument("--lan-ip", help="手动指定私网 IPv4，用于有多块网卡的电脑")
    parser.add_argument("--qr-ttl-seconds", type=int, default=QR_TOKEN_TTL, help="测试二维码有效期，默认600秒，最长3600秒")
    arguments = parser.parse_args()
    if not 1 <= arguments.port <= 65535:
        parser.error("--port must be between 1 and 65535")
    if not 1 <= arguments.qr_ttl_seconds <= 3600:
        parser.error("--qr-ttl-seconds must be between 1 and 3600")
    state = BoardSimulatorState.demo()
    state.qr_expires_at=time.time()+arguments.qr_ttl_seconds
    assets = generate_assets(state, arguments.output, arguments.port, arguments.lan_ip)
    server = create_server(state, arguments.host, arguments.port)
    print(f"服务已启动：http://127.0.0.1:{arguments.port}/")
    for name, path in assets.items():
        print(f"{name}：{path.resolve()}")
    if "lan_qr" not in assets:
        print("未检测到 RFC1918 局域网地址；仍可使用 AVD 二维码，或通过 --lan-ip 指定地址。")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
