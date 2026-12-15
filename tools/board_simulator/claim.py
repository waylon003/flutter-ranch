"""仅供本机联调的 Ed25519 设备所有权证明，独立于二维码与局域网会话。"""

import argparse
import base64
import json
import os
import secrets
import time
import uuid
from pathlib import Path

from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
from cryptography.hazmat.primitives.serialization import (
    Encoding, NoEncryption, PrivateFormat, PublicFormat,
)

from .server import DEVICE_SN


def public_keys(key, device_sn=DEVICE_SN):
    raw = key.public_key().public_bytes(Encoding.Raw, PublicFormat.Raw)
    return {device_sn: base64.b64encode(raw).decode("ascii")}


def create_claim(key, user_id, ranch_id, device_sn=DEVICE_SN, *, now=None, ttl=300, product_type="wool_analyzer"):
    for value in (user_id, ranch_id):
        if str(uuid.UUID(value)) != value.lower():
            raise ValueError("user_id 和 ranch_id 必须为 UUID")
    if not 1 <= ttl <= 300:
        raise ValueError("claim_proof 有效期必须为 1～300 秒")
    issued = int(time.time() if now is None else now)
    payload = {
        "version": 1, "device_sn": device_sn, "ranch_id": ranch_id,
        "user_id": user_id, "nonce": secrets.token_urlsafe(32),
        "issued_at": issued, "expires_at": issued + ttl,
    }
    if product_type == "ai_camera":
        payload["product_type"] = product_type
    elif product_type != "wool_analyzer":
        raise ValueError("未知产品类型")
    encoded = base64.urlsafe_b64encode(
        json.dumps(payload, separators=(",", ":")).encode("utf-8")
    ).rstrip(b"=")
    signature = base64.urlsafe_b64encode(key.sign(encoded)).rstrip(b"=")
    return (encoded + b"." + signature).decode("ascii")


def load_or_create_key(path):
    path = Path(path)
    if path.exists():
        return Ed25519PrivateKey.from_private_bytes(path.read_bytes())
    path.parent.mkdir(parents=True, exist_ok=True)
    key = Ed25519PrivateKey.generate()
    # 独占创建，避免并发生成后覆盖已配置到 Go 服务的公钥。
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(fd, "wb") as output:
        output.write(key.private_bytes(Encoding.Raw, PrivateFormat.Raw, NoEncryption()))
    return key


def main():
    parser = argparse.ArgumentParser(description="生成测试设备 Ed25519 绑定证明（不是 QR token）")
    parser.add_argument("--key-file", type=Path, required=True, help="本机私钥路径，不得入库")
    parser.add_argument("--output", type=Path, required=True, help="私有输出目录，不得入库")
    parser.add_argument("--device-sn", default=DEVICE_SN)
    parser.add_argument("--product-type", choices=("wool_analyzer", "ai_camera"), default="wool_analyzer")
    parser.add_argument("--user-id")
    parser.add_argument("--ranch-id")
    args = parser.parse_args()
    if bool(args.user_id) != bool(args.ranch_id):
        parser.error("--user-id 和 --ranch-id 必须同时提供")
    key = load_or_create_key(args.key_file)
    args.output.mkdir(parents=True, exist_ok=True)
    (args.output / "device-claim-public-keys.json").write_text(
        json.dumps(public_keys(key, args.device_sn)), encoding="utf-8"
    )
    if args.user_id:
        (args.output / "claim-proof.txt").write_text(
            create_claim(key, args.user_id, args.ranch_id, args.device_sn,
                         product_type=args.product_type), encoding="utf-8"
        )
        print("已生成绑定当前账号和牧场的 claim-proof.txt；5 分钟内使用，每次提交使用新证明。")
    print("已生成 device-claim-public-keys.json；将文件内容赋给 DEVICE_CLAIM_PUBLIC_KEYS。")


if __name__ == "__main__":
    main()
