# CloudNativePG components

`pg18` creates one PostgreSQL 18 cluster per app, plus a per-app Barman object
store, PodMonitor, and scheduled backup. Its recovery bootstrap restores the
latest backup for that app; it does not initialize an empty cluster on its own.

## Add a database to an app

In the app's Flux `ks.yaml`, add:

```yaml
components:
  - ../../../../components/cnpg/pg18
dependsOn:
  - name: cloudnative-pg
    namespace: database
  - name: cloudnative-pg-plugin-barman-cloud
    namespace: database
  - name: cloudnative-pg-catalog
    namespace: database
postBuild:
  substitute:
    APP: my-app
    CNPG_CAPACITY: 8Gi
```

`APP` names the cluster, database, and backup prefix. `CNPG_CAPACITY` is
optional; the component defaults to `8Gi`. `CNPG_BUCKET`, `CNPG_ENDPOINT`,
`CNPG_RETENTION`, `CNPG_INSTANCES`, and resource settings can also be
overridden. The object store uses the existing `cloudnative-pg-backups`
1Password item and `s3.aresu.eu` by default.

The app still defines its own database and roles. Use the cluster's
`<APP>-postgres-rw` Service and put its credentials in Kubernetes Secrets via
External Secrets.

## First install and migration

Before Flux creates a new component-backed cluster, run:

```sh
just k8s seed-cnpg <namespace> <app-kustomization>
```

The confirmed recipe creates a temporary `initdb` cluster, writes an initial
base backup to the app's object-store prefix, and removes the temporary
cluster. Flux can then create the permanent cluster using the component's
recovery bootstrap. Do not run it for an existing cluster; it refuses to seed
one that already exists.

For an existing database, export it with `pg_dump`, seed and let Flux create the
new cluster, restore the dump into that cluster, then validate the app before
cutting it over. Keep the old database intact until validation and a new backup
both succeed. The seed recipe itself creates an empty database; it does not
export or import application data.

The `pg18` and `pg19` components resolve the PostgreSQL image and its
extensions from the `home-operations-minimal-trixie` ClusterImageCatalog, which
`cloudnative-pg-catalog` applies. An app that uses `pg18`, `pg19`, `pgvector`,
or `vchord` must also list `cloudnative-pg-catalog` in `dependsOn` with
namespace `database`, because the Cluster `imageCatalogRef` cannot resolve
until the ClusterImageCatalog exists. The catalog pins image digests by hand,
so Renovate does not update it. Refresh the digests from the published
`home-operations/cnpg-catalogs` catalog when new images ship.

The `pgvector` and `vchord` components add extensions to the Cluster that a
`pgNN` component renders. Add them to an app's `ks.yaml` together with `pg18` or
`pg19`. The `vchord` component also includes `pgvector` and sets
`shared_preload_libraries`.
