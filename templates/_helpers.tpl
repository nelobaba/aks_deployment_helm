{{/*
Expand the chart name.
*/}}
{{- define "aks-deployment.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create chart label.
*/}}
{{- define "aks-deployment.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Common labels.
*/}}
{{- define "aks-deployment.labels" -}}
helm.sh/chart: {{ include "aks-deployment.chart" . }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/*
Full image reference for demo-web.
*/}}
{{- define "aks-deployment.demoWebImage" -}}
{{- printf "%s/%s:%s" .Values.global.acrRegistry .Values.demoWeb.image.repository .Values.global.imageTag }}
{{- end }}

{{/*
Full image reference for demo-api.
*/}}
{{- define "aks-deployment.demoApiImage" -}}
{{- printf "%s/%s:%s" .Values.global.acrRegistry .Values.demoApi.image.repository .Values.global.imageTag }}
{{- end }}

{{/*
Full image reference for grpc service.
*/}}
{{- define "aks-deployment.grpcImage" -}}
{{- printf "%s/%s:%s" .Values.global.acrRegistry .Values.grpcService.image.repository .Values.global.imageTag }}
{{- end }}
