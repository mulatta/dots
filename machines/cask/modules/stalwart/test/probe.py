"""Clients of the mail machine, run inside the test VM. Every command prints JSON."""

from __future__ import annotations

import base64
import imaplib
import json
import smtplib
import socket
import ssl
import subprocess
import sys
import urllib.error
import urllib.request
from email.message import EmailMessage
from pathlib import Path
from typing import Any

MAIL = "mail.mulatta.io"
WEBMAIL = f"https://{MAIL}"
STALWART = "https://stalwart.mulatta.io"
IDM = "https://idm.mulatta.io"
IDM_TOKEN = Path("/run/idm-admin-token")
TLS = ssl.create_default_context()


def basic(user: str, password: str) -> str:
    return "Basic " + base64.b64encode(f"{user}:{password}".encode()).decode()


def http(
    method: str,
    url: str,
    body: Any = None,
    headers: dict[str, str] | None = None,
) -> tuple[int, dict[str, str], str]:
    data = None if body is None else json.dumps(body).encode()
    request = urllib.request.Request(
        url,
        data=data,
        headers={"Content-Type": "application/json", **(headers or {})},
        method=method,
    )
    try:
        with urllib.request.urlopen(request, context=TLS, timeout=30) as response:
            return response.status, dict(response.headers), response.read().decode()
    except urllib.error.HTTPError as error:
        return error.code, dict(error.headers), error.read().decode()


def idm(
    method: str, path: str, body: Any = None, headers: dict[str, str] | None = None
) -> Any:
    status, _, text = http(method, IDM + path, body, headers)
    if status != 200:
        msg = f"{method} {path}: HTTP {status}: {text}"
        raise RuntimeError(msg)
    return json.loads(text) if text else None


def as_admin(method: str, path: str, body: Any = None) -> Any:
    token = IDM_TOKEN.read_text()
    return idm(method, path, body, {"Authorization": f"Bearer {token}"})


def idm_password_login(user: str, password: str) -> str:
    _, headers, _ = http("POST", f"{IDM}/v1/auth", {"step": {"init": user}})
    session = {
        "X-KANIDM-AUTH-SESSION-ID": {k.lower(): v for k, v in headers.items()}[
            "x-kanidm-auth-session-id"
        ]
    }
    idm("POST", "/v1/auth", {"step": {"begin": "password"}}, session)
    done = idm("POST", "/v1/auth", {"step": {"cred": {"password": password}}}, session)
    return done["state"]["success"]


def idm_admin() -> str:
    """Sign in as the directory's administrator and keep the token for later commands."""
    recovered = subprocess.run(
        [
            "kanidmd",
            "scripting",
            "recover-account",
            "-c",
            "/etc/kanidm/server.toml",
            "idm_admin",
        ],
        check=True,
        capture_output=True,
        text=True,
    )
    password = json.loads(recovered.stdout)["output"]
    IDM_TOKEN.write_text(idm_password_login("idm_admin", password))
    return password


def unix_password(user: str, password: str) -> None:
    as_admin("POST", f"/v1/person/{user}/_unix", {"gidnumber": None, "shell": None})
    as_admin("PUT", f"/v1/person/{user}/_unix/_credential", {"value": password})


def reset_link(user: str) -> str:
    intent = as_admin("GET", f"/v1/person/{user}/_credential/_update_intent")
    return f"{IDM}/ui/reset?token={intent['token']}"


def jmap(user: str, password: str) -> str:
    status, _, _ = http(
        "GET",
        f"{WEBMAIL}/jmap/session",
        headers={"Authorization": basic(user, password)},
    )
    return "in" if status == 200 else f"HTTP {status}"


def dav(user: str, password: str, collection: str) -> str:
    status, _, _ = http(
        "PROPFIND",
        f"{WEBMAIL}/dav/{collection}/{user}/",
        headers={"Authorization": basic(user, password), "Depth": "0"},
    )
    return "in" if status == 207 else f"HTTP {status}"


def imap(user: str, password: str) -> str:
    client = imaplib.IMAP4_SSL(MAIL, 993, ssl_context=TLS, timeout=30)
    try:
        client.login(user, password)
    except imaplib.IMAP4.error as error:
        return f"refused: {error}"
    client.logout()
    return "in"


