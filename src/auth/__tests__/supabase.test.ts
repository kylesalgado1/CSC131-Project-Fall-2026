import { SupabaseClient } from '@supabase/supabase-js';
import { AccountError } from '../accounts';
import { accountError, supabaseAccounts } from '../supabase';

type Auth = SupabaseClient['auth'];

const user = { id: 'u1', email: 'sam@example.com' };
const session = { user, access_token: 'jwt' };
const ok = (data: unknown = {}) => Promise.resolve({ data, error: null });
const failed = (error: { code?: string; status?: number }) =>
  Promise.resolve({ data: {}, error });

/** Just enough of supabase-js's auth API, recording each call. */
function fakeAuth(over: Record<string, jest.Mock> = {}) {
  const unsubscribe = jest.fn();
  const auth = {
    getSession: jest.fn(() => ok({ session })),
    onAuthStateChange: jest.fn(() => ({
      data: { subscription: { unsubscribe } },
    })),
    signInWithPassword: jest.fn(() => ok({ session })),
    signUp: jest.fn(() => ok({ session, user })),
    signOut: jest.fn(() => ok()),
    resetPasswordForEmail: jest.fn(() => ok()),
    verifyOtp: jest.fn(() => ok({ session })),
    updateUser: jest.fn(() => ok({ user })),
    ...over,
  };
  return {
    auth,
    unsubscribe,
    accounts: supabaseAccounts(auth as unknown as Auth),
  };
}

describe('supabaseAccounts', () => {
  it('reads who is signed in, and their token, from the saved session', async () => {
    const { accounts } = fakeAuth();
    await expect(accounts.current()).resolves.toEqual(user);
    await expect(accounts.accessToken()).resolves.toBe('jwt');
  });

  it('says no one is signed in when there is no session', async () => {
    const { accounts } = fakeAuth({
      getSession: jest.fn(() => ok({ session: null })),
    });
    await expect(accounts.current()).resolves.toBeUndefined();
    await expect(accounts.accessToken()).resolves.toBeUndefined();
  });

  it('passes sign-ins and sign-outs on, and can stop listening', () => {
    const { auth, accounts, unsubscribe } = fakeAuth();
    const listener = jest.fn();
    const stop = accounts.onChange(listener);
    const callback = (auth.onAuthStateChange.mock.calls[0] as unknown[])[0] as (
      event: string,
      next: unknown,
    ) => void;

    callback('SIGNED_IN', session);
    callback('SIGNED_OUT', null);
    expect(listener.mock.calls).toEqual([[user], [undefined]]);

    stop();
    expect(unsubscribe).toHaveBeenCalled();
  });

  it('signs in with a trimmed email', async () => {
    const { auth, accounts } = fakeAuth();
    await accounts.signIn('  sam@example.com ', 'pw');
    expect(auth.signInWithPassword).toHaveBeenCalledWith({
      email: 'sam@example.com',
      password: 'pw',
    });
  });

  it('tells a finished sign-up from one waiting on email confirmation', async () => {
    await expect(fakeAuth().accounts.signUp('a@b.co', 'pw1234')).resolves.toBe(
      'signed_in',
    );
    const confirming = fakeAuth({
      signUp: jest.fn(() => ok({ session: null, user })),
    });
    await expect(confirming.accounts.signUp('a@b.co', 'pw1234')).resolves.toBe(
      'confirm_email',
    );
  });

  it('resets a password by checking the code, then saving the new password', async () => {
    const { auth, accounts } = fakeAuth();
    await accounts.resetPassword(' sam@example.com', ' 123456 ', 'new-pw');
    expect(auth.verifyOtp).toHaveBeenCalledWith({
      email: 'sam@example.com',
      token: '123456',
      type: 'recovery',
    });
    expect(auth.updateUser).toHaveBeenCalledWith({ password: 'new-pw' });
  });

  it('does not change the password when the code is wrong', async () => {
    const { auth, accounts } = fakeAuth({
      verifyOtp: jest.fn(() => failed({ code: 'otp_expired', status: 403 })),
    });
    await expect(
      accounts.resetPassword('sam@example.com', '000000', 'new-pw'),
    ).rejects.toThrow('That code is wrong or has expired');
    expect(auth.updateUser).not.toHaveBeenCalled();
  });

  it('turns failures into plain words', async () => {
    const { accounts } = fakeAuth({
      signInWithPassword: jest.fn(() =>
        failed({ code: 'invalid_credentials', status: 400 }),
      ),
    });
    const failure = await accounts.signIn('a@b.co', 'pw').catch(e => e);
    expect(failure).toBeInstanceOf(AccountError);
    expect(failure.message).toBe(
      'That email and password do not match an account.',
    );
  });
});

describe('accountError', () => {
  it('explains a lost connection', () => {
    expect(
      accountError({ status: 0, message: 'fetch failed' }).message,
    ).toMatch(/Could not reach the account server/);
  });

  it('never shows an unknown error as is', () => {
    const error = accountError({
      code: 'something_new',
      status: 500,
      message: 'db: boom',
    });
    expect(error.message).toBe('Something went wrong. Try again in a moment.');
  });
});
