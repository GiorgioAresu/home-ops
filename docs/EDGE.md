# Icarus public edge

`aresu.eu` public entry point is a self-managed OVH VPS named `icarus`
(`<icarus-public-ip>`) that runs caddy-l4 and a native WireGuard tunnel to the home
MikroTik RB5009. The home cluster terminates TLS on `envoy-external`, on
`10.1.1.201`. Edge-terminated names terminate TLS on Icarus and reverse proxy to
the private origin.

Historical record: the repository removed cloudflared, towonel-agent and the
Pangolin edge from every active path. The live Cloudflare DNS remains in place
beside the new deSEC DNS resources until cutover. The Cloudflare-to-deSEC
migration runbook is in `docs/DESEC.md`.

The repo change is not live verification. The operator runs the commands in
this document.

## Topology and trust boundary

- Icarus WireGuard: `10.254.45.2/32`, UDP endpoint is the public MikroTik
  `wg-home` on port `13231`.
- MikroTik `wg-home`: `10.17.100.1/24`, peer `Icarus` allows only
  `10.254.45.2/32`.
- Icarus routes only `10.1.1.200/28` (the cluster gateway range) and
  `10.17.100.0/24` (the WireGuard private range with the two second-site
  origins) over `public-edge`. It has no route to `10.17.1.0/24` and no default
  route through the tunnel.
- The MikroTik firewall drops every Icarus packet not explicitly accepted for
  an origin. The VPS must never reach the `10.17.1.0/24` management LAN.
- The VPS does not masquerade edge traffic. Origins see `10.254.45.2` as the
  source and get the real client address from PROXY protocol v2 or
  `X-Forwarded-For`.

```
client -> <icarus-public-ip>:443 (caddy-l4 SNI)
                      |-- edge-terminated names -> Caddy :8443 -> private origin HTTP
                      |-- ZimaBlade names -> 10.17.100.50:443 (PROXY v2)
                      `-- home cluster names -> 10.1.1.201:8443 (PROXY v2)
