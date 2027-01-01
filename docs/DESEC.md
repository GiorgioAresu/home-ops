# Move `aresu.eu` DNS from Cloudflare to deSEC

This runbook moves the public DNS zone for `aresu.eu` from Cloudflare to
deSEC. The repository change adds deSEC beside Cloudflare. The live cutover
needs the steps below. The repository change does not contact Cloudflare, deSEC,
the cluster or the registrar.

deSEC is authoritative DNS only. It has no proxy, no tunnel and no email
routing service. Cloudflare Tunnel and Cloudflare Email Routing stop working
when the domain leaves Cloudflare. The mail path uses Porkbun Email Forwarding
until you move to a mailbox host. Move or replace the other records before the
nameserver change.

## 1. Decide what changes with the move

Check each item before you create records in deSEC.

- Cloudflare Email Routing uses Cloudflare nameservers. `route1`, `route2` and
  `route3.mx.cloudflare.net` do not stay valid after the move. This runbook
  uses free Porkbun Email Forwarding for `giorgio@aresu.eu` and one other
  address. Porkbun forwarding works when DNS is hosted elsewhere because the
  domain is registered at Porkbun. It supports fixed addresses only and has no
  catch-all. Replies show the destination mailbox address. Create the forwards
  in the Porkbun panel first. Replace the mail records as shown in section 4.
  If you later need to send as `@aresu.eu`, move to a mailbox provider and
  replace the MX, SPF and DKIM records. The `giorgio@aresu.eu` ACME email and
  every contact address need working mail.
- Cloudflare Tunnel records have names such as `*.cfargotunnel.com` and use
  the Cloudflare proxy. deSEC has no proxy. Point each hostname to the Icarus
  edge, or remove the hostname from the public zone.
- DNSSEC uses DS records at the registrar. Remove the Cloudflare DS records
  and add the deSEC DS records in the same change as the nameserver change. A
  stale DS record causes validation failures after the move.
- deSEC sets each zone's `minimum_ttl`. Read it from the API. It is often 3600
  seconds. Lower TTLs in Cloudflare at least one old TTL before the cutover.
  Ask deSEC support for a lower minimum TTL if the rollback window must be
  short.
- deSEC enforces daily write and request limits. The external-dns webhook
  documentation gives 300 RRset writes per day per domain and 2000
  authenticated requests per day per account. Avoid bulk edits through a
  second client.

## 2. Record the current Cloudflare zone

Export the full zone from Cloudflare. Keep the export outside the repository.
Record the old nameservers and DS records.

```sh
dig +short NS aresu.eu @1.1.1.1 | tee ns-before.txt
dig +short DS aresu.eu @1.1.1.1 | tee ds-before.txt
dig +short MX aresu.eu @1.1.1.1
dig +short TXT aresu.eu @1.1.1.1
dig +short CAA aresu.eu @1.1.1.1
```

Do not copy these Cloudflare-only records into deSEC:

- `k8s.main.*` TXT records. ExternalDNS owns these records. deSEC uses the
  `externaldns-%{record_type}.` prefix.
- `_acme-challenge.*` validation TXT records. Let ACME create new records.
- the old `towonel-edge-v4.aresu.eu` record and the old `towonel-agent` CNAME
  after the edge cutover is complete.
- records for hostnames that are now internal only, such as `git.aresu.eu`
  and `auth.aresu.eu`.
- the Cloudflare Email Routing records. The Porkbun forwarding records in
  section 4 replace them.
- Cloudflare proxy records, which have no deSEC equivalent.

Lower the TTL of every record that stays in service to 300 seconds in
Cloudflare. Wait for the old TTL to expire before the nameserver change.

## 3. Create the deSEC zone and tokens

Create the `aresu.eu` zone in the deSEC account. Do not change the registrar
nameservers yet. deSEC shows these authoritative nameservers for the zone:

- `ns1.desec.io`
- `ns2.desec.org`

Create four deSEC API tokens. Use one token for each consumer. Do not enable
domain creation, domain deletion or token management on these tokens. Restrict
each token to writes in the `aresu.eu` zone.

| Consumer | 1Password vault | 1Password item | Field | Write permission |
| --- | --- | --- | --- | --- |
| `externaldns-desec` | `Kubernetes` | `deSEC - External DNS` | `password` | All record types in `aresu.eu` |
| `cert-manager-webhook-desec` | `Kubernetes` | `deSEC - Cert Manager` | `password` | TXT records in `aresu.eu` |
| TrueNAS Traefik | `Docker` | `deSEC - Traefik TrueNAS` | `password` | TXT records in `aresu.eu` |
| ZimaBlade Traefik | `Docker` | `deSEC - Traefik ZimaBlade` | `password` | TXT records in `aresu.eu` |

The token policy needs a write policy for domain `aresu.eu`. The policy may
use `subname: null` so it covers all names in the zone. The Cert Manager and
Traefik policies can set `type: TXT`. The External DNS policy needs all types
because it writes A, AAAA, CNAME and ownership TXT records. Create the
default deny policy before the domain allow policy if the deSEC interface asks
for a default policy.

