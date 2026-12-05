import base64
from contextlib import redirect_stdout
import hashlib
import io
import json
from pathlib import Path
import plistlib
import runpy
import subprocess
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch
from xml.etree import ElementTree
import zipfile

CHECKOUT = Path(__file__).resolve().parents[1]
PAIR = runpy.run_path(str(CHECKOUT / "scripts/paired-release.py"))
COMMIT = "a" * 40
REPOSITORY = "TestOwner/CraFork"
ROOT = PAIR["release_root"](REPOSITORY)
VERSION = "1.2.3"


class LocalPairTest(unittest.TestCase):
    def test_verifies_pair_and_fails_closed_before_publishing(self):
        with tempfile.TemporaryDirectory() as temporary:
            directory = Path(temporary)
            mac, windows, dist = (directory / name for name in ("mac", "windows", "dist"))
            mac.mkdir()
            windows.mkdir()
            sparkle_key = self.mac_assets(mac)
            windows_key = self.windows_assets(windows)
            notes = directory / "notes.md"
            notes.write_text("Paired testing release.\n")
            args = SimpleNamespace(macos=mac, windows=windows, output=dist, artifacts=dist,
                                   repository=REPOSITORY, version=VERSION, package_id="Cra.Test",
                                   notes=notes, publish=False)
            environment = {"CRA_SPARKLE_PUBLIC_KEY": sparkle_key, "CRA_WINDOWS_RELEASE_PUBLIC_KEY": windows_key}
            globals_ = PAIR["publish"].__globals__
            with patch.dict("os.environ", environment), patch.dict(globals_, {"release_source": lambda _: COMMIT}):
                PAIR["assemble"](args, COMMIT, CHECKOUT, ROOT)
                with patch.dict(globals_, {"github_release": self.unexpected_github}):
                    PAIR["publish"](args, COMMIT, CHECKOUT, ROOT)

                feed = dist / "appcast.xml"
                correct = feed.read_bytes()
                feed.write_bytes(correct.replace(REPOSITORY.encode(), b"AnotherOwner/Cra"))
                with self.assertRaisesRegex(ValueError, "another release"):
                    PAIR["publish"](args, COMMIT, CHECKOUT, ROOT)
                feed.write_bytes(correct)

                payload = PAIR["verify_windows"]
                with self.assertRaisesRegex(ValueError, "another update base URL"):
                    payload(dist, CHECKOUT, VERSION, COMMIT, "Cra.Test", "https://github.com/other/Cra/releases", exact=False)
                with self.assertRaisesRegex(ValueError, "another checkout"):
                    payload(dist, CHECKOUT, VERSION, "b" * 40, "Cra.Test", ROOT, exact=False)

                candidate = ElementTree.fromstring(correct)
                enclosure = candidate.find("./channel/item/enclosure")
                enclosure.set(PAIR["SPARKLE"] + "edSignature", base64.b64encode(bytes(64)).decode())
                stable = dist / "appcast-stable.xml"
                original_stable = stable.read_bytes()
                ElementTree.ElementTree(candidate).write(feed)
                ElementTree.ElementTree(candidate).write(stable)
                with self.assertRaisesRegex(ValueError, "Sparkle signature verification failed"):
                    PAIR["publish"](args, COMMIT, CHECKOUT, ROOT)
                feed.write_bytes(correct)
                stable.write_bytes(original_stable)

                self.verify_draft_flow(args, globals_)

    def mac_assets(self, mac):
        disk = mac / "disk"
        bundle = disk / PAIR["BUNDLE_INFO"]
        bundle.parent.mkdir(parents=True)
        signer = mac / "sign.swift"
        signer.write_text("""
import CryptoKit
import Foundation
let keyURL = URL(fileURLWithPath: CommandLine.arguments[1])
if CommandLine.arguments.count == 2 {
    let key = Curve25519.Signing.PrivateKey()
    try key.rawRepresentation.write(to: keyURL)
    print(key.publicKey.rawRepresentation.base64EncodedString())
} else {
    let key = try Curve25519.Signing.PrivateKey(rawRepresentation: Data(contentsOf: keyURL))
    let data = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2]))
    print(try key.signature(for: data).base64EncodedString())
}
""")
        key_file = mac / "private-key"
        key = subprocess.check_output(["swift", str(signer), str(key_file)], text=True).strip()
        for archive, image, current, stable in zip(PAIR["MAC_ARCHIVES"], PAIR["MAC_IMAGES"],
                                                    PAIR["MAC_FEEDS"][:2], PAIR["MAC_FEEDS"][2:]):
            bundle.write_bytes(plistlib.dumps({
                "CFBundleVersion": "202612050001", "CFBundleShortVersionString": VERSION,
                "CraReleaseSourceCommit": COMMIT, "SUPublicEDKey": key, "SUFeedURL": f"{ROOT}/latest/download/{current}",
            }))
            with zipfile.ZipFile(mac / archive, "w") as zipped:
                zipped.write(bundle, PAIR["BUNDLE_INFO"])
            subprocess.run(["hdiutil", "create", "-quiet", "-srcfolder", str(disk), "-format", "UDZO",
                            str(mac / image)], check=True)
            signature = subprocess.check_output(["swift", str(signer), str(key_file), str(mac / archive)], text=True).strip()
            for name in (current, stable):
                rss = ElementTree.Element("rss")
                item = ElementTree.SubElement(ElementTree.SubElement(rss, "channel"), "item")
                ElementTree.SubElement(item, PAIR["SPARKLE"] + "shortVersionString").text = VERSION
                ElementTree.SubElement(item, PAIR["SPARKLE"] + "version").text = "202612050001"
                ElementTree.SubElement(item, "enclosure", {"url": f"{ROOT}/download/v{VERSION}/{archive}",
                    "length": str((mac / archive).stat().st_size), PAIR["SPARKLE"] + "edSignature": signature})
                ElementTree.ElementTree(rss).write(mac / name)
        return key

    def windows_assets(self, windows):
        installer = windows / "Cra-Windows-x64-Setup.exe"
        package = windows / "Cra.Test-1.2.3-win-x64-full.nupkg"
        feed = windows / "Cra-updates-win-x64.json"
        installer.write_bytes(b"test installer bytes")
        package.write_bytes(b"test package bytes")

        def digest(path):
            return hashlib.sha256(path.read_bytes()).hexdigest()

        content = {"channel": "win-x64", "release": {
            "version": VERSION, "commit": COMMIT, "updateBaseURL": f"{ROOT}/latest/download/",
            "installer": {"name": installer.name, "size": installer.stat().st_size, "sha256": digest(installer)},
        }, "feed": {"Assets": [{
            "Type": "Full", "Version": VERSION, "PackageId": "Cra.Test", "FileName": package.name,
            "Size": package.stat().st_size, "SHA256": digest(package),
        }]}}
        payload = json.dumps(content).encode()
        private = windows.parent / "p256.pem"
        subprocess.run(["openssl", "ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", str(private)], check=True)
        key = subprocess.check_output(["openssl", "pkey", "-in", str(private), "-pubout", "-outform", "DER"])
        signature = subprocess.check_output(["openssl", "dgst", "-sha256", "-sign", str(private)], input=payload)
        feed.write_text(json.dumps({"payload": base64.b64encode(payload).decode(), "signature": base64.b64encode(signature).decode()}))
        (windows / "SHA256SUMS-Windows.txt").write_text(
            "".join(f"{digest(path)}  {path.name}\n" for path in (installer, package, feed)))
        return base64.b64encode(key).decode()

    def verify_draft_flow(self, args, globals_):
        tag = f"v{VERSION}"
        files = [{"name": path.name, "state": "uploaded", "size": path.stat().st_size,
                  "digest": f"sha256:{PAIR['sha256'](path)}"} for path in args.artifacts.iterdir()]
        draft = {"id": 42, "tag_name": tag, "draft": True, "prerelease": False, "assets": files}
        args.publish = True
        original_run = subprocess.run

        def run(command, **kwargs):
            if command[0] != "gh":
                return original_run(command, **kwargs)
            self.assertIn("--draft", command)

        with patch.dict(globals_, {
            "verify_remote_tag": Mock(),
            "github_release": Mock(side_effect=[[], [[draft]], {}, {**draft, "draft": False}]),
        }), patch.object(subprocess, "run", side_effect=run):
            with redirect_stdout(io.StringIO()):
                PAIR["publish"](args, COMMIT, CHECKOUT, ROOT)
            self.assertEqual(globals_["verify_remote_tag"].call_count, 2)
            self.assertIn("PATCH", globals_["github_release"].call_args_list[2].args)
            self.assertEqual(globals_["github_release"].call_args_list[-1].args[-1], "/latest")

        wrong = {**draft, "assets": [*files[:-1], {**files[-1], "digest": "sha256:bad"}]}
        with patch.dict(globals_, {"verify_remote_tag": Mock(),
                                   "github_release": Mock(side_effect=[[[]], [[wrong]]])}):
            with patch.object(subprocess, "run", side_effect=run):
                with self.assertRaisesRegex(ValueError, "asset failed verification"):
                    PAIR["publish"](args, COMMIT, CHECKOUT, ROOT)
            self.assertEqual(globals_["github_release"].call_count, 2)

    @staticmethod
    def unexpected_github(*_):
        raise AssertionError("Dry-run contacted GitHub")


if __name__ == "__main__":
    unittest.main()
