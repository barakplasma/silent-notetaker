{{/*
_helpers.tpl — Helm template helpers for the silent-notetaker chart.
*/}}

{{/* Expand the name of the chart. */}}
{{- define "silent-notetaker.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/* Create a default fully qualified app name. */}}
{{- define "silent-notetaker.fullname" -}}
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

{{/* Create chart label. */}}
{{- define "silent-notetaker.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/* Common labels. */}}
{{- define "silent-notetaker.labels" -}}
helm.sh/chart: {{ include "silent-notetaker.chart" . }}
{{ include "silent-notetaker.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{/* Selector labels. */}}
{{- define "silent-notetaker.selectorLabels" -}}
app.kubernetes.io/name: {{ include "silent-notetaker.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}
