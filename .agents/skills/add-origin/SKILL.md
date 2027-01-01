---
name: add-origin
description: Use when adding or exposing a public hostname through the self-managed Icarus edge — cluster HTTPRoute, edge-terminated Caddy site, or ZimaBlade pass-through — including DNS, TLS, firewall, and proof
---

# Add a Public Origin

Follow the pattern in `docs/EDGE.md`. No new tunnel and no new route are needed:
use the existing Icarus WireGuard peer, the MikroTik `wg-home` hub, and the
narrow firewall allowlist. An origin is public only after its hostname resolves
to the public IPv4 address assigned to Icarus, its TLS mode works, and the proof
commands pass from an external network.

## Choose the mode

| Mode | Use when | Changes |
|---|---|---|
| Cluster TLS | the app runs in the cluster behind `envoy-external` | HTTPRoute with `parentRefs: [{name: envoy-external, namespace: network}]`, backend, ExternalSecret if needed |
| Edge-terminated | TLS ends on Icarus and the origin speaks private HTTP | Caddyfile site, `VPS_LOCAL_HOSTS`, DNSEndpoint A record unless an HTTPRoute owns the name |
| ZimaBlade pass-through | TLS ends on the ZimaBlade Traefik and Icarus forwards raw TLS | `@zimablade` SNI matcher in the Caddyfile, ZimaBlade Traefik route with its own deSEC resolver, DNSEndpoint A record |

## Steps

1. Read `docs/EDGE.md` and check the hostname is not already in the origins
   table. Get the real destination address, port, protocol, and 1Password item
   and field names from the user. Do not guess them.
2. Add the route:
   - **Cluster TLS**: add or update the app HelmRelease `route` or `httpRoute`
     with the `envoy-external` parentRef. Confirm the Gateway has the matching
     listener and HTTPRoute parent. Gateway API `allowedRoutes` must allow the
     app namespace.
   - **Edge-terminated**: add a Caddy site for the hostname in
     `docker/icarus/03-caddy-l4/config/Caddyfile` with `reverse_proxy` to the
     private address and port. Add the name to `VPS_LOCAL_HOSTS` in
     `docker/icarus/03-caddy-l4/docker-compose.yaml`. Keep WebSocket support for
     Home Assistant and use `X-Forwarded-For`.
   - **ZimaBlade pass-through**: add the hostname to the `@zimablade` matcher
     in the Caddyfile. Add the host and backend to the ZimaBlade Traefik label
     or file-provider config. Traefik gets its certificate from the deSEC DNS-01
     resolver in `docker/zimablade/01-traefik`.
3. Add DNS:
   - Cluster HTTPRoutes get a `CNAME ingress-ext.aresu.eu` from
     `externaldns-desec`.
   - Edge-terminated and pass-through names get an `A <icarus-public-ip>` row in
     `kubernetes/apps/network/external-dns/desec/public-edge-dnsendpoint.yaml`.
   - Do not change split-horizon records in `terraform/network/router-dns.tf` or
     `externaldns-mikrotik`.
4. Add the least-privilege firewall rule:
   - In `terraform/network/router-firewall.tf`, add a `forward_accept_*` rule
     only for the new `10.254.45.2` to the private origin address and port,
     with `place_before = routeros_ip_firewall_filter.forward_drop_icarus_default.id`.
     Reuse an existing rule when the destination and port match.
   - On the origin host, allow `10.254.45.2` to that port only. For Home
     Assistant OS, set `http.use_x_forwarded_for: true` and add `10.254.45.2` to
     `http.trusted_proxies`. A container origin sees the tunnel address
     `10.254.45.2` as the source unless it has its own host proxy.
   - Add no `10.254.45.2` accept rule beyond the per-origin destinations and
     ports above. The tunnel does not route `10.17.1.0/24`.
5. Add a row to the origins table in `docs/EDGE.md` with hostname, mode, origin
   address and port, DNS record, owner, and firewall rule.
6. Validate locally with the repository tools: `yamllint`, the changed
   kustomize/Flux build, `terraform validate`, and `docker compose config` for
   the changed Docker host. Do not claim live proof.
7. Deploy and prove with the commands in `docs/EDGE.md`: resolve the name from
   two public resolvers, inspect TLS with `openssl s_client -servername`, call
   the URL from an external network, check the origin access log for
   `10.254.45.2` and the forwarded client address, and confirm the MikroTik
   drops that peer to everything else.

## Checklist

- Hostname is stable and is in the origins table.
- TLS mode is explicit: cluster CA certificate, Icarus ACME certificate, or
  ZimaBlade Traefik certificate.
- DNS record is owned by the right controller; no duplicate A/CNAME in deSEC.
- Firewall rule names `10.254.45.2` and the exact destination port.
- No secret is in git; 1Password references use real field names.
- The proof ran from outside the home LAN and is recorded with the commands and
  output.
