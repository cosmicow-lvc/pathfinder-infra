#!/usr/bin/env bash
set -euo pipefail
export MSYS_NO_PATHCONV=1

NAMESPACE="pathfinder"
K8S_NODE="desktop-control-plane"

echo "=== 1/5 Construyendo ms-auth ==="
docker build -t pathfinder/ms-auth:local ./ms-auth

echo "=== 2/5 Construyendo ms-buses ==="
docker build -t pathfinder/ms-buses:local ./ms-buses

echo "=== 3/5 Construyendo ms-rutas ==="
docker build -t pathfinder/ms-rutas:local ./ms-rutas/ms_rutas

echo "=== 4/5 Construyendo mcp-optimizer ==="
docker build -t pathfinder/mcp-optimizer:local ./mcp-server/mcp-optimizer

echo "=== 5/5 Construyendo bbf-gateway ==="
docker build -t pathfinder/bbf-gateway:local ./gateway/bbf-gateway

echo "=== Cargando imágenes en el nodo de Kubernetes ($K8S_NODE) ==="
for img in \
  pathfinder/ms-auth:local \
  pathfinder/ms-buses:local \
  pathfinder/ms-rutas:local \
  pathfinder/mcp-optimizer:local \
  pathfinder/bbf-gateway:local; do
  echo " -> Importando $img"
  docker save "$img" | docker exec -i "$K8S_NODE" ctr -n k8s.io images import -
done

echo "=== Aplicando manifiestos de Kubernetes en orden (00 -> 06) ==="
if [ ! -f "k8s/02-secrets.yaml" ]; then
  echo "ERROR: Falta k8s/02-secrets.yaml (créalo desde k8s/02-secrets.example.yaml)."
  exit 1
fi

for file in $(ls k8s/[0-9][0-9]-*.yaml | sort); do
  if [[ "$file" == *".example.yaml" ]]; then
    continue
  fi
  echo " -> Aplicando $file"
  kubectl apply -f "$file"
done

echo "=== Sincronizando contratos en ConfigMap (auth.proto + schema.graphql) ==="
kubectl create configmap auth-proto-contract \
  --from-file=auth.proto=contracts/auth.proto \
  --from-file=schema.graphql=contracts/schema.graphql \
  -n "$NAMESPACE" \
  --dry-run=client -o yaml | kubectl apply -f -

echo "=== Esperando infraestructura base (StatefulSets) ==="
kubectl rollout status statefulset -n "$NAMESPACE" --timeout=180s || true

echo "=== Reiniciando y verificando microservicios ==="
kubectl rollout restart deployment/ms-auth deployment/ms-buses deployment/ms-rutas deployment/mcp-optimizer deployment/bbf-gateway -n "$NAMESPACE"
kubectl rollout status deployment/ms-auth deployment/ms-buses deployment/ms-rutas deployment/mcp-optimizer deployment/bbf-gateway -n "$NAMESPACE" --timeout=180s

echo "=== Estado final de los pods ==="
kubectl get pods -n "$NAMESPACE"