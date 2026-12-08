# ACME knot

Lets each client get a Let's Encrypt certificate for `<client>.ts.mulatta.io` and its tailnet names without a Cloudflare token. The server's knot serves `acme.mulatta.io`, and the mulatta.io zone points `_acme-challenge.<name>.ts` at `<client>.acme.mulatta.io`, so lego on the client answers the DNS-01 challenge with an rfc2136 update to `ns1.mulatta.io`.

```nix
acme-knot = {
  module.name = "acme-knot";
  module.input = "self";
  roles.server.machines.cask = { };
  roles.client.machines.citra = { };
};
```

Each client has its own TSIG key, `<client>.acme.mulatta.io`, in the shared generator `acme-tsig-<client>`. The client reads its `secret` file and the server's knot reads its `knot-key.conf`. The key may only replace the TXT record of the same name, so a client cannot answer another client's challenge. Without a client the server adds no update ACL, because an ACL with no key would accept unsigned updates.

A client lists the service names it serves in `mulatta.tailnetNames`, beside the service that uses each name, and its certificate covers them. The server reads that option from each client's configuration to write the challenge records. It exposes the records as `mulatta.acmeZoneRecords`, which the machine's own mulatta.io zone file includes. The same records live in `terraform/cloudflare/dns.tf` until mulatta.io moves to knot.
