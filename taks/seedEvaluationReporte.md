# Informe de auditoria del seed y deploy

## Estado ejecutado

El proceso de inicializacion fue auditado y corregido para Docker Compose. El seed tambien fue incorporado al flujo Kubernetes de `deploy.sh`.

## Archivos inspeccionados

- `scripts/deploy.sh`
- `docker-compose.yml`
- `docker-compose.build.yml`
- `.env.example`
- `k8s/02-secrets.example.yaml`
- `k8s/05-postgres.yaml`
- `k8s/06-microservices.yaml`
- `k8s/07-ms-buses-migrations.yaml`
- `k8s/08-seed-databases.yaml`
- Migraciones de ms-auth, ms-rutas y ms-buses.
- Modelos y servicios de autenticacion, rutas y buses.

## Funcionamiento original

`deploy.sh` desplegaba el proyecto Kubernetes:

1. Construia cinco imagenes locales.
2. Importaba las imagenes al nodo Kind cuando estaba disponible.
3. Aplicaba namespace, ConfigMap y secretos.
4. Levantaba Kafka y PostgreSQL.
5. Esperaba las bases y Kafka.
6. Creaba topics.
7. Ejecutaba las migraciones de ms-buses.
8. Desplegaba los microservicios.

Problemas encontrados:

- No cargaba `.env` ni `.env.example`.
- El nombre de la imagen del BFF apuntaba a `./gateway/bbf-gateway`, una ruta inexistente.
- Nunca aplicaba `k8s/08-seed-databases.yaml`.
- Docker Compose no tenia seed service.
- Los reply topics de ms-buses no incluian los topics de NestJS.
- El seed Kubernetes original generaba usuarios normales con emails aleatorios en cada repeticion y recorria 20 viajes aun si ya existian viajes.
- Los archivos Docker Compose no incorporaban el seed.

## Auditoria de seeds existentes

| Entidad | Existe seed | Base destino | Resultado real |
|---|---|---|---|
| Admin | Si | `pathfinder_auth` | Creado e identificado por email |
| Roles/permisos | Si | `pathfinder_auth` | 2 roles y asignaciones reales |
| Usuario normal | Si | `pathfinder_auth` | 5 usuarios normales creados con datos identificables |
| Ciudades | Si | `pathfinder_rutas` | 8 ciudades |
| Rutas | Si | `pathfinder_rutas` | 48 registros observados tras iteraciones previas; el seed nuevo evita nuevas duplicaciones |
| Conductores | Si | `pathfinder_buses` | 8 conductores |
| Buses | Si | `pathfinder_buses` | 10 buses |
| Viajes | Si | `pathfinder_rutas` | 20 viajes |

Los seeds originales de rutas no existian en las migraciones de ms-rutas. Los datos de rutas, viajes y buses proceden del job Kubernetes `08-seed-databases.yaml`, no de las migraciones.

## Estado real antes de la correccion

Conteos iniciales directos en PostgreSQL:

| Base | Usuarios | Roles | Enlaces | Ciudades | Rutas | Viajes | Conductores | Buses |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| auth | 3 | 2 | 3 | - | - | - | - | - |
| rutas | - | - | - | 0 | 0 | 0 | - | - |
| buses | - | - | - | - | - | - | 0 | 0 |

Los usuarios auth iniciales eran usuarios de prueba registrados por validaciones previas, no datos de seed.

## Correcciones realizadas

Archivos modificados en `pathfinder-infra`:

- `docker-compose.yml`: agrego seed service, health checks y reply topics completos.
- `docker-compose.build.yml`: actualizo reply topics de ms-buses.
- `scripts/deploy.sh`: corrige la ruta del BFF y aplica/waita el job de seed.
- `k8s/08-seed-databases.yaml`: hace deterministas usuarios normales, conductores y buses; evita viajes duplicados.
- `scripts/seed-databases.sh`: agrega el flujo Docker completo e idempotente.

No se modificaron contratos GraphQL, gRPC ni Kafka.

## Resultado final directo

Conteos estabilizados:

- Auth: 9 usuarios.
- Roles: 2.
- Asignaciones: 9.
- Ciudades: 8.
- Rutas: 48, sin nuevas duplicaciones tras la correccion final.
- Viajes: 20.
- Conductores: 8.
- Buses: 10.

Las rutas adicionales corresponden a iteraciones realizadas durante la correccion. No se eliminaron datos ni se eliminaron volumenes, manteniendo intactos los datos existentes.

## Validacion del administrador

Se inicio sesion mediante el BFF GraphQL y ms-auth gRPC con el usuario seed del administrador.

- Resultado: login exitoso.
- Usuario activo: verdadero.
- Rol real: `admin`.
- PostgreSQL: usuario y asignacion presentes.
- Tokens y contrasenas: no incluidos en el informe.

## Validacion GraphQL posterior

| Operacion | Resultado |
|---|---|
| Login administrador | Paso |
| `cities` | Paso; 8 ciudades reales |
| `rutas` | Paso; rutas reales desde ms-rutas/Kafka |
| `buses` | Paso; 10 buses reales desde ms-buses/Kafka |
| `drivers` | Paso; 8 conductores reales desde ms-buses/Kafka |
| `travels` | Paso; 20 viajes reales |

## Idempotencia

La ejecucion repetida del seed Docker termino con codigo 0.

- Auth: sin nuevas duplicaciones.
- Roles: sin nuevas duplicaciones.
- Conductores: sin nuevas duplicaciones.
- Buses: sin nuevas duplicaciones.
- Ciudades: sin nuevas duplicaciones.
- Viajes: sin nuevas duplicaciones.
- Rutas: la ejecucion final dejo el conteo estable, sin continuar anadiendo registros.

## Pruebas tecnicas

- Sintaxis Bash: aprobada.
- Resolucion de Docker Compose: aprobada.
- Pruebas unitarias BFF: 71 aprobadas.
- Build Nest: aprobado.
- Login administrador real: aprobado.
- Consultas GraphQL reales: aprobadas.

## Problemas pendientes

- MCP mantiene bloqueada la optimizacion por falta de credenciales locales; no se inventaron valores.
- Kubernetes no se valido localmente porque no habia contexto disponible.
- Las rutas existentes adicionales no se eliminaron para respetar la restriccion de no borrar datos existentes.
