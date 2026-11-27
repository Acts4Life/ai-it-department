"""PowerShell checks, run through pwsh: every script parses, and the redaction gate behaves.
Skipped when PowerShell 7 (pwsh) is not installed."""
import glob
import json
import os
import shutil
import subprocess
import unittest

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
PWSH = shutil.which("pwsh")


def pwsh(script):
    r = subprocess.run([PWSH, "-NoProfile", "-NonInteractive", "-Command", script], capture_output=True, text=True, timeout=120)
    return r.returncode, r.stdout.strip(), r.stderr.strip()


@unittest.skipUnless(PWSH, "pwsh not installed")
class PowerShellTests(unittest.TestCase):
    def test_every_script_parses(self):
        files = sorted(glob.glob(os.path.join(ROOT, "**", "*.ps1"), recursive=True))
        self.assertGreater(len(files), 10)
        listing = ",".join("'%s'" % f.replace("'", "''") for f in files)
        code, out, err = pwsh(
            "$bad=@(); foreach($f in @(%s)){ $e=$null; [void][System.Management.Automation.Language.Parser]::ParseFile($f,[ref]$null,[ref]$e); "
            "if($e.Count){ $bad += \"$f`: $($e[0].Message)\" } }; $bad -join \"`n\"" % listing)
        self.assertEqual(code, 0, err)
        self.assertEqual(out, "", "parse errors:\n" + out)

    def gate(self, text):
        lib = os.path.join(ROOT, "lib", "team-common.ps1").replace("'", "''")
        data = json.dumps(text).replace("'", "''")
        code, out, err = pwsh(". '%s'; $t = ConvertFrom-Json '%s'; $p = Protect-Text $t; [pscustomobject]@{ text=$p; safe=(Test-SecretFree $p) } | ConvertTo-Json -Compress" % (lib, data))
        self.assertEqual(code, 0, err)
        return json.loads(out)

    def test_labelled_secrets_are_hidden_and_pass_the_gate(self):
        r = self.gate("HA_TOKEN=abc123def456 api_key: xyz789 Authorization: Bearer qwerty12345")
        self.assertNotIn("abc123def456", r["text"])
        self.assertNotIn("xyz789", r["text"])
        self.assertNotIn("qwerty12345", r["text"])
        self.assertTrue(r["safe"])

    def test_long_random_strings_block_delivery(self):
        r = self.gate("value " + "A1b2C3d4" * 6)
        self.assertIn("<redacted-long-string>", r["text"])
        self.assertFalse(r["safe"])                       # a redaction marker means a human should look first

    def test_known_token_shapes_block_delivery(self):
        # Built at runtime so this file never contains a literal token shape that secret scanners would flag.
        fake_jwt = "ey" + "J" + "x" * 24 + "." + "ey" + "J" + "y" * 24
        fake_key = "-" * 5 + "BEGIN OPENSSH " + "PRIVATE KEY" + "-" * 5
        for sample in (fake_jwt, fake_key, "password = hunter2hunter2"):
            lib = os.path.join(ROOT, "lib", "team-common.ps1").replace("'", "''")
            code, out, err = pwsh(". '%s'; Test-SecretFree '%s'" % (lib, sample.replace("'", "''")))
            self.assertEqual(out, "False", sample)

    def test_plain_report_passes(self):
        r = self.gate("app-server: up 23 days, swap 1.1 of 4.0 GB, 4 containers Up")
        self.assertTrue(r["safe"])
        self.assertEqual(r["text"], "app-server: up 23 days, swap 1.1 of 4.0 GB, 4 containers Up")


class FileTests(unittest.TestCase):
    def test_json_and_python_files_are_valid(self):
        for f in glob.glob(os.path.join(ROOT, "**", "*.json"), recursive=True):
            with open(f, encoding="utf-8") as h:
                json.load(h)
        for f in glob.glob(os.path.join(ROOT, "**", "*.py"), recursive=True):
            with open(f, encoding="utf-8") as h:
                compile(h.read(), f, "exec")


if __name__ == "__main__":
    unittest.main()
