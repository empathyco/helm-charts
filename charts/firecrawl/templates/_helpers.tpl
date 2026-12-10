{{/* Chart name. */}}
{{- define "firecrawl.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/* Fully qualified app name, used as prefix for every resource. */}}
{{- define "firecrawl.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- if contains $name .Release.Name }}
{{- .Release.Name | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}
{{- end }}

{{- define "firecrawl.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/* Common labels. Call with (dict "ctx" $ "component" "api"). */}}
{{- define "firecrawl.labels" -}}
helm.sh/chart: {{ include "firecrawl.chart" .ctx }}
{{ include "firecrawl.selectorLabels" . }}
app.kubernetes.io/version: {{ .ctx.Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .ctx.Release.Service }}
app.kubernetes.io/part-of: firecrawl
{{- with .ctx.Values.commonLabels }}
{{ toYaml . }}
{{- end }}
{{- end }}

{{/* Selector labels. Call with (dict "ctx" $ "component" "api"). */}}
{{- define "firecrawl.selectorLabels" -}}
app.kubernetes.io/name: {{ include "firecrawl.name" .ctx }}
app.kubernetes.io/instance: {{ .ctx.Release.Name }}
{{- with .component }}
app.kubernetes.io/component: {{ . }}
{{- end }}
{{- end }}

{{- define "firecrawl.serviceAccountName" -}}
{{- if .Values.serviceAccount.create }}
{{- default (include "firecrawl.fullname" .) .Values.serviceAccount.name }}
{{- else }}
{{- default "default" .Values.serviceAccount.name }}
{{- end }}
{{- end }}

{{- define "firecrawl.image" -}}
{{- printf "%s:%s" .Values.image.repository (default .Chart.AppVersion .Values.image.tag) }}
{{- end }}

{{/*
Firecrawl processes that run from the main image. Static per-process settings
live here; tunables (replicas, ports, resources, ...) come from .Values.<key>.
*/}}
{{- define "firecrawl.processes" -}}
api:
  component: api
  script: dist/src/index.js
  processGroup: app
  portEnv: PORT
  terminationGracePeriodSeconds: 180
  liveness: /health/liveness
  readiness: /health/readiness
  initialDelaySeconds: 30
worker:
  component: worker
  script: dist/src/services/queue-worker.js
  processGroup: worker
  portEnv: WORKER_PORT
  terminationGracePeriodSeconds: 60
  liveness: /liveness
  readiness: ""
  initialDelaySeconds: 10
nuqWorker:
  component: nuq-worker
  script: dist/src/services/worker/nuq-worker.js
  processGroup: nuq-worker
  portEnv: NUQ_WORKER_PORT
  terminationGracePeriodSeconds: 60
  liveness: /health
  readiness: /health
  initialDelaySeconds: 5
nuqPrefetchWorker:
  component: nuq-prefetch-worker
  script: dist/src/services/worker/nuq-prefetch-worker.js
  processGroup: nuq-prefetch-worker
  portEnv: NUQ_PREFETCH_WORKER_PORT
  replicasEnv: NUQ_PREFETCH_REPLICAS
  terminationGracePeriodSeconds: 60
  liveness: /health
  readiness: /health
  initialDelaySeconds: 10
extractWorker:
  component: extract-worker
  script: dist/src/services/extract-worker.js
  processGroup: extract-worker
  portEnv: EXTRACT_WORKER_PORT
  terminationGracePeriodSeconds: 60
  liveness: /liveness
  readiness: /health
  initialDelaySeconds: 10
{{- end }}

{{/* Environment computed from the enabled components; .Values.config overrides it. */}}
{{- define "firecrawl.defaultConfig" -}}
{{- $fullname := include "firecrawl.fullname" . -}}
HOST: "0.0.0.0"
PORT: {{ .Values.api.port | quote }}
IS_KUBERNETES: "true"
FIRECRAWL_APP_SCHEME: "http"
FIRECRAWL_APP_HOST: {{ printf "%s-api" $fullname | quote }}
FIRECRAWL_APP_PORT: {{ .Values.api.service.port | quote }}
{{- if .Values.redis.enabled }}
REDIS_URL: {{ printf "redis://%s-redis:%v" $fullname .Values.redis.port | quote }}
REDIS_RATE_LIMIT_URL: {{ printf "redis://%s-redis:%v" $fullname .Values.redis.port | quote }}
{{- end }}
{{- if .Values.rabbitmq.enabled }}
NUQ_RABBITMQ_URL: {{ printf "amqp://%s-rabbitmq:%v" $fullname .Values.rabbitmq.port | quote }}
{{- end }}
{{- if .Values.playwright.enabled }}
PLAYWRIGHT_MICROSERVICE_URL: {{ printf "http://%s-playwright:%v/scrape" $fullname .Values.playwright.port | quote }}
{{- end }}
{{- end }}

{{- define "firecrawl.nuqPostgresSecretName" -}}
{{- default (printf "%s-nuq-postgres" (include "firecrawl.fullname" .)) .Values.nuqPostgres.auth.existingSecret }}
{{- end }}

{{/*
NUQ_DATABASE_URL for the built-in Postgres, built with Kubernetes dependent
env expansion so the password can come from any Secret.
*/}}
{{- define "firecrawl.nuqPostgresEnv" -}}
{{- if .Values.nuqPostgres.enabled }}
{{- $a := .Values.nuqPostgres.auth }}
{{- $url := printf "postgresql://%s:$(NUQ_DB_PASSWORD)@%s-nuq-postgres:5432/%s" $a.username (include "firecrawl.fullname" .) $a.database }}
- name: NUQ_DB_PASSWORD
  valueFrom:
    secretKeyRef:
      name: {{ include "firecrawl.nuqPostgresSecretName" . }}
      key: {{ ternary $a.passwordKey "password" (ne $a.existingSecret "") }}
- name: NUQ_DATABASE_URL
  value: {{ $url | quote }}
- name: NUQ_DATABASE_URL_LISTEN
  value: {{ $url | quote }}
{{- end }}
{{- end }}

{{/* envFrom shared by every Firecrawl process. */}}
{{- define "firecrawl.envFrom" -}}
- configMapRef:
    name: {{ include "firecrawl.fullname" . }}-config
{{- if .Values.secret.values }}
- secretRef:
    name: {{ include "firecrawl.fullname" . }}-env
{{- end }}
{{- with .Values.secret.existingSecret }}
- secretRef:
    name: {{ . }}
{{- end }}
{{- end }}

{{/* Pod annotations that roll pods when the shared configuration changes. */}}
{{- define "firecrawl.configChecksums" -}}
checksum/config: {{ include (print $.Template.BasePath "/configmap.yaml") . | sha256sum }}
checksum/secret: {{ include (print $.Template.BasePath "/secret.yaml") . | sha256sum }}
{{- end }}

{{/* Scheduling block. Call with (dict "ctx" $ "c" .Values.<component>). */}}
{{- define "firecrawl.scheduling" -}}
{{- with (default .ctx.Values.nodeSelector .c.nodeSelector) }}
nodeSelector:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with (default .ctx.Values.tolerations .c.tolerations) }}
tolerations:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with (default .ctx.Values.affinity .c.affinity) }}
affinity:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- end }}

{{- define "firecrawl.podCommon" -}}
{{- with .Values.imagePullSecrets }}
imagePullSecrets:
  {{- toYaml . | nindent 2 }}
{{- end }}
serviceAccountName: {{ include "firecrawl.serviceAccountName" . }}
automountServiceAccountToken: {{ .Values.serviceAccount.automountServiceAccountToken }}
{{- with .Values.podSecurityContext }}
securityContext:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- end }}
