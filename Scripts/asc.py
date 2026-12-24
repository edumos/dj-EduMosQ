#!/usr/bin/env python3
"""App Store Connect automation for the TestFlight workflow.

Standard library only; the request token is signed with the `openssl` command.
Credentials come from the environment and are never printed:

    ASC_KEY_ID        key identifier
    ASC_ISSUER_ID     issuer identifier
    ASC_KEY_PATH      path to the .p8 private key

Commands:

    check       --bundle-id ID
    register    --bundle-id ID --name NAME
    distribute  --bundle-id ID --build NUMBER [--group NAME] [--notes-file FILE]
"""

import argparse
import base64
import json
import os
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

BASE_URL = os.environ.get("ASC_BASE_URL", "https://api.appstoreconnect.apple.com")
TOKEN_LIFETIME = 15 * 60
TOKEN_REFRESH = 10 * 60
NOTES_LIMIT = 4000


class Failure(Exception):
    """An error the person running the workflow can act on."""


# --- Token -----------------------------------------------------------------


def b64url(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode("ascii")


def der_signature_to_raw(der):
    """Turns openssl's DER ECDSA signature into the 64 raw bytes a JWT wants."""

    def read_length(position):
        first = der[position]
        position += 1
        if first < 0x80:
            return first, position
        count = first & 0x7F
        return int.from_bytes(der[position:position + count], "big"), position + count

    def read_integer(position):
        if der[position] != 0x02:
            raise ValueError("expected an integer in the signature")
        length, position = read_length(position + 1)
        value = int.from_bytes(der[position:position + length], "big")
        return value, position + length

    if not der or der[0] != 0x30:
        raise ValueError("unexpected signature format")
    _, position = read_length(1)
    r, position = read_integer(position)
    s, _ = read_integer(position)
    return r.to_bytes(32, "big") + s.to_bytes(32, "big")


class Session:
    def __init__(self):
        self.key_id = require_env("ASC_KEY_ID")
        self.issuer_id = require_env("ASC_ISSUER_ID")
        self.key_path = require_env("ASC_KEY_PATH")
        self.token = None
        self.token_time = 0.0

    def bearer(self):
        now = time.time()
        if self.token is None or now - self.token_time > TOKEN_REFRESH:
            self.token = self.make_token(int(now))
            self.token_time = now
        return self.token

    def make_token(self, now):
        header = {"alg": "ES256", "kid": self.key_id, "typ": "JWT"}
        payload = {
            "iss": self.issuer_id,
            "iat": now,
            "exp": now + TOKEN_LIFETIME,
            "aud": "appstoreconnect-v1",
        }
        signing_input = (
            b64url(json.dumps(header, separators=(",", ":")).encode())
            + "."
            + b64url(json.dumps(payload, separators=(",", ":")).encode())
        )
        result = subprocess.run(
            ["openssl", "dgst", "-sha256", "-sign", self.key_path],
            input=signing_input.encode("ascii"),
            capture_output=True,
        )
        if result.returncode != 0:
            raise Failure(
                "No se pudo firmar con la clave. Revisa que ASC_PRIVATE_KEY sea el "
                "contenido completo del .p8, con sus líneas BEGIN y END."
            )
        return signing_input + "." + b64url(der_signature_to_raw(result.stdout))

    def request(self, method, path, query=None, body=None):
        url = BASE_URL + path
        if query:
            url += "?" + urllib.parse.urlencode(query)
        data = None if body is None else json.dumps(body).encode("utf-8")
        last_error = None
        for attempt in range(4):
            request = urllib.request.Request(url, data=data, method=method)
            request.add_header("Authorization", "Bearer " + self.bearer())
            if data is not None:
                request.add_header("Content-Type", "application/json")
            try:
                with urllib.request.urlopen(request, timeout=60) as response:
                    text = response.read().decode("utf-8")
                    return json.loads(text) if text else {}
            except urllib.error.HTTPError as error:
                text = error.read().decode("utf-8", "replace")
                if error.code in (429, 500, 502, 503, 504) and attempt < 3:
                    last_error = "HTTP %d" % error.code
                    time.sleep(5 * (attempt + 1))
                    continue
                raise Failure(describe_http_error(method, path, error.code, text))
            except urllib.error.URLError as error:
                last_error = str(error.reason)
                time.sleep(5 * (attempt + 1))
        raise Failure("No se pudo conectar con App Store Connect: %s" % last_error)


def describe_http_error(method, path, code, text):
    details = []
    try:
        for item in json.loads(text).get("errors", []):
            details.append("%s: %s" % (item.get("title", ""), item.get("detail", "")))
    except ValueError:
        details.append(text[:300])
    message = "%s %s -> HTTP %d. %s" % (method, path, code, " | ".join(details))
    if code == 401:
        message += (
            " Credenciales rechazadas: revisa ASC_KEY_ID, ASC_ISSUER_ID y "
            "ASC_PRIVATE_KEY, y que la clave no esté revocada."
        )
    elif code == 403:
        message += (
            " Permiso denegado: la clave necesita rol Admin, y puede haber un "
            "contrato pendiente de aceptar en developer.apple.com."
        )
    return message


def require_env(name):
    value = os.environ.get(name, "")
    if not value:
        raise Failure("Falta la variable de entorno %s" % name)
    return value


# --- Lookups ---------------------------------------------------------------


def find_bundle_id(session, identifier):
    # The filter matches by prefix, so the exact one is picked here.
    reply = session.request(
        "GET", "/v1/bundleIds", {"filter[identifier]": identifier, "limit": 200}
    )
    for item in reply.get("data", []):
        if item["attributes"]["identifier"] == identifier:
            return item
    return None


def find_app(session, identifier):
    reply = session.request(
        "GET", "/v1/apps", {"filter[bundleId]": identifier, "limit": 200}
    )
    for item in reply.get("data", []):
        if item["attributes"]["bundleId"] == identifier:
            return item
    return None


def require_app(session, identifier):
    app = find_app(session, identifier)
    if app is None:
        raise Failure(
            "No hay ninguna app con el identificador %s en App Store Connect. "
            "Créala una vez a mano: Apps -> + -> New App (docs/LANZAMIENTO.md); "
            "la API de Apple no permite crearla." % identifier
        )
    return app


# --- Commands --------------------------------------------------------------


def command_check(session, arguments):
    app = require_app(session, arguments.bundle_id)
    print("Credenciales válidas. App: %s (%s)" % (app["attributes"]["name"], app["id"]))


def command_register(session, arguments):
    if find_bundle_id(session, arguments.bundle_id) is not None:
        print("El identificador %s ya está registrado." % arguments.bundle_id)
        return
    session.request(
        "POST",
        "/v1/bundleIds",
        body={
            "data": {
                "type": "bundleIds",
                "attributes": {
                    "identifier": arguments.bundle_id,
                    "name": arguments.name,
                    "platform": "IOS",
                },
            }
        },
    )
    print("Identificador %s registrado." % arguments.bundle_id)


def wait_for_build(session, app_id, build_number, timeout, interval):
    deadline = time.time() + timeout
    last_state = None
    while True:
        reply = session.request(
            "GET",
            "/v1/builds",
            {
                "filter[app]": app_id,
                "filter[version]": build_number,
                "sort": "-uploadedDate",
                "limit": 1,
            },
        )
        builds = reply.get("data", [])
        state = builds[0]["attributes"]["processingState"] if builds else "NO_VISIBLE"
        if state != last_state:
            print("Compilación %s: %s" % (build_number, state), flush=True)
            last_state = state
        if state == "VALID":
            return builds[0]
        if state in ("FAILED", "INVALID"):
            raise Failure(
                "Apple rechazó la compilación %s al procesarla (%s). El motivo "
                "llega por correo a la cuenta de desarrollador." % (build_number, state)
            )
        if time.time() >= deadline:
            raise Failure(
                "La compilación %s no terminó de procesarse en %d minutos. Suele "
                "acabar sola: vuelve a lanzar el flujo más tarde o asígnala a "
                "mano en TestFlight." % (build_number, timeout // 60)
            )
        time.sleep(interval)


def ensure_group(session, app_id, name):
    reply = session.request(
        "GET", "/v1/betaGroups", {"filter[app]": app_id, "filter[name]": name, "limit": 200}
    )
    for item in reply.get("data", []):
        if item["attributes"]["name"] == name:
            return item, False
    reply = session.request(
        "POST",
        "/v1/betaGroups",
        body={
            "data": {
                "type": "betaGroups",
                "attributes": {"name": name, "isInternalGroup": True},
                "relationships": {"app": {"data": {"type": "apps", "id": app_id}}},
            }
        },
    )
    return reply["data"], True


def add_build_to_group(session, group, build_id):
    if group["attributes"].get("hasAccessToAllBuilds"):
        print("El grupo recibe todas las compilaciones automáticamente.")
        return
    reply = session.request(
        "GET", "/v1/betaGroups/%s/relationships/builds" % group["id"], {"limit": 200}
    )
    if any(item["id"] == build_id for item in reply.get("data", [])):
        print("La compilación ya estaba en el grupo.")
        return
    session.request(
        "POST",
        "/v1/betaGroups/%s/relationships/builds" % group["id"],
        body={"data": [{"type": "builds", "id": build_id}]},
    )
    print("Compilación asignada al grupo.")


def set_notes(session, app, build_id, notes):
    notes = notes.strip()
    if not notes:
        return
    if len(notes) > NOTES_LIMIT:
        notes = notes[: NOTES_LIMIT - 1].rstrip() + "…"
    reply = session.request(
        "GET", "/v1/builds/%s/betaBuildLocalizations" % build_id, {"limit": 200}
    )
    existing = reply.get("data", [])
    if existing:
        for item in existing:
            session.request(
                "PATCH",
                "/v1/betaBuildLocalizations/%s" % item["id"],
                body={
                    "data": {
                        "type": "betaBuildLocalizations",
                        "id": item["id"],
                        "attributes": {"whatsNew": notes},
                    }
                },
            )
    else:
        session.request(
            "POST",
            "/v1/betaBuildLocalizations",
            body={
                "data": {
                    "type": "betaBuildLocalizations",
                    "attributes": {
                        "whatsNew": notes,
                        "locale": app["attributes"].get("primaryLocale", "es-ES"),
                    },
                    "relationships": {
                        "build": {"data": {"type": "builds", "id": build_id}}
                    },
                }
            },
        )
    print("Notas de prueba actualizadas.")


def command_distribute(session, arguments):
    app = require_app(session, arguments.bundle_id)
    build = wait_for_build(
        session, app["id"], arguments.build, arguments.timeout * 60, arguments.interval
    )
    group, created = ensure_group(session, app["id"], arguments.group)
    if created:
        print(
            'Grupo "%s" creado. Añádete una vez en App Store Connect -> '
            "TestFlight -> %s -> Testers." % (arguments.group, arguments.group)
        )
    add_build_to_group(session, group, build["id"])
    if arguments.notes_file:
        with open(arguments.notes_file, encoding="utf-8") as handle:
            set_notes(session, app, build["id"], handle.read())


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    commands = parser.add_subparsers(dest="command", required=True)

    check = commands.add_parser("check")
    check.add_argument("--bundle-id", required=True)
    check.set_defaults(run=command_check)

    register = commands.add_parser("register")
    register.add_argument("--bundle-id", required=True)
    register.add_argument("--name", required=True)
    register.set_defaults(run=command_register)

    distribute = commands.add_parser("distribute")
    distribute.add_argument("--bundle-id", required=True)
    distribute.add_argument("--build", required=True)
    distribute.add_argument("--group", default="Equipo")
    distribute.add_argument("--notes-file")
    distribute.add_argument("--timeout", type=int, default=40, help="minutes")
    distribute.add_argument("--interval", type=int, default=30, help="seconds")
    distribute.set_defaults(run=command_distribute)

    arguments = parser.parse_args()
    try:
        arguments.run(Session(), arguments)
    except Failure as failure:
        print("::error::%s" % failure, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
