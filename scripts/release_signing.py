#!/usr/bin/env python3
"""Checks and signing setup for .github/workflows/ios-testflight.yml.

  check-tag TAG       TAG is ios-testflight/<version>-<build> as in project.yml.
  preflight           Before anything is compiled: every secret is set, the
                      password opens the distribution certificate, the App Store
                      profile matches the bundle ID and that certificate and has
                      not expired, and the build number is new.
  check-build-number  Only the last of these, again in the macOS job: re-running
                      that job keeps the earlier preflight result.
  decode ENV PATH     Write the base64 secret in $ENV to PATH (mode 0600).
  install-profile     Check the profile and copy it where Xcode looks for it;
                      prints the installed path.
  profile-name PATH   Print the profile's name.
  export-options PATH OUT
                      Write the export options for the profile at PATH.
  verify-app APP      The archived app carries the expected identity.
  codemagic-build-number COUNTER LATEST
                      For codemagic.yaml: the number to build, above both App
                      Store Connect's LATEST and every number GitHub has used.

Standard library plus the openssl command. Secrets come from the environment;
they are never printed, and the logs of this public repository must not carry
certificate or profile names either.
"""

import argparse
import base64
import datetime
import json
import os
import plistlib
import re
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BUNDLE_ID = "com.jiangjing.magnifier"
TEAM_ID = "G7LL8HDN83"
# 1.1.0 (17) is on the App Store. App Store Connect is asked too; this holds
# even if its answer misses a build.
UPLOADED_BUILD = 17
TAG_PREFIX = "ios-testflight/"
ASC_SECRETS = ("ASC_API_KEY_P8_BASE64", "ASC_API_KEY_ID", "ASC_API_ISSUER_ID")
SECRET_NAMES = ("IOS_DIST_P12_BASE64", "IOS_DIST_P12_PASSWORD", "IOS_PROFILE_BASE64") + ASC_SECRETS
ASC_API = "https://api.appstoreconnect.apple.com/v1/"


class CheckError(Exception):
    pass


def require_env(names):
    missing = [name for name in names if not os.environ.get(name, "").strip()]
    if missing:
        raise CheckError("secrets not set: %s" % ", ".join(missing))


def decode_secret(name):
    require_env([name])
    try:
        return base64.b64decode("".join(os.environ[name].split()), validate=True)
    except ValueError:
        raise CheckError("%s is not valid base64" % name) from None


def write_private(path, data):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    fd = os.open(str(path), os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "wb") as handle:
        handle.write(data)


def openssl(args, data=None):
    return subprocess.run(["openssl", *args], input=data, stdout=subprocess.PIPE, stderr=subprocess.PIPE)


def _pem_blocks(text, label):
    pattern = rb"-----BEGIN %s-----.*?-----END %s-----" % (label, label)
    return re.findall(pattern, text, re.S)


def open_p12(path):
    """DER certificates of the .p12 that come with their private key. openssl
    reads the password from $IOS_DIST_P12_PASSWORD; the key only passes
    through pipes."""
    base = ["pkcs12", "-in", str(path), "-passin", "env:IOS_DIST_P12_PASSWORD"]
    # -legacy: Keychain Access exports still use RC2/3DES, which OpenSSL 3 hides.
    for extra in ([], ["-legacy"]):
        certs = openssl(base + ["-nokeys"] + extra)
        keys = openssl(base + ["-nocerts", "-nodes"] + extra)
        if certs.returncode == 0 and keys.returncode == 0:
            break
    else:
        raise CheckError("IOS_DIST_P12_PASSWORD does not open the certificate (or it is not a .p12)")
    public_keys = set()
    for label in (b"PRIVATE KEY", b"RSA PRIVATE KEY"):
        for block in _pem_blocks(keys.stdout, label):
            public_keys.add(openssl(["pkey", "-pubout"], block).stdout)
    usable = []
    for block in _pem_blocks(certs.stdout, b"CERTIFICATE"):
        if openssl(["x509", "-noout", "-pubkey"], block).stdout in public_keys:
            if openssl(["x509", "-noout", "-checkend", "0"], block).returncode != 0:
                raise CheckError("the distribution certificate has expired")
            usable.append(openssl(["x509", "-outform", "DER"], block).stdout)
    if not usable:
        raise CheckError("the .p12 holds no certificate with its private key")
    return usable


