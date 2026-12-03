{{/*
Generate postgres connection URL
*/}}
{{- define "qualytics.postgres.connection_url" -}}
{{- $host := "" -}}
{{- $port := "" -}}
{{- $sslMode := "prefer" -}}
{{- if .Values.postgres.enabled -}}
{{- $host = printf "%s-postgres.%s.svc.cluster.local" .Release.Name .Release.Namespace -}}
{{- $port = toString 5432 -}}
{{- else -}}
{{- $host = .Values.secrets.postgres.host -}}
{{- $port = toString .Values.secrets.postgres.port -}}
{{- end -}}
{{- if .Values.postgres.tls.enabled -}}
{{- $sslMode = "require" -}}
{{- end -}}
{{- printf "%s:%s@%s:%s/%s?sslmode=%s" .Values.secrets.postgres.username .Values.secrets.postgres.password $host $port .Values.secrets.postgres.database $sslMode -}}
{{- end -}}

{{/* Return a PostgreSQL schema name that is safe to quote in application SQL. */}}
{{- define "qualytics.postgres.schema" -}}
{{- $schema := "public" -}}
{{- if hasKey .Values.postgres "schema" -}}
{{- $schema = get .Values.postgres "schema" -}}
{{- end -}}
{{- if not (kindIs "string" $schema) -}}
{{- fail "postgres.schema must be a string" -}}
{{- end -}}
{{- if not (regexMatch "^[A-Za-z_][A-Za-z0-9_]{0,62}$" $schema) -}}
{{- fail "postgres.schema must be a PostgreSQL identifier of 1-63 letters, numbers, or underscores" -}}
{{- end -}}
{{- $schema -}}
{{- end -}}

{{/*
Reject leftover Auth0 or OIDC configuration. Renders nothing. Database-backed authentication is
the only mode, so the chart no longer reads global.authType; "DB" is still accepted so existing
values files render unchanged, and any other value that is present, including an empty string,
fails. Without the key, a secrets.auth0 block also fails: the previous chart defaulted to Auth0,
so a deployment that relied on that default carries its Auth0 values but no global.authType, and
rendering it would silently change how users sign in.
*/}}
{{- define "qualytics.validate.authType" -}}
{{- $authType := .Values.global.authType -}}
{{- if not (kindIs "invalid" $authType) -}}
{{- if ne (toString $authType) "DB" -}}
{{- fail (printf "global.authType %q is no longer supported: database-backed authentication is the only mode. Cut over to database-backed providers on your current chart version before upgrading, then remove global.authType from your values (see docs/authentication.md)" (toString $authType)) -}}
{{- end -}}
{{- else if .Values.secrets.auth0 -}}
{{- fail "secrets.auth0 is set without global.authType \"DB\": the previous chart defaulted to Auth0, so these values look like a deployment that still signs users in with Auth0, which is no longer supported. If this deployment already uses database-backed providers, remove secrets.auth0 from your values; otherwise cut over on your current chart version before upgrading (see docs/authentication.md)" -}}
{{- end -}}
{{- end -}}

{{/*
Validate the secrets-passphrase rotation pair. Renders nothing; fails the render when a new
passphrase is staged without advancing the migration id.

The database counter starts at 1 and the chart default is 1, so a first rotation can never
legitimately target id 1. Staging secrets.postgres.new_secrets_passphrase while leaving
secrets_migration_id at 1 makes the controlplane report that the migration "has already
completed" — indistinguishable from success. Promoting the new passphrase after that
message re-encrypts nothing and leaves every encrypted column undecryptable.
*/}}
{{- define "qualytics.validate.secretsRotation" -}}
{{- if .Values.secrets.postgres.new_secrets_passphrase -}}
{{- $migrationId := .Values.secrets.postgres.secrets_migration_id | int -}}
{{- if lt $migrationId 2 -}}
{{- fail (printf "secrets.postgres.secrets_migration_id must be incremented to one more than the last completed migration (>= 2) whenever secrets.postgres.new_secrets_passphrase is set; got %d. The database counter starts at 1, so a rotation left at 1 targets an already-completed migration: the controlplane logs \"has already completed\" instead of re-encrypting, and promoting the new passphrase afterwards makes every encrypted column undecryptable." $migrationId) -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
Preserve the singleton default for values saved before CMD replicas were configurable.
*/}}
{{- define "qualytics.controlplaneCmd.replicas" -}}
{{- $replicas := .Values.controlplaneCmd.replicas -}}
{{- if kindIs "invalid" $replicas -}}
1
{{- else if not (regexMatch "^[1-9][0-9]*$" (toString $replicas)) -}}
{{- fail (printf "controlplaneCmd.replicas must be a positive integer; got %v" $replicas) -}}
{{- else -}}
{{- $replicas -}}
{{- end -}}
{{- end -}}

