import { DailyMetrics, type DailyMetricsDoc } from '../models/DailyMetrics.js';
import type { ManualMetricsInput } from '../validation/metrics.schema.js';
import { env } from '../config/env.js';

// Entrada MANUAL de biometría por teclado. El usuario teclea valores que el sync
// no captura (o quiere corregir): aquí "manual gana" SIEMPRE (el usuario manda).
// Persistimos por RUTA PUNTUAL —no reemplazando el objeto padre— para no pisar el
// resto del día: ni las métricas del sync, ni el resto del subobjeto `sleep`.

// Día "YYYY-MM-DD" de HOY en la zona horaria de la app (APP_TIMEZONE), no en la del
// proceso del server (que puede ser UTC y provocar off-by-one cerca de medianoche).
// Intl con locale 'en-CA' formatea la fecha como "YYYY-MM-DD". OJO: el default es
// solo fallback; el front debe enviar `date` explícito (fecha local del dispositivo,
// como el sync).
function todayLocalDate(): string {
  return new Intl.DateTimeFormat('en-CA', { timeZone: env.APP_TIMEZONE }).format(new Date());
}

// Upserta las métricas manuales del día en un ÚNICO findOneAndUpdate (atómico, un
// solo round-trip). Cada campo presente se escribe con `$set` de su ruta puntual; el
// resto del documento queda intacto. Devuelve el DailyMetrics ya actualizado
// (`{ new: true }`) o null si no se pudo obtener.
export async function saveManualMetrics(
  userId: string,
  input: ManualMetricsInput,
): Promise<DailyMetricsDoc | null> {
  const date = input.date ?? todayLocalDate();

  // $set dinámico por ruta puntual. Convención de `source`: literal 'manual'.
  const set: Record<string, unknown> = {};
  if (input.hrv !== undefined) set['metrics.hrv'] = { value: input.hrv, source: 'manual' };
  if (input.spo2 !== undefined) set['metrics.spo2'] = { value: input.spo2, source: 'manual' };
  if (input.temperature !== undefined) {
    set['metrics.temperature'] = { value: input.temperature, source: 'manual' };
  }
  if (input.weight !== undefined) set['metrics.weight'] = { kg: input.weight, source: 'manual' };
  // Sueño: rutas PUNTUALES para no borrar el resto de `metrics.sleep` (total, fases…).
  if (input.sleepHrAvg !== undefined) set['metrics.sleep.hrAvg'] = input.sleepHrAvg;
  if (input.sleepLatency !== undefined) set['metrics.sleep.latency'] = input.sleepLatency;

  return DailyMetrics.findOneAndUpdate(
    { userId, date },
    { $set: set, $setOnInsert: { userId, date } },
    { new: true, upsert: true },
  );
}
