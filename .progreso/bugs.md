# Bugs — registro de problemas

> Estado: **abierto** / **en curso** / **cerrado**. Los detecta el revisor; se cierran al corregir
> y **reverificar**. Los no resueltos en el momento se quedan aquí (no solo en la conversación).
> **Cada bug abierto lleva una línea `- [ ]`**: es lo que cuenta `scripts/init.sh`. Al cerrarlo, `- [x]` con la fecha.

> **2026-07-03 · TODOS los de la Fase A CERRADOS** — corregidos por el ejecutor y **reverificados por
> el orquestador** (typecheck limpio + 57/57 tests, incl. el test de regresión `ok 57` del crítico y
> el fix del sync leído a mano en `syncBiometrics.ts:280-296`).

---

## 2026-12-25 · App de iPhone (`ios/SmartPeak/BandView.swift`)

- [ ] 🟢 **Al hacer scroll, el contenido se monta sobre la barra de estado** (hora y batería): falta fondo opaco en el borde superior. Arreglo escrito (25/12), sin ver en el iPhone.
- [ ] 🟢 **La cifra grande de «Sueño» incluye los minutos despierto** (es tiempo en cama). Cuadra con KSIX Ring, pero la web usa sueño sin despierto: unificar. «Hoy» ya lo descuenta; queda en «Datos en bruto».

---

## 2026-12-18 · Servidor detrás de dos proxies

- [ ] 🟡 **`req.ip` no es la IP del usuario.** `server/src/app.ts:16` pone `trust proxy: 1`, pero en producción hay dos
  saltos (Nginx Proxy Manager → nginx del frontend → backend), así que `req.ip` es la IP del proxy. Simulado con
  Express: 1 salto → IP del proxy; 2 saltos → la del cliente. **Hoy no rompe nada** (nadie la usa), pero un límite de
  intentos de login por IP bloquearía a todos a la vez: corregirlo antes de añadirlo. `req.secure` también sale
  `false` (`client/nginx.conf` reescribe `X-Forwarded-Proto`); la cookie no depende de él.

---

## 2026-07-03 · Fase B (motor de scores)

- [ ] 🟢 **Tipo espejo del front desactualizado: `StressResult.confidence`.** El backend (Fase B) devuelve `confidence: 'proxy' | 'low' | 'medium' | 'high'`, pero el tipo del
  client `client/src/features/today/types.ts:187` sigue en `confidence: 'proxy'`. **Hoy no rompe** (la
  card de estrés es "soon" y no se lee), pero hay que **sincronizarlo al conectar la card real (Fase D)**.

---

## 2026-07-03 · Fase A "entrada manual de biometría" (revisión adversarial)

### 🔴 [cerrado ✓] Un re-sync borra `sleep.hrAvg`/`sleep.latency` manual (pérdida de datos)
- **Dónde:** `server/src/services/syncBiometrics.ts:281` hace `set['metrics.sleep'] = acc.sleep`
  (reemplaza el objeto `sleep` entero). `acc.sleep` no incluye los campos manuales `hrAvg`/`latency`,
  así que cualquier sync posterior del mismo día los pisa **en silencio**. Contradice el contrato
  "manual gana" (`DailyMetrics.ts:6`).
- **Confirmado** por el revisor con Mongo en memoria: tras manual `hrAvg:54` → tras re-sync `hrAvg:undefined`.
- **Fix acordado:** el sync escribe el sueño por **rutas puntuales** (`metrics.sleep.total`, `.deep`,
  `.rem`, `.core`, `.awake`, `.sleepStart`, `.sleepEnd`, `.source`), sin tocar `hrAvg`/`.latency`.
  + test de regresión "re-sync NO pisa el sueño manual".

### 🟠 [cerrado ✓] El regex de `date` acepta fechas imposibles → envenena `GET /latest`
- **Dónde:** `server/src/validation/metrics.schema.ts:22-24` solo valida formato `YYYY-MM-DD`, no el
  calendario. `2026-13-40` / `2026-02-30` / `0000-00-00` pasan y crean documento; como `/latest`
  ordena `date:-1`, una fecha basura lexicográficamente alta se vuelve el "hoy" y base de los scores.
- **Fix acordado:** `.refine` de fecha de calendario **real** (mes 01-12, día válido, round-trip) +
  rango de años sano (p.ej. 2020-2100) + test.

### 🟠 [cerrado ✓] Off-by-one del default de fecha (TZ del proceso vs TZ del dispositivo)
- **Dónde:** `server/src/services/manualMetrics.ts:12-18` `todayLocalDate()` usa la TZ del **proceso**
  del server; el sync usa la TZ del **dispositivo** iOS (`syncBiometrics.ts` `dayOf`). Server UTC +
  usuario en España → un PATCH sin `date` cerca de medianoche cae en otro día; manual y sync del
  mismo día real acaban en documentos distintos.
- **Fix acordado:** calcular el default en `APP_TIMEZONE` (env, default `Europe/Madrid`) con
  `Intl.DateTimeFormat('en-CA', {timeZone})`. El front enviará `date` explícito igualmente (el default
  es solo fallback).

### 🟡 [cerrado ✓] Sin test de integración de la ruta (auth + mapeo `ZodError → 400`)
- Los 8 tests son de servicio/schema; ninguno atraviesa Express / `requireAuth` / `errorHandler`.
- **Fix acordado:** test de integración (supertest) — 401 sin token, 400 body inválido, 200 válido.

### 🟢 [cerrado ✓] Menores
- Rangos fisiológicos laxos (`spo2:0`, `hrv:0.0001` pasan) → endurecer mínimos (`spo2 ≥ 70`, `hrv ≥ 1`).
- `saveManualMetrics` hace `updateOne` + `findOne` (no atómico) → `findOneAndUpdate({new:true,upsert:true})`.
- `PATCH` devuelve `{dailyMetrics}` sin `scores` → **intencional** (scores al vuelo en `/latest`); el
  front re-consulta `/latest` tras un PATCH. No se cambia.
