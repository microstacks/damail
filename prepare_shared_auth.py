"""Assemble the HTTPS DaMail preview using published component images."""

import argparse
import base64
import hashlib
import json
from pathlib import Path
import re
from urllib.parse import urlsplit


ROOT = Path(__file__).resolve().parent
PUBLIC = "https://damail.microstacks.local"
IMAGE = re.compile(r"[^\s@]+@sha256:[0-9a-f]{64}")


def load(path):
    return json.loads(path.read_text())


def write(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(value, indent=2) + "\n")


def with_env(block, **env):
    block["env"] = [item for item in block.get("env", []) if item["key"] not in env]
    block["env"].extend({"key": key, "value": value} for key, value in env.items())


def with_image(block, image):
    block["image"] = {"name": image}
    block["hash"] = hashlib.md5(f"/{image}".encode()).hexdigest()


def dependency(path, image, port, virtual, command, args, mode="absolute"):
    block = {
        "version": 1, "type": "service", "name": path[1:], "path": path,
        "rank": 2, "mode": mode, "command": command, "args": args,
        "env": [{"key": "com.microstacks.block.bind", "value": "true"}],
        "health": {"disabled": True},
        "endpoints": [{"port": port, "virtual": virtual, "protocol": "tcp"}],
    }
    with_image(block, image)
    return block


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for arg in ("image", "auth-image", "google-image"):
        parser.add_argument("--" + arg, required=True)
    parser.add_argument("--pipes-origin", default="https://stackhub-oauth.onrender.com")
    parser.add_argument("--sign-in-mode", choices=("stackhub", "workos"), default="stackhub")
    parser.add_argument("--output", type=Path, required=True)
    options = parser.parse_args()
    if not all(IMAGE.fullmatch(image) for image in (options.image, options.auth_image, options.google_image)):
        parser.error("All three images must be pinned by digest")
    broker = urlsplit(options.pipes_origin)
    if not re.fullmatch(r"https://[A-Za-z0-9.-]+", options.pipes_origin):
        parser.error("Use an HTTPS StackHub origin without a path or port")
    out = options.output

    root = load(ROOT / ".block")
    owned = options.sign_in_mode == "stackhub"
    issuer = options.pipes_origin if owned else next(item["value"] for item in root["env"] if item["key"] == "DAMAIL_WORKOS_ISSUER")
    stale = {"DAMAIL_WORKOS_CLIENT_ID", "DAMAIL_STACKHUB_ISSUER", "DAMAIL_STACKHUB_OWNED_AUTH", "DAMAIL_GMAIL_STACKHUB_ORIGIN"}
    if owned:
        stale.update({"DAMAIL_WORKOS_ISSUER", "DAMAIL_WORKOS_PIPES_ORIGIN", "DAMAIL_GMAIL_COMPONENT_ORIGIN"})
    root["env"] = [item for item in root["env"] if item["key"] not in stale]
    with_image(root, options.image)
    key = "secret://127.0.0.1:7373/stackhub-router-key"
    with_env(root, PUBLIC_URL=PUBLIC, COOKIE_SECURE="true", DAMAIL_BROWSER_ORIGIN=PUBLIC,
             DAMAIL_STACKHUB_AUTH="1", DAMAIL_STACKHUB_ROUTER_KEY=key, DAMAIL_GENERIC_MAIL="1",
             DAMAIL_STACKHUB_ISSUER=issuer,
             DAMAIL_MICROSOFT_PIPES_ORIGIN=options.pipes_origin,
             DAMAIL_MICROSOFT_COMPONENT_ORIGIN="http://127.0.0.1:18192")
    if owned:
        with_env(root, DAMAIL_STACKHUB_OWNED_AUTH="1", DAMAIL_GMAIL_STACKHUB_ORIGIN=options.pipes_origin,
                 DAMAIL_GMAIL_COMPONENT_ORIGIN="http://127.0.0.1:18190")
    else:
        with_env(root, DAMAIL_WORKOS_PIPES_ORIGIN=options.pipes_origin, DAMAIL_GMAIL_COMPONENT_ORIGIN="http://127.0.0.1:18190")
    for item in root["env"]:
        if item["key"] == "com.microstacks.require.endpoint":
            item["value"] = ",".join(dict.fromkeys(item["value"].split(",") +
                                                 ["127.0.0.1:18190", "127.0.0.1:18191", "127.0.0.1:18192"]))
    write(out / ".block", root)

    auth = dependency("/stack-auth", options.auth_image, 8788, 18191, ["node"], ["/app/main.mjs"])
    with_env(auth, STACK_AUTH_PUBLIC_ORIGIN=PUBLIC, STACK_AUTH_APP_NAME="DaMail",
             STACK_AUTH_ISSUER=issuer, STACK_AUTH_BROKER_ORIGIN=options.pipes_origin,
             STACK_AUTH_SIGN_IN_MODE=options.sign_in_mode,
             STACK_AUTH_ROUTER_KEY=key)
    write(out / "stack-auth" / ".block", auth)
    secret_link = load(ROOT / "database" / "credentials" / ".block")
    secret_link["path"] = "/stack-auth/credentials"
    write(out / "stack-auth" / "credentials" / ".block", secret_link)
    for path in ("database/.block", "database/credentials/.block", "credentials/.block"):
        write(out / path, load(ROOT / path))

    google = dependency("/google-auth", options.google_image, 8787, 18190,
                        ["/usr/local/bin/google-authorization"], [], mode="relative")
    with_env(google, GOOGLE_AUTHORIZATION_STACKHUB_HOST=broker.hostname, GOOGLE_AUTHORIZATION_PRODUCT="damail",
             GOOGLE_AUTHORIZATION_PROFILE="gmail-imap")
    write(out / "google-auth" / ".block", google)

    microsoft = load(ROOT / "microsoft.mount.json")
    with_env(microsoft, MICROSOFT_AUTHORIZATION_STACKHUB_HOST=broker.hostname)
    write(out / "microsoft" / ".block", microsoft)

    router = load(ROOT / ".stack")
    caddy = base64.b64encode((ROOT / "shared-auth.Caddyfile").read_bytes()).decode("ascii")
    router["args"] = ["-ec", r"""printf '%s' "\$DAMAIL_CADDYFILE" | base64 -d | exec caddy run --config /dev/stdin --adapter caddyfile"""]
    router["endpoints"] = [{"port": port, "protocol": "tcp"} for port in (80, 443)]
    router["volumes"] = [
        {"type": "volume", "source": "damail-tls", "target": "/data"},
        {"type": "volume", "source": "microstacks-local-tls", "target": "/run/microstacks/tls", "readOnly": True},
    ]
    with_env(router, DAMAIL_CADDYFILE=caddy)
    write(out / ".stack", router)


if __name__ == "__main__":
    main()
