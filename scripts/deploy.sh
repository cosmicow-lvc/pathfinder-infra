#!/usr/bin/env bash
set -Eeuo pipefail
export MSYS_NO_PATHCONV=1

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

ENV_FILE="${ENV_FILE:-$ROOT_DIR/.env}"
if [[ -f "$ENV_FILE" ]]; then
  set -a
  # shellcheck disable=SC1090
  source "$ENV_FILE"
  set +a
fi

NAMESPACE="${NAMESPACE:-pathfinder}"
K8S_NODE="${K8S_NODE:-desktop-control-plane}"
ROLLOUT_TIMEOUT="${ROLLOUT_TIMEOUT:-240s}"

log() { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
die() { echo "ERROR: $*" >&2; exit 1; }

command -v kubectl >/dev/null || die "kubectl no está instalado"
command -v docker >/dev/null || die "docker no está instalado"
kubectl cluster-info >/dev/null 2>&1 || die "No hay conexión con el clúster Kubernetes actual"
[[ -f k8s/02-secrets.yaml ]] || die "Falta k8s/02-secrets.yaml. Créalo desde k8s/02-secrets.example.yaml y configura sus valores."
[[ -f contracts/auth.proto && -f contracts/schema.graphql ]] || die "Faltan contratos en contracts/"

log "Construyendo imágenes locales"
images=(
  pathfinder/ms-auth:local
  pathfinder/ms-buses:local
  pathfinder/ms-rutas:local
  pathfinder/mcp-optimizer:local
  pathfinder/bbf-gateway:local
)
docker build -t "${images[0]}" ./ms-auth
docker build -t "${images[1]}" ./ms-buses
docker build -t "${images[2]}" ./ms-rutas/ms_rutas
docker build -t "${images[3]}" ./mcp-server/mcp-optimizer
docker build -t "${images[4]}" ../pathfinder-bff-gateway/bbf-gateway

log "Importando imágenes al nodo Kind, si corresponde"
if docker inspect "$K8S_NODE" >/dev/null 2>&1; then
  for img in "${images[@]}"; do
    echo " -> $img"
    docker save "$img" | docker exec -i "$K8S_NODE" ctr -n k8s.io images import -
  done
else
  echo "No existe el contenedor '$K8S_NODE'; se asume Docker Desktop u otro runtime con imágenes compartidas."
fi

log "Aplicando namespace, configuración y secretos"
kubectl apply -f k8s/00-namespace.yaml
kubectl apply -f k8s/01-configmap.yaml
kubectl apply -f k8s/02-secrets.yaml
kubectl create configmap auth-proto-contract \
  --from-file=auth.proto=contracts/auth.proto \
  --from-file=schema.graphql=contracts/schema.graphql \
  -n "$NAMESPACE" --dry-run=client -o yaml | kubectl apply -f -

log "Desplegando Kafka y PostgreSQL"
kubectl apply -f k8s/03-kafka.yaml
kubectl apply -f k8s/05-postgres.yaml
kubectl rollout status deployment/kafka -n "$NAMESPACE" --timeout="$ROLLOUT_TIMEOUT"
kubectl rollout status statefulset/postgres-auth -n "$NAMESPACE" --timeout="$ROLLOUT_TIMEOUT"
kubectl rollout status statefulset/postgres-buses -n "$NAMESPACE" --timeout="$ROLLOUT_TIMEOUT"
kubectl rollout status statefulset/postgres-rutas -n "$NAMESPACE" --timeout="$ROLLOUT_TIMEOUT"

log "Creando topics Kafka requeridos por los contratos"
kubectl delete job kafka-init-topics -n "$NAMESPACE" --ignore-not-found=true
kubectl apply -f k8s/04-kafka-topics.yaml
kubectl wait --for=condition=complete job/kafka-init-topics -n "$NAMESPACE" --timeout=180s

log "Ejecutando migraciones de ms-buses"
kubectl create configmap ms-buses-migrations \
  --from-file=./ms-buses/migrations \
  -n "$NAMESPACE" --dry-run=client -o yaml | kubectl apply -f -
kubectl delete job migrate-ms-buses -n "$NAMESPACE" --ignore-not-found=true
kubectl apply -f k8s/07-ms-buses-migrations.yaml
kubectl wait --for=condition=complete job/migrate-ms-buses -n "$NAMESPACE" --timeout=180s || {
  kubectl logs job/migrate-ms-buses -n "$NAMESPACE" --all-containers=true || true
  die "Fallaron las migraciones de ms-buses"
}

log "Desplegando microservicios"
kubectl apply -f k8s/06-microservices.yaml
for deployment in ms-auth ms-buses ms-rutas mcp-optimizer bbf-gateway; do
  echo "Esperando deployment/$deployment..."
  kubectl rollout status "deployment/$deployment" -n "$NAMESPACE" --timeout="$ROLLOUT_TIMEOUT"
done

log "Estado final"
kubectl delete job seed-databases -n "$NAMESPACE" --ignore-not-found=true
kubectl apply -f k8s/08-seed-databases.yaml
kubectl wait --for=condition=complete job/seed-databases -n "$NAMESPACE" --timeout=180s || {
  kubectl logs job/seed-databases -n "$NAMESPACE" --all-containers=true || true
  die "Fallaron los seeds de las bases de datos"
}

kubectl get pods,svc,pvc,jobs -n "$NAMESPACE" -o wide
