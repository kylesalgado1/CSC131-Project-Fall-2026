// Runs with Node's built-in test runner (`npm test` in backend/), like
// server.test.ts.
import assert from 'node:assert/strict';
import { before, describe, it } from 'node:test';
import {
  createLocalJWKSet,
  exportJWK,
  generateKeyPair,
  KeyLike,
  SignJWT,
} from 'jose';
import { bearerToken, keyVerifier, TokenVerifier } from '../auth';
import { buildServer } from '../server';
import { NoLiveConditions } from '../../prediction/providers/live';
import { FakeBaselineProvider } from '../../prediction/providers/fake';

const PROJECT = 'https://example-ref.supabase.co';
const USER_ID = '6f1c2a54-8f0e-4b8e-9d0a-2f3c4b5d6e7f';

let signingKey: KeyLike;
let verifier: TokenVerifier;

before(async () => {
  const pair = await generateKeyPair('ES256');
  signingKey = pair.privateKey;
  const jwk = { ...(await exportJWK(pair.publicKey)), kid: 'k1', alg: 'ES256' };
  verifier = keyVerifier(createLocalJWKSet({ keys: [jwk] }), PROJECT);
});

/** A token shaped like the ones Supabase issues to a signed-in user. */
function token({
  issuer = `${PROJECT}/auth/v1`,
  audience = 'authenticated',
  expiresIn = '1h',
  key = signingKey,
}: {
  issuer?: string;
  audience?: string;
  expiresIn?: string | number;
  key?: KeyLike;
} = {}) {
  return new SignJWT({ email: 'sam@example.com', role: 'authenticated' })
    .setProtectedHeader({ alg: 'ES256', kid: 'k1' })
    .setSubject(USER_ID)
    .setIssuer(issuer)
    .setAudience(audience)
    .setIssuedAt()
    .setExpirationTime(expiresIn)
    .sign(key);
}

const serverWith = (auth?: TokenVerifier) =>
  buildServer({
    providers: {
      baseline: new FakeBaselineProvider(() => 40),
      live: new NoLiveConditions(),
    },
    auth,
  });

const me = (auth: TokenVerifier | undefined, authorization?: string) =>
  serverWith(auth).inject({
    method: 'GET',
    url: '/me',
    headers: authorization ? { authorization } : {},
  });

describe('bearerToken', () => {
  it('reads the token from a Bearer header', () => {
    assert.equal(bearerToken('Bearer abc.def.ghi'), 'abc.def.ghi');
    assert.equal(bearerToken('bearer abc'), 'abc');
  });

  it('ignores missing or other kinds of header', () => {
    assert.equal(bearerToken(undefined), undefined);
    assert.equal(bearerToken('Basic dXNlcjpwYXNz'), undefined);
    assert.equal(bearerToken('Bearer'), undefined);
  });
});

describe('GET /me', () => {
  it('says who is signed in', async () => {
    const res = await me(verifier, `Bearer ${await token()}`);
    assert.equal(res.statusCode, 200);
    assert.deepEqual(res.json(), { id: USER_ID, email: 'sam@example.com' });
  });

  it('asks for a sign-in when there is no token', async () => {
    const res = await me(verifier);
    assert.equal(res.statusCode, 401);
    assert.equal(res.json().error, 'unauthorized');
  });

  it('refuses an expired token', async () => {
    const expired = await token({
      expiresIn: Math.floor(Date.now() / 1000) - 60,
    });
    const res = await me(verifier, `Bearer ${expired}`);
    assert.equal(res.statusCode, 401);
  });

  it('refuses a token from another project or for anonymous visitors', async () => {
    for (const bad of [
      await token({ issuer: 'https://other-ref.supabase.co/auth/v1' }),
      await token({ audience: 'anon' }),
    ]) {
      const res = await me(verifier, `Bearer ${bad}`);
      assert.equal(res.statusCode, 401);
    }
  });

  it('refuses a token signed with some other key', async () => {
    const forged = await token({
      key: (await generateKeyPair('ES256')).privateKey,
    });
    const res = await me(verifier, `Bearer ${forged}`);
    assert.equal(res.statusCode, 401);
  });

  it('refuses something that is not a token at all', async () => {
    const res = await me(verifier, 'Bearer not-a-token');
    assert.equal(res.statusCode, 401);
  });

  it('says accounts are off when the server has no verifier', async () => {
    const res = await me(undefined, `Bearer ${await token()}`);
    assert.equal(res.statusCode, 503);
    assert.equal(res.json().error, 'accounts_unavailable');
  });
});

describe('guests (story 8-2)', () => {
  it('can still ask for a verdict without signing in', async () => {
    const res = await serverWith(verifier).inject({
      method: 'POST',
      url: '/verdict',
      payload: {
        origin: { lat: 38.2383, lng: -122.0402 },
        destination: { lat: 38.5593, lng: -121.4237 },
      },
    });
    assert.equal(res.statusCode, 200);
  });
});

describe('GET /auth/confirmed', () => {
  it('tells the person their email is confirmed, without caching or leaking the address', async () => {
    const res = await serverWith().inject({
      method: 'GET',
      url: '/auth/confirmed',
    });
    assert.equal(res.statusCode, 200);
    assert.match(String(res.headers['content-type']), /^text\/html/);
    assert.equal(res.headers['cache-control'], 'no-store');
    assert.equal(res.headers['referrer-policy'], 'no-referrer');
    assert.match(
      String(res.headers['content-security-policy']),
      /default-src 'none'/,
    );
    assert.match(res.body, /Your email is confirmed/);
    // Clears Supabase's tokens from the address bar.
    assert.match(res.body, /history\.replaceState/);
  });

  it('works when the server has no account settings', async () => {
    const res = await serverWith(undefined).inject({
      method: 'GET',
      url: '/auth/confirmed',
    });
    assert.equal(res.statusCode, 200);
  });
});