def managesieve(user: str, password: str) -> str:
    def reply(stream: Any) -> str:
        while True:
            line = stream.readline().decode().strip()
            if line.split(" ")[0] in ("OK", "NO", "BYE", ""):
                return line

    with socket.create_connection((MAIL, 4190), timeout=30) as plain:
        reader = plain.makefile("rb")
        reply(reader)
        plain.sendall(b"STARTTLS\r\n")
        reply(reader)
        with TLS.wrap_socket(plain, server_hostname=MAIL) as encrypted:
            reader = encrypted.makefile("rb")
            reply(reader)
            initial = base64.b64encode(f"\0{user}\0{password}".encode()).decode()
            encrypted.sendall(f'AUTHENTICATE "PLAIN" "{initial}"\r\n'.encode())
            answer = reply(reader)
    return "in" if answer.startswith("OK") else f"refused: {answer}"


def submission(user: str, password: str) -> str:
    with smtplib.SMTP_SSL(MAIL, 465, context=TLS, timeout=30) as client:
        try:
            client.login(user, password)
        except smtplib.SMTPException as error:
            return f"refused: {error}"
    return "in"


def http_sign_in(user: str, password: str) -> dict[str, str]:
    return {
        "jmap": jmap(user, password),
        "caldav": dav(user, password, "cal"),
        "carddav": dav(user, password, "card"),
    }


def sign_in(user: str, password: str) -> dict[str, str]:
    return {
        **http_sign_in(user, password),
        "imap": imap(user, password),
        "managesieve": managesieve(user, password),
        "submission": submission(user, password),
    }


def send(user: str, password: str, sender: str, recipient: str, subject: str) -> str:
    message = EmailMessage()
    message["From"] = sender
    message["To"] = recipient
    message["Subject"] = subject
    message.set_content("made up")
    with smtplib.SMTP_SSL(MAIL, 465, context=TLS, timeout=30) as client:
        try:
            client.login(user, password)
            client.send_message(message)
        except smtplib.SMTPException as error:
            return f"refused: {error}"
    return "sent"


def deliver(recipient: str, subject: str) -> str:
    """Hand a message over on port 25, as another mail server does."""
    with smtplib.SMTP(MAIL, 25, "sender.example", timeout=30) as client:
        try:
            client.sendmail(
                "someone@example.org",
                [recipient],
                f"From: someone@example.org\r\nTo: {recipient}\r\n"
                f"Subject: {subject}\r\nDate: Fri, 25 Dec 2026 00:00:00 +0000\r\n"
                f"Message-ID: <{subject.replace(' ', '-')}@example.org>\r\n\r\nmade up\r\n",
            )
        except smtplib.SMTPException as error:
            return f"refused: {error}"
    return "accepted"


def subjects(user: str, password: str) -> list[str]:
    client = imaplib.IMAP4_SSL(MAIL, 993, ssl_context=TLS, timeout=30)
    client.login(user, password)
    found = []
    for folder in ("INBOX", '"Junk Mail"'):
        client.select(folder, readonly=True)
        _, [numbers] = client.search(None, "ALL")
        for number in numbers.split():
            _, parts = client.fetch(number, "(BODY.PEEK[HEADER.FIELDS (SUBJECT)])")
            found += [
                part[1].decode().removeprefix("Subject: ").strip()
                for part in parts
                if isinstance(part, tuple)
            ]
    client.logout()
    return sorted(found)


def forge_after_ban() -> dict[str, int]:
    """Get banned as a scanner, then come back under made-up addresses."""
    http("GET", f"{STALWART}/form/made-up.php")
    return {
        f"{url} {headers}": http("GET", f"{url}/jmap/session", headers=headers)[0]
        for url in (STALWART, WEBMAIL)
        for headers in (
            {},
            {"Forwarded": "for=192.0.2.1"},
            {"Forwarded": "for=127.0.0.1"},
            {"X-Forwarded-For": "192.0.2.1"},
            {"X-Forwarded-For": "127.0.0.1"},
        )
    }


COMMANDS = {
    "idm-admin": idm_admin,
    "unix-password": unix_password,
    "reset-link": reset_link,
    "http-sign-in": http_sign_in,
    "sign-in": sign_in,
    "send": send,
    "deliver": deliver,
    "subjects": subjects,
    "forge-after-ban": forge_after_ban,
}

if __name__ == "__main__":
    print(json.dumps(COMMANDS[sys.argv[1]](*sys.argv[2:])))