{{/*
Use local CMD readiness when available; older images retain their RabbitMQ probe.
*/}}
{{- define "qualytics.controlplaneCmd.readinessCheck" -}}
import os, sys
checker = "/app/hub_cmd_health.py"
if os.path.isfile(checker):
    os.execv(sys.executable, [sys.executable, checker, "ready"])
import socket
with socket.create_connection((os.environ["RABBIT_MQ_HOST"], int(os.environ.get("RABBIT_MQ_PORT", "5671"))), timeout=5):
    pass
{{- end -}}

{{/*
Effective synchronous dataplane bound and ingress proxy timeout, in seconds. Each coalesces an
ABSENT value to the chart default (600 / 660) so `helm upgrade --reuse-values` from a release
created before these keys existed renders instead of failing: --reuse-values replaces the new
chart's values.yaml with the old release's coalesced values, leaving both keys nil, and `int nil`
is 0. Only nil is coalesced; an explicitly set value — including 0 — is returned verbatim so
qualytics.validate.synchronousRequestTimeout can reject it. Every template that reads either
timeout must use these helpers, not .Values directly, or a nil value would render as an empty
annotation or env var.
*/}}
{{- define "qualytics.synchronousRequestTimeoutSeconds" -}}
{{- if kindIs "invalid" .Values.controlplane.synchronousRequestTimeoutSeconds -}}
600
{{- else -}}
{{- .Values.controlplane.synchronousRequestTimeoutSeconds | int -}}
{{- end -}}
{{- end -}}

{{- define "qualytics.ingress.proxyTimeoutSeconds" -}}
{{- if kindIs "invalid" .Values.ingress.proxyTimeoutSeconds -}}
660
{{- else -}}
{{- .Values.ingress.proxyTimeoutSeconds | int -}}
{{- end -}}
{{- end -}}

{{/*
Validate the synchronous dataplane bound. Renders nothing; fails the render when the value is not
a positive number of seconds — a duration neither the API nor CMD could enforce, so it would
otherwise surface as application behaviour instead of a configuration error. Included by every
template that passes the bound on.
*/}}
{{- define "qualytics.validate.synchronousRequestTimeout" -}}
{{- if le (include "qualytics.synchronousRequestTimeoutSeconds" . | int) 0 -}}
{{- fail (printf "controlplane.synchronousRequestTimeoutSeconds must be a positive number of seconds; got %v" .Values.controlplane.synchronousRequestTimeoutSeconds) -}}
{{- end -}}
{{- end -}}

{{/*
Deployment size label, from the driver's cores.
*/}}
{{- define "qualytics.global.size" -}}
  {{- $cores := (include "qualytics.spark.sizing" (dict "root" . "role" "driver") | fromJson).cores | int -}}
  {{- if and (ge $cores 1) (le $cores 4) -}}
    small
  {{- else if and (gt $cores 4) (le $cores 8) -}}
    medium
  {{- else if and (gt $cores 8) (le $cores 16) -}}
    large
  {{- else if and (gt $cores 16) (le $cores 32) -}}
    xlarge
  {{- else -}}
    unspecified
  {{- end -}}
{{- end }}

