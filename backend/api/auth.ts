import {
  createRemoteJWKSet,
  errors as joseErrors,
  JWTVerifyGetKey,
  jwtVerify,
} from 'jose';

/** Who a signed-in request belongs to. */
export interface AuthUser {
  /** Supabase's user id, a UUID. */
  id: string;
  email?: string;
}

/** Checks a Supabase access token and says whose it is. */
export interface TokenVerifier {
  verify(token: string): Promise<AuthUser>;
}

/** The token is missing, expired, forged, or for another project. */
export class InvalidTokenError extends Error {
  constructor(message = 'Sign in again.') {
    super(message);
    this.name = 'InvalidTokenError';
  }
}

/**
 * Verifies tokens against the given public keys. Supabase signs access tokens
 * for signed-in users with audience "authenticated", so a token issued to an
 * anonymous visitor or another project is refused.
 */
export function keyVerifier(
  keys: JWTVerifyGetKey,
  projectUrl: string,
): TokenVerifier {
  const issuer = `${projectUrl.replace(/\/+$/, '')}/auth/v1`;
  return {
    async verify(token) {
      try {
        const { payload } = await jwtVerify(token, keys, {
          issuer,
          audience: 'authenticated',
        });
        if (typeof payload.sub !== 'string') {
          throw new InvalidTokenError();
        }
        return {
          id: payload.sub,
          email: typeof payload.email === 'string' ? payload.email : undefined,
        };
      } catch (error) {
        // A bad token is the caller's problem; anything else (such as the key
        // server being down) is ours and should surface as a 500.
        if (
          error instanceof joseErrors.JOSEError &&
          !(error instanceof joseErrors.JWKSTimeout)
        ) {
          throw new InvalidTokenError();
        }
        throw error;
      }
    },
  };
}

/**
 * Verifies tokens with the project's published signing keys, so the server
 * needs no secret. jose fetches the keys once and refetches when Supabase
 * rotates them.
 */
export const supabaseVerifier = (projectUrl: string): TokenVerifier =>
  keyVerifier(
    createRemoteJWKSet(
      new URL(
        `${projectUrl.replace(/\/+$/, '')}/auth/v1/.well-known/jwks.json`,
      ),
    ),
    projectUrl,
  );

/** The token from an "Authorization: Bearer ..." header, if there is one. */
export function bearerToken(header: string | undefined): string | undefined {
  const match = header?.match(/^Bearer\s+(\S+)$/i);
  return match?.[1];
}