client -> <icarus-public-ip>:80 -> 10.1.1.201:8080 or Caddy :8080 for local names
```

Ports `80` and `443` belong to `caddy-l4`. Port `22` is unused. Host sshd listens only on
`22222` with key authentication and post-quantum-only key exchange. The host
firewall allows inbound `22222`, `80` and `443` only.

## New 1Password items and exact field names

These items are new or must be confirmed before use. No secret is stored in
git. If an existing item has a different item name or field name, change the
reference in the same change and note it in the pull request.

| Vault | Item | Fields | Used by |
|---|---|---|---|
| Kubernetes | `deSEC - External DNS` | `password` | `externaldns-desec` |
| Kubernetes | `deSEC - Cert Manager` | `password` | `cert-manager-webhook-desec` |
| Docker | `deSEC - Traefik TrueNAS` | `password` | `docker/truenas` Traefik |
| Docker | `deSEC - Traefik ZimaBlade` | `password` | `docker/zimablade` Traefik |
| Docker | `CrowdSec - Icarus Firewall Bouncer` | `password` | `docker/icarus/.doco-cd.yaml` and `ansible/icarus/playbook.yaml` |
| Infrastructure | `Icarus - Wireguard` | `private_key`, `mikrotik_public_key` | `ansible/icarus/playbook.yaml` |
| Kubernetes | `Kopiur - ZimaBlade Offsite` | `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY` | `kubernetes/apps/system/kopiur/repository/externalsecret.yaml` |
| Docker | `Garage - ZimaBlade` | `GARAGE_ADMIN_TOKEN`, `GARAGE_RPC_SECRET`, `GARAGE_DATA_PATH` | `docker/zimablade/04-garage` |
| Docker | `LetsEncrypt` | `username` | ACME email (existing item) |

deSEC API rules:

- Create four separate deSEC API tokens with write rights on `aresu.eu`. Do
  not reuse the External DNS token in cert-manager or in either Traefik.
- Restrict the Cert Manager and both Traefik tokens to TXT records. Do not
  enable domain creation, domain deletion or token management on these
  tokens.
- See `docs/DESEC.md` for the Cloudflare-to-deSEC migration runbook and the
  deSEC nameservers and DS records.

Other secret notes:

- `GARAGE_DATA_PATH` is the directory on a ZimaBlade TrueNAS pool, for example
  `/mnt/<pool>/apps/garage`; create the pool dataset and the `data` and `meta`
  subdirectories before the first deploy.
- `mikrotik_public_key` is the public key of the existing `wg-home` interface.
  Read it from the router with `/interface/wireguard/print detail` or from
  Terraform state. `private_key` is the private key of Icarus, generated on the
  operator workstation with `wg genkey`.
- `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY` are the Garage S3 key created
  in the bootstrap section. The key has access to bucket `kopiur-offsite` only.

## Public hostname inventory

Every active public hostname must keep its name. The target is the Icarus IP
`<icarus-public-ip>`, either as an A record or through `ingress-ext.aresu.eu`.

| Hostname | Mode | Origin | DNS record | Owner | Firewall rule |
|---|---|---|---|---|---|
| `ingress-ext.aresu.eu` | Edge target | Caddy on `<icarus-public-ip>` | `A <icarus-public-ip>` (DNSEndpoint `public-edge`) | `network/external-dns/desec` | Public 80/443 |
| `icarus-doco-cd.aresu.eu` | Edge-terminated | `doco-cd:8880` on VPS | `A <icarus-public-ip>` (DNSEndpoint) | `docker/icarus` | VPS loopback only |
| `icarus-gatus.aresu.eu` | Edge-terminated | `gatus:8080` on VPS | `A <icarus-public-ip>` (DNSEndpoint) | `docker/icarus` | VPS loopback only |
| `hass.paola.aresu.eu` | Edge-terminated | `10.17.100.51:8123` | `A <icarus-public-ip>` (DNSEndpoint) | `docker/icarus` | `forward_accept_icarus_homeassistant`: `.2 -> .51:8123` |
| `homeassistant-paola.aresu.eu` | Edge-terminated; Caddy intercepts the HTTPRoute name | `10.17.100.51:8123` | HTTPRoute target: `CNAME ingress-ext.aresu.eu` (external-dns) | `home-automation/home-assistant` and `docker/icarus` | `forward_accept_icarus_homeassistant`: `.2 -> .51:8123` |
| `dococd.paola.aresu.eu` | Pass-through TLS to ZimaBlade | `10.17.100.50:443` -> Traefik -> `10.17.100.50:8880` | `A <icarus-public-ip>` (DNSEndpoint) | `docker/zimablade/01-traefik` | `forward_accept_icarus_zimablade`: `.2 -> .50:443` |
| `truenas.paola.aresu.eu` | Pass-through TLS to ZimaBlade | `10.17.100.50:443` -> Traefik -> `10.17.100.50:444` | `A <icarus-public-ip>` (DNSEndpoint) | `docker/zimablade/01-traefik` | `forward_accept_icarus_zimablade`: `.2 -> .50:443` |
| `flux-webhook.aresu.eu` | Cluster TLS | `envoy-external` -> `webhook-receiver` | `CNAME ingress-ext.aresu.eu` | `flux-system` | `forward_accept_icarus_envoy` |
| `hass.aresu.eu` | Cluster TLS | `envoy-external` -> Backend `10.17.1.4:8123` | `CNAME ingress-ext.aresu.eu` | `home-automation/home-assistant` | `forward_accept_icarus_envoy` |
| `homeassistant.aresu.eu` | Cluster TLS | `envoy-external` -> Backend `10.17.1.4:8123` | `CNAME ingress-ext.aresu.eu` | `home-automation/home-assistant` | `forward_accept_icarus_envoy` |
| `dococd.aresu.eu` | Cluster TLS | `envoy-external` -> `truenas.aresu.eu:8880` | `CNAME ingress-ext.aresu.eu` | `selfhosted/dococd` | `forward_accept_icarus_envoy` |
| `jellyfin.aresu.eu` | Cluster TLS | `envoy-external` -> Jellyfin `8096` | `CNAME ingress-ext.aresu.eu` | `media/jellyfin` | `forward_accept_icarus_envoy` |
| `gatus.aresu.eu` | Cluster TLS | `envoy-external` -> Gatus `8080` | `CNAME ingress-ext.aresu.eu` | `observability/gatus` | `forward_accept_icarus_envoy` |
| `status.aresu.eu` | Cluster TLS | `envoy-external` -> Gatus `8080` | `CNAME ingress-ext.aresu.eu` | `observability/gatus` | `forward_accept_icarus_envoy` |
| `kromgo.aresu.eu` | Cluster TLS | `envoy-external` -> Kromgo | `CNAME ingress-ext.aresu.eu` | `observability/kromgo` | `forward_accept_icarus_envoy` |

The cluster rule is `forward_accept_icarus_envoy` (`10.254.45.2` to
`10.1.1.201` on TCP `8443,8080`) followed by the
`envoy-external-ingress` CiliumNetworkPolicy. It allows `10.254.45.2/32` to the
PROXY listeners `8080` and `8443`. The plain `80` and `443` listeners
keep serving LAN clients and do not accept PROXY protocol.

The backup path is separate from the public edge:

| Flow | Source | Destination | Rule |
|---|---|---|---|
| Kopiur replication | cluster nodes `10.17.1.36,10.17.1.37,10.17.1.38` | `10.17.100.50:3900` (Garage S3) | `forward_accept_backup_zimablade` |
| Edge Gatus health check | `10.254.45.2` | `10.17.100.50:3903` (Garage admin health) | `forward_accept_icarus_zimablade_garage_admin` |

Traefik labels and Terraform DNS records that are not public entry points stay
unchanged. They are listed in the appendix.

Legacy names to remove from public DNS only after the new records are proven:
`towonel-edge-v4.aresu.eu` and the old CNAME `ingress-ext -> towonel-edge-v4`.
At this phase those components are still present in the repository. Phase 02
removes the Cloudflare external-dns instance and the towonel DNSEndpoint,
phase 04 removes `cloudflared` and `towonel-agent`, and phase 05 removes
`docker/zimablade/04-towonel`.

## Appendix: split-horizon and LAN names

`externaldns-mikrotik` and `terraform/network/router-dns.tf` keep split DNS for
LAN clients. Compare these names with live public records before cutover. Do
not change them during this migration unless a public record for the same name
is broken.

Router DNS records in `router-dns.tf`:

`router.lan`, `truenas.aresu.eu`, `traefik.aresu.eu`, `s3.aresu.eu`,
`s3-web.aresu.eu`, `garage.aresu.eu`, `registry.aresu.eu`, `code.aresu.eu`,
`photos.aresu.eu`, `syncthing.aresu.eu`, `paperless.aresu.eu`,
`odroidhc4.aresu.eu`, `mqtt.aresu.eu`, `pve-supermicro.aresu.eu`,
`prusa.aresu.eu`, `sip.aresu.eu`, `tv.aresu.eu`, `unraid.aresu.eu`,
`k8s.aresu.eu`, `kube-minisforum-01.aresu.eu`, `delta.aresu.eu`,
`kube-bmax-01.aresu.eu`, `kube-proxmox-01.aresu.eu`, `zigbee.aresu.eu`,
`jetkvm.aresu.eu`, `ipmi-supermicro.aresu.eu`, `m5stack-atom-echo.iot.aresu.eu`,
`bagno-principale.iot.aresu.eu`, `dehumidifier.iot.aresu.eu`,
`hass.iot.aresu.eu`, `teckin.iot.aresu.eu`, `hs110.iot.aresu.eu`,
`rf-bridge.iot.aresu.eu`, `sonoff-s20.iot.aresu.eu`,
`ble-tracker.iot.aresu.eu`, `persiana.iot.aresu.eu`, `inverter.iot.aresu.eu`,
`asciugatrice.iot.aresu.eu`, `plate.iot.aresu.eu`, `sonoff-s60.iot.aresu.eu`,
`irrigation-small.iot.aresu.eu`, `alarm.iot.aresu.eu`, `mailbox.iot.aresu.eu`,
`nuc-power-control.iot.aresu.eu`, `immich-frame.iot.aresu.eu`,
`zimablade.aresu.eu`.

Traefik labels for split-horizon names: `zimablade.aresu.eu`,
`truenas.paola.aresu.eu`, `dococd.paola.aresu.eu`, `s3.aresu.eu`,
`*.s3.aresu.eu`, `s3-web.aresu.eu`, `*.s3-web.aresu.eu`, `garage.aresu.eu`,
`registry.aresu.eu`. The Git name `git.aresu.eu` and the identity name
`auth.aresu.eu` are internal only. Their HTTPRoutes use `envoy-internal` with
LAN CNAMEs to `ingress-int.aresu.eu`. The Forgejo SSH TCPRoute attaches to the
`envoy-internal` `ssh` listener on port 22.

## Runbook

Run every command from the repository root unless the command changes
directory. Do not run the destructive steps without explicit approval.

### 0. Tooling and secret checks

Set `ICARUS_IP` to the public IPv4 address assigned to the new VPS. Replace
`<icarus-public-ip>` in `ansible/inventory` and in
`kubernetes/apps/network/external-dns/desec/public-edge-dnsendpoint.yaml` with
that address before you apply them.

```sh
export ICARUS_IP=<icarus-public-ip>
mise install
mise exec -- just --list
op whoami
op item list --vault Kubernetes
op item list --vault Docker
op item list --vault Infrastructure
```

Confirm the items and fields in the table above. Create the separate deSEC API
tokens first. Check that no secret appears in the change:

```sh
git grep -nE '(application_secret|consumer_key|AWS_SECRET|private_key|DESEC_TOKEN)' -- . ':!docs/EDGE.md' ':!docs/DESEC.md'
```

### 1. Inventory and compare with the live public zone

Record the current public answers from two resolvers. Keep the output with the
cutover ticket.

```sh
cat > public-hostnames.txt <<'EOF'
ingress-ext.aresu.eu
icarus-doco-cd.aresu.eu
icarus-gatus.aresu.eu
hass.paola.aresu.eu
homeassistant-paola.aresu.eu
dococd.paola.aresu.eu
truenas.paola.aresu.eu
flux-webhook.aresu.eu
hass.aresu.eu
homeassistant.aresu.eu
dococd.aresu.eu
jellyfin.aresu.eu
gatus.aresu.eu
status.aresu.eu
kromgo.aresu.eu
EOF
while read -r h; do
  printf '%-32s 1.1.1.1=%s 8.8.8.8=%s\n' "$h" \
    "$(dig +short A "$h" @1.1.1.1 | tr '\n' ' ')" \
    "$(dig +short A "$h" @8.8.8.8 | tr '\n' ' ')"