{{/*
Spark sizing for one role ("driver" or "executor") as JSON: cores, heapMb, overheadMb, offHeapMb, podMb.

dataplane.<role>.resources is the pod itself in Kubernetes units: whole cpu cores and
memory in Mi or Gi. Heap is pod / (1 + memoryOverheadFactor); the rest is Spark overhead,
never below Spark's 384 MiB floor. memoryOverheadFactor defaults to 0.25.

Without resources the legacy cores and Spark-unit memory ("55000m" = 55000 MiB) apply:
- With memoryOverheadFactor set, memory is the heap and the pod is
  heap + max(memoryOverheadFactor * heap, 384), as Spark computes it.
- With it unset, the pod keeps the size it had under the old 0.1 default,
  memory + max(0.1 * memory, 384), and the heap is that pod / 1.25. An upgrade
  therefore never changes a pod's size; it only moves memory from the heap to overhead.
- An executor overhead set through extraSparkConf keeps memory as the executor heap.

An optional executor off-heap pool comes out of the heap after sizing. The pod and overhead stay fixed.

Usage: include "qualytics.spark.sizing" (dict "root" . "role" "executor") | fromJson
*/}}
{{- define "qualytics.spark.sizing" -}}
{{- $cfg := index .root.Values.dataplane .role -}}
{{- $factorSet := not (kindIs "invalid" .root.Values.dataplane.memoryOverheadFactor) -}}
{{- /* Integer parts per million keep factors such as 0.125 exact; float division drifts by 1 MiB. */ -}}
{{- $factorPpm := 250000 -}}
{{- if $factorSet -}}
  {{- $factorPpm = round (mulf .root.Values.dataplane.memoryOverheadFactor 1000000) 0 | int -}}
{{- end -}}
{{- $extraConf := .root.Values.dataplane.extraSparkConf | default dict -}}
{{- $overheadFromExtraConf := and (eq .role "executor") (or (hasKey $extraConf "spark.executor.memoryOverhead") (hasKey $extraConf "spark.executor.memoryOverheadFactor")) -}}
{{- $cores := 0 -}}
{{- $heapMb := 0 -}}
{{- $overheadMb := 0 -}}
{{- with $cfg.resources -}}
  {{- $cpu := toString (.cpu | default "") -}}
  {{- if not (regexMatch "^[1-9][0-9]*$" $cpu) -}}
    {{- fail (printf "dataplane.%s.resources.cpu must be a whole number of cores, got %q" $.role $cpu) -}}
  {{- end -}}
  {{- $memory := toString (.memory | default "") -}}
  {{- if not (regexMatch "^[1-9][0-9]*(Mi|Gi)$" $memory) -}}
    {{- fail (printf "dataplane.%s.resources.memory must be a Kubernetes quantity in Mi or Gi, got %q" $.role $memory) -}}
  {{- end -}}
  {{- $podMb := trimSuffix "Mi" $memory | int -}}
  {{- if hasSuffix "Gi" $memory -}}
    {{- $podMb = mul (trimSuffix "Gi" $memory | int) 1024 -}}
  {{- end -}}
  {{- $cores = int $cpu -}}
  {{- $heapMb = div (mul $podMb 1000000) (add 1000000 $factorPpm) -}}
  {{- $overheadMb = max (sub $podMb $heapMb) 384 -}}
  {{- $heapMb = sub $podMb $overheadMb -}}
  {{- if lt $heapMb 1 -}}
    {{- fail (printf "dataplane.%s.resources.memory %q leaves no heap after the 384Mi Spark overhead" $.role $memory) -}}
  {{- end -}}
{{- else -}}
  {{- $memory := toString $cfg.memory -}}
  {{- if not (regexMatch "^[1-9][0-9]*m$" $memory) -}}
    {{- fail (printf "dataplane.%s.memory must be Spark mebibytes such as 55000m, got %q; use dataplane.%s.resources.memory for Mi or Gi" .role $memory .role) -}}
  {{- end -}}
  {{- $cores = int $cfg.cores -}}
  {{- $heapMb = trimSuffix "m" $memory | int -}}
  {{- if or $factorSet $overheadFromExtraConf -}}
    {{- $overheadMb = max (div (mul $heapMb $factorPpm) 1000000) 384 -}}
  {{- else -}}
    {{- /* The pod as the chart built it under the old 0.1 default, split again at the current default. */ -}}
    {{- $podMb := add $heapMb (max (div $heapMb 10) 384) -}}
    {{- $heapMb = div (mul $podMb 1000000) (add 1000000 $factorPpm) -}}
    {{- $overheadMb = max (sub $podMb $heapMb) 384 -}}
    {{- $heapMb = sub $podMb $overheadMb -}}
  {{- end -}}
{{- end -}}
{{- $podMb := add $heapMb $overheadMb -}}
{{- $offHeapMb := 0 -}}
{{- if eq .role "executor" -}}
  {{- $reserve := $cfg.offHeapMemoryMiB | default 0 -}}
  {{- if gt (float64 $reserve) 0.0 -}}
    {{- /* Spark requires a JVM heap of at least 1.5 times its default 300 MiB reserved memory. */ -}}
    {{- if gt (float64 $reserve) (float64 (sub $heapMb 450)) -}}
      {{- fail (printf "dataplane.executor.offHeapMemoryMiB %v must leave at least 450 MiB of the %d MiB executor heap" $reserve $heapMb) -}}
    {{- end -}}
    {{- if and (not $cfg.resources) (hasKey $extraConf "spark.executor.memoryOverheadFactor") (not (hasKey $extraConf "spark.executor.memoryOverhead")) -}}
      {{- fail "dataplane.executor.offHeapMemoryMiB with legacy sizing and extraSparkConf.spark.executor.memoryOverheadFactor requires an absolute spark.executor.memoryOverhead to preserve the executor pod size" -}}
    {{- end -}}
    {{- $offHeapMb = int64 $reserve -}}
    {{- $heapMb = sub $heapMb $offHeapMb -}}
  {{- end -}}
{{- end -}}
{{- dict "cores" $cores "heapMb" $heapMb "overheadMb" $overheadMb "offHeapMb" $offHeapMb "podMb" $podMb | toJson -}}
{{- end -}}

