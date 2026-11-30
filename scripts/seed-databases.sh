#!/bin/sh

until pg_isready -h postgres-auth -p 5432 -U "$PGUSER" -d pathfinder_auth >/dev/null 2>&1; do sleep 2; done
until pg_isready -h postgres-buses -p 5432 -U "$PGUSER" -d pathfinder_buses >/dev/null 2>&1; do sleep 2; done
until pg_isready -h postgres-rutas -p 5432 -U "$PGUSER" -d pathfinder_rutas >/dev/null 2>&1; do sleep 2; done

psql -h postgres-auth -U "$PGUSER" -d pathfinder_auth -v ON_ERROR_STOP=1 <<'SQL'
CREATE EXTENSION IF NOT EXISTS pgcrypto;
INSERT INTO roles ("Id","Nombre","Description","UpdatedAt","CreatedAt")
VALUES
  (1,'admin','Administrador del sistema',NOW(),NOW()),
  (2,'user','Usuario estándar',NOW(),NOW())
ON CONFLICT ("Id") DO NOTHING;

INSERT INTO users ("Id","Email","PasswordHash","Nombre","Activo","UpdatedAt","CreatedAt")
SELECT gen_random_uuid(),'admin.seed@pathfinder.cl',crypt('Pathfinder123!',gen_salt('bf',12)),'Admin Seed',TRUE,NOW(),NOW()
WHERE NOT EXISTS (SELECT 1 FROM users WHERE "Email"='admin.seed@pathfinder.cl');

INSERT INTO roles_users ("UserId","RoleId","AssignedAt")
SELECT u."Id",1,NOW()
FROM users u
WHERE u."Email"='admin.seed@pathfinder.cl'
  AND NOT EXISTS (SELECT 1 FROM roles_users ru WHERE ru."UserId"=u."Id" AND ru."RoleId"=1);

INSERT INTO users ("Id","Email","PasswordHash","Nombre","Activo","UpdatedAt","CreatedAt")
SELECT gen_random_uuid(), email, crypt('Pathfinder123!',gen_salt('bf',12)), nombre, TRUE, NOW(), NOW()
FROM (VALUES
  ('user.camila@pathfinder.cl','Camila Soto'),
  ('user.matias@pathfinder.cl','Matías Rojas'),
  ('user.valentina@pathfinder.cl','Valentina Muñoz'),
  ('user.benjamin@pathfinder.cl','Benjamín Silva'),
  ('user.sofia@pathfinder.cl','Sofía Contreras')
) seed_users(email,nombre)
WHERE NOT EXISTS (SELECT 1 FROM users u WHERE u."Email"=seed_users.email);

INSERT INTO roles_users ("UserId","RoleId","AssignedAt")
SELECT u."Id",2,NOW()
FROM users u
WHERE u."Email" LIKE 'user.%@pathfinder.cl'
  AND NOT EXISTS (SELECT 1 FROM roles_users ru WHERE ru."UserId"=u."Id" AND ru."RoleId"=2);
SQL

export PGPASSWORD="$BUSES_POSTGRES_PASSWORD"
psql -h postgres-buses -U "$PGUSER" -d pathfinder_buses -v ON_ERROR_STOP=1 <<'SQL'
INSERT INTO driver (id,nombre,telefono,rut,activo)
VALUES
  (gen_random_uuid(),'Carlos Pérez','+56910000001','10000001-1',TRUE),
  (gen_random_uuid(),'Juan González','+56910000002','10000002-2',TRUE),
  (gen_random_uuid(),'María López','+56910000003','10000003-3',TRUE),
  (gen_random_uuid(),'Pedro Martínez','+56910000004','10000004-4',TRUE),
  (gen_random_uuid(),'Ana Díaz','+56910000005','10000005-5',TRUE),
  (gen_random_uuid(),'Luis Morales','+56910000006','10000006-6',TRUE),
  (gen_random_uuid(),'Elena Castro','+56910000007','10000007-7',TRUE),
  (gen_random_uuid(),'Diego Vargas','+56910000008','10000008-8',TRUE)
