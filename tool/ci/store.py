#!/usr/bin/env python3
"""Talks to Google Play and App Store Connect from the release workflows.

Standard library only, so the jobs that hold store credentials run no
third-party code.

  store.py play-upload AAB VERSION            -> internal testing track
  store.py play-promote BUILD FRACTION        -> production, staged rollout
  store.py appstore-submit VERSION BUILD      -> App Review

Google Play reads PLAY_ACCESS_TOKEN (short-lived). App Store Connect reads
ASC_KEY_ID, ASC_ISSUER_ID and ASC_KEY_P8 (the key's text).
"""

import base64
import json
import os
import pathlib
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request

PACKAGE = "com.edwinrubio.social_maker"
BUNDLE_ID = "com.edwinrubio.socialMaker"
PLAY = "https://androidpublisher.googleapis.com"
ASC = "https://api.appstoreconnect.apple.com"
NOTES = pathlib.Path(__file__).resolve().parents[2] / "docs/store/release_notes"
# Versions in these states can still be edited and sent to review.
EDITABLE = {
    "PREPARE_FOR_SUBMISSION",
    "DEVELOPER_REJECTED",
    "REJECTED",
    "METADATA_REJECTED",
    "INVALID_BINARY",
}


class StoreError(Exception):
    pass


def request(method, url, token, body=None, data=None, content_type="application/json"):
    if body is not None:
        data = json.dumps(body).encode()
    call = urllib.request.Request(url, data=data, method=method)
    call.add_header("Authorization", f"Bearer {token}")
    if data is not None:
        call.add_header("Content-Type", content_type)
    try:
        with urllib.request.urlopen(call, timeout=600) as response:
            payload = response.read()
    except urllib.error.HTTPError as error:
        detail = error.read().decode(errors="replace")[:2000]
        raise StoreError(f"{method} {url.split('?')[0]} -> {error.code}\n{detail}") from None
    return json.loads(payload) if payload else {}


def note(language):
    """Release notes for a store locale such as es-419, English by default."""
    path = NOTES / f"{language.split('-')[0]}.txt"
    if not path.exists():
        path = NOTES / "en.txt"
    return path.read_text(encoding="utf-8").strip()


# --- Google Play -------------------------------------------------------------


class PlayEdit:
    """One Play edit: nothing is visible until it commits."""

    def __init__(self, token):
        self.token = token
        self.app = f"/androidpublisher/v3/applications/{PACKAGE}/edits"
        self.id = request("POST", f"{PLAY}{self.app}", token, body={})["id"]

    def call(self, method, path, **kwargs):
        return request(method, f"{PLAY}{self.app}/{self.id}{path}", self.token, **kwargs)

    def upload(self, bundle):
        return request(
            "POST",
            f"{PLAY}/upload{self.app}/{self.id}/bundles?uploadType=media",
            self.token,
            data=pathlib.Path(bundle).read_bytes(),
            content_type="application/octet-stream",
        )["versionCode"]

    def commit(self):
        # Never cancel a review that is already running.
        query = urllib.parse.urlencode({"changesInReviewBehavior": "ERROR_IF_IN_REVIEW"})
        request("POST", f"{PLAY}{self.app}/{self.id}:commit?{query}", self.token)


def play_upload(token, bundle, version):
    edit = PlayEdit(token)
    code = edit.upload(bundle)
    release = {"name": version, "versionCodes": [str(code)], "status": "completed"}
    edit.call("PUT", "/tracks/internal", body={"track": "internal", "releases": [release]})
    edit.commit()
    print(f"{version} ({code}) is on the internal testing track")