done < public-hostnames.txt | tee inventory-before.txt
```

Compare the list with the appendix and with the live public records. Record all
non-address records as well (`NS`, `MX`, `TXT`, `CAA`, `SRV`) so they are
created in the deSEC zone; external-dns manages only its own A/CNAME records.

```sh
dig +short NS aresu.eu @1.1.1.1 | tee ns-before.txt
dig +short MX aresu.eu @1.1.1.1
dig +short TXT aresu.eu @1.1.1.1
dig +short CAA aresu.eu @1.1.1.1
```

At least 24 hours before the NS change, lower the TTL of every public record in
the current DNS provider (Cloudflare) to 300 seconds. Keep the old records and
the old zone in place until the rollback window ends. deSEC uses its zone
`minimum_ttl` for new records; read that value from the deSEC API.

### 2. DNS plane: deSEC external-dns and cert-manager webhook

Prepare the `aresu.eu` zone and the four deSEC API tokens before you merge the
DNS-plane change. Do not change the registrar delegation yet. Follow
`docs/DESEC.md` for the Cloudflare export, the deSEC record import, the token
scopes and the DS records.

Merge the deSEC branch while Cloudflare stays active:

- `kubernetes/apps/network/external-dns/desec` runs beside
  `external-dns/cloudflare`; `externaldns-mikrotik` stays. The deSEC instance
  ignores records labeled `external-dns.aresu.eu/cloudflare`.
- `kubernetes/apps/cert-manager/cert-manager-webhook-desec` creates the webhook
  API group `acme.aresu.eu`. The ClusterIssuers
  `letsencrypt-production-desec` and `letsencrypt-staging-desec` use it.
- Existing Certificates keep issuer `letsencrypt-production` on Cloudflare.
- `docker/truenas/01-traefik` and `docker/zimablade/01-traefik` gain a `desec`
  resolver. Routers keep `certResolver: cloudflare`.

After Flux reconciles, wait for the controller and inspect what it wrote to the
deSEC zone. Use the deSEC authoritative names from `docs/DESEC.md`.

The deSEC instance uses `policy: sync`. Enable it only after the
`externaldns-%{record_type}.` ownership TXT records exist in the deSEC zone for
every managed record and the static records are complete. After reconciliation,
check the controller log for unexpected deletions.

```sh
kubectl -n network get externalsecret externaldns-desec
kubectl -n network get helmrelease externaldns-desec
kubectl -n network logs deploy/externaldns-desec -c webhook --tail=100
kubectl -n cert-manager get clusterissuer
kubectl get crd dnsendpoints.externaldns.k8s.io
```

Verify all records in `public-hostnames.txt` exist in the deSEC zone when
queried against a deSEC authoritative name server directly. Do not change the
registrar NS until this check passes and the approval is recorded. The ACME
change follows the NS and DS change; see `docs/DESEC.md`.

### 3. Icarus WireGuard and MikroTik

Generate the Icarus key pair and read the existing `wg-home` public key:

```sh
umask 077
wg genkey > icarus-wg-private.key
wg pubkey < icarus-wg-private.key > icarus-wg-public.key
```

Put `icarus-wg-private.key` in `Infrastructure/Icarus - Wireguard/private_key` and
the router public key in `Infrastructure/Icarus - Wireguard/mikrotik_public_key`.
Set the public key for Terraform without writing it to a tracked file:

```sh
export TF_VAR_icarus_wireguard_public_key="$(cat icarus-wg-public.key)"
cd terraform/network
terraform init
terraform validate
terraform plan
```

Review the plan. It adds the `Icarus` WireGuard peer on `wg-home`, adds the
Icarus firewall rules, removes the old WAN TCP 443 dst-nat to the cluster, and
changes only the ZimaBlade DNS comment. Ask for approval before applying the
firewall cutover.

```sh
terraform apply
cd ../..
```

Check on the router after apply:

```sh
ssh <mikrotik-admin>@10.17.1.1 '/interface/wireguard/peer/print detail where comment~"Icarus"'
ssh <mikrotik-admin>@10.17.1.1 '/ip/firewall/filter/print where comment~"Icarus"'
```

The peer must show `allowed-address=10.254.45.2/32` and the firewall must show
the drop rule after the explicit accept rules.

### 4. Bootstrap Icarus

The existing OVH VPS is `<icarus-public-ip>`. If the host is still a fresh OVH Fedora
install, convert it once; this erases the current root filesystem. Get explicit
approval first.

```sh
ansible-galaxy collection install -r ansible/requirements.yaml
ansible-playbook -i "$ICARUS_IP," ansible/icarus/convert.yaml
```

Then run the bootstrap as root on port 22. This creates the `icarus` user,
installs packages, stages the reboot, and moves sshd to port 22222.

```sh
ansible-playbook -i "$ICARUS_IP," ansible/icarus/playbook.yaml \
  -e ansible_user=root -e ansible_port=22 \
  --tags users,packages,firewall,ssh
