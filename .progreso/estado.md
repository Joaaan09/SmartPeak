# Estado — foto del ahora

> Máximo ~60 líneas. Un párrafo de ≤3 líneas por asunto ABIERTO; lo cerrado se quita (ya está en `log.md`).
> Se SOBRESCRIBE. Estado anterior completo (hasta 29/10/2026): [archivo/estado-hasta-2026-10-29.md](archivo/estado-hasta-2026-10-29.md).

**Última actualización:** 2026-10-29 (condensado). ⚠️ El contenido viene del `estado.md` del **30/06/2026**: después hubo trabajo
(3/07: bugs de la Fase A cerrados, plan y decisiones tocados) y **hay código sin commitear** (`server/src/services/manualMetrics.ts`,
`validation/metrics.schema.ts`, `routes/metrics.routes.test.ts`, cambios en `metrics.controller.ts`, `DailyMetrics.ts`,
`syncBiometrics.ts`, scores) que este archivo no recoge. Mirar `git status`, `plan.md` y `bugs.md` antes de dar nada por hecho.

## Qué hay

SmartPeak es una web app MERN biométrica (sistema de diseño tinta/papel: Space Grotesk + Space Mono, color solo en los datos
`--m-*`). **Desplegada en `https://smartpeak.joan-coll.com`** (Docker: frontend nginx / backend node / mongo tras Nginx Proxy
Manager, mismo origen). Hecho y validado por el usuario: auth completa (wizard de registro de 5 pasos), shell + pestaña Hoy con
biometría real, sync desde el Atajo de iOS (`POST /api/sync/health`, `x-sync-token`), scores deterministas (Sueño, Readiness,
Esfuerzo, Energía, Estrés-proxy) en `server/src/services/scores/`, detalle intradía por métrica con scrub táctil, PWA instalable
(validada en iPhone), peso corporal por sync (precedencia «manual gana»), arreglo de la TabBar en PWA iOS.

## Asuntos abiertos

- **Entrada manual de HRV (T1, la siguiente prioridad):** `PATCH /api/metrics/manual` `{date?, hrv?, spo2?, weight?}` (JWT,
  `source:'manual'`, merge por campo sin pisar el sync), verificar que `scores/` consume `metrics.hrv`, card HRV clickable a
  `/metrica/hrv` con formulario. La HRV tecleada = variabilidad media durante el sueño (rMSSD, ms). Después T2 (hoja «Añadir datos
  de hoy» + SpO₂), T3 (captura + IA visión; falta decidir modelo) y T4 (Atajo de iOS `/api/ingest/capturas`). Ver `dispositivo.md`.
- **Ingesta horaria (intradía) de FC, pasos y energía:** revisada y aprobada; **falta desplegar** (merge `staging`→`main` +
  `docker compose up --build`) y reenviar el JSON horario de la semana para poblar el histórico.
- **FC intradía a 10 min:** aparcado; bloqueante a verificar: que el plan base de Health Auto Export deje bajar a 10 min (`plan.md`).
- **Falta validar:** instalación PWA en Android (Chrome) + Lighthouse; TabBar en iPhone tras el arreglo; Hoy en desktop con ambos temas.
- **Después:** Tendencias con histórico multi-día; modo edición del dashboard de Hoy (DESIGN.md §5); pestañas Entreno y Perfil reales;
  generar/rotar token de sync; Coach IA real (regla §4: sin llamadas de IA innecesarias).
- **Pendiente de decisión:** modelo de IA, enfoques por rol, colores `--m-*` (provisionales). Falta suite permanente de tests y
  rate-limiting en login.

## Git

- Desarrollo en `staging`, `main` solo para lo validado; remoto `origin` (github.com/Joaaan09/SmartPeak). Al commitear el trabajo
  sin commitear, **separarlo por feature**; nada de `git add -A` a ciegas.
- Redespliegue: `git pull && docker compose up -d --build` en `~/servers/smartpeak`.
