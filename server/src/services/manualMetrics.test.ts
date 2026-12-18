import { test, before, after, beforeEach } from 'node:test';
import assert from 'node:assert/strict';
import mongoose from 'mongoose';
import { MongoMemoryServer } from 'mongodb-memory-server';

import { saveManualMetrics } from './manualMetrics.js';
import { DailyMetrics } from '../models/DailyMetrics.js';
import { manualMetricsSchema } from '../validation/metrics.schema.js';
import { env } from '../config/env.js';

// Suite de la entrada MANUAL de biometría por teclado.
// Usa mongodb-memory-server (Mongo efímero en RAM), igual que el test del sync.

let mongod: MongoMemoryServer;
const userId = new mongoose.Types.ObjectId().toString();

before(async () => {
  mongod = await MongoMemoryServer.create();
  await mongoose.connect(mongod.getUri());
});

after(async () => {
  await mongoose.disconnect();
  await mongod.stop();
});

beforeEach(async () => {
  await DailyMetrics.deleteMany({});
});

// Helper: lee el doc de un día como objeto plano (lean).
async function getDay(date: string): Promise<Record<string, any> | null> {
  return DailyMetrics.findOne({ userId, date }).lean();
}

// Día "YYYY-MM-DD" en la zona de la app (misma derivación que el servicio, para
// comparar el default): Intl 'en-CA' + env.APP_TIMEZONE.
function todayLocalDate(): string {
  return new Intl.DateTimeFormat('en-CA', { timeZone: env.APP_TIMEZONE }).format(new Date());
}

test('día nuevo: hrv manual se persiste como { value, source: manual }', async () => {
  await saveManualMetrics(userId, { date: '2026-06-24', hrv: 62 });

  const doc = await getDay('2026-06-24');
  assert.ok(doc, 'debe existir el documento del día');
  assert.equal(doc!.metrics.hrv.value, 62, 'value guardado');
  assert.equal(doc!.metrics.hrv.source, 'manual', 'source = manual');
  // Un único documento del día (no se duplica).
  const count = await DailyMetrics.countDocuments({ userId, date: '2026-06-24' });
  assert.equal(count, 1, 'un único documento del día');
});

test('merge: el PATCH manual NO pisa las métricas del sync (steps)', async () => {
  // Día sembrado con métricas del sync (steps).
  await DailyMetrics.create({
    userId,
    date: '2026-06-24',
    metrics: { steps: { qty: 5000, source: 'KSIX Ring' } },
  });

  await saveManualMetrics(userId, { date: '2026-06-24', hrv: 58 });

  const doc = await getDay('2026-06-24');
  assert.equal(doc!.metrics.steps.qty, 5000, 'steps del sync intactos');
  assert.equal(doc!.metrics.steps.source, 'KSIX Ring', 'source del sync intacto');
  assert.equal(doc!.metrics.hrv.value, 58, 'hrv manual añadido');
  assert.equal(doc!.metrics.hrv.source, 'manual', 'source = manual');
});

test('sleep: hrAvg/latency por ruta puntual NO borran el resto de metrics.sleep', async () => {
  // Día con sueño previo del sync (total + source), sin hrAvg/latency.
  await DailyMetrics.create({
    userId,
    date: '2026-06-24',
    metrics: { sleep: { total: 7.5, deep: 1.2, source: 'KSIX Ring' } },
  });

  await saveManualMetrics(userId, { date: '2026-06-24', sleepHrAvg: 54, sleepLatency: 12 });

  const doc = await getDay('2026-06-24');
  const sleep = doc!.metrics.sleep;
  // Lo previo sigue…
  assert.equal(sleep.total, 7.5, 'sleep.total intacto');
  assert.equal(sleep.deep, 1.2, 'sleep.deep intacto');
  assert.equal(sleep.source, 'KSIX Ring', 'sleep.source intacto');
  // …y se añaden los campos manuales.
  assert.equal(sleep.hrAvg, 54, 'sleep.hrAvg añadido');
  assert.equal(sleep.latency, 12, 'sleep.latency añadido');
});

