"""A person at the webmail in a headless browser, run inside the test VM."""

from __future__ import annotations

import json
import subprocess
import sys
from collections.abc import Generator
from contextlib import contextmanager
from pathlib import Path
from typing import Any

from playwright.sync_api import CDPSession, Page, sync_playwright

WEBMAIL = "https://mail.mulatta.io/en"
SHOTS = Path("/tmp/shots")
PASSKEY = Path("/tmp/passkey.json")
AUTHENTICATOR = {
    "protocol": "ctap2",
    "transport": "internal",
    "hasResidentKey": True,
    "hasUserVerification": True,
    "isUserVerified": True,
    "automaticPresenceSimulation": True,
}


@contextmanager
def browser(chromium: str) -> Generator[tuple[Page, CDPSession, str]]:
    SHOTS.mkdir(exist_ok=True)
    with sync_playwright() as playwright:
        instance = playwright.chromium.launch(
            executable_path=chromium, args=["--no-sandbox"]
        )
        page = instance.new_context(locale="en-US").new_page()
        page.set_default_timeout(30_000)
        page.on("console", lambda message: print(message.text, file=sys.stderr))
        page.on("dialog", lambda dialog: dialog.accept())
        devtools = page.context.new_cdp_session(page)
        devtools.send("WebAuthn.enable")
        added = devtools.send(
            "WebAuthn.addVirtualAuthenticator", {"options": AUTHENTICATOR}
        )
        try:
            yield page, devtools, added["authenticatorId"]
        except Exception:
            page.screenshot(path=SHOTS / "failure.png")
            print(page.url, page.inner_text("body")[:2000], file=sys.stderr)
            raise
        finally:
            instance.close()


def enrol(chromium: str, link: str) -> str:
    """Follow a credential reset link and save a passkey, as a person does."""
    with browser(chromium) as (page, devtools, authenticator):
        page.goto(link)
        page.get_by_role("button", name="Add Passkey", exact=True).click()
        page.locator("#passkey-label").fill("test key")
        page.locator("#passkeyNamingSubmitBtn").click()
        page.get_by_role("button", name="Save Changes").click()
        page.wait_for_url(lambda url: "/ui/reset" not in url)
        kept = devtools.send(
            "WebAuthn.getCredentials", {"authenticatorId": authenticator}
        )
        PASSKEY.write_text(json.dumps(kept["credentials"]))
    return "enrolled"


def webmail(chromium: str, name: str, user: str, password: str = "") -> dict[str, Any]:
    """Sign in, outlive a server restart and the access token, sign out."""
    seen: dict[str, Any] = {}

    with browser(chromium) as (page, devtools, authenticator):
        if PASSKEY.exists():
            for credential in json.loads(PASSKEY.read_text()):
                devtools.send(
                    "WebAuthn.addCredential",
                    {"authenticatorId": authenticator, "credential": credential},
                )

        def inbox(step: str) -> None:
            page.get_by_text("from noa").first.wait_for()
            for button in ("Got it", "Not now"):
                if page.get_by_role("button", name=button).is_visible():
                    page.get_by_role("button", name=button).click()
            page.screenshot(path=SHOTS / f"{name}-{step}.png")
            seen[step] = "inbox"

        page.goto(f"{WEBMAIL}/login")
        page.get_by_role("button", name="Sign in with SSO").click()
        page.wait_for_url(lambda url: not url.startswith(WEBMAIL))
        page.wait_for_load_state("networkidle")
        seen["sign-in page"] = page.url.split("/")[2]
        page.screenshot(path=SHOTS / f"{name}-login.png")
        if seen["sign-in page"] == "stalwart.mulatta.io":
            page.locator("input[type=text], input[type=email]").first.fill(user)
            page.locator("input[type=password]").first.fill(password)
            page.locator("button[type=submit]").first.click()
        else:
            page.locator("#username").fill(user)
            page.get_by_role("button", name="Begin").click()
            page.get_by_role("button", name="Proceed").click()
        inbox("inbox")

        page.reload()
        inbox("reload")

        subprocess.run(["systemctl", "restart", "stalwart.service"], check=True)
        for url in ("http://127.0.0.1:8080/healthz/live", f"{WEBMAIL}/login"):
            retry = ["--retry", "30", "--retry-delay", "1", "--retry-all-errors"]
            subprocess.run(["curl", "-sSf", "-o", "/dev/null", *retry, url], check=True)
        page.reload()
        inbox("after a restart")

        refreshed = []
        page.on(
            "response",
            lambda response: (
                refreshed.append((response.request.method, response.status))
                if "/api/auth/token" in response.url
                else None
            ),
        )
        subprocess.run(["date", "-s", "+61 minutes"], check=True, capture_output=True)
        page.reload()
        inbox("after an hour")
        seen["refresh"] = refreshed

        page.locator("button[aria-haspopup]").first.click()
        page.get_by_text(f"Sign out of {user}@mulatta.io").click()
        page.wait_for_url(f"{WEBMAIL}/login*")
        page.goto(WEBMAIL)
        page.get_by_role("button", name="Sign in with SSO").wait_for()
        page.screenshot(path=SHOTS / f"{name}-signed-out.png")
        seen["after sign-out"] = page.url
    return seen


if __name__ == "__main__":
    command = {"enrol": enrol, "webmail": webmail}[sys.argv[1]]
    print(json.dumps(command(*sys.argv[2:])))
