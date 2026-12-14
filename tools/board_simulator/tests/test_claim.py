import base64
import json
import tempfile
import unittest
import uuid
from pathlib import Path

from cryptography.exceptions import InvalidSignature
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey

from tools.board_simulator.claim import create_claim, load_or_create_key, public_keys


class ClaimProofTests(unittest.TestCase):
    def setUp(self):
        self.key = Ed25519PrivateKey.generate()
        self.user_id, self.ranch_id = str(uuid.uuid4()), str(uuid.uuid4())

    def test_signature_binds_account_ranch_device_and_short_expiry(self):
        proof = create_claim(self.key, self.user_id, self.ranch_id, "TEST-SN", now=100)
        encoded, signature = proof.split(".")
        raw = base64.urlsafe_b64decode(signature + "=" * (-len(signature) % 4))
        self.key.public_key().verify(raw, encoded.encode())
        payload = json.loads(base64.urlsafe_b64decode(encoded + "=" * (-len(encoded) % 4)))
        self.assertEqual(payload["user_id"], self.user_id)
        self.assertEqual(payload["ranch_id"], self.ranch_id)
        self.assertEqual(payload["device_sn"], "TEST-SN")
        self.assertEqual((payload["issued_at"], payload["expires_at"]), (100, 400))
        self.assertGreaterEqual(len(payload["nonce"]), 32)
        with self.assertRaises(InvalidSignature):
            self.key.public_key().verify(raw, (encoded + "x").encode())

    def test_new_proof_has_unique_nonce_and_is_not_sn_or_qr_token(self):
        first = create_claim(self.key, self.user_id, self.ranch_id, "TEST-SN", now=100)
        second = create_claim(self.key, self.user_id, self.ranch_id, "TEST-SN", now=100)
        self.assertNotEqual(first, second)
        self.assertNotEqual(first, "TEST-SN")
        self.assertEqual(len(first.split(".")), 2)

    def test_key_is_persisted_and_public_key_is_backend_base64_format(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "claim.key"
            first = load_or_create_key(path)
            second = load_or_create_key(path)
            self.assertEqual(public_keys(first), public_keys(second))
            self.assertEqual(len(base64.b64decode(next(iter(public_keys(first).values())))), 32)

    def test_rejects_invalid_scope_and_long_expiry(self):
        with self.assertRaises(ValueError):
            create_claim(self.key, "visible-sn", self.ranch_id)
        with self.assertRaises(ValueError):
            create_claim(self.key, self.user_id, self.ranch_id, ttl=301)