def play_promote(token, build, fraction):
    if not 0 < fraction <= 1:
        raise StoreError("The rollout fraction must be above 0 and at most 1")
    edit = PlayEdit(token)
    internal = edit.call("GET", "/tracks/internal").get("releases", [])
    tested = [r for r in internal if str(build) in r.get("versionCodes", [])]
    if not tested:
        raise StoreError(f"Build {build} is not on the internal testing track")
    production = edit.call("GET", "/tracks/production").get("releases", [])
    live = [r for r in production if r.get("status") == "completed"]
    codes = [int(c) for r in production for c in r.get("versionCodes", [])]
    if any(code > int(build) for code in codes):
        raise StoreError(f"Production already has a build newer than {build}")

    details = edit.call("GET", "/listings").get("listings", [])
    release = {
        "name": tested[0].get("name", str(build)),
        "versionCodes": [str(build)],
        "releaseNotes": [
            {"language": item["language"], "text": note(item["language"])} for item in details
        ],
    }
    if fraction < 1:
        release |= {"status": "inProgress", "userFraction": fraction}
        # The fully rolled out release keeps serving everyone else.
        live = [r for r in live if str(build) not in r.get("versionCodes", [])]
        if not live:
            raise StoreError("Play needs a first full release before a staged one: use 1")
        releases = [release, *live]
    else:
        releases = [release | {"status": "completed"}]
    edit.call("PUT", "/tracks/production", body={"track": "production", "releases": releases})
    edit.commit()
    print(f"Build {build} sent to production for {fraction:.0%} of users")


# --- App Store Connect -------------------------------------------------------


