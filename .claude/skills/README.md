# Skills

Skills del proyecto: capacidades reutilizables que se invocan con `/<nombre-skill>`.

Cada skill es una carpeta con un `SKILL.md`:

```
.claude/skills/
  mi-skill/
    SKILL.md        # frontmatter (name, description) + instrucciones
    ...             # scripts/recursos auxiliares opcionales
```

Frontmatter mínimo de `SKILL.md`:

```markdown
---
name: mi-skill
description: qué hace y cuándo usarla
---

Pasos / instrucciones de la skill.
```

Ideas de skills para SmartPeak (crear cuando hagan falta):

- `nuevo-widget` — scaffolding de un widget del dashboard `Hoy` siguiendo los tamaños y
  tokens de [DESIGN.md](../../DESIGN.md) §5.
- `checklist-pr-ui` — ejecuta el checklist final de DESIGN.md sobre el diff actual.

> **Desde el 29/10/2026 quedan solo 2** (`emil-design-eng`, `review-animations`): el resto se quitó para ahorrar tokens y
> porque proponían líneas de diseño ajenas a la del proyecto. Son opcionales y mandan menos que
> [DESIGN.md](../../DESIGN.md).
