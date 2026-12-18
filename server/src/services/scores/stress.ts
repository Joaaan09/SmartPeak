import { clamp, linMap, round } from './helpers.js';
import { zScore } from './baseline.js';
import type {
  Baselines,
  Confidence,
  DayInput,
  StressComponents,
  StressResult,
  StressState,
} from './types.js';

// Estrés (0–100) como PROXY (no lo medimos directamente, lo inferimos). Dos vías:
//
//  A) Con HRV (metrics.hrv.value = rMSSD medio del sueño) + baseline personal
//     suficiente, la HRV es el componente PRINCIPAL: es la medida autonómica en
//     reposo de referencia ("foto matutina"). Signo INVERTIDO respecto al
//     readiness → HRV por DEBAJO de tu baseline = predominio simpático = MÁS
//     estrés autonómico.
//  B) Sin HRV → se cae al proxy clásico por FC (autonómico avg/min + RHR elevada).
//
// Pesos BASE: HRV 0.6 (principal) · autonómico 0.5 · deuda de sueño 0.3 · RHR 0.2.
// Cada componente entra solo si hay dato y al final se RENORMALIZAN los pesos de
// los presentes a suma 1. Sin HRV, los otros tres suman 1.0 y el resultado es
// idéntico al proxy histórico (el fallback por FC queda intacto).
//
// `confidence`: 'proxy' cuando solo hay FC (pura inferencia, la más baja); con HRV
// se gradúa por nº de días de baseline como el resto del motor (cold-start).

const W = { hrv: 0.6, autonomic: 0.5, sleepDebt: 0.3, rhrElev: 0.2 } as const;

interface WeightedComponent {
  value: number;
  weight: number;
}

function toState(score: number): StressState {
  if (score >= 66) return 'high';
  if (score >= 33) return 'moderate';
  return 'low';
}

/** Gradúa la confianza por nº de días de baseline de HRV (mismos umbrales que readiness). */
function toConfidence(hrvN: number): Confidence {
  if (hrvN >= 14) return 'high';
  if (hrvN >= 7) return 'medium';
  return 'low';
}

/**
 * Calcula el estrés proxy del día. `sleepScore` es la calidad de sueño ya
 * calculada (o `null`). Devuelve `null` si no queda ningún componente con dato.
 */
export function computeStress(
  today: DayInput,
  baselines: Baselines,
  sleepScore: number | null,
): StressResult | null {
  const hr = today.metrics?.heartRate;
  const components: StressComponents = {};
  const weighted: WeightedComponent[] = [];

  // --- HRV (PRINCIPAL, si hay dato hoy + baseline): más BAJA vs tu media = más
  //     estrés. Mapeo z-score→estrés INVERSO al del readiness: centrado en 50
  //     (neutro cuando estás en tu baseline) y pendiente 25 puntos por σ, con el
  //     signo cambiado (z<0 → sube). z=-2 (HRV 2σ por debajo) → 100 (máx estrés);
  //     z=+2 (HRV 2σ por encima, buena recuperación) → 0 (mín estrés). ---
  const hrv = today.metrics?.hrv?.value;
  const hasHrv = hrv != null && baselines.hrv.n >= 1;
  if (hasHrv) {
    const z = zScore(hrv, baselines.hrv);
    const hrvStress = clamp(50 - z * 25, 0, 100);
    components.hrv = round(hrvStress, 1);
    weighted.push({ value: hrvStress, weight: W.hrv });
  }

  // --- Autonómico: cuánto se separa la FC media de la de reposo (avg/min) ---
  if (hr?.avg != null && hr.min != null && hr.min > 0) {
    const ratio = hr.avg / hr.min;
    const autonomic = clamp(linMap(ratio, 1.1, 1.8, 0, 100), 0, 100);
    components.autonomic = round(autonomic, 1);
    weighted.push({ value: autonomic, weight: W.autonomic });
  }

  // --- Deuda de sueño: lo contrario a la calidad de sueño ---
  if (sleepScore != null) {
    const sleepDebt = clamp(100 - sleepScore, 0, 100);
    components.sleepDebt = round(sleepDebt, 1);
    weighted.push({ value: sleepDebt, weight: W.sleepDebt });
  }

  // --- RHR elevada vs tu media: por encima de tu baseline = más estrés ---
  if (baselines.rhr.n >= 1 && hr?.min != null) {
    const z = zScore(hr.min, baselines.rhr);
    const rhrElev = clamp(50 + z * 25, 0, 100);
    components.rhrElev = round(rhrElev, 1);
    weighted.push({ value: rhrElev, weight: W.rhrElev });
  }

  if (weighted.length === 0) return null;

  let totalWeight = 0;
  for (const c of weighted) totalWeight += c.weight;
  let acc = 0;
  for (const c of weighted) acc += c.value * (c.weight / totalWeight);

  const score = round(clamp(acc, 0, 100));

  // Con HRV la confianza se gradúa (hay medida autonómica real); sin ella, 'proxy'.
  const confidence: Confidence | 'proxy' = hasHrv ? toConfidence(baselines.hrv.n) : 'proxy';

  return { score, state: toState(score), confidence, components };
}
