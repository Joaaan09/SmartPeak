# Agentes

Subagentes del proyecto. Un archivo `.md` por agente, con frontmatter:

```markdown
---
name: nombre-del-agente
description: cuándo usar este agente (lo lee el orquestador para decidir)
tools: Read, Edit, Bash   # opcional; por defecto hereda todas
model: sonnet             # opcional
---

Instrucciones / system prompt del agente.
```

Agentes base: `explorador` (solo lectura, investigación), `ejecutor` (implementa subtareas),
`revisor` (verifica adversarialmente). Los tres se activan **solo con autorización explícita**
(ver [CLAUDE.md](../../CLAUDE.md) §8) y por separado: la escala de modos va de Modo Directo a ecosistema
completo pasando por «Directo + `revisor`» o «Directo + `explorador`».

**Las herramientas recortadas son parte del diseño**, no un descuido: el `explorador` no puede escribir y el
`revisor` no puede editar código. Un revisor con `Edit` acaba arreglando en silencio lo que debía reportar, y
entonces nadie se entera de que hubo un fallo.

**Lo propio de SmartPeak** está en: fuentes de verdad (explorador), restricciones duras (ejecutor), riesgos y
severidad (revisor). Un incidente real nuevo se añade ahí, además de en `.progreso/lecciones.md`. Si algún día hay
más usuarios que el dueño, sube la severidad del revisor.

⚠️ **Revísalos cuando cambie el stack o la arquitectura.** Es el fallo más silencioso de este arnés: agentes que
siguen describiendo el proyecto de hace tres meses y mandan al ejecutor a respetar reglas muertas.

Agentes especializados: créalos **cuando una tarea concreta los pida**, no antes. Un agente que no se usa es
contexto muerto que alguien tendrá que leer y mantener. Ideas aparcadas: `revisor-diseno` (cumplimiento de DESIGN.md)
y `optimizador-ia` (CLAUDE.md §4).
