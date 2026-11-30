#!/usr/bin/env bash
set -Eeuo pipefail

NAMESPACE="pathfinder"
LOCAL_PORT="3000"
BFF_URL="http://127.0.0.1:${LOCAL_PORT}/graphql"

TMP_DIR="${TMPDIR:-/tmp}"
TMP_TEST="${TMP_DIR}/pathfinder-e2e-$$.mjs"
PORT_FORWARD_LOG="${TMP_DIR}/pathfinder-port-forward-$$.log"

PF_PID=""

cleanup() {
  if [[ -n "${PF_PID:-}" ]]; then
    kill "$PF_PID" 2>/dev/null || true
    wait "$PF_PID" 2>/dev/null || true
  fi

  rm -f "$TMP_TEST" "$PORT_FORWARD_LOG"
}

trap cleanup EXIT INT TERM

echo "=================================================="
echo " PATHFINDER - PRUEBAS END-TO-END"
echo "=================================================="

# --------------------------------------------------
# 1. Verificar Gateway
# --------------------------------------------------

echo
echo "=== 1/4 Verificando estado del Gateway ==="

kubectl wait \
  --for=condition=Ready \
  pod \
  -l app=bbf-gateway \
  -n "$NAMESPACE" \
  --timeout=180s

# --------------------------------------------------
# 2. Crear port-forward
# --------------------------------------------------

echo
echo "=== 2/4 Abriendo túnel hacia bbf-gateway ==="

kubectl port-forward \
  -n "$NAMESPACE" \
  svc/bbf-gateway \
  "${LOCAL_PORT}:3000" \
  >"$PORT_FORWARD_LOG" 2>&1 &

PF_PID=$!

PORT_READY=false

echo "Esperando que el puerto TCP ${LOCAL_PORT} esté disponible..."

for _ in $(seq 1 45); do

  if ! kill -0 "$PF_PID" 2>/dev/null; then
    echo "ERROR: kubectl port-forward terminó inesperadamente."
    cat "$PORT_FORWARD_LOG" >&2
    exit 1
  fi

  # Comprobar TCP directamente con Node.js.
  # No depende de curl, /dev/null ni de una respuesta HTTP.

  if node -e '
    const net = require("node:net");

    const socket = net.createConnection({
      host: "127.0.0.1",
      port: 3000
    });

    socket.setTimeout(1500);

    socket.once("connect", () => {
      socket.destroy();
      process.exit(0);
    });

    socket.once("error", () => {
      process.exit(1);
    });

    socket.once("timeout", () => {
      socket.destroy();
      process.exit(1);
    });
  ' 2>/dev/null; then

    PORT_READY=true
    echo "Puerto TCP disponible en 127.0.0.1:${LOCAL_PORT}"
    break
  fi

  sleep 1
done

if [[ "$PORT_READY" != "true" ]]; then
  echo "ERROR: no fue posible establecer conexión TCP con el Gateway."
  echo
  echo "Log del port-forward:"
  cat "$PORT_FORWARD_LOG" >&2
  exit 1
fi

# --------------------------------------------------
# 3. Generar suite de pruebas Node.js
# --------------------------------------------------

echo
echo "=== 3/4 Generando pruebas E2E ==="

cat > "$TMP_TEST" <<'EOF'
import { test, describe } from "node:test";
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";

const URL = process.env.BFF_URL;
const NAMESPACE = process.env.NAMESPACE;

const RUN_ID = Date.now();
const EMAIL = `admin.${RUN_ID}@pathfinder.cl`;
const PASS = "Admin123!";

async function gql(query, variables = {}, token = null) {
  const headers = {
    "Content-Type": "application/json",
  };

  if (token) {
    headers["Authorization"] = `Bearer ${token}`;
  }

  const res = await fetch(URL, {
    method: "POST",
    headers,
    body: JSON.stringify({ query, variables }),
  });

  const body = await res.text();

  let json;

  try {
    json = JSON.parse(body);
  } catch {
    throw new Error(
      `Respuesta no JSON del Gateway. HTTP ${res.status}: ${body.slice(0, 500)}`
    );
  }

  if (!res.ok || json.errors) {
    throw new Error(
      `GraphQL HTTP ${res.status}: ${
        JSON.stringify(json.errors ?? json, null, 2)
      }`
    );
  }

  if (!json.data) {
    throw new Error(
      `GraphQL no devolvió data: ${JSON.stringify(json)}`
    );
  }

  return json.data;
}

