import base64
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]


def load(path):
    return json.loads(path.read_text())


class SharedAuth(unittest.TestCase):
    def test_stack_pins_components_and_keeps_existing_volumes(self):
        with tempfile.TemporaryDirectory() as folder:
            stack = Path(folder) / "damail"
            image = lambda name: "microstacks/" + name + "@sha256:" + "a" * 64
            subprocess.run([sys.executable, str(ROOT / "prepare_shared_auth.py"),
                            "--image", image("damail"), "--auth-image", image("stackhub-auth"),
                            "--google-image", image("google-authorization"),
                            "--output", str(stack)], check=True)
            for path in [".block", "database/.block", "credentials/.block"]:
                with self.subTest(path=path):
                    self.assertEqual(load(stack / path)["volumes"], load(ROOT / path)["volumes"])
            router = load(stack / ".stack")
            self.assertEqual(router["endpoints"], [
                {"port": 80, "protocol": "tcp"},
                {"port": 443, "protocol": "tcp"},
            ])
            self.assertEqual(router["volumes"], [
                {"type": "volume", "source": "damail-tls", "target": "/data"},
                {"type": "volume", "source": "microstacks-local-tls",
                 "target": "/run/microstacks/tls", "readOnly": True},
            ])
            self.assertEqual(router["volumes"], load(ROOT / ".stack")["volumes"])
            caddy_env = {value["key"]: value["value"] for value in router["env"]}
            generated = base64.b64decode(caddy_env["DAMAIL_CADDYFILE"])
            self.assertEqual(generated, (ROOT / "shared-auth.Caddyfile").read_bytes())
            self.assertNotIn("DAMAIL_WORKOS_CLIENT_ID", {value["key"] for value in load(stack / ".block")["env"]})
            self.assertEqual(load(stack / "stack-auth/.block")["endpoints"][0]["virtual"], 18191)
            google = load(stack / "google-auth/.block")
            self.assertEqual(google["endpoints"][0]["virtual"], 18190)
            self.assertIn({"key": "GOOGLE_AUTHORIZATION_PRODUCT", "value": "damail"}, google["env"])
            self.assertIn({"key": "GOOGLE_AUTHORIZATION_PROFILE", "value": "gmail-imap"}, google["env"])
            microsoft = load(stack / "microsoft/.block")
            self.assertEqual(microsoft["type"], "service")
            self.assertEqual(microsoft["endpoints"][0]["virtual"], 18192)
            microsoft_env = {value["key"]: value["value"] for value in microsoft["env"]}
            self.assertNotIn("MICROSOFT_AUTHORIZATION_APP", microsoft_env)
            self.assertIn(b"/api/mail/microsoft/", base64.b64decode(microsoft_env["MICROSOFT_AUTHORIZATION_CADDYFILE"]))
            self.assertEqual(microsoft_env["MICROSOFT_AUTHORIZATION_START_PATH"], "/api/oauth/microsoft/authorize")
            app_env = {value["key"]: value["value"] for value in load(stack / ".block")["env"]}
            self.assertIn("127.0.0.1:18192", app_env["com.microstacks.require.endpoint"].split(","))
            self.assertEqual(app_env["DAMAIL_GENERIC_MAIL"], "1")
            self.assertEqual(app_env["DAMAIL_STACKHUB_OWNED_AUTH"], "1")
            self.assertEqual(app_env["DAMAIL_STACKHUB_ISSUER"], "https://stackhub-oauth.onrender.com")
            self.assertEqual(app_env["DAMAIL_GMAIL_STACKHUB_ORIGIN"], app_env["DAMAIL_STACKHUB_ISSUER"])
            self.assertEqual(app_env["DAMAIL_GMAIL_COMPONENT_ORIGIN"], "http://127.0.0.1:18190")
            self.assertNotIn("DAMAIL_WORKOS_ISSUER", app_env)
            self.assertNotIn("DAMAIL_WORKOS_PIPES_ORIGIN", app_env)
            auth_env = {value["key"]: value["value"] for value in load(stack / "stack-auth/.block")["env"]}
            self.assertEqual(auth_env["STACK_AUTH_ISSUER"], app_env["DAMAIL_STACKHUB_ISSUER"])
            self.assertEqual(auth_env["STACK_AUTH_SIGN_IN_MODE"], "stackhub")

    def test_pinned_gateway_uses_installer_tls(self):
        env = {item["key"]: item["value"] for item in load(ROOT / ".stack")["env"]}
        caddy = base64.b64decode(env["DAMAIL_CADDYFILE"])
        self.assertIn(b"\ttls /run/microstacks/tls/local/wildcard.crt /run/microstacks/tls/local/wildcard.key\n", caddy)
        self.assertEqual(caddy, (ROOT / "shared-auth.Caddyfile").read_bytes())

    def test_credential_upgrade_keeps_postgres_password_and_stabilizes_router_key(self):
        with tempfile.TemporaryDirectory() as folder:
            store = Path(folder) / "secrets.json"
            original = {"postgres-password": "test-only", "database-url": "existing"}
            store.write_text(json.dumps(original))
            code = load(ROOT / "credentials/.block")["args"][-1]
            env = {**os.environ, "MICROSTACKS_SECRET_FILE": str(store)}
            subprocess.run([sys.executable, "-c", code], env=env, check=True)
            result = load(store)
            self.assertEqual(result["postgres-password"], original["postgres-password"])
            self.assertEqual(result["database-url"], original["database-url"])
            self.assertRegex(result["stackhub-router-key"], r"^[A-Za-z0-9_-]{43}$")
            subprocess.run([sys.executable, "-c", code], env=env, check=True)
            self.assertEqual(load(store), result)