{{/*
dataplane.extraSparkConf as a Spark properties file (spark-submit --properties-file):
one `key=value` line per entry, sorted by key. Rendered into the
<release>-spark-extra-conf Secret so values stay out of the Deployment spec.
spark-submit lets the file fill only keys no --conf flag sets, so the chart's and
the entrypoint's own settings always win. Backslashes, newlines and carriage
returns are escaped the way java.util.Properties reads them back. spark-submit
drops keys outside spark.*, so those fail the render, as do keys a properties
file cannot hold unescaped and values with leading or trailing whitespace, which
spark-submit trims from the file (Utils.trimExceptCRLF) however it is escaped.
*/}}
{{- define "qualytics.spark.extraConfProperties" -}}
{{- $lines := list -}}
{{- range $key, $value := .Values.dataplane.extraSparkConf -}}
{{- if not (hasPrefix "spark." $key) -}}
{{- fail (printf "dataplane.extraSparkConf key %q must start with \"spark.\": spark-submit ignores any other key (use spark.hadoop.<key> for Hadoop settings)" $key) -}}
{{- end -}}
{{- if not (regexMatch "^spark\\.[^\\s=:\\\\]+$" $key) -}}
{{- fail (printf "dataplane.extraSparkConf key %q must not contain whitespace, '=', ':' or '\\'" $key) -}}
{{- end -}}
{{- $str := toString $value -}}
{{- if regexMatch "^[\\x00-\\x09\\x0B\\x0C\\x0E-\\x20]|[\\x00-\\x09\\x0B\\x0C\\x0E-\\x20]$" $str -}}
{{- fail (printf "dataplane.extraSparkConf value for %q starts or ends with whitespace, which spark-submit trims from its properties file; remove it" $key) -}}
{{- end -}}
{{- $lines = append $lines (printf "%s=%s" $key ($str | replace "\\" "\\\\" | replace "\n" "\\n" | replace "\r" "\\r")) -}}
{{- end -}}
{{- join "\n" $lines -}}
{{- end -}}

{{/*
Escape a string for use inside a double-quoted XML attribute value
(ivysettings.xml). Ampersand must be replaced first or it would re-escape
the other entities.
*/}}
{{- define "qualytics.xmlEscape" -}}
{{- . | toString | replace "&" "&amp;" | replace "<" "&lt;" | replace ">" "&gt;" | replace "\"" "&quot;" | replace "'" "&apos;" -}}
{{- end -}}

