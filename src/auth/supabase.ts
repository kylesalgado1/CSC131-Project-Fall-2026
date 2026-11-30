import AsyncStorage from '@react-native-async-storage/async-storage';
import { createClient, SupabaseClient } from '@supabase/supabase-js';
import { AppState } from 'react-native';
import { Account, AccountError, AccountService } from './accounts';

type Auth = SupabaseClient['auth'];

interface SupabaseFailure {
  code?: string;
  status?: number;
  message?: string;
}

/** Supabase's error codes, in words a person can act on. */
const MESSAGES: Record<string, string> = {
  invalid_credentials: 'That email and password do not match an account.',
  email_not_confirmed:
    'Confirm your email first: open the link we sent, then sign in.',
  user_already_exists: 'An account with that email already exists. Sign in.',
  email_exists: 'An account with that email already exists. Sign in.',
  weak_password: 'Choose a longer password.',
  email_address_invalid: 'Check the email address.',
  validation_failed: 'Check the email address and password.',
  over_email_send_rate_limit:
    'Too many emails were sent. Wait a few minutes and try again.',
  over_request_rate_limit: 'Too many tries. Wait a minute and try again.',
  otp_expired: 'That code is wrong or has expired. Ask for a new one.',
  same_password: 'Choose a password you have not used here before.',
  signup_disabled: 'New accounts are turned off for now.',
  // Supabase's built-in sender refusing an address outside the team.
  email_address_not_authorized:
    'We could not send an email to that address. Try again later.',
};

/**
 * When the mail service fails, Supabase answers with a general server error,
 * so only its message tells this apart.
 */
const EMAIL_FAILURES: Array<[RegExp, string]> = [
  [
    /error sending confirmation (e-?)?mail/i,
    'We could not send the confirmation email. Try again later.',
  ],
  [
    /error sending recovery (e-?)?mail/i,
    'We could not send the password reset email. Try again later.',
  ],
];

/** Turns a Supabase failure into one the screen can show. */
export function accountError(error: SupabaseFailure): AccountError {
  const known =
    (error.code ? MESSAGES[error.code] : undefined) ??
    EMAIL_FAILURES.find(([text]) => text.test(error.message ?? ''))?.[1];
  if (known) {
    return new AccountError(known, error.code);
  }
  // supabase-js reports a failed request (no connection) as status 0.
  if (!error.status) {
    return new AccountError(
      'Could not reach the account server. Check your connection.',
    );
  }
  return new AccountError('Something went wrong. Try again in a moment.');
}

const toAccount = (
  user: { id: string; email?: string } | null | undefined,
): Account | undefined =>
  user ? { id: user.id, email: user.email } : undefined;

async function check<T extends { error: SupabaseFailure | null }>(
  call: Promise<T>,
): Promise<T> {
  const result = await call;
  if (result.error) {
    throw accountError(result.error);
  }
  return result;
}

/** Accounts backed by a Supabase client's auth API. */
export function supabaseAccounts(auth: Auth): AccountService {
  // Kept here, not on the screen, so closing the Account section part way
  // through a reset does not lose it.
  let resetting: string | undefined;
  return {
    async current() {
      // The saved session, read from the phone. Supabase refreshes it when
      // it is about to expire.
      const { data } = await auth.getSession();
      return toAccount(data.session?.user);
    },
    onChange(listener) {
      const { data } = auth.onAuthStateChange((_event, session) => {
        if (!session) {
          resetting = undefined;
        }
        listener(toAccount(session?.user));
      });
      return () => data.subscription.unsubscribe();
    },
    async signIn(email, password) {
      await check(auth.signInWithPassword({ email: email.trim(), password }));
    },
    async signUp(email, password) {
      const { data } = await check(
        auth.signUp({ email: email.trim(), password }),
      );
      return data.session ? 'signed_in' : 'confirm_email';
    },
    async resendConfirmation(email) {
      await check(auth.resend({ type: 'signup', email: email.trim() }));
    },
    async signOut() {
      await check(auth.signOut());
      resetting = undefined;
    },
    async sendResetCode(email) {
      await check(auth.resetPasswordForEmail(email.trim()));
    },
    async verifyResetCode(email, code) {
      await check(
        auth.verifyOtp({
          email: email.trim(),
          token: code.trim(),
          type: 'recovery',
        }),
      );
      resetting = email.trim();
    },
    async setNewPassword(password) {
      await check(auth.updateUser({ password }));
      resetting = undefined;
    },
    pendingReset: () => resetting,
    async accessToken() {
      const { data } = await auth.getSession();
      return data.session?.access_token;
    },
  };
}

let accounts: AccountService | null | undefined;

/**
 * The app's accounts, or undefined when this build has no Supabase project
 * (EXPO_PUBLIC_SUPABASE_URL and EXPO_PUBLIC_SUPABASE_KEY). The app works the
 * same without one, just with no sign-in.
 */
export function defaultAccounts(): AccountService | undefined {
  if (accounts === undefined) {
    const url = process.env.EXPO_PUBLIC_SUPABASE_URL;
    const key = process.env.EXPO_PUBLIC_SUPABASE_KEY;
    if (!url || !key) {
      accounts = null;
    } else {
      const client = createClient(url, key, {
        auth: {
          storage: AsyncStorage,
          persistSession: true,
          autoRefreshToken: true,
          // There are no sign-in links to read: password resets use a code.
          detectSessionInUrl: false,
        },
      });
      // Refresh the session only while the app is on screen, as Supabase
      // recommends for React Native.
      AppState.addEventListener('change', state => {
        if (state === 'active') {
          client.auth.startAutoRefresh();
        } else {
          client.auth.stopAutoRefresh();
        }
      });
      accounts = supabaseAccounts(client.auth);
    }
  }
  return accounts ?? undefined;
}
