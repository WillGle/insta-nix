#!/usr/bin/env python3
"""D04 release verification with disposable keys and real ssh-keygen/jq."""
import hashlib
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "install"))
import orchestration_checks as checks


def digest(data):
    return hashlib.sha256(data).hexdigest()


class SignedRelease(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="d04-signed-")
        self.base = Path(self.temp.name)
        self.bundle = self.base / "bundle"
        self.bundle.mkdir()
        self.key = self.base / "synthetic-key"
        subprocess.run(["ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-f", str(self.key)],
                       check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        public_key = self.key.with_suffix(".pub").read_text().strip().split()[:2]
        self.anchor = self.base / "allowed-signers"
        self.anchor.write_text("fixture " + " ".join(public_key) + "\n")
        self.anchor_sha = digest(self.anchor.read_bytes())
        self.identity = {"schemaVersion": 1, "hostId": "laptop", "profile": "laptop",
                         "architecture": "x86_64-linux", "osWholeDiskById": "/dev/disk/by-id/fixture",
                         "osSerial": "fixture-serial", "rootFsUuid": "11111111-2222-3333-4444-555555555555",
                         "espFatVolumeUuid": "AAAA-BBBB", "vaultFsUuid": "99999999-8888-7777-6666-555555555555"}
        self.expected_identity = self.base / "approved-identity.json"
        self.expected_identity.write_text(json.dumps(self.identity))
        self.inventory = {"schemaVersion": 1, "identity": self.identity,
                          "inventory": {"hostId": "laptop", "rootFsUuid": self.identity["rootFsUuid"],
                                        "espFatVolumeUuid": self.identity["espFatVolumeUuid"],
                                        "vaultFsUuid": self.identity["vaultFsUuid"],
                                        "profile": "laptop", "architecture": "x86_64-linux"}}
        (self.bundle / "inventory.json").write_text(json.dumps(self.inventory))
        (self.bundle / "closure.nar").write_bytes(b"synthetic closure")
        (self.bundle / "source.bundle").write_bytes(b"synthetic bundle")
        system = "/nix/store/" + "a" * 32 + "-nixos-system-fixture"
        (self.bundle / "release").write_text("\n".join(["b" * 40, "laptop-base", system,
            "/dev/disk/by-uuid/" + self.identity["rootFsUuid"],
            "/dev/disk/by-uuid/" + self.identity["espFatVolumeUuid"],
            "/dev/disk/by-uuid/" + self.identity["vaultFsUuid"]]) + "\n")
        manifest = "".join(digest((self.bundle / name).read_bytes()) + "  " + name + "\n"
                           for name in ("closure.nar", "source.bundle", "release", "inventory.json"))
        (self.bundle / "SHA256SUMS").write_text(manifest)
        report = {"schema": 1, "commit": "b" * 40, "overall": "pass", "architecture": "x86_64-linux",
                  "profiles": ["laptop-base", "laptop"],
                  "checks": [{"id": name, "required": True, "status": "pass"}
                             for name in sorted(checks.REQUIRED_CHECKS)]}
        self.report = report
        (self.bundle / "validation-report.json").write_text(json.dumps(report))
        size = sum((self.bundle / name).stat().st_size for name in
                   ("closure.nar", "source.bundle", "release", "inventory.json"))
        self.release = {"schema": 1, "sourceRevision": "b" * 40, "commit": "b" * 40,
                        "tag": "release-stable-fixture", "hostProfile": "laptop-base", "profile": "laptop-base",
                        "architecture": "x86_64-linux", "systemStorePath": system,
                        "inventoryBinding": self.identity, "manifestDigest": digest(manifest.encode()),
                        "validationReport": report, "artifactSize": size}
        (self.bundle / "release.json").write_text(json.dumps(self.release))
        self.sign("SHA256SUMS")
        self.sign("release.json")
        self.binding = {"releaseSha": "b" * 40, "stableTag": "release-stable-fixture",
                        "manifestSha256": digest(manifest.encode()),
                        "inventorySha256": digest((self.bundle / "inventory.json").read_bytes()),
                        "diskById": self.identity["osWholeDiskById"], "diskSerial": self.identity["osSerial"],
                        "profile": "laptop-base", "backupApproval": "synthetic-approval",
                        "sshHost": "fixture-host", "sshUser": "operator", "sshPort": 2222,
                        "knownHostsSha256": "e" * 64, "remoteBundle": "/var/lib/release",
                        "reconnectTimeout": 300, "trustAnchorSha256": self.anchor_sha,
                        "signerIdentity": "fixture"}

    def tearDown(self):
        self.temp.cleanup()

    def sign(self, name):
        signature = self.bundle / (name + ".sig")
        signature.unlink(missing_ok=True)
        subprocess.run(["ssh-keygen", "-q", "-Y", "sign", "-f", str(self.key), "-n", "insta-nix-release",
                        str(self.bundle / name)], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    def verify(self):
        return checks.verify_release(self.binding, str(self.bundle), str(self.expected_identity), str(self.anchor),
                                     self.anchor_sha, "fixture", str(ROOT / "scripts/verify-release.sh"))

    def test_valid_release_and_signed_missing_validation_are_distinguished(self):
        self.assertEqual(self.verify(), self.identity)
        # A trusted signer can still produce bad or incomplete evidence. Re-sign
        # a deliberately incomplete report and require rejection after signature verification.
        bad_report = {**self.report, "checks": []}
        (self.bundle / "validation-report.json").write_text(json.dumps(bad_report))
        (self.bundle / "release.json").write_text(json.dumps({**self.release, "validationReport": bad_report}))
        self.sign("release.json")
        with self.assertRaises(checks.CheckError):
            self.verify()

    def test_tampered_signed_metadata_and_wrong_inventory_are_rejected(self):
        (self.bundle / "release.json").write_text(json.dumps({**self.release, "tag": "stable-tampered"}))
        with self.assertRaises(checks.CheckError):
            self.verify()
        (self.bundle / "release.json").write_text(json.dumps(self.release))
        self.expected_identity.write_text(json.dumps({**self.identity, "osSerial": "other"}))
        with self.assertRaises(checks.CheckError):
            self.verify()

    def test_shared_inventory_rejects_other_host_even_when_signed(self):
        other = {**self.identity, "hostId": "other-host"}
        inventory = {**self.inventory, "identity": other,
                     "inventory": {**self.inventory["inventory"], "hostId": "other-host"}}
        (self.bundle / "inventory.json").write_text(json.dumps(inventory))
        self.expected_identity.write_text(json.dumps(other))
        manifest = "".join(digest((self.bundle / name).read_bytes()) + "  " + name + "\n"
                           for name in ("closure.nar", "source.bundle", "release", "inventory.json"))
        (self.bundle / "SHA256SUMS").write_text(manifest)
        self.binding["manifestSha256"] = digest(manifest.encode())
        self.binding["inventorySha256"] = digest((self.bundle / "inventory.json").read_bytes())
        size = sum((self.bundle / name).stat().st_size for name in
                   ("closure.nar", "source.bundle", "release", "inventory.json"))
        (self.bundle / "release.json").write_text(json.dumps({**self.release,
            "inventoryBinding": other, "manifestDigest": self.binding["manifestSha256"], "artifactSize": size}))
        self.sign("SHA256SUMS")
        self.sign("release.json")
        with self.assertRaises(checks.CheckError):
            self.verify()


if __name__ == "__main__":
    unittest.main()
