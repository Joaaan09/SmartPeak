import { z } from 'zod';

// Validación de la entrada MANUAL de biometría (PATCH /api/metrics/manual).
// Todos los campos son opcionales, pero se EXIGE al menos una métrica presente.
// `date`: "YYYY-MM-DD" (misma convención que el resto del sistema); si falta, el
// servicio usa el día actual. Los rangos "sanos" descartan valores absurdos, no
// pretenden ser fisiológicamente estrictos.

// Campos de métrica (todo menos `date`): sirven para exigir que llegue al menos uno.
const METRIC_FIELDS = [
  'hrv',
  'spo2',
  'temperature',
  'sleepHrAvg',
  'sleepLatency',
  'weight',
] as const;

// Verifica que un string "YYYY-MM-DD" (formato ya garantizado por la regex previa)
// es un día de CALENDARIO real: descarta meses/días imposibles (2026-13-40,
// 2026-02-30, 0000-00-00) mediante round-trip por Date.UTC, y exige un rango de
// años sano. Así no entran documentos basura que además envenenarían GET /latest
// (que ordena por `date:-1`).
function isRealCalendarDate(value: string): boolean {
  const parts = value.split('-');
  if (parts.length !== 3) return false;
  const y = Number(parts[0]);
  const m = Number(parts[1]);
  const d = Number(parts[2]);
  if (!Number.isInteger(y) || !Number.isInteger(m) || !Number.isInteger(d)) return false;
  if (y < 2020 || y > 2100) return false;
  const dt = new Date(Date.UTC(y, m - 1, d));
  return dt.getUTCFullYear() === y && dt.getUTCMonth() === m - 1 && dt.getUTCDate() === d;
}

export const manualMetricsSchema = z
  .object({
    date: z
      .string()
      .regex(/^\d{4}-\d{2}-\d{2}$/, 'La fecha debe tener formato YYYY-MM-DD')
      .refine(isRealCalendarDate, 'La fecha no es un día de calendario válido (años 2020–2100)')
      .optional(),
    hrv: z.number().min(1, 'La HRV debe ser al menos 1').optional(), // rMSSD, ms
    spo2: z
      .number()
      .min(70, 'La SpO2 debe estar entre 70 y 100')
      .max(100, 'La SpO2 debe estar entre 70 y 100')
      .optional(), // %
    temperature: z
      .number()
      .min(30)
      .max(45, 'La temperatura debe estar entre 30 y 45 °C')
      .optional(), // °C
    sleepHrAvg: z.number().positive('La FC del sueño debe ser mayor que 0').optional(), // bpm
    sleepLatency: z.number().min(0, 'La latencia no puede ser negativa').optional(), // minutos
    weight: z.number().positive('El peso debe ser mayor que 0').optional(), // kg
  })
  .refine((data) => METRIC_FIELDS.some((key) => data[key] !== undefined), {
    message: 'Debes enviar al menos una métrica',
  });

export type ManualMetricsInput = z.infer<typeof manualMetricsSchema>;
