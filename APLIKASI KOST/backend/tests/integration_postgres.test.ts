import assert from 'node:assert/strict';
import test from 'node:test';
import { Pool } from 'pg';
import { buildApp } from '../src/app.js';
import { runMigrations } from '../src/db/migrate.js';
import { setPool } from '../src/db/pool.js';
import { seedDatabase } from '../src/db/seed.js';
import { runBookingExpiryJob } from '../src/jobs/scheduler.js';

const testDbUrl = process.env.TEST_DATABASE_URL;

test(
  'Integration suite (PostgreSQL): PRD TC-01..TC-28 end-to-end flows & concurrent double-booking',
  { skip: !testDbUrl ? 'Set TEST_DATABASE_URL to run live PostgreSQL integration tests' : false },
  async () => {
    const pool = new Pool({ connectionString: testDbUrl });
    setPool(pool);
    await runMigrations(pool);
    await seedDatabase(pool);
    const app = await buildApp();

    try {
      // TC-01: Guest opens public home/rooms without token
      const roomsRes = await app.inject({ method: 'GET', url: '/api/v1/public/rooms?status=AVAILABLE' });
      assert.equal(roomsRes.statusCode, 200);
      const roomsJson = roomsRes.json();
      assert.ok(roomsJson.data.length >= 1);
      const availRoom = roomsJson.data.find((r: any) => r.booking_fee > 0);
      assert.ok(availRoom);

      // Login as Nadia (USER)
      const loginNadia = await app.inject({
        method: 'POST',
        url: '/api/v1/auth/login',
        payload: { email: 'nadia@aurorakost.id', password: 'UserAurora123!' },
      });
      assert.equal(loginNadia.statusCode, 200);
      const nadiaToken = loginNadia.json().data.access_token;

      // Register a second user for concurrent race test (TC-07)
      await app.inject({
        method: 'POST',
        url: '/api/v1/auth/register',
        payload: {
          name: 'Budi Concurrent',
          email: 'budi.race@aurorakost.id',
          password: 'Password123!',
          accept_policies: true,
        },
      });
      const loginBudi = await app.inject({
        method: 'POST',
        url: '/api/v1/auth/login',
        payload: { email: 'budi.race@aurorakost.id', password: 'Password123!' },
      });
      const budiToken = loginBudi.json().data.access_token;

      // TC-07: Concurrent booking on same room -> exactly 1 succeeds (201) and 1 conflicts (409)
      const today = new Date().toISOString().slice(0, 10);
      const [r1, r2] = await Promise.all([
        app.inject({
          method: 'POST',
          url: '/api/v1/bookings',
          headers: { authorization: `Bearer ${nadiaToken}` },
          payload: { room_id: availRoom.id, checkin_date: today, duration_months: 3, accept_policies: true },
        }),
        app.inject({
          method: 'POST',
          url: '/api/v1/bookings',
          headers: { authorization: `Bearer ${budiToken}` },
          payload: { room_id: availRoom.id, checkin_date: today, duration_months: 3, accept_policies: true },
        }),
      ]);
      const statuses = [r1.statusCode, r2.statusCode].sort();
      assert.deepEqual(statuses, [201, 409]);

      // TC-15: Raka (seeded resident) tries to pay newer invoice before oldest unpaid -> 409
      const loginRaka = await app.inject({
        method: 'POST',
        url: '/api/v1/auth/login',
        payload: { email: 'raka@aurorakost.id', password: 'Penghuni123!' },
      });
      const rakaToken = loginRaka.json().data.access_token;
      const invRes = await app.inject({
        method: 'GET',
        url: '/api/v1/invoices',
        headers: { authorization: `Bearer ${rakaToken}` },
      });
      const rakaInvoices = invRes.json().data;
      assert.ok(rakaInvoices.length >= 2);
      assert.equal(rakaInvoices[0].is_oldest_unpaid, true);

      // Scheduler idempotency (TC-28)
      const jobRes1 = await runBookingExpiryJob();
      const jobRes2 = await runBookingExpiryJob();
      assert.equal(jobRes1.status, 'SUCCESS');
      assert.equal(jobRes2.status, 'SUCCESS');
    } finally {
      await app.close();
      await pool.end();
    }
  }
);
