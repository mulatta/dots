# cask nginx

The public vhosts of `cask`. This directory holds the rules that apply to every
vhost, and the vhosts that nginx serves itself or passes to another machine. A
service that runs on cask keeps its vhost in its own module, `../<service>.nix`.

## Files

| File                  | Contents                                                                                  |
| --------------------- | ----------------------------------------------------------------------------------------- |
| `default.nix`         | Listeners, the defaults of every vhost, the shared certificate, the firewall, and imports |
| `reach.nix`           | The `reach` argument that reads a port of another machine, and the check on those ports   |
| `mulatta-io.nix`      | Homepage, blog, CV, `www` redirect, `security.txt`, and the WKD stub                      |
| `<service>.nix`       | The vhost of one service that runs on another machine                                     |
| `../oauth2-proxy.nix` | The `mulatta.oauth2Proxy` option. Its Kanidm clients are in `../kanidm/oauth2.nix`        |

## What every vhost gets

`default.nix` and `nixosModules/nginx/default.nix` set these. A vhost does not
repeat them.

- nginx listens on ports 80 and 443 of every IPv4 address and of both Naru
  addresses. The status page listens on loopback only. The `_` vhost answers a
  name that no vhost owns, and closes the connection.
- The Naru CA, `ca.n`, listens on the Naru addresses only, and admits Naru
  sources only. Other Naru members, and cask itself, reach it there through the
  alias dure publishes.
- A vhost that sets `listen` names the Naru IPv4 address too. Requests to an
  address go only to the vhosts that name it, so a vhost that leaves it out
  disappears there.
- A name under `mulatta.io` redirects `/.well-known/security.txt` to the file on
  the apex. Do not define that location in a service module.
- A name under `mulatta.io` answers with `X-Robots-Tag: noindex` and a
  `robots.txt` that disallows everything. `mulatta.indexed = true` turns both
  off.
- Every response carries `Strict-Transport-Security`. Do not use `add_header`
  in a location of a vhost that sets security headers. The gixy check of the
  build rejects it.
- A location with a `proxyPass` sends `Remote-User`, `X-Auth-Request-*`, and
  the other identity headers of `identityHeaders` empty. A backend never sees
  one that a client wrote. A location that writes `proxy_pass` in
  `extraConfig` does not get this.
- The access log records the path. It does not record the query string or the
  referer.

## Vhost of a service on cask

Put the vhost in the service module, and write the address once. `../ntfy.nix`
and `../atuin.nix` are examples.

```nix
let
  addr = "127.0.0.1:1234";
in
{
  services.foo.listen = addr;

  services.nginx.virtualHosts."foo.mulatta.io" = {
    useACMEHost = "mulatta.io";
    forceSSL = true;
    locations."/".proxyPass = "http://${addr}";
  };
}
```

## Vhost of a service on another machine

The service module declares the port with `mulatta.reach`
(`nixosModules/firewall.nix`). The declaration generates the firewall rules that
admit the Naru addresses of cask and no other source.

```nix
# machines/malt/modules/foo.nix
mulatta.reach.foo = {
  inherit port;
  from = [ "cask" ];
};
```

Put the vhost in this directory as `<service>.nix`, and add the file to the
imports of `default.nix`. Read the port with `reach`. `trek.nix` is an example.

```nix
{ reach, ... }:
{
  services.nginx.virtualHosts."foo.mulatta.io" = {
    useACMEHost = "mulatta.io";
    forceSSL = true;
    locations."/".proxyPass = reach "malt" "foo";
  };
}
```

`reach` returns `http://<machine>.n:<port>`. For another URL shape, read
`self.nixosConfigurations.<machine>.config.mulatta.reach.<name>.port`, as
`rustfs.nix` does.

A port that clients reach without cask takes `from = "mesh"`, which admits every
peer of the interface. On Naru that includes machines of other owners.

## Opt-in settings

| Setting                                               | Effect                                                              | Use it for                                    |
| ----------------------------------------------------- | ------------------------------------------------------------------- | --------------------------------------------- |
| `mulatta.securityHeaders = "deny"` or `"sameorigin"`  | Adds `X-Frame-Options`, `X-Content-Type-Options`, `Referrer-Policy` | `"sameorigin"` for an app that frames itself  |
| `mulatta.oauth2Proxy.<name>`                          | Puts the vhost, or its `paths`, behind a Kanidm login               | An app with no login, as in `hindsight.nix`   |
| `mulatta.indexed = true`                              | Turns off `noindex` and the default `robots.txt`                    | A site that search engines list               |
| `if ($block_dotted) { return 404; }` in `extraConfig` | Rejects a path that starts with `/.`, except `/.well-known/`        | A static site or a single-page app            |
| A `"~ ^/\\.well-known/"` location that returns 404    | Stops the app from answering an unknown well-known path with HTML   | A single-page app, as in `home-assistant.nix` |

nginx matches an exact location (`=`) and a `^~` prefix before a regular
expression. The 404 location in the table does not hide the ACME challenge or
`security.txt`.

## Certificate

Every vhost name under `mulatta.io` is a subject alternative name of one
certificate. `default.nix` builds the list from the vhost names, and Let's
Encrypt validates each name over HTTP-01.

Issuance fails for every name when one name does not resolve in public DNS.
Publish the DNS record of a new name before you deploy its vhost. To remove a
name, deploy without the vhost before you delete the record.

When Knot replaces Cloudflare as the public authority, a wildcard certificate
issued over RFC 2136 replaces this one, and the order no longer matters.

## What evaluation rejects

These mistakes fail `nix eval`, before any build. Each failure names the vhost
or the port.

- A vhost under `mulatta.io` without `forceSSL` or `useACMEHost`.
- `reach` names a declaration that does not exist.
- A `proxyPass` or an oauth2-proxy `upstream` to another machine names a port
  that the machine does not open to cask.
- A `mulatta.oauth2Proxy.<name>` without a public Kanidm client of that name
  whose `originUrl` lists the proxy's callback.
- A port or port range open to a whole mesh interface without a declaration,
  including through a wildcard interface name or `trustedInterfaces`.
- A `mulatta.reach` peer that has no address on the interface it arrives on.
- A `mulatta.reach` declaration with an empty `via` or `from`, or with
  `from = "mesh"` on WireGuard.
- A machine with the firewall or nftables turned off.
- A port open on every interface of a machine other than cask.
- An `extraInputRules` definition outside `nixosModules/firewall.nix`.
- A second `= /robots.txt` location on a vhost that is not indexed.

## What evaluation does not check

The build passes, and the fault appears later.

- A vhost that deploys before its DNS record. See [Certificate](#certificate).
- A vhost file that `default.nix` does not import creates no vhost.
- A secret in `extraConfig` lands in the Nix store, which every user can read.
  Point `alias` at a file that holds the secret, or read the secret at run time
  with `LoadCredential`.
- A port that `mulatta.reach` does not declare can still reach a mesh interface
  in these ways: cask's ports open on every interface, a port opened on a public
  interface name such as `en*`, an interface key that is not the plain name
  (`"\"tinc.naru\""`, `"{ wireguard, lo }"`), a rule added to the `nixos-fw`
  table, and the forward path, which no machine filters.

## Dated maintenance

| What                  | When                  | Where                                                                                |
| --------------------- | --------------------- | ------------------------------------------------------------------------------------ |
| `security.txt` expiry | Before 2027-04-22     | `expires` in `mulatta-io.nix`. Raise the date and deploy.                            |
| WKD key               | When a PGP key exists | Put the key under `hu/` in `openpgpkeyDir`, and add `Encryption:` to `security.txt`. |
