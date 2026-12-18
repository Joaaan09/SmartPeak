import { test, before, after, beforeEach } from 'node:test';
import assert from 'node:assert/strict';
import mongoose from 'mongoose';
import { MongoMemoryServer } from 'mongodb-memory-server';
import request from 'supertest';

import { createApp } from '../app.js';
import { DailyMetrics } from '../models/DailyMetrics.js';
import { signAccessToken } from '../utils/jwt.js';

// Test de INTEGRACIÓN del endpoint HTTP real PATCH /api/metrics/manual.
// Monta la app de Express y usa mongodb-memory-server (Mongo efímero en RAM),
// igual que el resto de suites. Cubre: 401 sin token, 400 con body inválido
// (mapeo ZodError -> 400 del errorHandler) y 200 con persistencia.

let mongod: MongoMemoryServer;
const app = createApp();
const userId = new mongoose.Types.ObjectId().toString();
// JWT firmado con el mismo secreto/util que verifica requireAuth.
const token = signAccessToken(userId);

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

test('PATCH /api/metrics/manual sin token -> 401', async () => {
  const res = await request(app).patch('/api/metrics/manual').send({ hrv: 60 });
  assert.equal(res.status, 401, 'sin Bearer token responde 401');
});

test('PATCH /api/metrics/manual con body inválido -> 400 (ZodError mapeado)', async () => {
  // Body sin ninguna métrica: la validación Zod falla y el errorHandler lo mapea a 400.
  const res = await request(app)
    .patch('/api/metrics/manual')
    .set('Authorization', `Bearer ${token}`)
    .send({});
  assert.equal(res.status, 400, 'body inválido responde 400');
  assert.equal(res.body.message, 'Datos inválidos', 'mensaje del errorHandler para ZodError');
  assert.ok(res.body.errors, 'incluye el mapa de errores por campo');
});

test('PATCH /api/metrics/manual con date imposible -> 400', async () => {
  const res = await request(app)
    .patch('/api/metrics/manual')
    .set('Authorization', `Bearer ${token}`)
    .send({ date: '2026-02-30', hrv: 60 });
  assert.equal(res.status, 400, 'fecha de calendario imposible responde 400');
});

test('PATCH /api/metrics/manual con body válido -> 200 y persiste', async () => {
  const res = await request(app)
    .patch('/api/metrics/manual')
    .set('Authorization', `Bearer ${token}`)
    .send({ date: '2026-07-03', hrv: 62, spo2: 98 });

  assert.equal(res.status, 200, 'body válido responde 200');
  assert.equal(res.body.dailyMetrics.metrics.hrv.value, 62, 'hrv en la respuesta');
  assert.equal(res.body.dailyMetrics.metrics.hrv.source, 'manual', 'source = manual');

  // Persistencia real en la BD.
  const doc = (await DailyMetrics.findOne({ userId, date: '2026-07-03' }).lean()) as Record<
    string,
    any
  > | null;
  assert.ok(doc, 'el documento del día se persistió');
  assert.equal(doc!.metrics.hrv.value, 62, 'hrv persistido');
  assert.equal(doc!.metrics.spo2.value, 98, 'spo2 persistido');
});
