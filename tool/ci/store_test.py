"""Tests of store.py against a recorded-call fake of both store APIs."""

import base64
import json
import pathlib
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, str(pathlib.Path(__file__).parent))
import store  # noqa: E402


class FakeApi:
    """Answers by (method, path fragment) and records every call."""

    def __init__(self, answers):
        self.answers = answers
        self.calls = []

    def __call__(self, method, url, token, body=None, data=None, content_type=None):
        self.calls.append((method, url, body))
        for (wanted, fragment), answer in self.answers.items():
            if method == wanted and fragment in url:
                return answer
        return {}

    def body(self, method, fragment):
        return next(b for m, u, b in self.calls if m == method and fragment in u)

    def called(self, method, fragment):
        return any(m == method and fragment in u for m, u, _ in self.calls)


class PlayTest(unittest.TestCase):
    def api(self, production):
        return FakeApi(
            {
                ("GET", "/tracks/internal"): {
                    "releases": [{"name": "1.3.2", "versionCodes": ["12"], "status": "completed"}]
                },
                ("GET", "/tracks/production"): {"releases": production},
                ("GET", "/listings"): {"listings": [{"language": "es-419"}, {"language": "fr-FR"}]},
                ("POST", "/bundles"): {"versionCode": 12},
                ("POST", "/edits"): {"id": "e1"},
            }
        )

    def test_upload_goes_to_internal_testing_only(self):
        api = self.api([])
        with tempfile.NamedTemporaryFile() as bundle, mock.patch.object(store, "request", api):
            store.play_upload("t", bundle.name, "1.3.2")
        self.assertEqual(api.body("PUT", "/tracks/internal")["releases"][0]["versionCodes"], ["12"])
        self.assertFalse(api.called("PUT", "/tracks/production"))
        self.assertIn("ERROR_IF_IN_REVIEW", api.calls[-1][1])

    def test_staged_rollout_keeps_the_live_release(self):
        live = {"versionCodes": ["10"], "status": "completed"}
        api = self.api([live])
        with mock.patch.object(store, "request", api):
            store.play_promote("t", 12, 0.1)
        releases = api.body("PUT", "/tracks/production")["releases"]
        self.assertEqual(releases[0]["status"], "inProgress")
        self.assertEqual(releases[0]["userFraction"], 0.1)
        self.assertEqual(releases[1], live)
        notes = {n["language"]: n["text"] for n in releases[0]["releaseNotes"]}
        self.assertEqual(notes["es-419"], (store.NOTES / "es.txt").read_text().strip())
        self.assertEqual(notes["fr-FR"], (store.NOTES / "en.txt").read_text().strip())

    def test_full_rollout_replaces_the_live_release(self):
        api = self.api([{"versionCodes": ["10"], "status": "completed"}])
        with mock.patch.object(store, "request", api):
            store.play_promote("t", 12, 1.0)
        releases = api.body("PUT", "/tracks/production")["releases"]
        self.assertEqual([r["status"] for r in releases], ["completed"])

    def test_refuses_untested_older_or_nonsense_releases(self):
        cases = [(13, 0.1, []), (12, 0.1, [{"versionCodes": ["14"]}]), (12, 0, []), (12, 0.1, [])]
        for build, fraction, production in cases:
            api = self.api(production)
            with self.subTest(build=build, fraction=fraction, production=production):
                with mock.patch.object(store, "request", api):
                    with self.assertRaises(store.StoreError):
                        store.play_promote("t", build, fraction)
                self.assertFalse(api.called("POST", ":commit"))