```

Check the WAN connection name and interface before the full run:

```sh
ssh -p 22222 "icarus@$ICARUS_IP" 'nmcli -t connection show; ip -brief route show default'
```

If they are not `Wired connection 1` and `ens3`, pass the real values with
`-e icarus_wan_connection=... -e icarus_wan_interface=...`. Run the full
playbook with the MikroTik endpoint. Replace `<icarus-public-ip>` in
`ansible/inventory` with `$ICARUS_IP` first. The endpoint is the public name or
IP of the MikroTik on port `13231`; it is not stored in git.

```sh
export ICARUS_WIREGUARD_ENDPOINT=<mikrotik-public-host>:13231
ansible-playbook -i ansible/inventory ansible/icarus/playbook.yaml --limit icarus
```

Verify on Icarus:

```sh
ssh -p 22222 "icarus@$ICARUS_IP" \
  'systemctl status wg-quick@public-edge public-edge-route.service --no-pager; \
   wg show public-edge; ip route show dev public-edge; \
   sudo ss -lntup | grep -E ":(80|443|22222)\b"'
```

The tunnel must be up with `10.254.45.2/32`, the routes must be only
`10.1.1.200/28` and `10.17.100.0/24`, and `sshd` must listen on `22222`, not
`22`. Test from Icarus that the drop rule blocks management access:

```sh
ssh -p 22222 "icarus@$ICARUS_IP" \
  'ping -c 1 -W 2 10.17.1.1 || true; ping -c 1 -W 2 10.17.1.2 || true; \
   curl -sS --max-time 5 http://10.17.100.50:3903/health'