test('varias métricas a la vez (spo2, temperature, weight) con source manual', async () => {
  await saveManualMetrics(userId, {
    date: '2026-06-24',
    spo2: 98,
    temperature: 36.6,
    weight: 82.4,
  });

  const doc = await getDay('2026-06-24');
  const m = doc!.metrics;
  assert.equal(m.spo2.value, 98);
  assert.equal(m.spo2.source, 'manual');
  assert.equal(m.temperature.value, 36.6);
  assert.equal(m.temperature.source, 'manual');
  assert.equal(m.weight.kg, 82.4);
  assert.equal(m.weight.source, 'manual');
});

test('date por defecto = hoy (formato YYYY-MM-DD)', async () => {
  const doc = await saveManualMetrics(userId, { hrv: 60 });

  const today = todayLocalDate();
  assert.match(today, /^\d{4}-\d{2}-\d{2}$/, 'el helper produce YYYY-MM-DD');
  assert.equal(doc!.date, today, 'el día por defecto es hoy (local)');
  // Se lee por ese mismo día.
  const stored = await getDay(today);
  assert.equal(stored!.metrics.hrv.value, 60);
});

test('validación: body sin ninguna métrica es inválido (=> 400 vía errorHandler)', () => {
  // Sin campos.
  assert.equal(manualMetricsSchema.safeParse({}).success, false, 'body vacío inválido');
  // Solo `date`, sin métrica.
  assert.equal(
    manualMetricsSchema.safeParse({ date: '2026-06-24' }).success,
    false,
    'solo date es inválido',
  );
  // Con una métrica sí es válido.
  assert.equal(manualMetricsSchema.safeParse({ hrv: 60 }).success, true, 'una métrica basta');
});

test('validación: rangos fuera de rango se rechazan', () => {
  assert.equal(manualMetricsSchema.safeParse({ hrv: 0 }).success, false, 'hrv >= 1');
  assert.equal(manualMetricsSchema.safeParse({ spo2: 101 }).success, false, 'spo2 <= 100');
  assert.equal(manualMetricsSchema.safeParse({ spo2: 69 }).success, false, 'spo2 >= 70');
  assert.equal(manualMetricsSchema.safeParse({ temperature: 46 }).success, false, 'temp <= 45');
  assert.equal(manualMetricsSchema.safeParse({ weight: 0 }).success, false, 'weight > 0');
  assert.equal(
    manualMetricsSchema.safeParse({ sleepLatency: -1 }).success,
    false,
    'sleepLatency >= 0',
  );
  // Límites válidos.
  assert.equal(manualMetricsSchema.safeParse({ spo2: 100 }).success, true, 'spo2 = 100 ok');
  assert.equal(manualMetricsSchema.safeParse({ spo2: 70 }).success, true, 'spo2 = 70 ok');
  assert.equal(manualMetricsSchema.safeParse({ hrv: 1 }).success, true, 'hrv = 1 ok');
  assert.equal(
    manualMetricsSchema.safeParse({ sleepLatency: 0 }).success,
    true,
    'sleepLatency = 0 ok',
  );
});

test('validación: date con fecha imposible se rechaza; fecha real pasa', () => {
  // Formato válido pero día de calendario imposible: deben fallar.
  assert.equal(
    manualMetricsSchema.safeParse({ date: '2026-13-40', hrv: 60 }).success,
    false,
    'mes/día imposibles',
  );
  assert.equal(
    manualMetricsSchema.safeParse({ date: '2026-02-30', hrv: 60 }).success,
    false,
    '30 de febrero no existe',
  );
  assert.equal(
    manualMetricsSchema.safeParse({ date: '0000-00-00', hrv: 60 }).success,
    false,
    'ceros / fuera de rango de años',
  );
  // Fecha real y en rango: pasa.
  assert.equal(
    manualMetricsSchema.safeParse({ date: '2026-07-03', hrv: 60 }).success,
    true,
    'fecha de calendario real',
  );
});

test('source siempre manual y re-PATCH sobrescribe (manual gana)', async () => {
  await saveManualMetrics(userId, { date: '2026-06-24', hrv: 50 });
  await saveManualMetrics(userId, { date: '2026-06-24', hrv: 70 });

  const doc = await getDay('2026-06-24');
  assert.equal(doc!.metrics.hrv.value, 70, 'el último valor manual gana');
  assert.equal(doc!.metrics.hrv.source, 'manual', 'source sigue siendo manual');
  const count = await DailyMetrics.countDocuments({ userId, date: '2026-06-24' });
  assert.equal(count, 1, 'un único documento del día');
});
