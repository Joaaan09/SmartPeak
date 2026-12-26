# Plan — tareas y fases

> Lista viva. Marca `[x]` lo hecho. El detalle del orden de UI está en [CLAUDE.md](../CLAUDE.md) §6.

## Fase 0 — Scaffolding (infraestructura)

- [x] Decidir estructura del monorepo / carpetas (`client/` + `server/`) + raíz con `concurrently`
- [x] Scaffolding del backend Node + Express (TypeScript, ESM)
- [x] Scaffolding del frontend React (+ Tailwind v3) — TypeScript
- [x] Conexión a MongoDB (`connectDB` con Mongoose; no rompe el server si Mongo no responde)
- [ ] Endpoint de ingesta del POST del Atajo de iOS (Health Auto Export)
- [x] Variables de entorno (`.env.example` en server y client) y comandos reales en CLAUDE.md §10

## Fase 0.5 — Autenticación (entrada de la app) — añadida

- [x] Modelo `User` (rol Power/Hiper/Salud + sexo + físicos + `preferences.theme`)
- [x] Backend auth JWT: register / login / refresh / logout / me + `PATCH /users/me` (rol editable)
- [x] Login UI + wizard de registro premium de 5 pasos (mobile-first, DESIGN.md)
- [x] AuthContext (token en memoria + rehidratación) + rutas protegidas
- [x] Revisión adversarial + corrección de hallazgos (typecheck/build/lint verdes)
- [ ] Smoke test end-to-end contra un MongoDB real (Atlas/local) — PENDIENTE

## Fase 1 — Bloquear el sistema de diseño

- [x] Tokens CSS (DESIGN.md §2–4) + config de Tailwind
- [x] Cargar fuentes de marca (Space Grotesk UI + Space Mono datos/eyebrows) — alineado con la landing
- [x] **Realinear el sistema con la landing** (2026-06-29): paleta tinta/papel, tipografía,
  readiness en barra lineal, coach monocromo, pico de marca. Docs + mockup actualizados.
- [x] Pestaña `Hoy`: dashboard de widgets + Readiness + coach (base: mockup-mono.html) — modo VISTA
- [x] Shell: rail desktop + tab bar móvil con pestaña activa
- [x] **PWA instalable** («Añadir a pantalla de inicio», Android + iOS): manifest + metas iOS + SW
  mínimo (no offline-first) + affordance «Instalar app» en Perfil (Android prompt nativo / iOS guía
  Compartir→Añadir). Enfoque manual, sin `vite-plugin-pwa`. DESIGN.md §13 (2026-06-30, revisor
  APROBADO; **falta** prueba real en dispositivos + Lighthouse «Installable»)
- [x] **Desglose intradía**: cards de `Hoy` clickables → vista de detalle `/metrica/:key` (barras por
  hora pasos/energía · banda mín–máx + media FC · fases de sueño). DESIGN.md §12 (2026-06-30,
  revisor APTO; **falta OK visual** con datos horarios reales)
- [ ] **FC intradía a 10 min (APARCADO — solo cuando llegue el momento)**: subir la resolución de la
  serie de FC de horaria (`heartRate.samples` `t:"HH:00"`) a **10 min** para una **curva de día más
  legible** en la vista de detalle intradía. Alcance/criterio ya discutido (2026-07-03):
  - **Solo justifica para la curva**, NO para readiness (que usa RHR diario / `heartRate.min`, no la
    resolución intradía). Aporta como **contexto que explica** el score del día, no como métrica-decisión.
  - **Solo FC**: stream fino aparte; el resto de métricas y los agregados diarios siguen igual (no
    generalizar «por simetría» → sería 6× almacenamiento para nada).
  - **Pedir agregación a 10 min, no muestras crudas** (crudo = curva dentada). Guardar por bucket
    **media + min/max** → dibujar **banda + línea** (más informativo que línea plana). Empezar con media
    y añadir banda después es válido.
  - **Manejar huecos**: NO interpolar recto sobre ventanas sin lectura (reloj fuera / muestreo esporádico
    en reposo) → romper/marcar el hueco. Es correctitud, no estética.
  - **BLOCKER a verificar antes de tocar nada**: que el **plan base de Health Auto Export** deje bajar el
    intervalo a 10 min (o exportar quantity con min/max). El «resumen de cada hora» actual sugiere
    agregación horaria configurada.
- [x] **Scores deterministas (sueño/readiness/esfuerzo/energía/estrés) + UI en Hoy** — HECHO
  (2026-06-30). Motor puro en `server/src/services/scores/` (baseline personal z-score, renormalización
  de pesos, cold-start `confidence`) + 28 tests; integrados al vuelo en `GET /metrics/latest` (sin
  persistir); Hoy muestra Readiness real, sueño=calidad %, energía/esfuerzo y estrés «Próximamente».
  DESIGN.md §14 + 2 tokens (`--m-energylvl`, `--m-strain`). Revisado (motor/integración/UI) y validado
  por el usuario.
- [x] **Peso corporal por sync** — el Atajo ya exportaba `weight_body_mass` (kg, `source:"Salud"`);
  añadido al normalizador (escalar/día, «última lectura gana») con precedencia **«manual gana»** para
  coexistir con la entrada manual futura. 43/43 tests, revisor APTO, sin commitear. **Falta:** vía
  manual (endpoint + UI) + mostrar el peso en `Hoy` (hoy «Próximamente»). (2026-06-30)
