# Proyecto MS Pathfinder - Arquitectura de Sistemas 2026-2

Inicializar y actualizar sub-módulos, ocupar cuando se clone el repo por primera vez
```
git submodule update --init --recursive
```
Para actualizar las referencias de los sub-módulos
```
git submodule update --remote
```


## Importante
Si se trabaja en el repositorio que tiene los sub-módulos, **primero actualizar y hacer push** en el sub-módulo y **después** en el repositorio principal. 

Si se hace al revés, se perderán las referencias de los sub-módulos en el repositorio principal y tendremos que resolver conflictos.

## Infraestructura local

Desde la raíz del repositorio, levanta Kafka en modo KRaft, las tres bases de
datos PostgreSQL independientes y Kafka UI:

```powershell
docker compose up -d
docker compose ps
```

Kafka UI está disponible en <http://localhost:8088>. Kafka acepta conexiones
desde el host en `localhost:9092` y desde otros contenedores Compose en
`kafka:29092`.

| Servicio | Base de datos | Puerto local |
|---|---|---:|
| `postgres-auth` | `pathfinder_auth` | 55432 |
| `postgres-buses` | `pathfinder_buses` | 55433 |
| `postgres-rutas` | `pathfinder_rutas` | 55434 |

Las tres bases usan el usuario y contraseña `postgres` (solo para desarrollo
local). Los datos persisten en volúmenes Docker. Para detener los servicios sin
borrar los datos:

```powershell
docker compose down
```

Para borrar también los datos persistidos y empezar de cero:

```powershell
docker compose down -v
```
# Despliegue en Kubernetes Local

Para levantar el entorno de Pathfinder en Kubernetes utilizamos un clúster local (mediante Docker Desktop o `kind`) dentro de un namespace dedicado llamado `pathfinder`.

## 1. Requisitos previos y arranque del clúster

Elige una de las dos alternativas para inicializar el clúster local.

### Opción Docker Desktop

1. Abre **Docker Desktop > Settings > Kubernetes**.
2. Marca **Enable Kubernetes** y haz clic en **Apply & restart**.
3. Espera hasta que el indicador inferior de Kubernetes esté en verde.

## 2. Creación del namespace y configuración del contexto

Una vez activo el clúster, verifica el nodo, crea el namespace `pathfinder` y configúralo como espacio de trabajo por defecto en tu terminal:

```bash
kubectl get nodes
kubectl apply -f k8s/00-namespace.yaml
kubectl config set-context --current --namespace=pathfinder
```

Para confirmar que quedaste trabajando en el namespace correcto, ejecuta:

```bash
kubectl get ns pathfinder && kubectl config view --minify | grep namespace:
```

## 3. Variables de entorno y credenciales (`ConfigMap` y `Secret`)

Antes de desplegar las bases de datos y los microservicios, crea tu archivo local de credenciales a partir de la plantilla:

```bash
cp k8s/02-secrets.example.yaml k8s/02-secrets.yaml
```

Edita `k8s/02-secrets.yaml` y reemplaza `ANTHROPIC_API_KEY` con tu clave válida. Luego carga ambas configuraciones en el clúster:

```bash
kubectl apply -f k8s/01-configmap.yaml
kubectl apply -f k8s/02-secrets.yaml
```

Para verificar que ambos recursos quedaron registrados en el namespace:

```bash
kubectl get configmap pathfinder-config && kubectl get secret pathfinder-secrets
```

> **Nota de seguridad:** el archivo `k8s/02-secrets.yaml` está ignorado en `.gitignore` para evitar subir claves reales al repositorio.

## 4. Despliegue de Kafka, Kafka UI y creación de topics

Despliega el broker de Kafka en modo KRaft (`apache/kafka:3.9.0`, puerto interno `29092`) junto con su almacenamiento persistente y la interfaz web `kafka-ui`:

```bash
kubectl apply -f k8s/03-kafka.yaml
kubectl rollout status deployment/kafka --timeout=120s
```

Una vez que el pod de Kafka esté en estado `Running`, ejecuta el `Job` que inicializa los 5 topics del sistema:

- `auth.user.created`
- `buses.driver.created`
- `buses.driver.list`
- `buses.vehicle.list`
- `rutas.route.optimized`

```bash
kubectl apply -f k8s/04-kafka-topics.yaml
kubectl wait --for=condition=complete job/kafka-init-topics --timeout=90s
kubectl logs job/kafka-init-topics
```

Para verificar los recursos de mensajería o abrir `kafka-ui` en el navegador (<http://localhost:8088>):

```bash
kubectl get pods,svc,pvc -n pathfinder
kubectl port-forward svc/kafka-ui 8088:8080 -n pathfinder
```

## 5. Despliegue de bases de datos PostgreSQL (`StatefulSet`)

Levanta las tres instancias aisladas de PostgreSQL 16 (`pathfinder_auth`, `pathfinder_buses` y `pathfinder_rutas`), cada una gestionada mediante su propio `StatefulSet`, volumen persistente (`PVC`) y `Service` interno en el puerto `5432`:

```bash
kubectl apply -f k8s/05-postgres.yaml
kubectl rollout status statefulset/postgres-auth --timeout=120s
kubectl rollout status statefulset/postgres-buses --timeout=120s
kubectl rollout status statefulset/postgres-rutas --timeout=120s
```

Para verificar que los `StatefulSet`, sus pods (`-0`), los servicios y los `PVC` estén activos y vinculados (`Bound`):

```bash
kubectl get statefulsets,pods,svc,pvc -n pathfinder
```

Opcionalmente, puedes comprobar la conexión directa a cualquiera de las bases de datos:

```bash
kubectl exec -it postgres-auth-0 -n pathfinder -- psql -U postgres -d pathfinder_auth -c "\conninfo"
```