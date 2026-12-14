"""通过真实 HTTP 服务验证端云闭环；仅用于本机开发环境。"""

import argparse
import copy
import hashlib
import json
import re
import secrets
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid
from pathlib import Path

from tools.board_simulator.claim import create_claim, load_or_create_key


def request(url, method="GET", body=None, token=None, device_token=None, headers=None, raw=None):
    values = dict(headers or {})
    if token:
        values["Authorization"] = "Bearer " + token
    if device_token:
        values["X-Device-Session"] = device_token
    if body is not None:
        values["Content-Type"] = "application/json"
        raw = json.dumps(body).encode()
    req = urllib.request.Request(url, data=raw, headers=values, method=method)
    try:
        with urllib.request.urlopen(req, timeout=20) as response:
            data = response.read()
            return response.status, json.loads(data) if "application/json" in response.headers.get("Content-Type", "") else data
    except urllib.error.HTTPError as error:
        payload = json.loads(error.read())
        if error.code == 429:
            payload["_retry_after"] = error.headers.get("Retry-After", "60")
        return error.code, payload


def run(args):
    cloud = args.cloud.rstrip("/") + "/api/v1"
    checks = []

    def api(path, method="GET", body=None, account=None, expected=200):
        status, value = request(cloud + path, method, body, account["access_token"] if account else None)
        if status == 429 and path == "/auth/challenges":
            delay = min(60, max(1, int(value.get("_retry_after", "60"))))
            print(f"验证码请求受限，按服务器要求等待 {delay} 秒后重试。", flush=True)
            time.sleep(delay)
            status, value = request(cloud + path, method, body, account["access_token"] if account else None)
        if status not in (expected if isinstance(expected, tuple) else (expected,)):
            raise AssertionError(f"{method} {path}: expected {expected}, got {status}, code={value.get('code') if isinstance(value, dict) else 'binary'}")
        return value

    legal = api("/system/legal?locale=zh-CN")

    def login(label):
        email = f"4b2-{label}-{uuid.uuid4().hex[:12]}@example.com"
        challenge = api("/auth/challenges", "POST", {
            "identifier": {"kind": "email", "value": email}, "purpose": "login", "locale": "zh-CN",
        }, expected=202)
        matches = []
        for _ in range(20):
            text = args.code_log.read_text(encoding="utf-8", errors="replace")
            matches = re.findall(r"identifier=" + re.escape(email) + r" code=(\d{6})", text)
            if matches:
                break
            time.sleep(0.1)
        if not matches:
            raise AssertionError("开发验证码投递日志未找到目标挑战")
        return api("/auth/sessions", "POST", {
            "method": "code", "challenge_id": challenge["challenge_id"], "code": matches[-1],
            "client_id": str(uuid.uuid4()), "accepted_legal_version": legal["version"],
        })

    previous = args.output / "context.json"
    if previous.exists():
        context = json.loads(previous.read_text(encoding="utf-8"))
        owner = json.loads((args.output / "session.json").read_text(encoding="utf-8"))
        owner = api("/auth/sessions/refresh", "POST", {"refresh_token": owner["refresh_token"]})
        (args.output / "session.json").write_text(json.dumps(owner), encoding="utf-8")
        membership = context["membership"]
    else:
        owner = login("owner")
        membership = api("/ranches", "POST", {
            "name": "4B-2 真链路测试牧场", "state_code": "NSW", "locality": "Sydney",
            "time_zone": "Australia/Sydney", "longitude": 151.2093, "latitude": -33.8688,
        }, owner, 201)
    ranch_id = membership["ranch"]["id"]
    root = "/ranches/" + ranch_id
    api("/me", "PATCH", {"active_ranch_id": ranch_id}, owner)
    zones = api(root + "/zones", account=owner)
    zone = zones[0] if zones else api(root + "/zones", "POST", {"name": "测试分区，无边界"}, owner, 201)
    checks.extend(["邮箱验证码真实登录", "创建牧场与无边界分区"])

    codes = json.loads(args.board_codes.read_text(encoding="utf-8"))
    code = urllib.parse.urlsplit(codes["avd_qr"])
    query = urllib.parse.parse_qs(code.query)
    sn = query["sn"][0]
    client_id = str(uuid.uuid4())
    status, local_session = request(args.board + "/api/sync/session", "POST", {
        "device_sn": sn, "token": query["token"][0], "client_id": client_id, "protocol_version": "1.0",
    })
    assert status == 200
    device_token = local_session["session_token"]
    proof = create_claim(load_or_create_key(args.claim_key), owner["user"]["id"], ranch_id, sn)
    device = api(root + "/devices", "POST", {
        "device_sn": sn, "product_type": "wool_analyzer", "name": "真实 HTTP 仿真测毛仪",
        "zone_id": zone["id"], "claim_proof": proof,
    }, owner, (200, 201))
    checks.append("Ed25519 claim_proof 真实设备注册")
    args.output.mkdir(parents=True, exist_ok=True)
    (args.output / "session.json").write_text(json.dumps(owner), encoding="utf-8")
    (args.output / "context.json").write_text(json.dumps({"ranch_id": ranch_id, "membership": membership,
        "device": device, "board_code": codes["avd_qr"]}), encoding="utf-8")

    status, page = request(args.board + "/api/sync/unsynced?include_delivered=true&limit=100", device_token=device_token)
    assert status == 200 and page["items"]
    items = page["items"]
    batches = {}
    ingest = []
    for item in items:
        record = item["record"]
        source_id = record["batch_id"]
        if source_id not in batches:
            batches[source_id] = api(root + "/wool-batches", "POST", {
                "device_id": device["id"], "source_batch_id": source_id,
                "name": item["batch_name"], "zone_id": zone["id"],
            }, owner, (200, 201))
        ingest.append({"device_id": device["id"], "cloud_batch_id": batches[source_id]["id"],
                       "record": record, "availability": item["availability"]})
    result = api(root + "/wool-records:ingest", "POST", {"items": ingest}, owner)
    assert all(item["status"] in ("successful", "duplicate") for item in result["items"])
    repeated = api(root + "/wool-records:ingest", "POST", {"items": ingest}, owner)
    assert all(item["status"] == "duplicate" for item in repeated["items"])
    conflict = copy.deepcopy(ingest[0])
    conflict["record"]["stats"]["mean"] += 0.1
    rejected = api(root + "/wool-records:ingest", "POST", {"items": [conflict]}, owner)
    assert rejected["items"][0]["error"]["code"] == "RECORD_CONFLICT"
    batch_conflict = api(root + "/wool-batches", "POST", {
        "device_id": device["id"], "source_batch_id": items[0]["record"]["batch_id"],
        "name": "不能覆盖原关联", "zone_id": None,
    }, owner, 409)
    assert batch_conflict["code"] == "BATCH_CONTEXT_CONFLICT"
    checks.extend([f"{len(items)} 条结构化记录入云与重复幂等", "记录与批次冲突拒绝覆盖"])

    record_id = items[0]["record"]["record_id"]
    status, manifest = request(args.board + "/api/photo/manifest?record_id=" + record_id, device_token=device_token)
    assert status == 200
    photo = next(p for p in manifest["photos"] if p["variant"] == "original")
    photo_query = urllib.parse.urlencode({"record_id": record_id, "photo_index": photo["photo_index"], "variant": "original"})
    status, image = request(args.board + "/api/photo?" + photo_query, device_token=device_token)
    assert status == 200 and hashlib.sha256(image).hexdigest() == photo["sha256"]
    record_root = root + "/wool-records/" + record_id
    signed = api(record_root + "/photo-uploads", "POST", {
        "photo_index": photo["photo_index"], "variant": "original", "content_type": photo["content_type"],
        "byte_size": len(image), "sha256": photo["sha256"],
    }, owner, 201)
    assert not any(k.lower() in ("authorization", "cookie", "x-device-session") for k in signed["headers"])
    put_status, _ = request(signed["upload_url"], "PUT", headers=signed["headers"], raw=image)
    assert put_status == 200
    confirmed = api(record_root + "/photo-uploads/" + signed["upload_id"] + "/complete", "POST", {
        "completion_token": signed["completion_token"],
    }, owner)
    download = api(record_root + f"/photos/{photo['photo_index']}/download?variant=original", account=owner)
    status, restored = request(download["download_url"])
    assert status == 200 and restored == image and confirmed["sha256"] == hashlib.sha256(restored).hexdigest()
    checks.append("签名 PUT → complete → download 图片 SHA-256 闭环")

    viewer = login("viewer")
    api(root + "/members", "POST", {"identifier": {"kind": "email", "value": viewer["user"]["email"]}, "role": "viewer"}, owner, 201)
    invitations = api("/me/ranch-invitations", account=viewer)
    api("/me/ranch-invitations/" + invitations[0]["id"] + "/accept", "POST", account=viewer)
    records = api(root + "/wool-records?limit=100", account=viewer)
    assert len(records["items"]) == len(items)
    api(root + "/wool-records:ingest", "POST", {"items": ingest}, viewer, 403)
    checks.append("另一账号接受邀请后读取共享记录，viewer 写入被403拒绝")

    rotated = api("/auth/sessions/refresh", "POST", {"refresh_token": owner["refresh_token"]})
    assert rotated["refresh_token"] != owner["refresh_token"]
    (args.output / "session.json").write_text(json.dumps(rotated), encoding="utf-8")
    api("/me", account=rotated)
    checks.append("一次性刷新轮换后继续访问")
    email = rotated["user"]["email"]
    reset = api("/auth/challenges", "POST", {
        "identifier": {"kind": "email", "value": email}, "purpose": "reset_password", "locale": "zh-CN",
    }, expected=202)
    reset_code = re.findall(r"identifier=" + re.escape(email) + r" code=(\d{6})",
                           args.code_log.read_text(encoding="utf-8", errors="replace"))[-1]
    password = secrets.token_urlsafe(24)
    api("/auth/password-reset", "POST", {"challenge_id": reset["challenge_id"], "code": reset_code,
                                         "new_password": password}, expected=204)
    rotated = api("/auth/sessions", "POST", {"method": "password", "identifier": {"kind": "email", "value": email},
        "password": password, "client_id": str(uuid.uuid4()), "accepted_legal_version": legal["version"]})
    checks.append("真实密码重置与密码重新登录")
    args.output.mkdir(parents=True, exist_ok=True)
    (args.output / "session.json").write_text(json.dumps(rotated), encoding="utf-8")
    (args.output / "context.json").write_text(json.dumps({"ranch_id": ranch_id, "membership": membership,
        "device": device, "record_id": record_id, "board_code": codes["avd_qr"]}), encoding="utf-8")
    (args.output / "app-defines.json").write_text(json.dumps({
        "ALLOW_DEV_CLOUD_HTTP": True, "CLOUD_API_ORIGIN": "http://127.0.0.1:18080",
        "E2E_EMAIL": email, "E2E_PASSWORD": password, "E2E_RANCH_ID": ranch_id,
        "E2E_BOARD_CODE": codes["avd_qr"],
        "E2E_CLAIM_PROOF": create_claim(load_or_create_key(args.claim_key), rotated["user"]["id"], ranch_id, sn),
    }), encoding="utf-8")
    report = {"checks": checks, "records": len(items), "ranch_id": ranch_id, "photo_sha256": photo["sha256"]}
    (args.output / "result.json").write_text(json.dumps(report, ensure_ascii=False, indent=2), encoding="utf-8")
    print(json.dumps({"passed": len(checks), "records": len(items), "checks": checks}, ensure_ascii=False))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cloud", default="http://127.0.0.1:18080")
    parser.add_argument("--board", default="http://127.0.0.1:8080")
    parser.add_argument("--code-log", type=Path, required=True)
    parser.add_argument("--board-codes", type=Path, required=True)
    parser.add_argument("--claim-key", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    run(parser.parse_args())


if __name__ == "__main__":
    main()
