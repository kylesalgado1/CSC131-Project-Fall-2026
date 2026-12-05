import ReactTestRenderer, { act } from 'react-test-renderer';
import { Account, AccountService } from '../../auth/accounts';
import { hasText, pressable, press, typeInto } from '../../testing';
import { AccountPanel } from '../AccountPanel';
import { Welcome } from '../Welcome';

jest.mock(
  'react-native-safe-area-context',
  () => require('react-native-safe-area-context/jest/mock').default,
);

const SAM: Account = { id: 'u1', email: 'sam@example.com' };

/** An account server in memory that confirms sign-ups by email. */
function fakeAccounts(): AccountService {
  return {
    current: jest.fn(async () => undefined),
    onChange: jest.fn(() => () => {}),
    signIn: jest.fn(async () => {}),
    signUp: jest.fn(async () => 'confirm_email' as const),
    signOut: jest.fn(async () => {}),
    sendResetCode: jest.fn(async () => {}),
    resendConfirmation: jest.fn(async () => {}),
    verifyResetCode: jest.fn(async () => {}),
    setNewPassword: jest.fn(async () => {}),
    pendingReset: () => undefined,
    accessToken: jest.fn(async () => undefined),
  };
}

const shown: ReactTestRenderer.ReactTestRenderer[] = [];

// Unmounted, so a resend countdown does not outlive its test.
afterEach(() => {
  act(() => shown.splice(0).forEach(renderer => renderer.unmount()));
});

async function show(accounts?: AccountService, onFinish = jest.fn()) {
  let renderer!: ReactTestRenderer.ReactTestRenderer;
  await act(async () => {
    renderer = ReactTestRenderer.create(
      <Welcome onFinish={onFinish} accounts={accounts} />,
    );
  });
  shown.push(renderer);
  return renderer.root;
}

describe('Welcome', () => {
  it('offers to create an account, without requiring one', async () => {
    const accounts = fakeAccounts();
    const onFinish = jest.fn();
    const root = await show(accounts, onFinish);
    press(root, 'Sign in');
    await act(async () => {});

    await act(async () => {
      pressable(root, 'Create an account').props.onPress();
    });
    typeInto(root, 'Email', SAM.email!);
    typeInto(root, 'Password', 'abcdef');
    await act(async () => {
      pressable(root, 'Create account').props.onPress();
    });

    expect(accounts.signUp).toHaveBeenCalledWith(SAM.email, 'abcdef');
    expect(hasText(root, 'check your inbox')).toBe(true);
    expect(onFinish).not.toHaveBeenCalled();

    press(root, 'Back to welcome');
    expect(hasText(root, 'check your inbox')).toBe(false);
    press(root, 'Continue as guest');
    expect(onFinish).toHaveBeenCalled();
  });

  it('opens the sign-in form from onboarding', async () => {
    const root = await show(fakeAccounts());
    press(root, 'Sign in');
    await act(async () => {});
    expect(hasText(root, 'Forgot password?')).toBe(true);
    typeInto(root, 'Email', SAM.email!);
    press(root, 'Back to welcome');
    expect(hasText(root, 'Forgot password?')).toBe(false);
  });

  it('finishes onboarding after signing in', async () => {
    const accounts = fakeAccounts();
    const onFinish = jest.fn();
    const root = await show(accounts, onFinish);
    press(root, 'Sign in');
    await act(async () => {});
    const panel = root.findByType(AccountPanel);
    typeInto(panel, 'Email', SAM.email!);
    typeInto(panel, 'Password', 'abcdef');
    await act(async () => {
      pressable(panel, 'Sign in').props.onPress();
    });
    expect(accounts.signIn).toHaveBeenCalledWith(SAM.email, 'abcdef');
    expect(onFinish).toHaveBeenCalledTimes(1);
  });

  it('keeps sign-in and guest access visible without an account server', async () => {
    const root = await show(undefined);
    press(root, 'Sign in');
    expect(hasText(root, 'Accounts are not set up')).toBe(true);
    press(root, 'Back to welcome');
    expect(hasText(root, 'Continue as guest')).toBe(true);
  });
});
