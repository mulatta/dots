import copy
import json
import tempfile
import threading
import unittest
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any

from provision import (
    PRINCIPALS,
    build_principal_patch,
    declared_grant_diff,
    load_resources,
    reconcile_mailbox_acls,
    reconcile_principals,
    validate_mailbox_acls,
    validate_principals,
)
from stalwart_api import StalwartClient, method_response, quote_name

PRINCIPAL_PATH = "/api/principal"


class FakeStalwart:
    def __init__(
        self,
        principals: list[dict[str, Any]],
        mailboxes: dict[str, list[dict[str, Any]]] | None = None,
        missing_status: int = 404,
    ) -> None:
        self.principals = {principal["name"]: principal for principal in principals}
        self.mailboxes = mailboxes or {}
        self.missing_status = missing_status
        self.applies_sharing = True
        self.sharing_updates: list[dict[str, Any]] = []

    def handle(self, method: str, path: str, body: Any) -> tuple[int, Any]:
        if (method, path) == ("POST", PRINCIPAL_PATH):
            principal = {**body, "id": str(len(self.principals) + 1)}
            self.principals[principal["name"]] = principal
            return 200, {"data": principal["id"]}
        if path.startswith(f"{PRINCIPAL_PATH}/"):
            name = urllib.parse.unquote(path.removeprefix(f"{PRINCIPAL_PATH}/"))
            return self.principal(method, name, body)
        if (method, path) == ("GET", "/.well-known/jmap"):
            return 200, {"primaryAccounts": {PRINCIPALS: "admin"}}
        if (method, path) == ("POST", "/jmap/"):
            return 200, {"methodResponses": self.jmap(body["methodCalls"])}
        return 400, {"detail": f"unexpected {method} {path}"}

    def principal(self, method: str, name: str, body: Any) -> tuple[int, Any]:
        current = self.principals.get(name)
        if current is None:
            if self.missing_status == 404:
                return 404, {"title": "Not Found"}
            return 200, {"error": "notFound"}
        if method == "GET":
            return 200, {"data": copy.deepcopy(current)}
        if method == "PATCH" and all(change["action"] == "set" for change in body):
            for change in body:
                current[change["field"]] = change["value"]
            return 200, {"data": None}
        return 400, {"detail": f"unexpected {method} principal {name}"}

    def jmap(self, calls: list[list[Any]]) -> list[list[Any]]:
        results: dict[str, Any] = {}
        responses = []
        for name, args, call_id in calls:
            results[call_id] = self.method(name, args, results)
            responses.append([name, results[call_id], call_id])
        return responses

    def method(self, name: str, args: dict[str, Any], results: dict[str, Any]) -> Any:
        if name == "Principal/query":
            text = args["filter"]["text"]
            return {
                "ids": [p["id"] for p in self.principals.values() if text in p["name"]]
            }
        if name == "Principal/get":
            ids = results[args["#ids"]["resultOf"]]["ids"]
            return {
                "list": [
                    {"id": p["id"], "name": p["name"]}
                    for p in self.principals.values()
                    if p["id"] in ids
                ]
            }
        if name == "Mailbox/get":
            return {"list": copy.deepcopy(self.mailboxes.get(args["accountId"], []))}
        if name == "Mailbox/set":
            for mailbox_id, update in args["update"].items():
                self.sharing_updates.append(update)
                for entry in self.mailboxes[args["accountId"]]:
                    if self.applies_sharing and entry["id"] == mailbox_id:
                        entry["shareWith"] = update["shareWith"]
            return {"updated": dict.fromkeys(args["update"])}
        return {"type": "unknownMethod"}


def serve(test: unittest.TestCase, stalwart: FakeStalwart) -> StalwartClient:
    class Handler(BaseHTTPRequestHandler):
        def do_GET(self) -> None:
            self.answer("GET")

        def do_POST(self) -> None:
            self.answer("POST")

        def do_PATCH(self) -> None:
            self.answer("PATCH")

        def answer(self, method: str) -> None:
            length = int(self.headers.get("Content-Length") or 0)
            body = json.loads(self.rfile.read(length)) if length else None
            status, payload = stalwart.handle(method, self.path, body)
            data = json.dumps(payload).encode()
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def log_message(self, format: str, *args: Any) -> None:
            pass

    server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    test.addCleanup(server.server_close)
    test.addCleanup(server.shutdown)
    return StalwartClient(f"http://127.0.0.1:{server.server_port}", "admin", "pw")