def read_profile(path):
    result = openssl(["cms", "-verify", "-noverify", "-inform", "DER", "-in", str(path)])
    if result.returncode != 0:
        raise CheckError("IOS_PROFILE_BASE64 is not a provisioning profile")
    try:
        return plistlib.loads(result.stdout)
    except (plistlib.InvalidFileException, ValueError):
        raise CheckError("the provisioning profile has no readable plist") from None


def check_profile(profile, certificates=None, now=None):
    """Raise unless this is a current App Store profile for the app. With
    `certificates`, one of them must be listed in the profile."""
    now = now or datetime.datetime.utcnow()
    errors = []
    entitlements = profile.get("Entitlements") or {}
    if (profile.get("TeamIdentifier") or [""])[0] != TEAM_ID:
        errors.append("profile is not for team %s" % TEAM_ID)
    if entitlements.get("application-identifier") != "%s.%s" % (TEAM_ID, BUNDLE_ID):
        errors.append("profile is not for %s" % BUNDLE_ID)
    if "ProvisionedDevices" in profile or profile.get("ProvisionsAllDevices") or entitlements.get("get-task-allow"):
        errors.append("profile is not an App Store profile")
    expires = profile.get("ExpirationDate")
    if not isinstance(expires, datetime.datetime) or expires <= now:
        errors.append("profile has expired (%s)" % expires)
    if certificates is not None and not set(certificates) & set(profile.get("DeveloperCertificates") or []):
        errors.append("profile does not include the certificate in the .p12")
    # The name goes into an xcodebuild setting (letters of any language are fine,
    # quotes and $ are not); the UUID goes into a file path.
    for key, pattern in (("Name", r"[\w ._()-]+"), ("UUID", r"[A-Za-z0-9-]+")):
        if not re.fullmatch(pattern, str(profile.get(key, ""))):
            errors.append("profile %s is missing or has unexpected characters" % key)
    if errors:
        raise CheckError("; ".join(errors))


def project_versions(root=ROOT):
    """(marketing version, build number) from project.yml, which XcodeGen builds."""
    text = (Path(root) / "project.yml").read_text(encoding="utf-8")
    versions = set(re.findall(r'^\s*MARKETING_VERSION:\s*"([0-9]+(?:\.[0-9]+)*)"\s*$', text, re.M))
    builds = set(re.findall(r'^\s*CURRENT_PROJECT_VERSION:\s*"([1-9][0-9]*)"\s*$', text, re.M))
    if len(versions) != 1 or len(builds) != 1:
        raise CheckError("project.yml: need one MARKETING_VERSION and one CURRENT_PROJECT_VERSION value")
    return versions.pop(), int(builds.pop())


def check_tag(tag, root=ROOT):
    version, build = project_versions(root)
    expected = "%s%s-%d" % (TAG_PREFIX, version, build)
    if tag != expected:
        raise CheckError("tag %r does not match project.yml; expected %s" % (tag, expected))


def codemagic_build_number(counter, latest, root=ROOT):
    """GitHub uploads exactly project.yml's number, so staying above it also
    covers an upload that App Store Connect does not list yet."""
    if not re.fullmatch(r"[1-9][0-9]*", latest):
        # The app has builds, so an empty or odd answer is a failed lookup.
        raise CheckError("no latest build number from App Store Connect: %r" % latest)
    return max(counter, int(latest) + 1, project_versions(root)[1] + 1)


