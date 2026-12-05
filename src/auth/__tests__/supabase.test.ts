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
    resend: jest.fn(() => ok()),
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

  it('resends the sign-up confirmation to a trimmed email', async () => {
    const { auth, accounts } = fakeAuth();
    await accounts.resendConfirmation(' sam@example.com ');
    expect(auth.resend).toHaveBeenCalledWith({
      type: 'signup',
      email: 'sam@example.com',
    });
  });

  it('resets a password by checking the code, then saving the new password', async () => {
    const { auth, accounts } = fakeAuth();
    await accounts.verifyResetCode(' sam@example.com', ' 123456 ');
    expect(auth.verifyOtp).toHaveBeenCalledWith({
      email: 'sam@example.com',
      token: '123456',
      type: 'recovery',
    });
    expect(accounts.pendingReset()).toBe('sam@example.com');

    await accounts.setNewPassword('new-pw');
    expect(auth.updateUser).toHaveBeenCalledWith({ password: 'new-pw' });
    expect(accounts.pendingReset()).toBeUndefined();
  });

  it('keeps the reset pending when the new password is rejected', async () => {
    const { accounts } = fakeAuth({
      updateUser: jest.fn(() => failed({ code: 'same_password', status: 422 })),
    });
    await accounts.verifyResetCode('sam@example.com', '123456');
    await expect(accounts.setNewPassword('old-pw')).rejects.toThrow(
      'not used here before',
    );
    expect(accounts.pendingReset()).toBe('sam@example.com');

    await accounts.signOut();
    expect(accounts.pendingReset()).toBeUndefined();
  });

  it('drops a pending reset when the session ends', async () => {
    const { auth, accounts } = fakeAuth();
    accounts.onChange(() => {});
    await accounts.verifyResetCode('sam@example.com', '123456');
    const callback = (auth.onAuthStateChange.mock.calls[0] as unknown[])[0] as (
      event: string,
      next: unknown,
    ) => void;
    callback('SIGNED_OUT', null);
    expect(accounts.pendingReset()).toBeUndefined();
  });

  it('does not start a new password when the code is wrong', async () => {
    const { accounts } = fakeAuth({
      verifyOtp: jest.fn(() => failed({ code: 'otp_expired', status: 403 })),
    });
    await expect(
      accounts.verifyResetCode('sam@example.com', '000000'),
    ).rejects.toThrow('That code is wrong or has expired');
    expect(accounts.pendingReset()).toBeUndefined();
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

  // What supabase-js reports for a 500: no code, only the server's message.
  it.each([
    ['Error sending confirmation email', 'confirmation email'],
    ['Error sending recovery email', 'password reset email'],
  ])('explains "%s"', (message, email) => {
    expect(accountError({ status: 500, message }).message).toBe(
      `We could not send the ${email}. Try again later.`,
    );
  });

  it('explains an address the mail sender will not deliver to', () => {
    expect(
      accountError({ status: 400, code: 'email_address_not_authorized' })
        .message,
    ).toMatch(/could not send an email to that address/);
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