Store each token in the named item as the `password` field. Check each read
without printing the secret:

```sh
op read 'op://Kubernetes/deSEC - External DNS/password' >/dev/null && echo ok
op read 'op://Kubernetes/deSEC - Cert Manager/password' >/dev/null && echo ok
op read 'op://Docker/deSEC - Traefik TrueNAS/password' >/dev/null && echo ok
op read 'op://Docker/deSEC - Traefik ZimaBlade/password' >/dev/null && echo ok
```

Read the zone minimum TTL and the DS records from the deSEC API. Use the
External DNS token for this read.

```sh
export DESEC_TOKEN="$(op read 'op://Kubernetes/deSEC - External DNS/password')"
curl -fsS -H "Authorization: Token $DESEC_TOKEN" \
  https://desec.io/api/v1/domains/aresu.eu/ |
  jq '{name, minimum_ttl, keys: [.keys[].ds[]]}'
```

## 4. Copy the static records into deSEC

Create the records that ExternalDNS does not own. This includes MX, SPF, DKIM,
DMARC, CAA, SRV, `vpn.aresu.eu`, mail verification records and any other static
record from the Cloudflare export.

- Use a TTL at or above the `minimum_ttl` from the previous command.
- Use an empty `subname` for the zone apex.
- Keep TXT record values including their enclosing quotes.
- Do not create `_acme-challenge` records, `k8s.main.*` records or the old
  Cloudflare ownership records.

The deSEC API accepts one record at a time or an array of RRsets. This example
posts an array from `desec-records.json`:

```sh
curl -fsS -X POST \
  -H "Authorization: Token $DESEC_TOKEN" \
  -H "Content-Type: application/json" \
  --data @desec-records.json \
  https://desec.io/api/v1/domains/aresu.eu/rrsets/
```

Each array item has `subname`, `type`, `ttl` and `records`. For example:

```json
[
  {
    "subname": "",
    "type": "MX",
    "ttl": 3600,
    "records": ["10 mail.example.net."]
  }
]
```

### Mail records for Porkbun Email Forwarding

Create the forwarding addresses in the Porkbun panel before the cutover. The
service is free and supports up to 20 active forwarding addresses per domain.
It does not support catch-all or wildcard addresses. Replies show the
destination mailbox address.

Create these records in deSEC and remove the Cloudflare mail records:

| Type | Subname | Value |
| --- | --- | --- |
| MX | empty (apex) | `fwd1.porkbun.com.` priority 10 |
| MX | empty (apex) | `fwd2.porkbun.com.` priority 20 |
| TXT | empty (apex) | `"v=spf1 include:_spf.porkbun.com ~all"` |
| TXT | `_dmarc` | Keep the current value. Make sure the `rua` target is a forwarding address that works |

In the JSON body for the API, write an MX record as one string such as
`"10 fwd1.porkbun.com."`. Keep one SPF TXT record only. Remove the Cloudflare
MX records `route1.mx.cloudflare.net`, `route2.mx.cloudflare.net` and
`route3.mx.cloudflare.net`. Remove the Cloudflare SPF include
`_spf.mx.cloudflare.net`, `cf2024-1._domainkey` and `*._domainkey`. Do not add
a DKIM record for Porkbun forwarding because Porkbun does not sign forwarded
mail with the `aresu.eu` domain. If you later move to a mailbox provider,
replace the MX, SPF and DKIM records with that provider's set.

After the nameserver change, send a test message from an external mailbox to
each active Porkbun forwarding address. Check that it arrives and that a reply
shows the destination mailbox address.

Keep the current `ingress-ext` target until the public edge cutover. If Icarus
has no address yet, copy the current Cloudflare `ingress-ext` record and its
target into deSEC. If Icarus has an address, replace `<icarus-public-ip>` in
`kubernetes/apps/network/external-dns/desec/public-edge-dnsendpoint.yaml`.
Remove the manual `ingress-ext` record before you add that file to the
kustomization and enable the public-edge DNSEndpoint.

Check the zone against a deSEC authoritative server. Do not use a recursive
resolver for this check.

```sh
dig @ns1.desec.io aresu.eu MX +short
dig @ns1.desec.io aresu.eu TXT +short
dig @ns1.desec.io ingress-ext.aresu.eu A +short
dig @ns1.desec.io ingress-ext.aresu.eu CNAME +short
```

## 5. Deploy the deSEC components beside Cloudflare

Apply the repository branch after review. The branch removes the OVH DNS
integration and adds these deSEC resources. Cloudflare stays active during
this step.

- `externaldns-desec` runs with `policy: sync`. Before enabling `sync`, confirm
  that the `externaldns-%{record_type}.` ownership TXT records exist for every
  managed record and that the static records in the deSEC zone are complete.
  It ignores the `external-dns.aresu.eu/cloudflare` labeled records. It creates
  records in the deSEC zone only.
