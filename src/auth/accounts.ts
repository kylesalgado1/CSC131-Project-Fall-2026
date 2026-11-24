/** The signed-in user, as the screen needs it. */
export interface Account {
  id: string;
  email?: string;
}

/**
 * Signing up, in and out, and resetting a password. The screen only talks to
 * this, so tests can use a fake instead of Supabase.
 */
export interface AccountService {
  /** Who is signed in now, from the session saved on the phone. */
  current(): Promise<Account | undefined>;
  /** Calls back whenever someone signs in or out. Returns a stop function. */
  onChange(listener: (account: Account | undefined) => void): () => void;
  signIn(email: string, password: string): Promise<void>;
  /**
   * "confirm_email" means the project asks new users to confirm their email
   * before they can sign in.
   */
  signUp(
    email: string,
    password: string,
  ): Promise<'signed_in' | 'confirm_email'>;
  signOut(): Promise<void>;
  /** Emails a one-time code for choosing a new password. */
  sendResetCode(email: string): Promise<void>;
  /** Checks the emailed code, then sets the new password and signs in. */
  resetPassword(email: string, code: string, password: string): Promise<void>;
  /** The token that proves who is signed in, for calls to our backend. */
  accessToken(): Promise<string | undefined>;
}

/** A failure the screen can show as it is. */
export class AccountError extends Error {
  constructor(message: string) {
    super(message);
    this.name = 'AccountError';
  }
}

/** Supabase's own minimum, unless the project raises it. */
export const MIN_PASSWORD_LENGTH = 6;