def _b64url(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=")


def der_to_raw_signature(der):
    """ECDSA P-256: openssl writes SEQUENCE{INTEGER r, INTEGER s}, JWT wants r||s."""
    out, index = b"", 2
    for _ in range(2):
        length = der[index + 1]
        value = der[index + 2 : index + 2 + length]
        out += value.lstrip(b"\x00").rjust(32, b"\x00")
        index += 2 + length
    return out


def asc_token(key_path, key_id, issuer_id, now=None):
    now = int(now or time.time())
    header = {"alg": "ES256", "kid": key_id, "typ": "JWT"}
    claims = {"iss": issuer_id, "iat": now, "exp": now + 600, "aud": "appstoreconnect-v1"}
    signing_input = b".".join(_b64url(json.dumps(part, separators=(",", ":")).encode()) for part in (header, claims))
    result = openssl(["dgst", "-sha256", "-sign", str(key_path)], signing_input)
    if result.returncode != 0:
        raise CheckError("ASC_API_KEY_P8_BASE64 is not a usable .p8 key")
    return (signing_input + b"." + _b64url(der_to_raw_signature(result.stdout))).decode()


def fetch_json(url, token):
    """GET only: nothing here writes to App Store Connect."""
    request = urllib.request.Request(url, headers={"Authorization": "Bearer " + token})
    try:
        with urllib.request.urlopen(request, timeout=60) as response:
            return json.load(response)
    except urllib.error.HTTPError as error:
        hint = " (check the three ASC_API secrets)" if error.code == 401 else ""
        raise CheckError("App Store Connect returned HTTP %d%s" % (error.code, hint)) from None
    except (OSError, ValueError) as error:
        raise CheckError("App Store Connect request failed: %s" % error) from None


def latest_build_number(token, fetch=fetch_json):
    """Highest CFBundleVersion over all versions of the app."""
    query = urllib.parse.urlencode({"filter[bundleId]": BUNDLE_ID, "fields[apps]": "bundleId"})
    # The filter also matches longer IDs with this prefix.
    apps = [app["id"] for app in fetch(ASC_API + "apps?" + query, token).get("data") or []
            if (app.get("attributes") or {}).get("bundleId") == BUNDLE_ID]
    if len(apps) != 1:
        raise CheckError("this API key does not see the App Store Connect app %s" % BUNDLE_ID)
    query = urllib.parse.urlencode({"filter[app]": apps[0], "fields[builds]": "version", "limit": 200})
    url = ASC_API + "builds?" + query
    numbers = []
    while url:
        page = fetch(url, token)
        for build in page.get("data") or []:
            version = str((build.get("attributes") or {}).get("version"))
            if not re.fullmatch(r"[0-9]+", version):
                raise CheckError("unexpected build number in App Store Connect: %r" % version)
            numbers.append(int(version))
        url = (page.get("links") or {}).get("next")
    if not numbers:
        # The app already has builds, so an empty answer is wrong.
        raise CheckError("App Store Connect listed no builds for %s" % BUNDLE_ID)
    return max(numbers)


def check_asc_ids():
    """altool gets these exactly as stored, so a stray newline or space must
    fail here rather than be trimmed for the check only."""
    require_env(ASC_SECRETS)
    for name, pattern in (("ASC_API_KEY_ID", r"[A-Z0-9]+"), ("ASC_API_ISSUER_ID", r"[0-9a-fA-F-]{36}")):
        if not re.fullmatch(pattern, os.environ[name]):
            raise CheckError("%s is malformed (stray space or newline?); set the secret again" % name)


def check_build_number(fetch=fetch_json, root=ROOT):
    check_asc_ids()
    build = project_versions(root)[1]
    if build <= UPLOADED_BUILD:
        raise CheckError("build number %d is not above %d, which is uploaded" % (build, UPLOADED_BUILD))
    with tempfile.TemporaryDirectory() as scratch:  # mode 0700, removed on exit
        p8 = Path(scratch) / "asc.p8"
        write_private(p8, decode_secret("ASC_API_KEY_P8_BASE64"))
        token = asc_token(p8, os.environ["ASC_API_KEY_ID"], os.environ["ASC_API_ISSUER_ID"])
        latest = latest_build_number(token, fetch)
    if build <= latest:
        raise CheckError("build number %d is not above App Store Connect's %d; raise it in project.yml" % (build, latest))
    print("OK build number %d is above App Store Connect's %d" % (build, latest))


def preflight(fetch=fetch_json, root=ROOT):
    require_env(SECRET_NAMES)
    check_asc_ids()
    with tempfile.TemporaryDirectory() as scratch:
        p12, profile_path = (Path(scratch) / name for name in ("dist.p12", "app.mobileprovision"))
        write_private(p12, decode_secret("IOS_DIST_P12_BASE64"))
        write_private(profile_path, decode_secret("IOS_PROFILE_BASE64"))
        certificates = open_p12(p12)
        print("OK certificate opens, has its private key and has not expired")
        profile = read_profile(profile_path)
        check_profile(profile, certificates)
        print("OK App Store profile matches %s and the certificate; expires %s"
              % (BUNDLE_ID, profile["ExpirationDate"].date()))
    check_build_number(fetch, root)


def install_profile(home=None):
    data = decode_secret("IOS_PROFILE_BASE64")
    with tempfile.TemporaryDirectory() as scratch:
        source = Path(scratch) / "app.mobileprovision"
        write_private(source, data)
        profile = read_profile(source)
    check_profile(profile)
    # Xcode 16 and later read profiles from here.
    target = Path(home or Path.home()) / "Library/Developer/Xcode/UserData/Provisioning Profiles"
    target = target / ("%s.mobileprovision" % profile["UUID"])
    write_private(target, data)
    return target, profile


def export_options(profile_name):
    return {
        "method": "app-store-connect",
        "destination": "export",
        "teamID": TEAM_ID,
        "signingStyle": "manual",
        "signingCertificate": "Apple Distribution",
        "provisioningProfiles": {BUNDLE_ID: profile_name},
        # Keep the build number that preflight checked.
        "manageAppVersionAndBuildNumber": False,
        "uploadSymbols": True,
    }


def verify_app(app, root=ROOT):
    info = plistlib.loads((Path(app) / "Info.plist").read_bytes())
    version, build = project_versions(root)
    expected = {
        "CFBundleIdentifier": BUNDLE_ID,
        "CFBundleShortVersionString": version,
        "CFBundleVersion": str(build),
        "ITSAppUsesNonExemptEncryption": False,
    }
    wrong = ["%s is %r, not %r" % (k, info.get(k), v) for k, v in expected.items() if info.get(k) != v]
    if wrong:
        raise CheckError("; ".join(wrong))
    print("OK %s %s (%s)" % (BUNDLE_ID, version, build))


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    sub = parser.add_subparsers(dest="command")
    sub.required = True
    sub.add_parser("check-tag").add_argument("tag")
    sub.add_parser("preflight")
    sub.add_parser("check-build-number")
    d = sub.add_parser("decode")
    d.add_argument("env")
    d.add_argument("path", type=Path)
    sub.add_parser("install-profile")
    sub.add_parser("profile-name").add_argument("profile", type=Path)
    e = sub.add_parser("export-options")
    e.add_argument("profile", type=Path)
    e.add_argument("out", type=Path)
    sub.add_parser("verify-app").add_argument("app", type=Path)
    m = sub.add_parser("codemagic-build-number")
    m.add_argument("counter", type=int)
    m.add_argument("latest")
    args = parser.parse_args(argv)

    try:
        if args.command == "check-tag":
            check_tag(args.tag)
        elif args.command == "preflight":
            preflight()
        elif args.command == "check-build-number":
            check_build_number()
        elif args.command == "decode":
            write_private(args.path, decode_secret(args.env))
        elif args.command == "install-profile":
            print(install_profile()[0])
        elif args.command == "profile-name":
            print(read_profile(args.profile)["Name"])
        elif args.command == "export-options":
            args.out.write_bytes(plistlib.dumps(export_options(read_profile(args.profile)["Name"])))
        elif args.command == "codemagic-build-number":
            print(codemagic_build_number(args.counter, args.latest))
        else:
            verify_app(args.app)
    except CheckError as error:
        print("FAIL %s" % error, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