```

Do not continue while either `10.17.1.1` or `10.17.1.2` answers from Icarus.

### 5. Home cluster and ZimaBlade changes

Apply the cluster Kustomizations and the ZimaBlade doco-cd config:

```sh
kubectl -n flux-system get kustomization externaldns-desec cert-manager-webhook-desec
kubectl -n network get gateway envoy-external
kubectl -n cert-manager get certificaterequest,certificate
kubectl -n home-automation get httproute
```

Verify the cluster still terminates TLS for its own names through the new edge.
Use `--resolve` to avoid changing local DNS during the test:

```sh
curl -sSI --resolve hass.aresu.eu:443:$ICARUS_IP https://hass.aresu.eu/
curl -sSI --resolve homeassistant.aresu.eu:443:$ICARUS_IP https://homeassistant.aresu.eu/
curl -sSI --resolve dococd.aresu.eu:443:$ICARUS_IP https://dococd.aresu.eu/
```

Verify that `envoy-external` receives PROXY protocol v2 from the tunnel:

```sh
kubectl -n network get pods -l gateway.networking.k8s.io/gateway-name=envoy-external
kubectl -n network get deploy -l gateway.networking.k8s.io/gateway-name=envoy-external
kubectl -n network exec deploy/<envoy-deployment> -- ss -lntp | grep -E ':(8080|8443)\b'
```

Replace `<envoy-deployment>` with the Deployment name from the second command.

Check the CiliumNetworkPolicy permits only `10.254.45.2/32` to those ports. The
plain listeners on `80/443` remain for LAN clients. Confirm the Cilium BGP
session announces `10.1.1.201` to the MikroTik:

```sh
cilium bgp peers
ssh <mikrotik-admin>@10.17.1.1 '/ip/route/print detail where dst-address~"10.1.1.201"'
```

Remove legacy resources only after the new path works. Phases 02, 04 and 05
remove `external-dns/cloudflare`, `cloudflared`, `towonel-agent` and
`docker/zimablade/04-towonel`. On the live systems, the old towonel records and
any leftover Cloudflare tunnel credentials can be deleted after the rollback
window.

### 6. Home Assistant OS Pi at the second site

Home Assistant stays on the Raspberry Pi with Home Assistant OS. The existing
add-ons (MQTT broker, Zigbee2MQTT, ESPHome, HACS and others) continue to use
host networking and local devices. Do not move Home Assistant into Kubernetes.

Icarus terminates TLS for `hass.paola.aresu.eu` and
`homeassistant-paola.aresu.eu`, then proxies to `10.17.100.51:8123` with
WebSocket support and `X-Forwarded-For`. Set the Home Assistant HTTP integration
to trust the edge proxy. In `configuration.yaml`:

```yaml
http:
  use_x_forwarded_for: true
  trusted_proxies:
    - 10.254.45.2
