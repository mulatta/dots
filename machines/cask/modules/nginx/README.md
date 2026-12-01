# cask nginx vhosts

Public-facing reverse-proxy and static-site vhosts on `cask`. This
directory contains shared edge policy and routes owned by nginx itself.
Service modules keep their own vhosts beside service lifecycle configuration.
`default.nix` owns cask listeners, the shared public certificate, firewall, and
shared HTTP maps. Generic `.n` access policy lives in `nixosModules/nginx.nix`.

## Layout

| File               | Role                                                                                               |
| ------------------ | -------------------------------------------------------------------------------------------------- |
| `default.nix`      | nginx core config, listeners, shared HTTP maps and certificate, catch-all vhost, firewall, imports |
| `mulatta-io.nix`   | homepage, blog, CV route, and `www` redirect                                                       |
| `security-txt.nix` | RFC 9116 `security.txt`, WKD stub, and shared well-known locations                                 |
| `<route>.nix`      | Static, redirect, or cross-host ingress owned by nginx                                             |

Local services declare their routes in the sibling `../<service>.nix` module.

## Shared HTTP map (`default.nix` `appendHttpConfig`)

Vhosts opt in explicitly:

| Variable        | Truthy when…                                | How to opt in                        |
| --------------- | ------------------------------------------- | ------------------------------------ |
| `$block_dotted` | URI starts with `/.` except `/.well-known/` | `if ($block_dotted) { return 404; }` |

## Adding a new vhost

### A. Simple localhost proxy

For services that bind to `127.0.0.1`, put the vhost in the sibling service
module beside its lifecycle configuration. Examples: `../atuin.nix`,
`../ntfy.nix`, `../vaultwarden.nix`.

```nix
{
  services.nginx.virtualHosts."foo.mulatta.io" = {
    useACMEHost = "mulatta.io";
    forceSSL = true;

    locations."/" = {
      proxyPass = "http://127.0.0.1:1234";
      proxyWebsockets = true;   # only if needed
    };
  };
}
```

### B. Naru-proxied app (on another machine)

For services that run on `malt` (or any non-gateway peer) and cask
fronts them over Naru. Example: `nextcloud.nix`.

The backend's service module declares the port once with `mulatta.reach`
(`nixosModules/firewall.nix`). `from = [ "cask" ]` generates the input rules
for cask's Naru IPv4 and IPv6 addresses:

```nix
# machines/malt/modules/foo.nix
{
  mulatta.reach.foo = {
    port = 1234;
    from = [ "cask" ];
  };
}
```

The vhost reads the port through the `reach` module argument that
`reach.nix` defines, so cask fails to evaluate when the declaration is
missing:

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

Where a vhost needs another URL shape, read
`self.nixosConfigurations.<host>.config.mulatta.reach.<name>.port` directly, as
`rustfs.nix` does. Evaluation fails when a `proxyPass` names a port on another
machine that the machine does not open to cask. Do not open backend ports with
interface-wide `allowedTCPPorts` or hand-written `extraInputRules`. An evaluation assertion
rejects a port opened on the whole mesh interface without a declaration; a
hand-written rule is not checked yet. Direct-client services keep
their separate policies with `from = "mesh"`; in particular, nixbot HTTP
ingress is distinct from the Tribuchet worker port.

### C. SPA / proxied app with default-deny `.well-known`

Keep service-specific routes in the owner module. `security-txt.nix` adds the
shared security endpoint and well-known fallback to participating vhosts.
Security headers stay explicit because applications such as Jellyfin require
different frame policies.

```nix
{ reach, ... }:
{
  services.nginx.virtualHosts."foo.mulatta.io" = {
    useACMEHost = "mulatta.io";
    forceSSL = true;

    extraConfig = ''
      add_header X-Frame-Options "DENY" always;
      if ($block_dotted) { return 404; }
    '';
    locations."/" = {
      proxyPass = reach "malt" "foo";
      proxyWebsockets = true;
    };
  };
}
```

Add nginx-owned route files to `default.nix`. Sibling service modules are
already imported by `machines/cask/configuration.nix`; do not import them from
nginx as well.

## Gotchas

1. **`locations` merge conflicts.** Shared well-known routes are merged from
   `security-txt.nix`; do not redefine the same location in a service module.
2. **Location match precedence.** `= /path` (exact) > `^~ /prefix/`
   (non-regex prefix) > `~ regex` / `~* regex` > `/prefix` (prefix
   fallback). Use `^~` when a prefix block must shadow a later regex
   (e.g. WKD dir vs. `.well-known` default-deny).
3. **Ingress policy.** `default.nix` gives every vhost the IPv4 wildcard
   listener. `ca.x` and the status vhost listen on loopback only, and `_` is
   the default server that closes a request for a name no vhost owns. Each
   public owner must explicitly set `useACMEHost = "mulatta.io"` and
   `forceSSL = true`. Generic `.n` vhosts allow only Naru source ranges
   through `nixosModules/nginx.nix`.
4. **Crawlers and reports.** A public vhost redirects
   `/.well-known/security.txt` to the apex. It also answers with `noindex` and
   a deny-all `robots.txt` unless it sets `mulatta.indexed = true`.
5. **QUIC firewall parity.** HTTP/3 needs UDP 443 in both the NixOS firewall and
   the Vultr firewall. Keep those rules with the shared nginx policy.
6. **Shared certificate.** Every public vhost name becomes an HTTP-01 SAN on
   `mulatta.io`. After Knot becomes public authority, replace this with its
   RFC2136 wildcard certificate.
7. **`$block_dotted` already allow-lists `/.well-known/`.** Add shared
   well-known fallbacks in `security-txt.nix` for SPA vhosts.
8. **Nix-store secret leaks.** Never inline a secret into
   `services.nginx.virtualHosts.<h>.extraConfig` — it lands in the
   world-readable store. Use `alias` to a path produced by a
   secret-aware derivation, or fetch at runtime via `LoadCredential`.

## Renewal points

| What                   | When                  | Where                                                                                                                  |
| ---------------------- | --------------------- | ---------------------------------------------------------------------------------------------------------------------- |
| `security.txt` Expires | Before `2027-04-22`   | `security-txt.nix` (`expires` binding). Bump, redeploy, update the Vikunja reminder.                                   |
| WKD key publication    | When a PGP key exists | Drop the binary into `openpgpkeyDir`'s `hu/<z-base32-sha1(localpart)>`, then bump `Encryption:` in `security-txt.nix`. |
