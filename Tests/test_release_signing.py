"""Tests for scripts/release_signing.py and the workflows, with throwaway keys."""
import base64
import datetime
import importlib.util
import io
import os
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location("release_signing", ROOT / "scripts/release_signing.py")
release = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(release)

PASSWORD = "test password"


def run(*args):
    subprocess.run(args, check=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)


def b64(data):
    return base64.b64encode(data).decode()


# The preflight runs on Linux; macOS ships a different openssl.
@unittest.skipUnless(sys.platform == "linux", "needs the Linux runner's OpenSSL")
class Fixtures(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = Path(tempfile.mkdtemp())
        cls.cert = cls._identity("dist")
        cls.other = cls._identity("other")
        run("openssl", "ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", str(cls.tmp / "asc.p8"))

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(str(cls.tmp))

    @classmethod
    def _identity(cls, name):
        key, pem, p12 = (cls.tmp / (name + ext) for ext in (".key", ".pem", ".p12"))
        run("openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "2",
            "-subj", "/CN=" + name, "-keyout", str(key), "-out", str(pem))
        run("openssl", "pkcs12", "-export", "-inkey", str(key), "-in", str(pem),
            "-passout", "pass:" + PASSWORD, "-out", str(p12))
        return release.openssl(["x509", "-in", str(pem), "-outform", "DER"]).stdout

    def profile(self, **changes):
        data = {
            "Name": "test profile",
            "UUID": "00000000-1111-2222-3333-444444444444",
            "TeamIdentifier": [release.TEAM_ID],
            "ExpirationDate": datetime.datetime(2099, 1, 1),
            "DeveloperCertificates": [self.cert],
            "Entitlements": {"application-identifier": release.TEAM_ID + "." + release.BUNDLE_ID,
                             "get-task-allow": False},
        }
        data.update(changes)
        return data

    def signed_profile(self, data):
        """A CMS-signed plist, the container of a .mobileprovision."""
        source, out = self.tmp / "profile.plist", self.tmp / "profile.mobileprovision"
        source.write_bytes(plistlib.dumps(data))
        run("openssl", "cms", "-sign", "-binary", "-nodetach", "-outform", "DER",
            "-signer", str(self.tmp / "dist.pem"), "-inkey", str(self.tmp / "dist.key"),
            "-in", str(source), "-out", str(out))
        return out.read_bytes()

    def env(self, **changes):
        env = {
            "IOS_DIST_P12_BASE64": b64((self.tmp / "dist.p12").read_bytes()),
            "IOS_DIST_P12_PASSWORD": PASSWORD,
            "IOS_PROFILE_BASE64": b64(self.signed_profile(self.profile())),
            "ASC_API_KEY_P8_BASE64": b64((self.tmp / "asc.p8").read_bytes()),
            "ASC_API_KEY_ID": "ABC1234567",
            "ASC_API_ISSUER_ID": "00000000-0000-0000-0000-000000000000",
        }
        env.update(changes)
        return mock.patch.dict(os.environ, env)

    def project(self, build=18, version="1.1.1"):
        root = self.tmp / "project"
        root.mkdir(exist_ok=True)
        (root / "project.yml").write_text(
            '    MARKETING_VERSION: "%s"\n    CURRENT_PROJECT_VERSION: "%s"\n' % (version, build))
        return root

    @staticmethod
    def asc(latest):
        def fetch(url, token):
            if "/apps?" in url:
                return {"data": [
                    {"id": "2", "attributes": {"bundleId": release.BUNDLE_ID + ".other"}},
                    {"id": "1", "attributes": {"bundleId": release.BUNDLE_ID}},
                ]}
            return {"data": [{"attributes": {"version": str(latest)}}]}
        return fetch

    def preflight(self, latest=17, build=18, **env):
        with self.env(**env), mock.patch("sys.stdout", new_callable=io.StringIO) as out:
            release.preflight(fetch=self.asc(latest), root=self.project(build))
        return out.getvalue()

    def assertFails(self, text, **kwargs):
        with self.assertRaisesRegex(release.CheckError, text):
            self.preflight(**kwargs)


class PreflightTest(Fixtures):
    def test_good_inputs_pass_without_naming_the_profile(self):
        output = self.preflight()
        self.assertNotIn("test profile", output)
        self.assertNotIn(PASSWORD, output)

    def test_each_missing_secret_is_named(self):
        for name in release.SECRET_NAMES:
            self.assertFails(name, **{name: ""})

    def test_wrong_password_fails_without_printing_it(self):
        with self.assertRaises(release.CheckError) as caught:
            self.preflight(IOS_DIST_P12_PASSWORD="not-the-password")
        self.assertIn("does not open", str(caught.exception))
        self.assertNotIn("not-the-password", str(caught.exception))

    def test_bad_base64_and_stray_whitespace_fail(self):
        self.assertFails("not valid base64", IOS_DIST_P12_BASE64="!!!")
        self.assertFails("ASC_API_KEY_ID is malformed", ASC_API_KEY_ID="ABC1234567\n")

    def test_bad_profiles_fail(self):
        app_id = release.TEAM_ID + "." + release.BUNDLE_ID
        for text, change in (
            ("does not include the certificate", {"DeveloperCertificates": [self.other]}),
            ("not for team", {"TeamIdentifier": ["ABCDE12345"]}),
            ("not for com", {"Entitlements": {"application-identifier": release.TEAM_ID + ".*"}}),
            ("expired", {"ExpirationDate": datetime.datetime(2020, 1, 1)}),
            ("not an App Store", {"ProvisionedDevices": ["x"]}),
            ("not an App Store", {"Entitlements": {"application-identifier": app_id, "get-task-allow": True}}),
            ("unexpected characters", {"Name": 'a"; X = "'}),
        ):
            data = b64(self.signed_profile(self.profile(**change)))
            self.assertFails(text, IOS_PROFILE_BASE64=data)

    def test_build_number_must_be_new(self):
        self.assertFails("which is uploaded", build=17, latest=1)
        self.assertFails("not above App Store Connect", build=18, latest=18)
        self.assertFails("not above App Store Connect", build=19, latest=200)

    def test_profile_name_may_be_chinese(self):
        data = b64(self.signed_profile(self.profile(Name="匠镜 App Store")))
        self.preflight(IOS_PROFILE_BASE64=data)
        data = b64(self.signed_profile(self.profile(Name="$(HOME)")))
        self.assertFails("unexpected characters", IOS_PROFILE_BASE64=data)

    def test_codemagic_number_is_above_github_and_app_store_connect(self):
        root = self.project(build=25)
        self.assertEqual(release.codemagic_build_number(20, "17", root), 26)  # GitHub's 25 not listed yet
        self.assertEqual(release.codemagic_build_number(20, "40", root), 41)
        self.assertEqual(release.codemagic_build_number(60, "40", root), 60)
        for latest in ("", "None", "0"):
            with self.assertRaisesRegex(release.CheckError, "no latest build number"):
                release.codemagic_build_number(20, latest, root)

    def test_latest_build_reads_every_page(self):
        pages = {
            "apps": {"data": [{"id": "1", "attributes": {"bundleId": release.BUNDLE_ID}}]},
            "builds": {"data": [{"attributes": {"version": "9"}}], "links": {"next": "second"}},
            "second": {"data": [{"attributes": {"version": "17"}}]},
        }

        def fetch(url, token):
            return pages["apps" if "/apps?" in url else "builds" if "/builds?" in url else url]

        self.assertEqual(release.latest_build_number("t", fetch), 17)
        with self.assertRaisesRegex(release.CheckError, "does not see"):
            release.latest_build_number("t", lambda url, token: {"data": []})

    def test_token_signature_verifies(self):
        public = self.tmp / "asc.pub"
        run("openssl", "ec", "-in", str(self.tmp / "asc.p8"), "-pubout", "-out", str(public))
        for now in range(1, 9):  # r and s vary in length between signatures
            signing_input, signature = release.asc_token(self.tmp / "asc.p8", "K", "I", now).rsplit(".", 1)
            raw = base64.urlsafe_b64decode(signature + "==")
            self.assertEqual(len(raw), 64)
            der = b""
            for part in (raw[:32], raw[32:]):
                part = part.lstrip(b"\x00")
                if part[0] & 0x80:
                    part = b"\x00" + part
                der += b"\x02" + bytes([len(part)]) + part
            (self.tmp / "sig").write_bytes(b"\x30" + bytes([len(der)]) + der)
            result = release.openssl(["dgst", "-sha256", "-verify", str(public), "-signature", str(self.tmp / "sig")],
                                     signing_input.encode())
            self.assertEqual(result.returncode, 0)


class SigningSetupTest(Fixtures):
    def test_install_profile_and_export_options(self):
        with self.env():
            path, profile = release.install_profile(home=self.tmp / "home")
        self.assertEqual(path.name, profile["UUID"] + ".mobileprovision")
        self.assertEqual(path.stat().st_mode & 0o777, 0o600)
        options = release.export_options(profile["Name"])
        self.assertEqual(options["provisioningProfiles"], {release.BUNDLE_ID: "test profile"})
        self.assertFalse(options["manageAppVersionAndBuildNumber"])

    def test_tag_and_app_must_match_project(self):
        root = self.project()
        release.check_tag("ios-testflight/1.1.1-18", root)
        for tag in ("ios-testflight/1.1.1-19", "ios-testflight/1.1.0-18", "main"):
            with self.assertRaisesRegex(release.CheckError, "does not match"):
                release.check_tag(tag, root)
        app = self.tmp / "JiangJing.app"
        app.mkdir(exist_ok=True)
        info = {"CFBundleIdentifier": release.BUNDLE_ID, "CFBundleShortVersionString": "1.1.1",
                "CFBundleVersion": "18", "ITSAppUsesNonExemptEncryption": False}
        (app / "Info.plist").write_bytes(plistlib.dumps(info))
        with mock.patch("sys.stdout"):
            release.verify_app(app, root)
        (app / "Info.plist").write_bytes(plistlib.dumps(dict(info, CFBundleVersion="1")))
        with self.assertRaisesRegex(release.CheckError, "CFBundleVersion"):
            release.verify_app(app, root)


class ReleaseFilesTest(unittest.TestCase):
    def test_this_checkout_is_releasable(self):
        version, build = release.project_versions()
        self.assertGreater(build, release.UPLOADED_BUILD)
        pbxproj = (ROOT / "JiangJing.xcodeproj/project.pbxproj").read_text(encoding="utf-8")
        self.assertEqual(set(re.findall(r"MARKETING_VERSION = ([^;]+);", pbxproj)), {version})
        self.assertEqual(set(re.findall(r"CURRENT_PROJECT_VERSION = ([^;]+);", pbxproj)), {str(build)})

    def test_tests_gate_the_signing_jobs(self):
        signed = (ROOT / ".github/workflows/ios-testflight.yml").read_text(encoding="utf-8")
        ci = (ROOT / ".github/workflows/ci.yml").read_text(encoding="utf-8")
        self.assertIn("workflow_call:", ci)
        self.assertIn("swift test", ci)
        self.assertIn("xcodebuild test", ci)
        jobs = dict(re.findall(r"^  (\w+):\n((?:    .*\n|\s*\n)+)", signed.split("\njobs:\n")[1], re.M))
        self.assertIn("uses: ./.github/workflows/ci.yml", jobs["tests"])
        for name, body in jobs.items():
            if "secrets." in body:
                self.assertRegex(body, r"needs: \[checks, tests[,\]]", name)
                self.assertNotIn("if: always", body.split("steps:")[0], name)

    def test_workflows_keep_secrets_away_from_pull_requests(self):
        workflows = ROOT / ".github/workflows"
        ci = (workflows / "ci.yml").read_text(encoding="utf-8")
        signed = (workflows / "ios-testflight.yml").read_text(encoding="utf-8")
        self.assertNotIn("secrets.", ci)
        self.assertNotIn("environment:", ci)
        triggers = signed.split("\non:\n")[1].split("\npermissions:")[0]
        self.assertEqual(triggers.strip(), 'push:\n    tags: ["ios-testflight/*"]')
        for text in (ci, signed):
            self.assertNotIn("pull_request_target", text)
            self.assertIn("permissions:\n  contents: read\n", text)
            self.assertNotIn("upload-artifact", text)
            for action in re.findall(r"uses:\s*(\S+)", text):
                if action != "./.github/workflows/ci.yml":  # same commit as the caller
                    self.assertRegex(action, r"@[0-9a-f]{40}$")
            self.assertNotIn("secrets: inherit", text)
        self.assertEqual(set(re.findall(r"secrets\.(\w+)", signed)), set(release.SECRET_NAMES))


if __name__ == "__main__":
    unittest.main()