ON CONFLICT (rut) DO NOTHING;

INSERT INTO buses (id,driver_id,patente,empresa,estado,updated_at,created_at)
SELECT gen_random_uuid(),d.id,s.patente,s.empresa,s.estado,NOW(),NOW()
FROM (VALUES
  ('PF1001','Pathfinder Express','ACTIVO'),
  ('PF1002','Turbus','ACTIVO'),
  ('PF1003','Pullman Bus','ACTIVO'),
  ('PF1004','Cóndor Bus','ACTIVO'),
  ('PF1005','Buses Romani','ACTIVO'),
  ('PF1006','Pathfinder Express','ACTIVO'),
  ('PF1007','Turbus','EN_MANTENCION'),
  ('PF1008','Pullman Bus','INACTIVO'),
  ('PF1009','Cóndor Bus','ACTIVO'),
  ('PF1010','Buses Romani','ACTIVO')
) s(patente,empresa,estado)
CROSS JOIN LATERAL (SELECT id FROM driver WHERE activo=TRUE ORDER BY id LIMIT 1 OFFSET 0) d
ON CONFLICT (patente) DO NOTHING;
SQL

ACTIVE_BUS_IDS=$(psql -h postgres-buses -U "$PGUSER" -d pathfinder_buses -tAc "SELECT string_agg(id::text, ',') FROM buses WHERE estado='ACTIVO';")
test -n "$ACTIVE_BUS_IDS"

export PGPASSWORD="$RUTAS_POSTGRES_PASSWORD"
psql -h postgres-rutas -U "$PGUSER" -d pathfinder_rutas -v ON_ERROR_STOP=1 -v active_bus_ids="$ACTIVE_BUS_IDS" <<'SQL'
INSERT INTO cities (nombre,pais,region)
VALUES
  ('Santiago','Chile','Metropolitana'),
  ('Valparaíso','Chile','Valparaíso'),
  ('Viña del Mar','Chile','Valparaíso'),
  ('La Serena','Chile','Coquimbo'),
  ('Coquimbo','Chile','Coquimbo'),
  ('Concepción','Chile','Biobío'),
  ('Temuco','Chile','La Araucanía'),
  ('Puerto Montt','Chile','Los Lagos')
ON CONFLICT DO NOTHING;

INSERT INTO routes (id,inicio,destino,updated_at,created_at)
SELECT gen_random_uuid(),c1.id,c2.id,NOW(),NOW()
FROM (
  SELECT c1.id AS inicio,c2.id AS destino
  FROM cities c1
  JOIN cities c2 ON c1.id<>c2.id
  LEFT JOIN routes r ON r.inicio=c1.id AND r.destino=c2.id
  WHERE r.id IS NULL
  ORDER BY c1.id,c2.id
  LIMIT 12
) pair
JOIN cities c1 ON c1.id=pair.inicio
JOIN cities c2 ON c2.id=pair.destino
ON CONFLICT (inicio,destino) DO NOTHING;

WITH bus_ids AS (
  SELECT string_to_array(:'active_bus_ids', ',')::uuid[] AS ids
)
INSERT INTO travels (id,rute_id,bus_id,costo,divisa,duracion_minutos,hora_salida,dias_operacion,activo,updated_at,created_at)
SELECT gen_random_uuid(),r.id,bus_ids.ids[1+(n.n%array_length(bus_ids.ids,1))],2500+n.n*1000,'CLP',60+n.n*30,make_time(6+(n.n%16),0,0),ARRAY[1,2,3,4,5],TRUE,NOW(),NOW()
FROM routes r
CROSS JOIN (SELECT generate_series(1,20) n) n
CROSS JOIN bus_ids
WHERE NOT EXISTS (SELECT 1 FROM travels)
LIMIT 20;
SQL
