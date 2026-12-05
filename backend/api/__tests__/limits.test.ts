// Runs with Node's built-in test runner (`npm test` in backend/), like
// server.test.ts.
import assert from 'node:assert/strict';
import { describe, it } from 'node:test';
import { buildServer, RequestLimits } from '../server';
import { NoLiveConditions } from '../../prediction/providers/live';
import { FakeBaselineProvider } from '../../prediction/providers/fake';

const trip = {
  origin: { lat: 38.2383, lng: -122.0402 },
  destination: { lat: 38.5593, lng: -121.4237 },
};

const serverWith = (limits: RequestLimits | false, trustProxy?: number) =>
  buildServer({
    providers: {
      baseline: new FakeBaselineProvider(() => 40),
      live: new NoLiveConditions(),
    },
    limits,
    trustProxy,
  });

type App = ReturnType<typeof serverWith>;

/** Sends `count` requests and returns their status codes. */
async function statuses(
  count: number,
  send: (i: number) => Promise<{ statusCode: number }>,
): Promise<number[]> {
  const codes: number[] = [];
  for (let i = 0; i < count; i++) {
    codes.push((await send(i)).statusCode);
  }
  return codes;
}

const verdict = (app: App) =>
  app.inject({ method: 'POST', url: '/verdict', payload: trip });

/** A request that reached the server through one proxy at 10.0.0.1. */
const viaProxy = (app: App, forwardedFor: string) =>
  app.inject({
    method: 'GET',
    url: '/auth/confirmed',
    remoteAddress: '10.0.0.1',
    headers: { 'x-forwarded-for': forwardedFor },
  });

describe('rate limits', () => {
  it('turns away a caller asking for too many verdicts, and says when to retry', async () => {
    const app = serverWith({ perMinute: 100, verdictPerMinute: 2 });
    assert.deepEqual(await statuses(2, () => verdict(app)), [200, 200]);

    const res = await verdict(app);
    assert.equal(res.statusCode, 429);
    assert.equal(res.json().error, 'rate_limited');
    assert.ok(Number(res.headers['retry-after']) > 0);
  });

  it('applies the general limit to other routes', async () => {
    const app = serverWith({ perMinute: 3, verdictPerMinute: 3 });
    const codes = await statuses(4, () =>
      app.inject({ method: 'GET', url: '/auth/confirmed' }),
    );
    assert.deepEqual(codes, [200, 200, 200, 429]);
  });

  it('applies the general limit to the route geometry too', async () => {
    const app = serverWith({ perMinute: 2, verdictPerMinute: 2 });
    const codes = await statuses(3, () =>
      app.inject({ method: 'POST', url: '/route', payload: trip }),
    );
    // No path provider here, so the first two say so; the third is turned
    // away before it gets that far.
    assert.deepEqual(codes, [503, 503, 429]);
  });

  it('never limits the health check, which Render polls', async () => {
    const app = serverWith({ perMinute: 1, verdictPerMinute: 1 });
    const codes = await statuses(5, () =>
      app.inject({ method: 'GET', url: '/health' }),
    );
    assert.deepEqual(codes, [200, 200, 200, 200, 200]);
  });

  it('can be turned off', async () => {
    const app = serverWith(false);
    assert.deepEqual(
      await statuses(5, () => verdict(app)),
      [200, 200, 200, 200, 200],
    );
  });
});

describe('caller addresses behind a proxy', () => {
  it('cannot be dodged by sending a made-up address', async () => {
    const app = serverWith({ perMinute: 2, verdictPerMinute: 2 }, 1);
    // The real caller is 203.0.113.9, added by the proxy; the rest is made up.
    const codes = await statuses(3, i =>
      viaProxy(app, `198.51.100.${i}, 203.0.113.9`),
    );
    assert.deepEqual(codes, [200, 200, 429]);
  });

  it('gives each real caller their own limit', async () => {
    const app = serverWith({ perMinute: 1, verdictPerMinute: 1 }, 1);
    assert.equal((await viaProxy(app, '203.0.113.9')).statusCode, 200);
    assert.equal((await viaProxy(app, '203.0.113.10')).statusCode, 200);
    assert.equal((await viaProxy(app, '203.0.113.9')).statusCode, 429);
  });

  it('finds the caller behind three proxies, as measured on Render', async () => {
    const app = serverWith({ perMinute: 2, verdictPerMinute: 2 }, 3);
    // The proxies' addresses change from request to request; the caller
    // (203.0.113.9) does not, whatever they put in front.
    const codes = await statuses(3, i =>
      viaProxy(
        app,
        `${
          i === 1 ? '198.51.100.1, ' : ''
        }203.0.113.9, 172.68.0.${i}, 10.1.0.${i}`,
      ),
    );
    assert.deepEqual(codes, [200, 200, 429]);
  });

  it('ignores the header when no proxy is trusted', async () => {
    const app = serverWith({ perMinute: 1, verdictPerMinute: 1 });
    assert.equal((await viaProxy(app, '203.0.113.9')).statusCode, 200);
    assert.equal((await viaProxy(app, '203.0.113.10')).statusCode, 429);
  });
});