```

Keep the Home Assistant companion app redirect URLs unchanged. Existing
hostnames, including `homeassistant-paola.aresu.eu`, `hass.paola.aresu.eu`,
`hass.aresu.eu` and `homeassistant.aresu.eu`, stay valid.

At this phase `home-assistant-mcp` still sets
`HOMEASSISTANT_URL=https://hass.aresu.eu` and its Cilium policy allows egress
only to the `envoy-external` gateway on port `10443` with SNI `hass.aresu.eu`.
Phase 05 changes `HOMEASSISTANT_URL` to `http://10.17.1.4:8123` and adds
Cilium egress to `10.17.1.4/32:8123`. agentgateway points to the MCP service in
the cluster (`home-assistant-mcp.ai.svc.cluster.local:8086`).

If an add-on needs its own public name, add it with the normal origin recipe
below. Do not add a special case for the Pi.

Verify after the edge is up:

```sh
curl -sSI --resolve hass.paola.aresu.eu:443:$ICARUS_IP https://hass.paola.aresu.eu/
curl -sSI --resolve homeassistant-paola.aresu.eu:443:$ICARUS_IP https://homeassistant-paola.aresu.eu/
```

Check Home Assistant logs for forwarded client addresses.

### 7. ZimaBlade TrueNAS and offsite backups

ZimaBlade is TrueNAS at the second site: `10.17.100.50` over WireGuard and
`192.168.1.7` on its LAN. The backup path from the cluster to
`10.17.100.50:3900` goes over the MikroTik `wg-home` tunnel; it does not go
through Icarus.

Prepare the TrueNAS dataset, create the Garage directories and start Garage
through doco-cd:

```sh
# On ZimaBlade, after creating the dataset in TrueNAS
sudo mkdir -p /mnt/<pool>/apps/garage/data /mnt/<pool>/apps/garage/meta
sudo chown -R 1000:1000 /mnt/<pool>/apps/garage
```

Set `GARAGE_DATA_PATH=/mnt/<pool>/apps/garage` in the 1Password item
`Docker/Garage - ZimaBlade`. Set `GARAGE_RPC_SECRET` and
`GARAGE_ADMIN_TOKEN` with fresh random values:

```sh
openssl rand -hex 32   # GARAGE_RPC_SECRET
openssl rand -hex 32   # GARAGE_ADMIN_TOKEN
```

Deploy or reconcile the ZimaBlade doco-cd stack and check the Garage container
on the WireGuard address:

```sh
ssh truenas_admin@10.17.100.50 'docker ps --filter name=garage'
ssh truenas_admin@10.17.100.50 'curl -fsS http://10.17.100.50:3903/health'
```

Create the bucket and a scoped S3 key on ZimaBlade. Run inside the Garage
container:

```sh
docker exec -it garage /garage status
docker exec -it garage /garage layout assign -z dc1 -c 1G <node-id>
docker exec -it garage /garage layout apply --version 1
docker exec -it garage /garage bucket create kopiur-offsite
docker exec -it garage /garage key create kopiur-offsite-key
docker exec -it garage /garage bucket allow --read --write --owner kopiur-offsite kopiur-offsite-key
docker exec -it garage /garage key info kopiur-offsite-key --show-secret
```

Put the key ID and secret into
`Kubernetes/Kopiur - ZimaBlade Offsite` as `AWS_ACCESS_KEY_ID` and
`AWS_SECRET_ACCESS_KEY`. Do not print the secret into a tracked file.

The Kopiur source repository is encrypted with `KOPIA_PASSWORD`. The
`RepositoryReplication` copies encrypted blobs to Garage with `sync-to`; the
destination uses the source repository format and password, and only the S3
access keys are different. The schedule is nightly at 05:00 with one hour of
jitter, `parallel: 4`, additive (`deleteExtra: false`), and an upload cap of
`5242880` bytes per second (5 MiB/s).

Firewall allowlist:

- MikroTik: `10.254.45.2` to `10.17.100.50:3903` (edge Gatus health) and
  `10.254.45.2` to `10.17.100.50:443` (edge TLS pass-through).
- ZimaBlade Docker publishes Garage admin `3903` only on `10.17.100.50`; the
  host firewall must deny other sources to `3903`.
- MikroTik: `10.17.1.36,10.17.1.37,10.17.1.38` to `10.17.100.50:3900`.
- ZimaBlade host firewall: allow `10.17.1.36,10.17.1.37,10.17.1.38` to TCP
  `3900`; allow `10.254.45.2` to TCP `3903` and `443`; deny other sources to
  `3900` and `3903`. Adapt the command to the firewall on the installed
  TrueNAS image and save it persistently.

Verify the backup path before relying on it:

```sh
kubectl -n system get clusterrepository nas
kubectl -n system get repositoryreplication nas-offsite-zimablade
kubectl -n system get externalsecret kopiur-offsite
kubectl -n system logs deploy/kopiur --tail=100
```

