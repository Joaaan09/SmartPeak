# Estado — foto del ahora

> Máximo ~60 líneas. Un párrafo de ≤3 líneas por asunto ABIERTO; lo cerrado se quita (ya está en `log.md`).
> Se SOBRESCRIBE. Estado anterior completo (hasta 29/10/2026): [archivo/estado-hasta-2026-10-29.md](archivo/estado-hasta-2026-10-29.md).

**Última actualización:** 2026-12-25 (app en el iPhone). Lo de producto viene del 30/06–3/07 y solo se ha contrastado con el código donde se dice.

## Qué hay

SmartPeak es una web app MERN biométrica (sistema de diseño tinta/papel: Space Grotesk + Space Mono, color solo en los datos
`--m-*`). **Desplegada en `https://smartpeak.joan-coll.com`** (Docker: frontend nginx / backend node / mongo tras Nginx Proxy
Manager, mismo origen). Hecho y validado por el usuario: auth completa (wizard de registro de 5 pasos), shell + pestaña Hoy con
biometría real, sync desde el Atajo de iOS (`POST /api/sync/health`, `x-sync-token`), scores deterministas (Sueño, Readiness,
Esfuerzo, Energía, Estrés-proxy) en `server/src/services/scores/`, detalle intradía por métrica con scrub táctil, PWA instalable
(validada en iPhone), peso corporal por sync (precedencia «manual gana»), arreglo de la TabBar en PWA iOS.

## Asuntos abiertos

- **Pulsera por Bluetooth → app nativa:** la app de `ios/` está **en el iPhone y lee la pulsera** (25/12; instalada por cable con iloader,
  **caduca el 1/1/2027**). Cuadra con KSIX Ring. SpO₂, estrés, temperatura y pasos: programados y probados, **sin compilar ni ver**; salen en `Hoy` (sin detalle) y en «Datos en bruto». T1–T4, en pausa.
- **Pantallas nativas y widgets:** escritas las 4 pestañas y los detalles (`ios/TodayKit` probado); **SwiftUI sin compilar**: falta push a
  `staging`, ver el workflow y probarlas en el iPhone. Widgets solo diseñados (`mockup-ios.html`, DESIGN.md §15): **falta elegir**.
- **Entrada manual de HRV (T1, la siguiente prioridad):** el backend está hecho y con tests (`PATCH /api/metrics/manual`, y
  `scores/` ya usa `metrics.hrv`); **falta la UI**: card HRV clickable a `/metrica/hrv` con formulario (fases C y D del plan). La HRV tecleada = variabilidad media durante el sueño (rMSSD, ms). Después T2 (hoja «Añadir datos
  de hoy» + SpO₂), T3 (captura + IA visión; falta decidir modelo) y T4 (Atajo de iOS `/api/ingest/capturas`). Ver `dispositivo.md`.
- **Ingesta horaria (intradía) de FC, pasos y energía:** revisada y aprobada; ya está en `origin/main`; **falta confirmar
  que el VPS la tiene desplegada** y reenviar el JSON horario de la semana para poblar el histórico.
- **FC intradía a 10 min:** aparcado; bloqueante a verificar: que el plan base de Health Auto Export deje bajar a 10 min (`plan.md`).
- **Falta validar:** instalación PWA en Android (Chrome) + Lighthouse; TabBar en iPhone tras el arreglo; Hoy en desktop con ambos temas.
- **Después:** Tendencias con histórico multi-día; modo edición del dashboard de Hoy (DESIGN.md §5); pestañas Entreno y Perfil reales;
  generar/rotar token de sync; Coach IA real (regla §4: sin llamadas de IA innecesarias).
- **Pendiente de decisión:** modelo de IA, enfoques por rol, colores `--m-*` (provisionales). Falta
  rate-limiting en login (antes, el bug de `req.ip` de `bugs.md`) y tests en el client (el server tiene 61).

## Git

- Desarrollo en `staging`, `main` solo para lo validado; remoto `origin` (github.com/Joaaan09/SmartPeak). `origin/main` y `staging` tienen el mismo
  contenido (los 3 commits de más en `main` son merges). **El arnés del 18/12 está sin commitear.**
- Redespliegue: `git pull && docker compose up -d --build` en `~/servers/smartpeak`.
