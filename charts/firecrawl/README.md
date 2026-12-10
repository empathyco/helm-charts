# firecrawl

![Version: 0.1.0](https://img.shields.io/badge/Version-0.1.0-informational?style=flat-square) ![Type: application](https://img.shields.io/badge/Type-application-informational?style=flat-square) ![AppVersion: 2.11.938](https://img.shields.io/badge/AppVersion-2.11.938-informational?style=flat-square)

A Helm chart for self-hosted Firecrawl (API, workers, Playwright, Redis, RabbitMQ and the NuQ queue schema)

**Homepage:** <https://github.com/firecrawl/firecrawl>

## Overview

The chart deploys the Firecrawl API and its worker processes from the official
`ghcr.io/firecrawl/firecrawl` image, plus:

- **Playwright service** for JavaScript rendering
- **Redis** (rate limits, caches and crawl state), optional AOF persistence
- **RabbitMQ** (NuQ job notifications), no persistence
- **NuQ Postgres**, the job queue. Either the built-in single instance (upstream
  `ghcr.io/firecrawl/nuq-postgres` image) or an external Postgres such as
  [CloudNativePG](https://cloudnative-pg.io/), with the `nuqSchema` Job applying
  the queue schema

> **Note**
> Self-hosted Firecrawl has no API authentication (`USE_DB_AUTHENTICATION=false`).
> Keep the API internal: enable `networkPolicy` and avoid public Ingresses.

## Install

```bash
helm repo add empathy-public https://empathyco.github.io/helm-charts
helm install firecrawl empathy-public/firecrawl -n firecrawl --create-namespace
```

Smoke test:

```bash
kubectl -n firecrawl port-forward svc/firecrawl-api 3002:3002
curl -s localhost:3002/v2/scrape -H 'Content-Type: application/json' \
  -d '{"url":"https://example.com","formats":["markdown"]}'
```

## External Postgres (production)

NuQ relies on [pg_cron](https://github.com/citusdata/pg_cron) for lock reaping,
crawl completion and cleanup. The database needs:

- `pg_cron` in `shared_preload_libraries`, with `cron.database_name` set to the
  NuQ database. If local password-less connections are not allowed (e.g.
  CloudNativePG), also set `cron.use_background_workers = on` and raise
  `max_worker_processes` (e.g. 32).
- The `pg_cron` and `pgcrypto` extensions created by a superuser, and
  `GRANT USAGE ON SCHEMA cron TO <app user>`.

Then disable the built-in database and let the `nuqSchema` Job create the
schema as the application user, so tables and cron jobs are owned by it:

```yaml
nuqPostgres:
  enabled: false
nuqSchema:
  enabled: true
secret:
  # Must contain NUQ_DATABASE_URL (and optionally NUQ_DATABASE_URL_LISTEN),
  # e.g. postgresql://firecrawl:<password>@firecrawl-postgresql-rw:5432/firecrawl
  existingSecret: firecrawl-env
```

The Job reads `nuq.sql` from the upstream `nuq-postgres` image (`nuqSchema.image`),
so keep its tag on the same Firecrawl release as `image.tag`. The script is
idempotent and runs on every install and upgrade, before the pods roll.
`ALTER SYSTEM` statements are dropped (`nuqSchema.stripAlterSystem`); apply
equivalent tuning through your Postgres configuration.

With Argo CD, Helm hooks are mapped to PreSync/PostSync phases. To order the Job
with sync waves instead:

```yaml
nuqSchema:
  helmHooks: false
  annotations:
    argocd.argoproj.io/hook: Sync
    argocd.argoproj.io/hook-delete-policy: BeforeHookCreation
    argocd.argoproj.io/sync-wave: "-1"
```

## Redis persistence

Redis holds the crawl and batch-scrape state (`crawl:<id>*` keys, 24h TTL).
Without persistence, a Redis restart during a crawl silently truncates it: the
crawl reports `completed` with only the pages done so far. Enable AOF on a PVC
and cap memory below the container limit:

```yaml
redis:
  maxmemory: 800mb
  maxmemoryPolicy: volatile-ttl
  persistence:
    enabled: true
    size: 5Gi
  resources:
    limits:
      memory: 1Gi
```

## Upgrading Firecrawl

Upstream publishes versioned tags for `ghcr.io/firecrawl/firecrawl` only;
Playwright and nuq-postgres use `sha-*` tags. When bumping `image.tag`, pick the
`playwright.image.tag`, `nuqPostgres.image.tag` and `nuqSchema.image.tag` built
from the same upstream commit.

## License

This chart is MIT licensed. It deploys the upstream Firecrawl images and does not
include Firecrawl source code. Firecrawl itself is licensed under
[AGPL-3.0](https://github.com/firecrawl/firecrawl/blob/main/LICENSE).

## Maintainers

| Name | Email | Url |
| ---- | ------ | --- |
| Empathy Platform Team | <ops@empathy.co> |  |

## Source Code

* <https://github.com/firecrawl/firecrawl>
* <https://github.com/empathyco/helm-charts/tree/main/charts/firecrawl>

## Values

| Key | Type | Default | Description |
|-----|------|---------|-------------|
| affinity | object | `{}` | Default affinity for every pod |
| api.affinity | object | `{}` | Affinity override for the API |
| api.extraEnv | list | `[]` | Extra environment variables for the API |
| api.ingress.annotations | object | `{}` | Ingress annotations |
| api.ingress.className | string | `""` | Ingress class name |
| api.ingress.enabled | bool | `false` | Expose the API through an Ingress. Mind that self-hosted Firecrawl has no auth by default |
| api.ingress.hosts | list | `[]` | Ingress hosts, each with `host` and `paths` (`path`, `pathType`) |
| api.ingress.tls | list | `[]` | Ingress TLS configuration |
| api.maxOldSpaceSize | int | `6144` | Node.js heap limit in MB (--max-old-space-size). Keep below the memory limit |
| api.nodeSelector | object | `{}` | Node selector override for the API |
| api.port | int | `3002` | API container port |
| api.replicaCount | int | `1` | API replicas |
| api.resources | object | `{}` | API resources |
| api.service.annotations | object | `{}` | API Service annotations |
| api.service.port | int | `3002` | API Service port |
| api.service.type | string | `"ClusterIP"` | API Service type |
| api.tolerations | list | `[]` | Tolerations override for the API |
| commonLabels | object | `{}` | Labels added to every resource |
| config | object | `{"ENV":"production","LOGGING_LEVEL":"INFO","NUM_WORKERS_PER_QUEUE":"8","USE_DB_AUTHENTICATION":"false"}` | Plain environment variables for every Firecrawl process, stored in a ConfigMap. They override the computed defaults (REDIS_URL, PLAYWRIGHT_MICROSERVICE_URL, NUQ_RABBITMQ_URL, ...). See https://github.com/firecrawl/firecrawl/blob/main/apps/api/.env.example |
| extractWorker.affinity | object | `{}` | Affinity override |
| extractWorker.enabled | bool | `false` | Run the extract worker |
| extractWorker.extraEnv | list | `[]` | Extra environment variables |
| extractWorker.maxOldSpaceSize | int | `3072` | Node.js heap limit in MB |
| extractWorker.nodeSelector | object | `{}` | Node selector override |
| extractWorker.port | int | `3004` | Extract worker health port |
| extractWorker.replicaCount | int | `1` | Extract worker replicas |
| extractWorker.resources | object | `{}` | Extract worker resources |
| extractWorker.tolerations | list | `[]` | Tolerations override |
| fullnameOverride | string | `""` | Override the full name of the release resources |
| image.pullPolicy | string | `"IfNotPresent"` | Image pull policy |
| image.repository | string | `"ghcr.io/firecrawl/firecrawl"` | Firecrawl image repository |
| image.tag | string | `""` | Firecrawl image tag. Defaults to the chart appVersion |
| imagePullSecrets | list | `[]` | Image pull secrets for every pod |
| nameOverride | string | `""` | Override the chart name |
| networkPolicy.api.allowSameNamespace | bool | `true` | Allow every pod in the release namespace to reach the API |
| networkPolicy.api.from | list | `[]` | Extra NetworkPolicy peers allowed to reach the API (namespaceSelector/podSelector/ipBlock) |
| networkPolicy.enabled | bool | `false` | Create NetworkPolicies: Redis, RabbitMQ, Playwright, NuQ Postgres and the workers only accept traffic from this release; the API accepts traffic per the rules below |
| nodeSelector | object | `{}` | Default node selector for every pod |
| nuqPostgres.auth.database | string | `"postgres"` | Database name |
| nuqPostgres.auth.existingSecret | string | `""` | Existing Secret with the password under `passwordKey`. Takes precedence over `password` |
| nuqPostgres.auth.password | string | `"firecrawl"` | Password used when `existingSecret` is empty. Must be URL-safe |
| nuqPostgres.auth.passwordKey | string | `"password"` | Key in `existingSecret` holding the password |
| nuqPostgres.auth.username | string | `"postgres"` | Database user |
| nuqPostgres.enabled | bool | `true` | Deploy the built-in NuQ Postgres StatefulSet |
| nuqPostgres.image.pullPolicy | string | `"IfNotPresent"` | Image pull policy |
| nuqPostgres.image.repository | string | `"ghcr.io/firecrawl/nuq-postgres"` | NuQ Postgres image repository |
| nuqPostgres.image.tag | string | `"sha-9b966a6b56c0"` | NuQ Postgres image tag (upstream only publishes `latest` and `sha-*` tags) |
| nuqPostgres.persistence.enabled | bool | `true` | Persist the queue on a PVC (otherwise an emptyDir) |
| nuqPostgres.persistence.size | string | `"10Gi"` | PVC size |
| nuqPostgres.persistence.storageClass | string | `""` | Storage class (empty uses the cluster default) |
| nuqPostgres.resources | object | `{}` | NuQ Postgres resources |
| nuqPrefetchWorker.affinity | object | `{}` | Affinity override |
| nuqPrefetchWorker.enabled | bool | `true` | Run the NuQ prefetch worker |
| nuqPrefetchWorker.extraEnv | list | `[]` | Extra environment variables |
| nuqPrefetchWorker.maxOldSpaceSize | int | `2048` | Node.js heap limit in MB |
| nuqPrefetchWorker.nodeSelector | object | `{}` | Node selector override |
| nuqPrefetchWorker.port | int | `3011` | NuQ prefetch worker health port |
| nuqPrefetchWorker.replicaCount | int | `1` | NuQ prefetch worker replicas |
| nuqPrefetchWorker.resources | object | `{}` | NuQ prefetch worker resources |
| nuqPrefetchWorker.tolerations | list | `[]` | Tolerations override |
| nuqSchema.activeDeadlineSeconds | int | `900` | Job activeDeadlineSeconds |
| nuqSchema.annotations | object | `{}` | Extra Job annotations (e.g. `argocd.argoproj.io/hook: Sync`) |
| nuqSchema.backoffLimit | int | `6` | Job backoffLimit |
| nuqSchema.enabled | bool | `false` | Run the NuQ schema Job. It connects with `NUQ_DATABASE_URL` from `secret.existingSecret` |
| nuqSchema.helmHooks | bool | `true` | Add Helm hook annotations: pre-install,pre-upgrade with an external database (it must be reachable before install), post-install,pre-upgrade with the built-in nuqPostgres. Disable when the deploying tool orders the Job itself (e.g. Argo CD sync waves through `annotations`) |
| nuqSchema.image.pullPolicy | string | `"IfNotPresent"` | Image pull policy |
| nuqSchema.image.repository | string | `"ghcr.io/firecrawl/nuq-postgres"` | Image that contains psql and the upstream nuq.sql |
| nuqSchema.image.tag | string | `"sha-9b966a6b56c0"` | Image tag (`sha-*`), matching the Firecrawl release |
| nuqSchema.resources | object | `{"limits":{"memory":"256Mi"},"requests":{"cpu":"50m","memory":"64Mi"}}` | Job resources |
| nuqSchema.sqlPath | string | `"/docker-entrypoint-initdb.d/010-nuq.sql"` | Path of nuq.sql inside the image |
| nuqSchema.stripAlterSystem | bool | `true` | Drop `ALTER SYSTEM` and `pg_reload_conf()` statements (needed when the user is not a superuser or ALTER SYSTEM is disabled, e.g. CloudNativePG). Apply that tuning through postgresql.conf instead |
| nuqWorker.affinity | object | `{}` | Affinity override |
| nuqWorker.extraEnv | list | `[]` | Extra environment variables |
| nuqWorker.maxOldSpaceSize | int | `3072` | Node.js heap limit in MB |
| nuqWorker.nodeSelector | object | `{}` | Node selector override |
| nuqWorker.port | int | `3006` | NuQ worker health port |
| nuqWorker.replicaCount | int | `2` | NuQ worker replicas (main scrape throughput knob) |
| nuqWorker.resources | object | `{}` | NuQ worker resources |
| nuqWorker.tolerations | list | `[]` | Tolerations override |
| playwright.affinity | object | `{}` | Affinity override |
| playwright.blockMedia | string | `""` | Block media downloads (`"true"`/`"false"`, empty keeps the upstream default) |
| playwright.enabled | bool | `true` | Deploy the Playwright service. When false, set PLAYWRIGHT_MICROSERVICE_URL in `config` |
| playwright.extraEnv | list | `[]` | Extra environment variables |
| playwright.image.pullPolicy | string | `"IfNotPresent"` | Image pull policy |
| playwright.image.repository | string | `"ghcr.io/firecrawl/playwright-service"` | Playwright image repository |
| playwright.image.tag | string | `"sha-8b950c45c8ca"` | Playwright image tag (upstream only publishes `latest` and `sha-*` tags) |
| playwright.maxConcurrentPages | int | `10` | Concurrent browser pages per replica |
| playwright.nodeSelector | object | `{}` | Node selector override |
| playwright.port | int | `3000` | Playwright port |
| playwright.replicaCount | int | `1` | Playwright replicas |
| playwright.resources | object | `{}` | Playwright resources (Chromium needs memory) |
| playwright.tolerations | list | `[]` | Tolerations override |
| podAnnotations | object | `{}` | Annotations for every pod |
| podLabels | object | `{}` | Labels for every pod |
| podSecurityContext | object | `{}` | Pod security context for every pod |
| rabbitmq.enabled | bool | `true` | Deploy RabbitMQ. When false, set NUQ_RABBITMQ_URL in `config` or the Secret |
| rabbitmq.image.pullPolicy | string | `"IfNotPresent"` | Image pull policy |
| rabbitmq.image.repository | string | `"rabbitmq"` | RabbitMQ image repository |
| rabbitmq.image.tag | string | `"3.13.7-alpine"` | RabbitMQ image tag |
| rabbitmq.port | int | `5672` | AMQP port |
| rabbitmq.resources | object | `{}` | RabbitMQ resources |
| rabbitmq.securityContext | object | `{}` | Container security context for RabbitMQ |
| redis.enabled | bool | `true` | Deploy Redis. When false, set REDIS_URL and REDIS_RATE_LIMIT_URL in `config` or the Secret |
| redis.image.pullPolicy | string | `"IfNotPresent"` | Image pull policy |
| redis.image.repository | string | `"redis"` | Redis image repository |
| redis.image.tag | string | `"7.4.12-alpine"` | Redis image tag |
| redis.maxmemory | string | `""` | Redis memory cap (e.g. `800mb`), keep it below the memory limit. Empty means no cap |
| redis.maxmemoryPolicy | string | `""` | Eviction policy when `maxmemory` is reached. Every Firecrawl key has a TTL, so `volatile-ttl` evicts the keys closest to expiry (oldest crawls) first. Empty keeps the Redis default (noeviction) |
| redis.persistence.enabled | bool | `false` | Persist Redis with AOF (appendfsync everysec) on a PVC, so in-flight crawls survive a restart |
| redis.persistence.size | string | `"2Gi"` | PVC size. AOF rewrites need room for about twice the dataset |
| redis.persistence.storageClass | string | `""` | Storage class (empty uses the cluster default) |
| redis.port | int | `6379` | Redis port |
| redis.resources | object | `{}` | Redis resources |
| redis.securityContext | object | `{}` | Container security context for Redis |
| secret.existingSecret | string | `""` | Name of an existing Secret loaded with envFrom into every Firecrawl process (and the NuQ schema Job). It must provide `NUQ_DATABASE_URL` (and optionally `NUQ_DATABASE_URL_LISTEN`) when `nuqPostgres.enabled` is false. Typical keys: NUQ_DATABASE_URL, BULL_AUTH_KEY, OPENAI_API_KEY. |
| secret.values | object | `{}` | Keys for a chart-managed Secret, loaded with envFrom. Prefer `existingSecret` for real credentials. |
| securityContext | object | `{}` | Container security context for every Firecrawl process and Playwright |
| serviceAccount.annotations | object | `{}` | ServiceAccount annotations |
| serviceAccount.automountServiceAccountToken | bool | `false` | Mount the ServiceAccount token (Firecrawl does not call the Kubernetes API) |
| serviceAccount.create | bool | `true` | Create a ServiceAccount for the Firecrawl pods |
| serviceAccount.name | string | `""` | ServiceAccount name. Defaults to the full name when `create` is true, `default` otherwise |
| tolerations | list | `[]` | Default tolerations for every pod |
| worker.affinity | object | `{}` | Affinity override |
| worker.enabled | bool | `true` | Run the queue worker |
| worker.extraEnv | list | `[]` | Extra environment variables |
| worker.maxOldSpaceSize | int | `3072` | Node.js heap limit in MB |
| worker.nodeSelector | object | `{}` | Node selector override |
| worker.port | int | `3005` | Queue worker health port |
| worker.replicaCount | int | `1` | Queue worker replicas |
| worker.resources | object | `{}` | Queue worker resources |
| worker.tolerations | list | `[]` | Tolerations override |
