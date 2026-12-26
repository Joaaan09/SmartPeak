# Lecciones aprendidas — el detalle

> En `CLAUDE.md` queda una línea por regla (sección «Lecciones»; las del servidor, en `server/CLAUDE.md`); aquí está
> la historia completa de cada una: qué pasó y cómo evitarlo. **Léela por fecha o por `grep` antes de tocar la zona
> relacionada.** Las nuevas se añaden ARRIBA, con el mismo formato, y su regla de una línea va al CLAUDE.md.

<!-- Plantilla:

- **AAAA-MM-DD — Qué pasó, en una frase.** Contexto, causa real (no el síntoma) y cómo se evita la próxima vez.
-->

- **2026-12-25 — La prueba por mutación arrastraba la mutación anterior.** `mutar` restauraba con `mv original.swift`, que
  devuelve una fecha antigua: SwiftPM no recompilaba y la mutación seguía dentro de la vuelta siguiente, que podía salir
  «detectada» sin serlo. Se vio al pasar datos por el código «restaurado» y salir todo vacío. Ahora `touch` tras restaurar.

- **2026-07-03 — Un re-sync borraba la FC del sueño y la latencia tecleadas.** El sync hacía
  `$set['metrics.sleep'] = …` y reemplazaba el objeto entero, sin los campos manuales `hrAvg`/`latency`: se perdían en
  silencio. Arreglo: escribir por rutas puntuales (`metrics.sleep.total`…) y test de regresión. Regla: si un objeto
  mezcla orígenes, nunca se reemplaza entero. (bugs.md, Fase A)

- **2026-07-03 — Una fecha imposible podía convertirse en «hoy».** El esquema solo comprobaba el formato
  `YYYY-MM-DD`; `2026-13-40` creaba documento y, como `/latest` ordena por `date` descendente, quedaba el primero y era
  la base de los scores. Arreglo: validar el día de calendario y un rango de años. (bugs.md, Fase A)

- **2026-07-03 — El día por defecto salía de la zona horaria del servidor.** El sync usa la fecha del dispositivo y la
  entrada manual usaba la del proceso: cerca de medianoche, el mismo día real acababa en dos documentos. Arreglo:
  `APP_TIMEZONE` como respaldo y que el front envíe `date`. (bugs.md, Fase A)

- **2026-06-30 — El peso «no llegaba» y sí llegaba.** El Atajo exportaba `weight_body_mass`, pero el normalizador lo
  descartaba en el `default` del `switch`, sin aviso; además estaba mal clasificado como dato solo manual. Se vio
  mirando el payload real. Regla: ante un dato ausente, primero el payload y luego el normalizador. (decisiones.md)

- **2026-06-30 — La gráfica secuestraba el scroll en móvil.** `setPointerCapture` en el `pointerdown` impedía el scroll
  vertical si el gesto empezaba sobre ella. Arreglo: quitar la captura y dejar que el navegador arbitre con
  `touch-action: pan-y` (hook `usePointerScrub`). Lo cazó el revisor. (log.md)

- **2026-06-30 — La TabBar flotaba a media pantalla en la PWA de iOS.** Fallo de WebKit con `position: fixed` +
  `backdrop-filter` cuando el que hace scroll es el body. Arreglo: shell de `100dvh` con el scroll en `<main>`.
  Descartados los trucos de composición, que anulan el blur. (decisiones.md)

- **2026-06-30 — «Instalar app» se perdía el aviso del navegador.** `beforeinstallprompt` se escuchaba al montar Perfil,
  cuando ya había saltado. Arreglo: store global importado en `main.tsx`. (log.md)

- **2026-06-30 — Un test de energía repetía la fórmula del código.** El revisor lo marcó como semi-tautológico: si la
  fórmula está mal, el test también pasa. Regla: el valor esperado se calcula a mano. (decisiones.md, ingesta horaria)

- **2026-06-30 — Las skills no estaban en el servidor.** Se habían instalado en `~/.claude/skills/` del Mac, que no viaja
  con el repo. Pasaron a `.claude/skills/`. Regla: lo que el proyecto necesita, en el repo. (decisiones.md)

- **2026-06-30 — El árbol de trabajo mezclaba cambios de otra sesión.** Al revisar la navegación aparecieron cambios de
  Hoy, del backend y de CLAUDE.md ajenos a la tarea. Regla: `git status` antes de empezar y commitear solo los archivos
  propios. (log.md)

- **2026-06-29 — 502 en `/api` por un nombre repetido.** El nginx del frontend apuntaba a `backend`, nombre que también
  usan otros proyectos en la red compartida del proxy, y Docker resolvía al contenedor equivocado. Arreglo: el nombre
  único `smartpeak-backend` y resolver dinámico. (log.md, despliegue)

- **2026-06-29 — El backend arrancaba antes que Mongo.** `ECONNREFUSED` en el primer despliegue. Arreglo: healthcheck en
  `mongo` y `depends_on: condition: service_healthy`. (log.md, despliegue)

- **2026-06-29 — El typecheck no cubría `scripts/`.** Daba verde sin mirar esa carpeta. Arreglo:
  `tsconfig.scripts.json` encadenado en `typecheck` (después se hizo igual con los tests). (log.md)

- **2026-06-28 — «Cargando tu sesión» infinito, con la revisión aprobada.** Un guard con `useRef` chocaba con el flag
  `cancelled` en el doble montaje de StrictMode. La revisión era estática y no lo podía ver; se confirmó con Chrome
  headless. Regla: un flujo de UI con efectos se prueba en navegador. (log.md)