class ReconcilePrincipalsTest(unittest.TestCase):
    def test_creates_a_principal_the_server_does_not_have(self) -> None:
        desired = validate_principals(
            [
                {
                    "type": "oauthClient",
                    "name": "app",
                    "description": "App",
                    "urls": ["https://app.example/callback"],
                }
            ]
        )
        for missing_status in (404, 200):
            with self.subTest(missing_status=missing_status):
                stalwart = FakeStalwart([], missing_status=missing_status)
                reconcile_principals(serve(self, stalwart), desired)
                self.assertEqual(
                    stalwart.principals["app"],
                    {
                        "id": "1",
                        "type": "oauthClient",
                        "name": "app",
                        "description": "App",
                        "urls": ["https://app.example/callback"],
                    },
                )

    def test_updates_the_fields_that_differ(self) -> None:
        stalwart = FakeStalwart(
            [
                {
                    "id": "1",
                    "type": "oauthClient",
                    "name": "app",
                    "description": "App",
                    "urls": ["https://old.example/callback"],
                }
            ]
        )
        desired = validate_principals(
            [
                {
                    "type": "oauthClient",
                    "name": "app",
                    "description": "App",
                    "urls": ["https://app.example/callback"],
                }
            ]
        )
        reconcile_principals(serve(self, stalwart), desired)
        self.assertEqual(
            stalwart.principals["app"]["urls"], ["https://app.example/callback"]
        )


class ReconcileMailboxAclsTest(unittest.TestCase):
    def setUp(self) -> None:
        self.stalwart = FakeStalwart(
            [
                {"id": "1", "type": "individual", "name": "owner"},
                {"id": "2", "type": "individual", "name": "reader"},
                {"id": "3", "type": "individual", "name": "friend"},
            ],
            mailboxes={
                "1": [
                    {
                        "id": "m",
                        "role": "inbox",
                        "shareWith": {
                            "2": {"mayDelete": True},
                            "3": {"mayReadItems": True},
                        },
                    }
                ]
            },
        )
        self.acls = [
            {
                "account": "owner",
                "role": "inbox",
                "shareWith": {"reader": ["mayReadItems", "maySetSeen"]},
            }
        ]

    def test_sets_declared_grantee_and_keeps_undeclared_ones(self) -> None:
        reconcile_mailbox_acls(serve(self, self.stalwart), self.acls)
        self.assertEqual(
            self.stalwart.sharing_updates,
            [
                {
                    "shareWith": {
                        "2": {"mayReadItems": True, "maySetSeen": True},
                        "3": {"mayReadItems": True},
                    }
                }
            ],
        )

    def test_sharing_the_server_does_not_apply_raises(self) -> None:
        self.stalwart.applies_sharing = False
        with self.assertRaises(RuntimeError):
            reconcile_mailbox_acls(serve(self, self.stalwart), self.acls)


