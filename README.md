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
## Despliegue en Kubernetes Local

Para ejecutar todo el ecosistema de **Pathfinder** en Kubernetes utilizamos un clúster local (mediante **Docker Desktop** o **kind**) bajo el namespace `pathfinder`.

### 1. Requisitos previos
* **Con Docker Desktop (Recomendado):**
  1. Abrir **Docker Desktop** -> **Settings** -> **Kubernetes**.
  2. Marcar **Enable Kubernetes** y hacer clic en **Apply & restart** hasta que el indicador de estado esté en verde.
* **Con `kind` (Alternativa):**
  1. Ejecutar `kind create cluster --config kind-config.yaml` desde la raíz del repositorio (expone los puertos `3000` para el BFF y `3001` para `mcp-optimizer`).

### 2. Creación del namespace y configuración de contexto
Ejecutar en la terminal para inicializar el espacio de trabajo del proyecto:

```bash
kubectl get nodes
kubectl apply -f k8s/00-namespace.yaml
kubectl config set-context --current --namespace=pathfinder

kubectl get ns pathfinder && kubectl config view --minify | grep namespace: