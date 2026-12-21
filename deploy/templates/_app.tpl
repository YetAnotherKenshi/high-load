{{- define "taxi.app" -}}
{{- $name := .Chart.Name }}
{{- $g := .Values.global }}
{{- $prod := eq $g.env "prod" }}
apiVersion: v1
kind: ServiceAccount
metadata:
  name: {{ $name }}
---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: {{ $name }}
spec:
  {{- if not .Values.hpa }}
  replicas: {{ .Values.replicas }}
  {{- end }}
  strategy:
    rollingUpdate: {maxUnavailable: 0, maxSurge: 1}
  selector:
    matchLabels: {app: {{ $name }}}
  template:
    metadata:
      labels:
        app: {{ $name }}
        version: {{ $g.tag | quote }}
        taxi-metrics: enabled
        sidecar.istio.io/inject: "true"
      annotations:
        prometheus.istio.io/merge-metrics: "false"
        sidecar.istio.io/nativeSidecar: "true"
        proxy.istio.io/config: '{"holdApplicationUntilProxyStarts":true,"terminationDrainDuration":"10s"}'
        sidecar.istio.io/proxyCPU: {{ $g.proxyCPU | quote }}
        sidecar.istio.io/proxyMemory: {{ $g.proxyMemory | quote }}
    spec:
      serviceAccountName: {{ $name }}
      terminationGracePeriodSeconds: 60
      {{- if $prod }}
      topologySpreadConstraints:
        - maxSkew: 1
          topologyKey: topology.kubernetes.io/zone
          whenUnsatisfiable: DoNotSchedule
          nodeTaintsPolicy: Honor
          labelSelector:
            matchLabels: {app: {{ $name }}}
      {{- end }}
      containers:
        - name: {{ $name }}
          image: registry.example.com/taxi/{{ $name }}:{{ $g.tag }}
          ports:
            - {name: http, containerPort: 8080}
            - {name: metrics, containerPort: 9090}
          env:
            - {name: ENVIRONMENT, value: {{ $g.env }}}
          envFrom:
            - secretRef: {name: {{ $name }}-config}
          readinessProbe:
            httpGet: {path: /ready, port: http}
            periodSeconds: 2
            failureThreshold: 1
          lifecycle:
            preStop:
              httpGet: {path: /drain, port: http}
          resources:
            requests: {{ default $g.requests .Values.requests | toJson }}
            limits: {{ default $g.limits .Values.limits | toJson }}
{{- if ne $name "worker" }}
---
apiVersion: v1
kind: Service
metadata:
  name: {{ $name }}
spec:
  selector: {app: {{ $name }}}
  ports:
    - {name: http, port: 80, targetPort: http}
{{- end }}
{{- if $prod }}
---
apiVersion: policy/v1
kind: PodDisruptionBudget
metadata:
  name: {{ $name }}
spec:
  maxUnavailable: 1
  selector:
    matchLabels: {app: {{ $name }}}
{{- end }}
{{- with .Values.hpa }}
---
apiVersion: autoscaling/v2
kind: HorizontalPodAutoscaler
metadata:
  name: {{ $name }}
spec:
  scaleTargetRef: {apiVersion: apps/v1, kind: Deployment, name: {{ $name }}}
  minReplicas: {{ $.Values.replicas }}
  maxReplicas: {{ .max }}
  metrics:
    - type: ContainerResource
      containerResource:
        container: {{ $name }}
        name: cpu
        target:
          type: Utilization
          averageUtilization: {{ .target }}
{{- end }}
{{- end }}