class AppStoreTest(unittest.TestCase):
    def api(self, versions, state="VALID"):
        return FakeApi(
            {
                ("GET", "/apps?"): {
                    "data": [{"id": "app", "attributes": {"bundleId": store.BUNDLE_ID}}]
                },
                ("GET", "/builds?"): {
                    "data": [{"id": "b1", "attributes": {"processingState": state}}]
                },
                ("GET", "/apps/app/appStoreVersions"): {"data": versions},
                ("GET", "/appStoreVersionLocalizations"): {
                    "data": [{"id": "l1", "attributes": {"locale": "es-MX"}}]
                },
                ("POST", "/appStoreVersions"): {"data": {"id": "v1"}},
                ("POST", "/reviewSubmissions"): {"data": {"id": "s1"}},
            }
        )

    def submit(self, api):
        with mock.patch.object(store, "request", api):
            store.appstore_submit(store.AppStore(lambda: "t"), "1.3.2", "12")

    def test_submits_with_manual_release(self):
        api = self.api([{"id": "old", "attributes": {"versionString": "1.3.0", "appVersionState": "READY_FOR_DISTRIBUTION"}}])
        self.submit(api)
        created = api.body("POST", "/appStoreVersions")["data"]["attributes"]
        self.assertEqual(created["releaseType"], "MANUAL")
        self.assertEqual(api.body("PATCH", "/v1/relationships/build")["data"]["id"], "b1")
        self.assertTrue(api.body("PATCH", "/reviewSubmissions/s1")["data"]["attributes"]["submitted"])

    def test_reuses_the_open_version(self):
        api = self.api([{"id": "v9", "attributes": {"versionString": "1.3.2", "appVersionState": "PREPARE_FOR_SUBMISSION"}}])
        self.submit(api)
        self.assertFalse(api.called("POST", "/appStoreVersions"))
        self.assertTrue(api.called("PATCH", "/appStoreVersions/v9/relationships/build"))

    def test_refuses_conflicting_versions_and_bad_builds(self):
        other = [{"id": "v9", "attributes": {"versionString": "1.4.0", "appVersionState": "PREPARE_FOR_SUBMISSION"}}]
        live = [{"id": "v9", "attributes": {"versionString": "1.3.2", "appVersionState": "READY_FOR_DISTRIBUTION"}}]
        for api in (self.api(other), self.api(live), self.api([], state="INVALID")):
            with self.assertRaises(store.StoreError):
                self.submit(api)
            self.assertFalse(api.called("PATCH", "/reviewSubmissions"))

    def test_token_signature_verifies(self):
        with tempfile.TemporaryDirectory() as folder:
            key, public = f"{folder}/key", f"{folder}/pub"
            ec = ["openssl", "genpkey", "-algorithm", "EC", "-pkeyopt", "ec_paramgen_curve:P-256"]
            subprocess.run([*ec, "-out", key], check=True, capture_output=True)
            subprocess.run(["openssl", "pkey", "-in", key, "-pubout", "-out", public], check=True)
            # Repeated: short r or s values change the DER lengths.
            for _ in range(20):
                token = store.appstore_token("KID", "ISS", pathlib.Path(key).read_text())
                head, claims, signature = token.split(".")
                raw = base64.urlsafe_b64decode(signature + "==")
                self.assertEqual(len(raw), 64)
                r, s = (int.from_bytes(raw[i : i + 32], "big") for i in (0, 32))
                config = f"{folder}/sig.cnf"
                pathlib.Path(config).write_text(
                    f"asn1=SEQUENCE:s\n[s]\nr=INTEGER:{r}\ns=INTEGER:{s}\n"
                )
                subprocess.run(
                    ["openssl", "asn1parse", "-genconf", config, "-noout", "-out", f"{folder}/der"],
                    check=True,
                )
                subprocess.run(
                    ["openssl", "dgst", "-sha256", "-verify", public, "-signature", f"{folder}/der"],
                    input=f"{head}.{claims}".encode(),
                    check=True,
                    capture_output=True,
                )
        decoded = json.loads(base64.urlsafe_b64decode(claims + "=="))
        self.assertEqual(decoded["aud"], "appstoreconnect-v1")
        self.assertLessEqual(decoded["exp"] - decoded["iat"], 20 * 60)


if __name__ == "__main__":
    unittest.main()