class LoadResourcesTest(unittest.TestCase):
    def test_rejects_an_invalid_principal(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "resources.json"
            path.write_text(
                json.dumps({"principals": [{"type": "group", "name": "a"}]})
            )
            with self.assertRaises(ValueError):
                load_resources(path)


class DeclaredGrantDiffTest(unittest.TestCase):
    def test_grants_every_right_on_an_unshared_mailbox(self) -> None:
        diff = declared_grant_diff(
            {"shareWith": None}, {"b": ["mayReadItems", "maySetSeen"]}
        )
        self.assertEqual(diff, {"b": {"mayReadItems": True, "maySetSeen": True}})

    def test_revokes_rights_the_grant_does_not_declare(self) -> None:
        entry = {"shareWith": {"b": {"mayReadItems": True, "mayDelete": True}}}
        diff = declared_grant_diff(entry, {"b": ["mayReadItems"]})
        self.assertEqual(diff, {"b": {"mayDelete": False}})

    def test_matching_grant_needs_no_change(self) -> None:
        entry = {"shareWith": {"b": {"mayReadItems": True}}}
        self.assertEqual(declared_grant_diff(entry, {"b": ["mayReadItems"]}), {})

    def test_right_held_as_false_is_not_held(self) -> None:
        entry = {"shareWith": {"b": {"mayReadItems": False, "mayDelete": False}}}
        diff = declared_grant_diff(entry, {"b": ["mayReadItems"]})
        self.assertEqual(diff, {"b": {"mayReadItems": True}})

    def test_leaves_undeclared_grantees_alone(self) -> None:
        entry = {"shareWith": {"c": {"mayDelete": True}}}
        diff = declared_grant_diff(entry, {"b": ["mayReadItems"]})
        self.assertEqual(diff, {"b": {"mayReadItems": True}})


class BuildPrincipalPatchTest(unittest.TestCase):
    def test_sets_each_changed_field(self) -> None:
        current = {"type": "list", "members": ["a"], "description": "old"}
        desired = {
            "type": "list",
            "name": "team",
            "members": ["a", "b"],
            "description": "new",
        }
        self.assertCountEqual(
            build_principal_patch(current, desired),
            [
                {"action": "set", "field": "members", "value": ["a", "b"]},
                {"action": "set", "field": "description", "value": "new"},
            ],
        )

    def test_unchanged_principal_needs_no_patch(self) -> None:
        current = {"type": "domain", "description": "mail"}
        desired = {"type": "domain", "name": "example.org", "description": "mail"}
        self.assertEqual(build_principal_patch(current, desired), [])

    def test_absent_value_matches_empty_value(self) -> None:
        current = {"type": "individual", "emails": None}
        desired = {
            "type": "individual",
            "name": "a",
            "emails": [],
            "description": "",
        }
        self.assertEqual(build_principal_patch(current, desired), [])

    def test_keeps_fields_the_resources_do_not_declare(self) -> None:
        current = {"type": "oauthClient", "urls": ["https://a.example"]}
        desired = {"type": "oauthClient", "name": "app"}
        self.assertEqual(build_principal_patch(current, desired), [])

    def test_refuses_to_change_type(self) -> None:
        with self.assertRaises(ValueError):
            build_principal_patch({"type": "individual"}, {"type": "list", "name": "a"})


class ValidatePrincipalsTest(unittest.TestCase):
    def test_turns_null_values_into_empty_ones(self) -> None:
        principals = [
            {"type": "list", "name": "team", "members": None, "description": None}
        ]
        self.assertEqual(
            validate_principals(principals),
            [{"type": "list", "name": "team", "members": [], "description": ""}],
        )

    def test_rejects_invalid_principals(self) -> None:
        cases = {
            "duplicate name": [
                {"type": "individual", "name": "a"},
                {"type": "list", "name": "a"},
            ],
            "unsupported type": [{"type": "group", "name": "a"}],
            "empty name": [{"type": "individual", "name": ""}],
            "non-string name": [{"type": "individual", "name": 1}],
            "non-list member": [{"type": "list", "name": "a", "members": "b"}],
            "non-string member": [{"type": "list", "name": "a", "members": [1]}],
        }
        for case, principals in cases.items():
            with self.subTest(case), self.assertRaises(ValueError):
                validate_principals(principals)


class ValidateMailboxAclsTest(unittest.TestCase):
    def test_accepts_supported_rights(self) -> None:
        acls = [
            {
                "account": "a",
                "role": "inbox",
                "shareWith": {"b": ["mayReadItems", "maySetSeen"]},
            }
        ]
        self.assertEqual(
            validate_mailbox_acls(acls),
            [
                {
                    "account": "a",
                    "role": "inbox",
                    "shareWith": {"b": ["mayReadItems", "maySetSeen"]},
                }
            ],
        )

    def test_rejects_invalid_acls(self) -> None:
        cases = {
            "missing account": {"role": "inbox", "shareWith": {"b": ["mayReadItems"]}},
            "missing role": {"account": "a", "shareWith": {"b": ["mayReadItems"]}},
            "empty shareWith": {"account": "a", "role": "inbox", "shareWith": {}},
            "empty rights": {"account": "a", "role": "inbox", "shareWith": {"b": []}},
            "unsupported right": {
                "account": "a",
                "role": "inbox",
                "shareWith": {"b": ["mayReadItems", "mayFly"]},
            },
        }
        for case, acl in cases.items():
            with self.subTest(case), self.assertRaises(ValueError):
                validate_mailbox_acls([acl])


class MethodResponseTest(unittest.TestCase):
    def test_returns_the_named_result(self) -> None:
        response = {
            "methodResponses": [
                ["Principal/query", {"ids": ["1"]}, "query"],
                ["Principal/get", {"list": [{"id": "1"}]}, "get"],
            ]
        }
        self.assertEqual(
            method_response(response, "Principal/get"), {"list": [{"id": "1"}]}
        )

    def test_error_in_place_of_the_result_raises(self) -> None:
        responses = {
            "error": [["error", {"type": "forbidden"}, "get"]],
            "null result": [["Principal/get", None, "get"]],
        }
        for case, calls in responses.items():
            with self.subTest(case), self.assertRaises(RuntimeError):
                method_response({"methodResponses": calls}, "Principal/get")


class QuoteNameTest(unittest.TestCase):
    def test_escapes_path_separators(self) -> None:
        self.assertEqual(quote_name("a/b c@d"), "a%2Fb%20c%40d")


if __name__ == "__main__":
    unittest.main()
