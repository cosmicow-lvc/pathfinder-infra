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

### Opción A: Docker Desktop (recomendado)

1. Abre **Docker Desktop > Settings > Kubernetes**.
2. Marca **Enable Kubernetes** y haz clic en **Apply & restart**.
3. Espera hasta que el indicador inferior de Kubernetes esté en verde.

> **Nota:** con el aprovisionador `kubeadm` de Docker Desktop, Kubernetes comparte las imágenes del daemon local de Docker, por lo que cualquier imagen construida con `docker build` queda disponible para los pods. Esto no ocurre automáticamente con el aprovisionador `kind`.

### Opción B: `kind` (alternativa)

Desde la raíz del repositorio, ejecuta:

```bash
kind create cluster --config kind-config.yaml
```

Este archivo ya deja mapeados los puertos `3000` para el BFF y `3001` para `mcp-optimizer`.

Cada imagen construida localmente debe cargarse en el clúster:

```bash
kind load docker-image <imagen>:<tag> --name <nombre-del-cluster>
```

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

## Notas de integración entre servicios

- **Listado de conductores (`buses.driver.list`):** en `gateway/bbf-gateway/src/buses/buses.service.ts`, el método `listDrivers()` normaliza la respuesta de Kafka de `ms-buses` extrayendo `response.items` (manteniendo compatibilidad con arreglos directos `[]`) para cumplir con el contrato `[Driver!]!` de GraphQL sin modificar el servicio en Go.