def b64url(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def der_to_raw(der):
    """ECDSA P-256 signature from DER (what openssl writes) to r||s (JWT)."""

    def integer(at):
        if der[at] != 2:
            raise StoreError("Unexpected signature format")
        length = der[at + 1]
        end = at + 2 + length
        return int.from_bytes(der[at + 2 : end], "big").to_bytes(32, "big"), end

    if der[0] != 0x30:
        raise StoreError("Unexpected signature format")
    r, after = integer(2)
    s, _ = integer(after)
    return r + s


def appstore_token(key_id, issuer, private_key):
    now = int(time.time())
    header = {"alg": "ES256", "kid": key_id, "typ": "JWT"}
    claims = {"iss": issuer, "iat": now, "exp": now + 15 * 60, "aud": "appstoreconnect-v1"}
    signed = ".".join(b64url(json.dumps(part).encode()) for part in (header, claims))
    # mkstemp files are readable by this user only.
    descriptor, path = tempfile.mkstemp()
    try:
        with os.fdopen(descriptor, "w") as file:
            file.write(private_key.strip() + "\n")
        der = subprocess.run(
            ["openssl", "dgst", "-sha256", "-sign", path],
            input=signed.encode(),
            capture_output=True,
            check=True,
        ).stdout
    finally:
        os.unlink(path)
    return f"{signed}.{b64url(der_to_raw(der))}"


class AppStore:
    def __init__(self, new_token):
        self.new_token = new_token

    def call(self, method, path, body=None):
        return request(method, f"{ASC}/v1/{path}", self.new_token(), body=body)

    def find(self, path, filters):
        query = f"?{urllib.parse.urlencode(filters)}" if filters else ""
        return self.call("GET", path + query).get("data", [])


def reference(kind, identifier):
    return {"data": {"type": kind, "id": identifier}}


def wait_for_build(store, app, version, build, timeout=2700, pause=60):
    deadline = time.time() + timeout
    while True:
        found = store.find(
            "builds",
            {
                "filter[app]": app,
                "filter[version]": build,
                "filter[preReleaseVersion.version]": version,
            },
        )
        state = found[0]["attributes"]["processingState"] if found else "NOT_FOUND"
        if state == "VALID":
            return found[0]["id"]
        if state in ("FAILED", "INVALID"):
            raise StoreError(f"Apple rejected build {build}: {state}")
        if time.time() >= deadline:
            raise StoreError(f"Build {build} is still {state}")
        print(f"Build {build}: {state}, waiting", flush=True)
        time.sleep(pause)


def editable_version(store, app, version):
    versions = store.find(f"apps/{app}/appStoreVersions", {"filter[platform]": "IOS"})
    for item in versions:
        attributes = item["attributes"]
        state = attributes.get("appVersionState") or attributes.get("appStoreState")
        if state in EDITABLE:
            if attributes["versionString"] != version:
                raise StoreError(
                    f"App Store Connect has {attributes['versionString']} open; "
                    f"finish or delete it before submitting {version}"
                )
            return item["id"]
        if attributes["versionString"] == version:
            raise StoreError(f"{version} is already {state}")
    created = store.call(
        "POST",
        "appStoreVersions",
        body={
            "data": {
                "type": "appStoreVersions",
                "attributes": {
                    "platform": "IOS",
                    "versionString": version,
                    # Approved versions wait for a person to press Release.
                    "releaseType": "MANUAL",
                },
                "relationships": {"app": reference("apps", app)},
            }
        },
    )
    return created["data"]["id"]


def appstore_submit(store, version, build):
    apps = store.find("apps", {"filter[bundleId]": BUNDLE_ID})
    app = next((a["id"] for a in apps if a["attributes"]["bundleId"] == BUNDLE_ID), None)
    if app is None:
        raise StoreError(f"The API key cannot see {BUNDLE_ID}")
    build_id = wait_for_build(store, app, version, build)
    version_id = editable_version(store, app, version)
    store.call(
        "PATCH",
        f"appStoreVersions/{version_id}/relationships/build",
        body=reference("builds", build_id),
    )
    for item in store.find(f"appStoreVersions/{version_id}/appStoreVersionLocalizations", {}):
        store.call(
            "PATCH",
            f"appStoreVersionLocalizations/{item['id']}",
            body={
                "data": {
                    "type": "appStoreVersionLocalizations",
                    "id": item["id"],
                    "attributes": {"whatsNew": note(item["attributes"]["locale"])},
                }
            },
        )
    pending = store.find(
        "reviewSubmissions",
        {
            "filter[app]": app,
            "filter[platform]": "IOS",
            "filter[state]": "READY_FOR_REVIEW",
        },
    )
    if pending:
        submission = pending[0]["id"]
        items = store.find(f"reviewSubmissions/{submission}/items", {})
    else:
        items = []
        submission = store.call(
            "POST",
            "reviewSubmissions",
            body={
                "data": {
                    "type": "reviewSubmissions",
                    "attributes": {"platform": "IOS"},
                    "relationships": {"app": reference("apps", app)},
                }
            },
        )["data"]["id"]
    if not items:
        store.call(
            "POST",
            "reviewSubmissionItems",
            body={
                "data": {
                    "type": "reviewSubmissionItems",
                    "relationships": {
                        "reviewSubmission": reference("reviewSubmissions", submission),
                        "appStoreVersion": reference("appStoreVersions", version_id),
                    },
                }
            },
        )
    store.call(
        "PATCH",
        f"reviewSubmissions/{submission}",
        body={
            "data": {
                "type": "reviewSubmissions",
                "id": submission,
                "attributes": {"submitted": True},
            }
        },
    )
    print(f"{version} ({build}) sent to App Review; release it by hand once approved")


def main(arguments):
    match arguments:
        case ["play-upload", bundle, version]:
            play_upload(os.environ["PLAY_ACCESS_TOKEN"], bundle, version)
        case ["play-promote", build, fraction]:
            play_promote(os.environ["PLAY_ACCESS_TOKEN"], int(build), float(fraction))
        case ["appstore-submit", version, build]:
            key = (
                os.environ["ASC_KEY_ID"],
                os.environ["ASC_ISSUER_ID"],
                os.environ["ASC_KEY_P8"],
            )
            # A fresh token per call: waiting for the build outlives one.
            appstore_submit(AppStore(lambda: appstore_token(*key)), version, build)
        case _:
            sys.exit(__doc__)


if __name__ == "__main__":
    try:
        main(sys.argv[1:])
    except StoreError as error:
        sys.exit(f"error: {error}")