Confirm traffic does not pass through Icarus. On Icarus, capture packets while
forcing one replication run:

```sh
# Icarus: no traffic to 10.17.100.50:3900 should appear
sudo tcpdump -ni public-edge 'host 10.17.100.50 and port 3900'
```

Run the replication immediately with the operator's usual Kopiur tooling or
wait for the schedule; list objects from the cluster with the Garage key only
if needed. Do not expose the Garage S3 port through Icarus.

The check for backup age is in Prometheus:

- `kopiur:policy_last_backup_age_seconds` records `time() - last successful
  backup timestamp` for every policy.
- `KopiurBackupStale` (chart rule, `backupStaleAfterSeconds: 10800`) reports no
  successful backup in three hours.
- `KopiurOffsiteReplicationFailed` reports a failed `RepositoryReplication` run
  in the last 26 hours.
- `KopiurOffsiteReplicationMissing` reports no successful replication in the
  last 26 hours.
- Edge Gatus checks `http://10.17.100.50:3903/health` and shows the ZimaBlade
  Garage status.

Run a restore drill into a temporary namespace and temporary PVC. Use a
non-production claim and a new name. The restore uses the normal `Restore`
object; read from a temporary `ClusterRepository` for the offsite mirror and
keep the target namespace separate:

```sh
kubectl -n system get clusterrepository nas -o yaml
kubectl get crd restores.kopiur.home-operations.com
```

Run the restore in a temporary namespace, not in `system`. Create the
namespace and copy the two repository Secrets into it so the mover Job can read
them. The mirror keeps the source repository password, so create a temporary
`ClusterRepository` that points at the same bucket with `create.enabled: false`
and references the `kopiur-nas-secret` password Secret in `system`. kopiur does
not copy credentials into the mover namespace unless
`features.credentialProjection.enabled` is enabled in the chart, and this
repository leaves it off. Replace `<policy-name>`
and `<policy-namespace>` with a policy from `kubectl get snapshotpolicies -A`:

```sh
kubectl create namespace kopiur-restore-check
for name in kopiur-nas-secret kopiur-offsite-secret; do
  kubectl -n system get secret "$name" -o yaml --show-managed-fields=false \
    | sed -e '/^  creationTimestamp:/d' -e '/^  namespace:/d' \
      -e '/^  resourceVersion:/d' -e '/^  uid:/d' \
    | kubectl -n kopiur-restore-check apply -f -
done
kubectl get snapshotpolicies -A
```

```yaml
apiVersion: kopiur.home-operations.com/v1alpha1
kind: ClusterRepository
metadata:
  name: offsite-zimablade-restore
spec:
  allowedNamespaces:
    all: true
  create:
    enabled: false
  backend:
    s3:
      bucket: kopiur-offsite
      prefix: aresu/
      endpoint: 10.17.100.50:3900
      region: garage
      auth:
        secretRef:
          name: kopiur-offsite-secret
          namespace: system
      tls:
        disableTls: true
  encryption:
    passwordSecretRef:
      name: kopiur-nas-secret
      namespace: system
      key: KOPIA_PASSWORD
---
apiVersion: kopiur.home-operations.com/v1alpha1
kind: Restore
metadata:
  name: offsite-restore-check
  namespace: kopiur-restore-check
spec:
  repository:
    kind: ClusterRepository
    name: offsite-zimablade-restore
  source:
    fromPolicy:
      name: <policy-name>
      namespace: <policy-namespace>
      offset: 0
  target:
    pvc:
      name: offsite-restore-check
      storageClassName: miroir-local
      capacity: 5Gi
      accessModes: [ReadWriteOnce]
  policy:
    onMissingSnapshot: Fail
    waitTimeout: 5m
```

Apply the manifest, wait for the mover, mount the restored claim in a test pod,
compare a few files with the live claim, then delete the temporary namespace and
`ClusterRepository`. Record the restore time and the checked files in the
runbook ticket. A backup is not accepted until this drill succeeds.

```sh
kubectl -n kopiur-restore-check get restore offsite-restore-check -w
kubectl -n kopiur-restore-check get pvc offsite-restore-check
kubectl -n kopiur-restore-check run restore-check --rm -it --restart=Never \
  --image=busybox:1.37 --overrides='{"spec":{"containers":[{"name":"restore-check","image":"busybox:1.37","command":["sh"],"stdin":true,"tty":true,"volumeMounts":[{"name":"data","mountPath":"/data"}]}],"volumes":[{"name":"data","persistentVolumeClaim":{"claimName":"offsite-restore-check"}}]}}'
kubectl delete namespace kopiur-restore-check
kubectl delete clusterrepository offsite-zimablade-restore
```

The offsite replication copies encrypted blobs; it does not change the
repository password. Do not set `deleteExtra: true`: the additive mirror keeps
source-retained snapshots offsite, and the source snapshot policies keep
`keepDaily: 7` and `keepHourly: 24`.

