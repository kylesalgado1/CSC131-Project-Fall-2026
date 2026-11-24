import ReactTestRenderer, { act } from 'react-test-renderer';
import { Account, AccountError, AccountService } from '../../auth/accounts';
import { hasText, press, pressable, typeInto } from '../../testing';
import { AccountPanel, accountSummary } from '../AccountPanel';

const SAM: Account = { id: 'u1', email: 'sam@example.com' };

/** An account server in memory, with every call recorded. */
function fakeAccounts(over: Partial<AccountService> = {}, signedIn?: Account) {
  let listener: ((account?: Account) => void) | undefined;
  const announce = (account?: Account) => act(() => listener?.(account));
  const service: AccountService = {
    current: jest.fn(async () => signedIn),
    onChange: jest.fn(next => {
      listener = next;
      return () => {
        listener = undefined;
      };
    }),
    signIn: jest.fn(async () => announce(SAM)),
    signUp: jest.fn(async () => {
      announce(SAM);
      return 'signed_in' as const;
    }),
    signOut: jest.fn(async () => announce(undefined)),
    sendResetCode: jest.fn(async () => {}),
    resetPassword: jest.fn(async () => announce(SAM)),
    accessToken: jest.fn(async () => 'token'),
    ...over,
  };
  return service;
}

async function show(accounts?: AccountService) {
  let renderer!: ReactTestRenderer.ReactTestRenderer;
  await act(async () => {
    renderer = ReactTestRenderer.create(<AccountPanel accounts={accounts} />);
  });
  return renderer.root;
}

/** Taps a button and waits for the account call behind it to finish. */
async function tap(root: ReactTestRenderer.ReactTestInstance, label: string) {
  await act(async () => {
    pressable(root, label).props.onPress();
  });
}

const disabled = (root: ReactTestRenderer.ReactTestInstance, label: string) =>
  pressable(root, label).props.disabled;

describe('AccountPanel', () => {
  it('explains that accounts are off when the build has no account server', async () => {
    const root = await show(undefined);
    expect(hasText(root, 'Accounts are not set up')).toBe(true);
  });

  it('signs in with an email and password', async () => {
    const accounts = fakeAccounts();
    const root = await show(accounts);
    expect(disabled(root, 'Sign in')).toBe(true);

    typeInto(root, 'Email', ' sam@example.com ');
    typeInto(root, 'Password', 'hunter22');
    expect(disabled(root, 'Sign in')).toBe(false);
    await tap(root, 'Sign in');

    expect(accounts.signIn).toHaveBeenCalledWith(
      ' sam@example.com ',
      'hunter22',
    );
    expect(hasText(root, 'sam@example.com')).toBe(true);
    expect(pressable(root, 'Sign out')).toBeTruthy();
  });

  it('shows why a sign-in failed', async () => {
    const accounts = fakeAccounts({
      signIn: jest.fn(async () => {
        throw new AccountError(
          'That email and password do not match an account.',
        );
      }),
    });
    const root = await show(accounts);
    typeInto(root, 'Email', 'sam@example.com');
    typeInto(root, 'Password', 'wrong-one');
    await tap(root, 'Sign in');

    expect(hasText(root, 'do not match an account')).toBe(true);
    expect(pressable(root, 'Sign in')).toBeTruthy();
  });

  it('hides unexpected failures behind a plain message', async () => {
    const accounts = fakeAccounts({
      signIn: jest.fn(async () => {
        throw new Error('TypeError: undefined is not a function');
      }),
    });
    const root = await show(accounts);
    typeInto(root, 'Email', 'sam@example.com');
    typeInto(root, 'Password', 'hunter22');
    await tap(root, 'Sign in');

    expect(hasText(root, 'Something went wrong')).toBe(true);
    expect(hasText(root, 'TypeError')).toBe(false);
  });

  it('creates an account, asking for a long enough password', async () => {
    const accounts = fakeAccounts();
    const root = await show(accounts);
    press(root, 'Create an account');

    typeInto(root, 'Email', 'sam@example.com');
    typeInto(root, 'Password', 'abc');
    expect(hasText(root, 'At least 6 characters')).toBe(true);
    expect(disabled(root, 'Create account')).toBe(true);

    typeInto(root, 'Password', 'abcdef');
    await tap(root, 'Create account');

    expect(accounts.signUp).toHaveBeenCalledWith('sam@example.com', 'abcdef');
    expect(pressable(root, 'Sign out')).toBeTruthy();
  });

  it('says to confirm the email when the project requires it', async () => {
    const accounts = fakeAccounts({
      signUp: jest.fn(async () => 'confirm_email' as const),
    });
    const root = await show(accounts);
    press(root, 'Create an account');
    typeInto(root, 'Email', 'sam@example.com');
    typeInto(root, 'Password', 'abcdef');
    await tap(root, 'Create account');

    expect(
      hasText(root, 'We sent a confirmation email to sam@example.com'),
    ).toBe(true);
    // Back on the sign-in form, ready for after the link is opened.
    expect(pressable(root, 'Sign in')).toBeTruthy();
  });

  it('resets a forgotten password with a code from the email', async () => {
    const accounts = fakeAccounts();
    const root = await show(accounts);
    press(root, 'Forgot password?');

    typeInto(root, 'Email', 'sam@example.com');
    await tap(root, 'Email me a code');
    expect(accounts.sendResetCode).toHaveBeenCalledWith('sam@example.com');
    expect(hasText(root, 'a code is on its way')).toBe(true);

    typeInto(root, 'Code from the email', '12345');
    typeInto(root, 'New password', 'new-secret');
    expect(disabled(root, 'Set new password')).toBe(true);
    typeInto(root, 'Code from the email', '123456');
    await tap(root, 'Set new password');

    expect(accounts.resetPassword).toHaveBeenCalledWith(
      'sam@example.com',
      '123456',
      'new-secret',
    );
    expect(pressable(root, 'Sign out')).toBeTruthy();
  });

  it('remembers who was signed in, and signs out', async () => {
    const accounts = fakeAccounts({}, SAM);
    const root = await show(accounts);
    expect(hasText(root, 'Signed in as')).toBe(true);

    await tap(root, 'Sign out');

    expect(accounts.signOut).toHaveBeenCalled();
    expect(pressable(root, 'Sign in')).toBeTruthy();
  });
});

describe('accountSummary', () => {
  it('describes each state in a line', () => {
    const accounts = fakeAccounts();
    expect(accountSummary(undefined, undefined)).toBe('Not set up');
    expect(accountSummary(accounts, SAM)).toBe('Signed in as sam@example.com');
    expect(accountSummary(accounts, undefined)).toMatch(
      /works without an account/,
    );
  });
});
