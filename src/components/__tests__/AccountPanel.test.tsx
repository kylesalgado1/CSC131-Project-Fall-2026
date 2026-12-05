import ReactTestRenderer, { act } from 'react-test-renderer';
import { Account, AccountError, AccountService } from '../../auth/accounts';
import { hasText, press, pressable, typeInto } from '../../testing';
import {
  AccountPanel,
  accountSummary,
  RESEND_WAIT_SECONDS,
} from '../AccountPanel';

const SAM: Account = { id: 'u1', email: 'sam@example.com' };

/** An account server in memory, with every call recorded. */
function fakeAccounts(over: Partial<AccountService> = {}, signedIn?: Account) {
  let listener: ((account?: Account) => void) | undefined;
  const announce = (account?: Account) => act(() => listener?.(account));
  let resetting: string | undefined;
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
    resendConfirmation: jest.fn(async () => {}),
    signOut: jest.fn(async () => {
      resetting = undefined;
      announce(undefined);
    }),
    sendResetCode: jest.fn(async () => {}),
    // Like Supabase, accepting the code signs the user in.
    verifyResetCode: jest.fn(async email => {
      announce(SAM);
      resetting = email;
    }),
    setNewPassword: jest.fn(async () => {
      resetting = undefined;
    }),
    pendingReset: () => resetting,
    accessToken: jest.fn(async () => 'token'),
    ...over,
  };
  return service;
}

const shown: ReactTestRenderer.ReactTestRenderer[] = [];

// Unmounted, so a resend countdown does not outlive its test.
afterEach(() => {
  act(() => shown.splice(0).forEach(renderer => renderer.unmount()));
});

async function show(accounts?: AccountService) {
  let renderer!: ReactTestRenderer.ReactTestRenderer;
  await act(async () => {
    renderer = ReactTestRenderer.create(<AccountPanel accounts={accounts} />);
  });
  shown.push(renderer);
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

    // True whether or not the address already had an account.
    expect(hasText(root, 'If sam@example.com is new here')).toBe(true);
    expect(hasText(root, 'sign in or reset your password')).toBe(true);
    // Back on the sign-in form, ready for after the link is opened.
    expect(pressable(root, 'Sign in')).toBeTruthy();
  });

  describe('resending the confirmation email', () => {
    const label = 'Resend confirmation email';

    afterEach(() => {
      jest.useRealTimers();
    });

    it('waits a minute after signing up, then sends it', async () => {
      jest.useFakeTimers();
      const accounts = fakeAccounts({
        signUp: jest.fn(async () => 'confirm_email' as const),
      });
      const root = await show(accounts);
      press(root, 'Create an account');
      typeInto(root, 'Email', 'sam@example.com');
      typeInto(root, 'Password', 'abcdef');
      await tap(root, 'Create account');

      expect(disabled(root, label)).toBe(true);
      expect(hasText(root, '(60s)')).toBe(true);
      for (let second = 0; second < RESEND_WAIT_SECONDS; second++) {
        await act(async () => {
          jest.advanceTimersByTime(1000);
        });
      }
      expect(disabled(root, label)).toBe(false);
      await tap(root, label);

      expect(accounts.resendConfirmation).toHaveBeenCalledWith(
        'sam@example.com',
      );
      expect(hasText(root, 'a new email is on its way')).toBe(true);
      expect(disabled(root, label)).toBe(true);
    });

    it('is offered when signing in to an unconfirmed account', async () => {
      const accounts = fakeAccounts({
        signIn: jest.fn(async () => {
          throw new AccountError(
            'Confirm your email first.',
            'email_not_confirmed',
          );
        }),
        resendConfirmation: jest.fn(async () => {
          throw new AccountError('We could not send the confirmation email.');
        }),
      });
      const root = await show(accounts);
      typeInto(root, 'Email', 'sam@example.com');
      typeInto(root, 'Password', 'hunter22');
      expect(hasText(root, label)).toBe(false);
      await tap(root, 'Sign in');

      await tap(root, label);
      expect(hasText(root, 'We could not send')).toBe(true);
      // A failed send can be tried again at once.
      expect(disabled(root, label)).toBe(false);

      // It belongs to that address only.
      typeInto(root, 'Email', 'alex@example.com');
      expect(hasText(root, label)).toBe(false);
    });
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

    expect(accounts.verifyResetCode).toHaveBeenCalledWith(
      'sam@example.com',
      '123456',
    );
    expect(accounts.setNewPassword).toHaveBeenCalledWith('new-secret');
    expect(hasText(root, 'Your password was changed')).toBe(true);
    expect(pressable(root, 'Sign out')).toBeTruthy();
  });

  describe('when the code works but the new password is rejected', () => {
    async function rejected() {
      const accounts = fakeAccounts();
      jest
        .mocked(accounts.setNewPassword)
        .mockRejectedValueOnce(new AccountError('Choose a longer password.'));
      const root = await show(accounts);
      press(root, 'Forgot password?');
      typeInto(root, 'Email', 'sam@example.com');
      await tap(root, 'Email me a code');
      typeInto(root, 'Code from the email', '123456');
      typeInto(root, 'New password', 'weak-one');
      await tap(root, 'Set new password');
      return { accounts, root };
    }

    it('keeps the form open and retries without using the code again', async () => {
      const { accounts, root } = await rejected();
      expect(hasText(root, 'Choose a longer password')).toBe(true);
      expect(hasText(root, 'Code accepted')).toBe(true);
      expect(hasText(root, 'Code from the email')).toBe(false);
      expect(hasText(root, 'Signed in as')).toBe(false);

      typeInto(root, 'New password', 'much-better-one');
      await tap(root, 'Set new password');

      expect(accounts.verifyResetCode).toHaveBeenCalledTimes(1);
      expect(accounts.setNewPassword).toHaveBeenLastCalledWith(
        'much-better-one',
      );
      expect(hasText(root, 'Your password was changed')).toBe(true);
    });

    it('comes back to the form after the section is closed', async () => {
      const { accounts } = await rejected();
      const reopened = await show(accounts);
      expect(hasText(reopened, 'new password for sam@example.com')).toBe(true);
      expect(pressable(reopened, 'Set new password')).toBeTruthy();
    });

    it('can be abandoned by signing out', async () => {
      const { accounts, root } = await rejected();
      await tap(root, 'Cancel and sign out');
      expect(accounts.signOut).toHaveBeenCalled();
      expect(pressable(root, 'Sign in')).toBeTruthy();
    });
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
