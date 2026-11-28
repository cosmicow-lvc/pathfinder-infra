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