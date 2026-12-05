"""Fresh-login clock regression; synthetic keys only, no network or credentials."""
import datetime
import os
import time
from types import SimpleNamespace
import unittest
from unittest import mock

from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import rsa
from google.auth import crypt, jwt

import security


class FirebaseTokenClockTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
        private = key.private_bytes(
            serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8,
            serialization.NoEncryption())
        cls.signer = crypt.RSASigner.from_string(private)
        cls.public = key.public_key().public_bytes(
            serialization.Encoding.PEM,
            serialization.PublicFormat.SubjectPublicKeyInfo)

    def check_token(self, future_seconds=0, expired=False, corrupt=False):
        now = int(time.time())
        token = jwt.encode(self.signer, {
            "aud": "synthetic-clock-test", "sub": "synthetic-user",
            "iat": now + future_seconds,
            "exp": now - 120 if expired else now + 3600})
        if corrupt:
            parts = token.split(b".")
            parts[2] = (b"A" if parts[2][:1] != b"A" else b"B") + parts[2][1:]
            token = b".".join(parts)

        def verify(raw, check_revoked, clock_skew_seconds):
            self.assertTrue(check_revoked)
            self.assertEqual(clock_skew_seconds, 60)
            return jwt.decode(raw, certs=self.public, audience="synthetic-clock-test",
                              clock_skew_in_seconds=clock_skew_seconds)

        verifier = security.FirebaseVerifier()
        verifier._initialized = True
        verifier._verify = verify
        with mock.patch("google.auth._helpers.utcnow",
                        return_value=datetime.datetime.utcfromtimestamp(now)):
            return verifier.verify(token)

    def test_fresh_login_with_observed_26_second_drift_is_accepted(self):
        self.assertEqual(self.check_token(future_seconds=26)["sub"], "synthetic-user")

    def test_clock_tolerance_stays_bounded(self):
        with self.assertRaises(ValueError):
            self.check_token(future_seconds=61)

    def test_expired_token_is_still_rejected(self):
        with self.assertRaises(ValueError):
            self.check_token(expired=True)

    def test_invalid_signature_is_still_rejected(self):
        with self.assertRaises(ValueError):
            self.check_token(corrupt=True)

    def test_diagnostic_never_contains_raw_error_values(self):
        reason = security._token_rejection_reason(ValueError(
            "Token used too early, PRIVATE_TOKEN_VALUE"))
        self.assertEqual(reason, "clock_skew")
        self.assertNotIn("PRIVATE_TOKEN_VALUE", reason)

    def test_project_id_is_passed_to_firebase_initialization(self):
        with mock.patch.dict(os.environ, {'AXIORA_FIREBASE_PROJECT_ID': 'test-project'}, clear=True), \
             mock.patch('firebase_admin.get_app', side_effect=ValueError), \
             mock.patch('firebase_admin.initialize_app', return_value=SimpleNamespace(project_id='test-project')) as initialize:
            security.FirebaseVerifier()._ensure_initialized()
        initialize.assert_called_once_with(options={'projectId': 'test-project'})

    def test_missing_project_remains_a_configuration_error_on_retry(self):
        with mock.patch.dict(os.environ, {}, clear=True), \
             mock.patch('firebase_admin.get_app', return_value=SimpleNamespace(project_id=None)):
            verifier = security.FirebaseVerifier()
            for _ in range(2):
                with self.assertRaises(RuntimeError):
                    verifier.verify('synthetic-token')
        self.assertFalse(security._is_invalid_token_error(ValueError('project ID missing')))


if __name__ == "__main__":
    unittest.main()