### 8. Cutover and proof

Only after Icarus, the home cluster, both second-site origins and the backup
check pass local tests:

1. Re-run the public inventory against the deSEC authoritative server.
2. Change the registrar NS and DS records to the deSEC values. Get explicit
   approval first. Do not delete the old NS delegation or old zone until the
   rollback window ends. Follow `docs/DESEC.md` for the certificate switch.
3. Prove resolution from two public resolvers and from an external network:

```sh
dig +short NS aresu.eu @1.1.1.1
for h in $(cat public-hostnames.txt); do
  printf '%s: ' "$h"
  dig +short A "$h" @1.1.1.1 | tr '\n' ' '
  dig +short A "$h" @8.8.8.8 | tr '\n' ' '
  echo
done
curl -sSI https://hass.paola.aresu.eu/
curl -sSI https://homeassistant-paola.aresu.eu/
curl -sSI https://dococd.paola.aresu.eu/
curl -sSI https://truenas.paola.aresu.eu/
curl -sSI https://icarus-doco-cd.aresu.eu/
curl -sSI https://icarus-gatus.aresu.eu/
curl -sSI https://status.aresu.eu/
```

Check TLS certificates and SNI on the edge:

```sh
openssl s_client -connect "$ICARUS_IP:443" -servername hass.paola.aresu.eu -brief
openssl s_client -connect "$ICARUS_IP:443" -servername truenas.paola.aresu.eu -brief
```

Record the result in the cutover ticket. Do not claim the cutover is verified
until the commands run from a network outside the home LAN.

### 9. Rollback

The rollback is a registrar NS change, not a code change. Keep the old NS set
from `ns-before.txt` and the old provider zone intact for at least seven days.

1. In the registrar, restore the NS and DS records from `ns-before.txt` and
   `ds-before.txt`.
2. Confirm the old resolver answers return with `dig` from `1.1.1.1` and
   `8.8.8.8`.
3. Keep the deSEC zone and deSEC API tokens in place for diagnosis. Do not
   delete the old Cloudflare zone until the window closes.
4. If the edge path itself is broken but DNS is already on deSEC, the fastest
   reversible step is the NS rollback; do not remove the old tunnel stack
   until the new path is proven.

The NS change and the firewall cutover are irreversible enough to need explicit
operator approval each time.

## Adding an origin

Use the same pattern for every new origin. No new tunnel or new route is
needed.

1. Pick the mode:
   - **Cluster name**: add an HTTPRoute with
     `parentRefs: [{name: envoy-external, namespace: network}]`. The gateway
     annotation makes external-dns publish a CNAME to
     `ingress-ext.aresu.eu`. Icarus does not need a Caddy change.
   - **Edge-terminated name**: add a Caddy site block in
     `docker/icarus/03-caddy-l4/config/Caddyfile`. Add the name to
     `VPS_LOCAL_HOSTS` in the Caddy compose file. Add a DNSEndpoint A record to
     `kubernetes/apps/network/external-dns/desec/public-edge-dnsendpoint.yaml`
     unless an HTTPRoute owns the name.
   - **Pass-through name on ZimaBlade**: add the SNI to the `@zimablade`
     matcher in the Caddyfile and add the route to the ZimaBlade Traefik config.
     Add the DNSEndpoint A record.
2. Add the narrow MikroTik firewall rule in
   `terraform/network/router-firewall.tf` if the destination or port is not
   already allowed. Keep the default drop for `10.254.45.2` in place.
3. Add the matching host firewall rule on the origin. For Home Assistant OS,
   set `trusted_proxies` to `10.254.45.2`. For a container app, remember that
   the source seen by the origin is `10.254.45.2` after the tunnel and Docker
   NAT.
4. Add the row to the origin table in this document.
5. Validate and prove the path. Use `docs/EDGE.md` commands and the `add-origin`
   skill in `.agents/skills/add-origin/SKILL.md`.

## Live steps not performed in this repository change

This change edits the repository only. It did not contact the cluster, VPS,
router, Pi or ZimaBlade, and it did not run these steps:

- Create the deSEC API tokens, 1Password items, field names and values.
- Apply Terraform to the MikroTik: Icarus WireGuard peer, firewall rules and
  removal of the old WAN 443 dst-nat.
- Convert or bootstrap Icarus, install its services and start the tunnel.
- Apply the deSEC DNSEndpoint and cert-manager webhook, issue certificates and
  lower the old DNS TTLs.
- Change registrar NS records, run the public resolver proof and wait through
  the rollback window.
- Configure the Home Assistant OS host firewall and HTTP trusted proxy, and
  prove the Pi from an external network.
- Start Garage on ZimaBlade, create the bucket and S3 key, configure the host
  firewall, run the first replication and run the restore drill.
- Remove old live towonel records, Cloudflare credentials and the old tunnel
  stack after the rollback window.