- `externaldns-cloudflare` ignores records labeled
  `external-dns.aresu.eu/desec`.
- `cert-manager-webhook-desec` serves the webhook API group `acme.aresu.eu`.
  It reads the `desec-issuer-token` Secret.
- ClusterIssuers `letsencrypt-production-desec` and
  `letsencrypt-staging-desec` use that webhook. Existing Certificates still
  use the Cloudflare issuer `letsencrypt-production`.
- Traefik on TrueNAS and ZimaBlade has a `desec` resolver with its own
  `/certs/acme-desec.json` storage. Routers still use `certResolver: cloudflare`.

Check the rollout:

```sh
kubectl -n flux-system get kustomization externaldns-desec cert-manager-webhook-desec
kubectl -n network get externalsecret externaldns-desec
kubectl -n network get helmrelease externaldns-desec
kubectl -n network logs deploy/externaldns-desec -c webhook --tail=100
kubectl -n cert-manager get clusterissuer letsencrypt-production-desec letsencrypt-staging-desec
```

Wait for the webhook `/readyz` endpoint and for the Zone to load. The
ExternalDNS instance writes only records that its sources produce. Compare the
result with the static records from step 4 before the cutover.

deSEC is not authoritative yet. ACME DNS-01 validation against deSEC cannot
succeed before the nameserver change. The new issuers and resolver stay idle
until then.

## 6. Cut over nameservers, DNSSEC and certificates

Do these steps in one maintenance window. Get explicit approval before the
registrar change.

1. Check that the deSEC zone has every public hostname and every static
   record. Check it with `dig @ns1.desec.io` and `dig @ns2.desec.org`.
2. At the registrar, replace the Cloudflare nameservers with `ns1.desec.io`
   and `ns2.desec.org`. Replace the Cloudflare DS records with the deSEC DS
   records from step 3. Do not leave the old DS records in place.
3. Wait for the parent zone and public resolvers to return the deSEC
   nameservers. Check `dig NS aresu.eu @1.1.1.1` and
   `dig +trace aresu.eu NS`.
4. Switch certificate validation to deSEC.
   - In `kubernetes/apps/network/envoy-gateway/gateway/shared/certificate.yaml`,
     change `issuerRef.name` from `letsencrypt-production` to
     `letsencrypt-production-desec`. Apply the change. Existing TLS Secrets stay
     in place until cert-manager replaces them.
   - In both Traefik compose files, change each `certResolver: cloudflare` to
     `certResolver: desec`. This makes Traefik request new certificates with
     the `desec` resolver. Keep the `cloudflare` resolver block until the new
     certificates are present and all renewals succeed.
   - If you need a staging test first, create a temporary Certificate for
     `desec-test.aresu.eu` with issuer `letsencrypt-staging-desec`. Check that
     it becomes Ready, then delete it.
5. Verify TLS and HTTP through the public path.

```sh
dig +short NS aresu.eu @1.1.1.1
dig +short DS aresu.eu @1.1.1.1
curl -sSI https://hass.aresu.eu/
curl -sSI https://status.aresu.eu/
openssl s_client -connect hass.aresu.eu:443 -servername hass.aresu.eu -brief </dev/null
```

Check the deSEC domain status:

```sh
curl -fsS -H "Authorization: Token $DESEC_TOKEN" \
  https://desec.io/api/v1/domains/aresu.eu/status/ | jq
```

The response should report `nameserver_status: correctly_delegated` and
`security_status: secure`. Record the result with the cutover ticket.

## 7. Clean up after the rollback window

Wait at least seven days. Keep the Cloudflare zone and its nameservers in
`ns-before.txt`. Keep the deSEC zone and tokens in place during the window.

After the window, remove the Cloudflare external-dns instance, the Cloudflare
issuer and the Cloudflare Traefik resolver in a separate change. In that
change, rename `letsencrypt-production-desec` to `letsencrypt-production`, or
keep the explicit name. Remove the old Cloudflare API tokens and the old
Cloudflare DNS zone only after the new zone has renewed certificates at least
once.

`externaldns-desec` uses `policy: sync`. Do not enable `sync` before the
`externaldns-%{record_type}.` ownership TXT records exist in deSEC and the
static records and the deSEC zone are complete. After reconciliation, check the
controller log for unexpected deletions.

## 8. Rollback

The rollback is a registrar change. It does not need a code change.

1. At the registrar, restore the nameservers from `ns-before.txt` and the DS
   records from `ds-before.txt`.
2. Restore the Cloudflare certificate issuer and Traefik resolver if they were
   changed. Keep the old Cloudflare zone intact.
3. Wait for public resolvers to return the Cloudflare answers. The rollback can
   take up to the deSEC record TTL. Plan for that delay.
4. Keep the deSEC zone and tokens for diagnosis. Delete them only after the
   rollback window closes.