- [ ] **Ingesta de biometría no-exportada (HRV · FC-sueño · SpO₂ · temperatura · latencia) — manual + captura IA.**
  Alcance "todo lo del anillo" + OpenAI visión (`gpt-4o-mini`, configurable). Faseado (2026-07-03):
  - [x] **A · Backend manual**: schema ampliado (`temperature`, `sleep.hrAvg`, `sleep.latency`) +
    `PATCH /api/metrics/manual` (JWT, `source:'manual'`, merge por-campo sin pisar el sync) + tests.
  - [x] **B · Activar HRV**: componente HRV del Readiness (ya cableado) + **estrés derivado de HRV**
    (hoy proxy por FC en `stress.ts`) + tests.
  - [ ] **C · Front teclado**: hoja/bottom-sheet reutilizable (no existe aún) + casos `hrv`/`spo2`/`temp`
    en `MetricDetailPage` con form de teclado (crear/editar, incl. histórico).
  - [ ] **D · Front cards**: HRV/SpO₂/Peso dejan de ser «Próximamente» (clickables) + tokens de color.
  - [ ] **E · Backend IA visión**: cliente OpenAI + `POST /api/ingest/captura` (JWT, imagen → JSON corto
    con confianza por campo; no persiste imagen; excepción §4 anotada en decisiones).
  - [ ] **F · Front captura**: flujo central «Importar desde captura» desde Hoy (subir → revisar →
    confirmar → `PATCH /metrics/manual`).
  Atajo de iOS (`/api/ingest/capturas`, `x-sync-token`) queda para una tanda posterior. Ver
  [dispositivo.md](dispositivo.md) y `decisiones.md` (2026-07-03).
- [ ] **OK visual del usuario** del realineado (375px + desktop, ambos temas) y commit
- [ ] **Modo edición** del dashboard (jiggle/drag/resize/añadir-quitar + persistencia layout) — Iteración B
- [ ] Iterar SOLO sobre `Hoy` hasta que el tono sea correcto (validar render real en navegador)

## Fase 2 — Resto de pestañas (contra el sistema bloqueado)

- [ ] `Tendencias` (históricos HRV / sueño / peso)
- [ ] `Entreno` (autorregulación por rol)
- [ ] `Perfil` (rol, tema, sincronización)

## Fase 3 — IA

- [ ] Decidir modelo de IA
- [x] Preprocesado de medias en JS (antes de llamar al modelo) — lo cubre el **motor de scores
  determinista** (baseline personal + z-scores + agregados, todo en JS). HECHO (2026-06-30)
- [ ] Respuesta JSON estructurada y corta
- [ ] Caché del análisis del día en MongoDB
- [ ] Definir enfoques por rol (Powerlifting / Hipertrofia / Salud General)

## Fase 4 — App nativa de iPhone con BandBridge (aprobada 2026-12-19)

Una sola app, SmartPeak, con **BandBridge** dentro: el módulo que lee la pulsera por Bluetooth. Lee en cualquier sitio, guarda en el móvil y
sube al servidor cuando hay conexión; sin cobertura enseña lo leído en local. La web sigue. No usa Apple Salud, así que vale la firma
gratis con SideStore (caduca a los 7 días y se renueva sola). No se usa el Mac del trabajo del usuario.

- [x] Compilar sin Mac: GitHub Actions con macOS (gratis: el repo es público). **Nada de datos reales en código, tests ni logs de Actions**
- [x] **Prueba de la cadena, lo primero**: app mínima que conecta, lee la VFC y se instala con SideStore. Si falla, se replantea todo.
  Instalada con iloader (sin SideStore), leyendo la pulsera y cuadrando con KSIX Ring (25/12)
- [x] Leer también SpO₂, estrés, temperatura y pasos — en el iPhone (26/12)
- [ ] Esos cuatro en las tarjetas de `Hoy` — hecho (25/12), falta compilar y verlo; aún sin vista de detalle
- [ ] Renovación sin cable (SideStore), si compensa
- [ ] Notificaciones locales (pedidas 26/12): firma, batería y pasos; el usuario pide hacerlas ya, con la lectura en segundo plano (experimental)
  Descartados por el usuario: «sin leer» y hora de acostarse
- [ ] Widget mínimo con firma gratis (necesita compartir datos app–widget)
- [ ] Lectura en segundo plano: comprobar qué permite iOS de verdad — programada (26/12), sin probar en el iPhone
- [ ] Endpoint de ingesta de la pulsera (zona delicada): token de sync, idempotente, sin pisar lo manual.
  La VFC que puntúa es la media de la ventana de sueño, no la del día; el sueño total va sin los minutos despierto
- [x] Pantallas nativas contra DESIGN.md §15 — compiladas y en el iPhone (26/12)
- [ ] Elegir widgets (`mockup-ios.html`, A–F) y programarlos; probar antes que iloader firma la extensión y los datos compartidos
- [ ] Mensajes de la lectura: `Today/BandStatus.swift` repite los de `BandView.swift`; unificar al cerrar las métricas nuevas