describe("Pathfinder Cluster E2E Flow", () => {
  let token;
  let origenId;
  let destinoId;
  let rutaId;
  let busId;
  let busPatente;
  let travelId;

  // ------------------------------------------------
  // TEST 1: REGISTER + ROLE ADMIN
  // ------------------------------------------------

  test("1. Register y promoción a rol admin (gRPC -> ms-auth)", async () => {

    const { register } = await gql(
      `
      mutation($input: RegisterInput!) {
        register(input: $input) {
          user {
            id
            email
          }
        }
      }
      `,
      {
        input: {
          email: EMAIL,
          nombre: "Admin E2E",
          password: PASS,
        },
      }
    );

    const userId = register.user.id;

    assert.match(
      userId,
      /^[0-9a-f-]{36}$/i,
      "Debe retornar un userId UUID válido"
    );

    // Asignar rol admin directamente en PostgreSQL.
    // Esto prepara el usuario para los tests protegidos.

    const sql = `
  INSERT INTO "roles_users" ("UserId", "RoleId")
  VALUES ('${userId}', 1)
  ON CONFLICT DO NOTHING;
`;

execFileSync(
  "kubectl",
  [
    "exec",
    "-n",
    NAMESPACE,
    "postgres-auth-0",
    "--",
    "psql",
    "-v",
    "ON_ERROR_STOP=1",
    "-U",
    "postgres",
    "-d",
    "pathfinder_auth",
    "-c",
    sql,
  ],
  {
    stdio: "inherit",
  }
);

    console.log(`Usuario registrado: ${EMAIL}`);
  });

  // ------------------------------------------------
  // TEST 2: LOGIN
  // ------------------------------------------------

  test("2. Login con rol admin (gRPC -> ms-auth)", async () => {

    const { login } = await gql(
      `
      mutation($input: LoginInput!) {
        login(input: $input) {
          accessToken
          user {
            email
            roles {
              nombre
            }
          }
        }
      }
      `,
      {
        input: {
          email: EMAIL,
          password: PASS,
        },
      }
    );

    assert.ok(
      login.accessToken,
      "Debe retornar accessToken"
    );

    assert.ok(
      login.user.roles.some(
        (r) => r.nombre.trim().toLowerCase() === "admin"
      ),
      "El usuario debe tener el rol admin"
    );

    token = login.accessToken;

    console.log("Login correcto. Rol admin confirmado.");
  });

  // ------------------------------------------------
  // TEST 3: CIUDADES + RUTA
  // ------------------------------------------------

  test("3. Crear ciudades y ruta (Kafka -> ms-rutas)", async () => {

    const { createCity: origen } = await gql(
      `
      mutation($input: CityInput!) {
        createCity(input: $input) {
          id
          nombre
        }
      }
      `,
      {
        input: {
          nombre: `Coquimbo-${RUN_ID}`,
          pais: "Chile",
          region: "Coquimbo",
        },
      },
      token
    );

    const { createCity: destino } = await gql(
      `
      mutation($input: CityInput!) {
        createCity(input: $input) {
          id
          nombre
        }
      }
      `,
      {
        input: {
          nombre: `LaSerena-${RUN_ID}`,
          pais: "Chile",
          region: "Coquimbo",
        },
      },
      token
    );

    origenId = origen.id;
    destinoId = destino.id;

    assert.ok(
      origenId && destinoId,
      "Ambas ciudades deben crearse"
    );

    const { createRuta: ruta } = await gql(
      `
      mutation($input: RutaInput!) {
        createRuta(input: $input) {
          id
          inicio {
            id
          }
          destino {
            id
          }
        }
      }
      `,
      {
        input: {
          inicioId: origenId,
          destinoId: destinoId,
        },
      },
      token
    );

    rutaId = ruta.id;

    assert.equal(ruta.inicio.id, origenId);
    assert.equal(ruta.destino.id, destinoId);

    console.log(`Ruta creada: ${rutaId}`);
  });

  // ------------------------------------------------
  // TEST 4: DRIVER + BUS
  // ------------------------------------------------

  test("4. Crear conductor y bus (Kafka -> ms-buses)", async () => {

    const rutNum = Math.floor(
      10000000 + Math.random() * 89999999
    );

    const { createDriver: driver } = await gql(
      `
      mutation($input: DriverInput!) {
        createDriver(input: $input) {
          id
          nombre
        }
      }
      `,
      {
        input: {
          nombre: "Carlos Pérez",
          telefono: "+56912345678",
          rut: `${rutNum}-9`,
        },
      },
      token
    );

    assert.ok(
      driver.id,
      "Debe crear el conductor"
    );

    busPatente = `PF${Math.floor(
      1000 + Math.random() * 8999
    )}`;

    const { createBus: bus } = await gql(
      `
      mutation($input: BusInput!) {
        createBus(input: $input) {
          id
          patente
          empresa
          estado
        }
      }
      `,
      {
        input: {
          patente: busPatente,
          empresa: "Pathfinder Express",
          driverId: driver.id,
        },
      },
      token
    );

    busId = bus.id;

    assert.equal(bus.patente, busPatente);
    assert.equal(bus.estado, "ACTIVO");

    console.log(`Bus creado: ${busPatente}`);
  });

  // ------------------------------------------------
  // TEST 5: TRAVEL
  // ------------------------------------------------

  test("5. Crear travel cruzando Rutas y Buses (Kafka)", async () => {

    const { createTravel: travel } = await gql(
      `
      mutation($input: CreateTravelInput!) {
        createTravel(input: $input) {
          id
          costo
          duracionMinutos
          bus {
            id
            patente
          }
          ruta {
            id
          }
        }
      }
      `,
      {
        input: {
          rutaId,
          busId,
          costo: 2500,
          divisa: "CLP",
          duracionMinutos: 35,
          horaSalida: "08:30",
          diasOperacion: [1, 2, 3, 4, 5],
        },
      },
      token
    );

    travelId = travel.id;

    assert.ok(
      travelId,
      "Debe crear el travel"
    );

    assert.equal(
      travel.bus.patente,
      busPatente
    );

    assert.equal(
      travel.ruta.id,
      rutaId
    );

    console.log(`Travel creado: ${travelId}`);
  });

  // ------------------------------------------------
  // TEST 6: MCP OPTIMIZER
  // ------------------------------------------------

  test("6. Optimizar ruta (REST -> mcp-optimizer)", async () => {

    const { optimizeRoute } = await gql(
      `
      query($input: OptimizeRouteInput!) {
        optimizeRoute(input: $input) {
          justificacion
          recommended {
            id
            costo
            duracionMinutos
            bus {
              patente
            }
          }
          alternativas {
            id
          }
        }
      }
      `,
      {
        input: {
          inicioId: origenId,
          destinoId: destinoId,
          criterio: "BALANCED",
        },
      },
      token
    );

    assert.ok(
      optimizeRoute.recommended,
      "Debe existir un viaje recomendado"
    );

    assert.equal(
      optimizeRoute.recommended.id,
      travelId
    );

    assert.equal(
      optimizeRoute.recommended.bus.patente,
      busPatente
    );

    assert.ok(
      optimizeRoute.justificacion?.length > 0,
      "Debe incluir justificación del MCP"
    );

    console.log("Optimización MCP completada correctamente.");
  });
});
EOF

# --------------------------------------------------
# 4. Ejecutar pruebas
# --------------------------------------------------

echo
echo "=== 4/4 Ejecutando suite E2E ==="
echo "Flujo: Auth -> Rutas -> Buses -> Travel -> MCP"
echo

BFF_URL="$BFF_URL" \
NAMESPACE="$NAMESPACE" \
node --test --test-timeout=45000 "$TMP_TEST"

echo
echo "=================================================="
echo " PATHFINDER E2E FINALIZADO"
echo "=================================================="
