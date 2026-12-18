# server/CLAUDE.md — reglas del servidor

> Complementa al [CLAUDE.md](../CLAUDE.md) de la raíz (seguridad en §11, comandos en §10). Solo reglas que ya se
> cumplen en el código: si una deja de ser cierta, se corrige aquí en la misma tarea.

## Estructura

Express 4 + TypeScript (ESM: los imports locales llevan `.js`) + Mongoose 8 + Zod.
`routes/` (solo montaje) → `controllers/` (validar, llamar, responder) → `services/` (lógica) → `models/`.

- [src/app.ts](src/app.ts) monta la app (los tests la importan sin abrir puerto); [src/index.ts](src/index.ts) conecta y escucha.
- Rutas bajo `/api`: `/auth`, `/users`, `/metrics` y `/health` en [src/routes/index.ts](src/routes/index.ts). **`/api/sync` se
  monta aparte, en `app.ts`.**

## Peticiones y errores

- **Todo handler `async` va envuelto en `asyncHandler`**: Express 4 no captura promesas rechazadas. También los
  middlewares async (`requireSyncToken`).
- **Todo body pasa por un esquema Zod** de `validation/` antes de usarse. El `ZodError` sube solo y sale como
  400 con un mapa `{campo: mensaje}`.
- **Errores esperados: `throw new AppError(status, mensaje)`**, con mensaje apto para el usuario. Lo demás es un 500
  genérico: no devuelvas detalles internos. `errorHandler` va siempre el último.
- **«Aún no hay datos» no es un error**: `GET /metrics/latest` responde 200 con `null`.
- **El orden en `app.ts` importa**: `/api/sync` va antes del `express.json()` global (~100 kb) porque usa su parser de
  2 MB, y dentro de la ruta el token se comprueba **antes** de leer el body.

## Autenticación y datos sensibles

- **Web**: access JWT de 15 min en `Authorization: Bearer` (el client lo guarda en memoria, nunca en `localStorage`)
  + refresh JWT de 30 días en cookie `httpOnly`, `sameSite: lax`, `secure` en producción y `path: /api/auth`.
  Cada uno con su secreto. La cookie exige **mismo origen**: no separes API y web en dominios distintos.
- **El refresh no se guarda en el servidor**: `logout` borra la cookie, pero no invalida un token ya copiado.
- **Atajo de iOS**: token opaco por usuario en `x-sync-token` (`requireSyncToken` → `req.syncUserId`).
- **El dueño del dato sale de `req.userId` o `req.syncUserId`**, y toda consulta a `DailyMetrics` filtra por `userId`.
- `passwordHash` y `syncToken` son `select: false` **y** se borran en `toJSON`. Un campo sensible nuevo lleva las dos cosas.
- **Login con mensaje único** («Credenciales inválidas»): no reveles si el email existe.
- **Logs sin datos**: ni valores de biometría, ni tokens, ni `MONGODB_URI`. El sync registra días y número de métricas.
- **Variables de entorno solo a través de [src/config/env.ts](src/config/env.ts)** (validadas al arrancar). Una nueva se
  añade también a `.env.example` y, si su valor por defecto no sirve en producción, a `docker-compose.yml`.

## Biometría

- **Un documento por `(userId, date)`**, con índice único; `date` es el string `"YYYY-MM-DD"` **del dispositivo**. No lo
  conviertas a UTC.
- **«Manual gana»**: el sync nunca pisa lo tecleado. `source: 'manual'` es el literal que lo marca; el sync guarda el
  nombre de la fuente.
- **`$set` por ruta puntual** (`metrics.sleep.total`) cuando un objeto mezcla campos del sync y manuales; reemplazarlo
  entero borra los otros. Nunca metas `undefined` en un `$set`.
- **El sync es idempotente**: reenviar un día lo actualiza, no lo duplica (objeto completo, nunca `$push`).
- **La energía llega en kJ y se guarda en kcal**; el total diario es la suma de los tramos ya redondeados.
- **Scores** (`services/scores/`): funciones puras, sin BD y sin IA, calculadas al vuelo y **no persistidas**. El
  histórico va **de más reciente a más antiguo y sin el día de hoy**: al revés no falla, pero da mal la carga.
- **Cambiar la forma de una respuesta obliga a revisar** `client/src/features/today/types.ts`, su espejo a mano.

## IA

Todavía no hay llamadas a ningún modelo en el código. Cuando las haya, mandan las tres reglas de
[CLAUDE.md](../CLAUDE.md) §4 y la clave vive solo en el servidor.

## Tests

`npm --prefix server test` (runner de Node + `mongodb-memory-server` + `supertest`). El `*.test.ts` va junto a lo que
prueba. **Conecta siempre a `mongod.getUri()`, nunca a `env.MONGODB_URI`**: los tests borran colecciones enteras.

## Lecciones (historia en [.progreso/lecciones.md](../.progreso/lecciones.md))

- Reemplazar un subobjeto en `$set` borra los campos manuales que conviven en él (2026-07-03).
- Una regex de fecha no valida el calendario: `2026-13-40` pasaba y se convertía en «el último día» (2026-07-03).
- «Hoy» se calcula en `APP_TIMEZONE`, no en la zona del proceso; mejor aún, que el front envíe `date` (2026-07-03).
- El sync ignora en silencio las métricas que no conoce: si falta un dato, mira primero el `default` del `switch` (2026-06-30).