{{/*
ivysettings.xml for dataplane.ivy — redirects `spark-submit --packages` (Ivy)
resolution of dataplane.extraPackages to an internal Maven repository.
Loading a settings file replaces Spark's built-in resolver chain entirely,
so Maven Central is never contacted. The <credentials> element is emitted
only for authenticated repositories; its `host` must be the bare hostname
(no scheme, port, or path) because Ivy matches it against the JVM
Authenticator's requesting host. Rendered into the release-managed
<release>-spark-ivy-settings Secret (dataplane.yaml) and consumed by the driver
only — executors receive the resolved jars from the driver.
*/}}
{{- define "qualytics.ivy.settingsXml" -}}
{{- $ivy := .Values.dataplane.ivy -}}
{{- $url := required "dataplane.ivy.repositoryUrl is required when dataplane.ivy.enabled=true" $ivy.repositoryUrl -}}
<ivysettings>
  <settings defaultResolver="internal"/>
{{- if or $ivy.username $ivy.password }}
{{- $username := required "dataplane.ivy.username and dataplane.ivy.password must both be set (or both empty for anonymous access)" $ivy.username }}
{{- $password := required "dataplane.ivy.username and dataplane.ivy.password must both be set (or both empty for anonymous access)" $ivy.password }}
{{- $hostname := required "dataplane.ivy.repositoryUrl must be an absolute URL (https://host/...)" (first (splitList ":" (urlParse $url).host)) }}
  <credentials host="{{ include "qualytics.xmlEscape" $hostname }}" realm="{{ include "qualytics.xmlEscape" $ivy.realm }}" username="{{ include "qualytics.xmlEscape" $username }}" passwd="{{ include "qualytics.xmlEscape" $password }}"/>
{{- end }}
  <resolvers>
    <ibiblio name="internal" m2compatible="true" root="{{ include "qualytics.xmlEscape" $url }}"/>
  </resolvers>
</ivysettings>
{{- end -}}

{{/*
ServiceAccount for the hub api and cmd pods. Empty keeps the namespace default.
The derived name must match any cloud-side workload-identity binding.
*/}}
{{- define "qualytics.controlplane.serviceAccountName" -}}
{{- $sa := .Values.controlplane.serviceAccount | default dict -}}
{{- if $sa.name -}}
{{- $sa.name -}}
{{- else if $sa.create -}}
{{- printf "%s-controlplane" .Release.Name -}}
{{- end -}}
{{- end -}}

{{/*
AIDEV-NOTE: Only API/CMD call the reference gateway. Reuse their existing signed deployment
identifier Secret; DP receives operation-scoped download grants; normal reads use customer storage.
Absent referenceData values (older --reuse-values releases) remain disabled. Do not use
`default` on enabled/timeout/gatewayUrl: it would swallow explicit false/zero/empty URLs instead of validating it.
*/}}
{{- define "qualytics.controlplane.referenceDataEnv" -}}
{{- $config := .Values.controlplane.referenceData | default dict -}}
{{- $enabled := false -}}
{{- if hasKey $config "enabled" -}}
{{- if not (kindIs "bool" $config.enabled) -}}
{{- fail "controlplane.referenceData.enabled must be a boolean" -}}
{{- end -}}
{{- $enabled = $config.enabled -}}
{{- end -}}
{{- $timeout := 30 -}}
{{- if hasKey $config "timeoutSeconds" -}}
{{- if not (regexMatch "^[1-9][0-9]*$" (toString $config.timeoutSeconds)) -}}
{{- fail "controlplane.referenceData.timeoutSeconds must be a positive integer" -}}
{{- end -}}
{{- $timeout = $config.timeoutSeconds -}}
{{- end }}
- name: REFERENCE_DATA_ENABLED
  value: {{ $enabled | quote }}
{{- if $enabled -}}
{{- $url := "https://reference-data.qualytics.io" -}}
{{- if hasKey $config "gatewayUrl" -}}
{{- $url = $config.gatewayUrl -}}
{{- end -}}
{{- if not (regexMatch `^https://[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?(:0*([1-9][0-9]{0,3}|[1-5][0-9]{4}|6[0-4][0-9]{3}|65[0-4][0-9]{2}|655[0-2][0-9]|6553[0-5]))?(/[^?#[:space:]]*)?$` $url) -}}
{{- fail "controlplane.referenceData.gatewayUrl must be an HTTPS base URL without credentials, query or fragment when enabled" -}}
{{- end }}
- name: REFERENCE_DATA_GATEWAY_URL
  value: {{ $url | quote }}
- name: REFERENCE_DATA_TIMEOUT_SECONDS
  value: {{ $timeout | quote }}
{{- end -}}
{{- end -}}
