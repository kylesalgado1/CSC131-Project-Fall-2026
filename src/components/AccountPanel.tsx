import { useEffect, useState } from 'react';
import {
  ActivityIndicator,
  Pressable,
  StyleSheet,
  Text,
  TextInput,
  TextInputProps,
  View,
} from 'react-native';
import {
  Account,
  AccountError,
  AccountService,
  MIN_PASSWORD_LENGTH,
} from '../auth/accounts';
import { Notice } from './Notice';
import { useTheme } from './theme';

export type AccountMode = 'sign_in' | 'sign_up' | 'forgot' | 'reset';
type Mode = AccountMode;

/** Supabase sends one email a minute to an address. */
export const RESEND_WAIT_SECONDS = 60;

interface Props {
  /** Undefined when this build has no account server. */
  accounts?: AccountService;
  /** The form shown first. Onboarding opens on "create an account". */
  initialMode?: AccountMode;
  onAuthenticated?: () => void;
}

/** Who is signed in, tracked from the session saved on the phone. */
export function useAccount(accounts: AccountService | undefined) {
  const [account, setAccount] = useState<Account>();
  const [ready, setReady] = useState(!accounts);
  useEffect(() => {
    if (!accounts) {
      return;
    }
    let active = true;
    accounts
      .current()
      .catch(() => undefined)
      .then(value => {
        if (active) {
          setAccount(value);
          setReady(true);
        }
      });
    const stop = accounts.onChange(value => {
      if (active) {
        setAccount(value);
      }
    });
    return () => {
      active = false;
      stop();
    };
  }, [accounts]);
  return { account, ready };
}

/** One-line status for the folded-away Account section. */
export const accountSummary = (
  accounts: AccountService | undefined,
  account: Account | undefined,
): string =>
  !accounts
    ? 'Not set up'
    : account
    ? `Signed in as ${account.email ?? 'you'}`
    : 'Not signed in. The app works without an account.';

/**
 * Story 8-1: create an account, sign in and out, and reset a forgotten
 * password with a code sent by email. Signing in is optional (story 8-2).
 */
export function AccountPanel({
  accounts,
  initialMode = 'sign_in',
  onAuthenticated,
}: Props) {
  const theme = useTheme();
  const { account, ready } = useAccount(accounts);
  const [mode, setMode] = useState<Mode>(() =>
    accounts?.pendingReset() ? 'reset' : initialMode,
  );
  const [email, setEmail] = useState(() => accounts?.pendingReset() ?? '');
  /** An address that may still need its confirmation link. */
  const [unconfirmed, setUnconfirmed] = useState<string>();
  const [resendWait, setResendWait] = useState(0);
  const [password, setPassword] = useState('');
  const [code, setCode] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string>();
  const [info, setInfo] = useState<string>();

  useEffect(() => {
    if (resendWait <= 0) {
      return undefined;
    }
    const timer = setTimeout(() => setResendWait(resendWait - 1), 1000);
    return () => clearTimeout(timer);
  }, [resendWait]);

  if (!accounts) {
    return (
      <Text style={[styles.text, { color: theme.muted }]}>
        Accounts are not set up in this version of the app. Everything else
        works without one.
      </Text>
    );
  }
  if (!ready) {
    return <ActivityIndicator color={theme.accent} />;
  }

  const switchTo = (next: Mode) => {
    setMode(next);
    setError(undefined);
    setInfo(undefined);
    setPassword('');
    setCode('');
  };

  /** Runs one account call, showing its failure in plain words. */
  const run = async (action: () => Promise<string | void>) => {
    setBusy(true);
    setError(undefined);
    setInfo(undefined);
    try {
      const message = await action();
      if (message) {
        setInfo(message);
      }
    } catch (failure) {
      setError(
        failure instanceof AccountError
          ? failure.message
          : 'Something went wrong. Try again in a moment.',
      );
    } finally {
      setBusy(false);
    }
  };

  // Accepting a reset code signs the user in. The form stays until the new
  // password is saved.
  if (account && mode !== 'reset') {
    return (
      <View>
        <Text style={[styles.text, { color: theme.text }]}>
          Signed in as{' '}
          <Text style={styles.strong}>{account.email ?? 'your account'}</Text>
        </Text>
        <Button
          label={busy ? 'Signing out...' : 'Sign out'}
          kind="secondary"
          disabled={busy}
          onPress={() =>
            run(async () => {
              await accounts.signOut();
              switchTo('sign_in');
            })
          }
        />
        {info ? <Notice kind="info">{info}</Notice> : null}
        {error ? <Notice kind="error">{error}</Notice> : null}
      </View>
    );
  }

  const codeAccepted = accounts.pendingReset() !== undefined;

  const emailOk = /^\S+@\S+\.\S+$/.test(email.trim());
  const passwordOk = password.length >= MIN_PASSWORD_LENGTH;
  const emailField = (
    <Field
      label="Email"
      value={email}
      onChangeText={setEmail}
      keyboardType="email-address"
      autoComplete="email"
      textContentType="emailAddress"
    />
  );
  const passwordField = (label: string, isNew: boolean) => (
    <Field
      label={label}
      value={password}
      onChangeText={setPassword}
      secureTextEntry
      autoComplete={isNew ? 'new-password' : 'current-password'}
      textContentType={isNew ? 'newPassword' : 'password'}
    />
  );
  const tooShort = isNew(mode) && password.length > 0 && !passwordOk;

  return (
    <View>
      {mode === 'sign_in' ? (
        <>
          <Text style={[styles.text, { color: theme.muted }]}>
            Sign in to keep your saved places and settings with your account.
          </Text>
          {emailField}
          {passwordField('Password', false)}
          <Button
            label={busy ? 'Signing in...' : 'Sign in'}
            disabled={busy || !emailOk || !password}
            onPress={() =>
              run(async () => {
                try {
                  await accounts.signIn(email, password);
                } catch (failure) {
                  if (
                    failure instanceof AccountError &&
                    failure.code === 'email_not_confirmed'
                  ) {
                    setUnconfirmed(email.trim());
                  }
                  throw failure;
                }
                onAuthenticated?.();
              })
            }
          />
          {unconfirmed && unconfirmed === email.trim() ? (
            <Button
              kind="secondary"
              label={
                resendWait > 0
                  ? `Resend confirmation email (${resendWait}s)`
                  : 'Resend confirmation email'
              }
              disabled={busy || resendWait > 0}
              onPress={() =>
                run(async () => {
                  await accounts.resendConfirmation(unconfirmed);
                  setResendWait(RESEND_WAIT_SECONDS);
                  return `If ${unconfirmed} still needs confirming, a new email is on its way.`;
                })
              }
            />
          ) : null}
          <View style={styles.links}>
            <Link
              label="Create an account"
              onPress={() => switchTo('sign_up')}
            />
            <Link label="Forgot password?" onPress={() => switchTo('forgot')} />
          </View>
        </>
      ) : mode === 'sign_up' ? (
        <>
          <Text style={[styles.text, { color: theme.muted }]}>
            Create an account with your email and a password of at least{' '}
            {MIN_PASSWORD_LENGTH} characters.
          </Text>
          {emailField}
          {passwordField('Password', true)}
          <Button
            label={busy ? 'Creating account...' : 'Create account'}
            disabled={busy || !emailOk || !passwordOk}
            onPress={() =>
              run(async () => {
                const result = await accounts.signUp(email, password);
                if (result === 'confirm_email') {
                  switchTo('sign_in');
                  setUnconfirmed(email.trim());
                  setResendWait(RESEND_WAIT_SECONDS);
                  // The server answers the same way for an address that
                  // already has an account, and sends it nothing.
                  return `If ${email.trim()} is new here, check your inbox: open the link we sent, then sign in. If you already have an account, sign in or reset your password.`;
                }
                onAuthenticated?.();
              })
            }
          />
          <View style={styles.links}>
            <Link
              label="I already have an account"
              onPress={() => switchTo('sign_in')}
            />
          </View>
        </>
      ) : mode === 'forgot' ? (
        <>
          <Text style={[styles.text, { color: theme.muted }]}>
            We will email you a code for choosing a new password.
          </Text>
          {emailField}
          <Button
            label={busy ? 'Sending...' : 'Email me a code'}
            disabled={busy || !emailOk}
            onPress={() =>
              run(async () => {
                await accounts.sendResetCode(email);
                switchTo('reset');
                return `If ${email.trim()} has an account, a code is on its way.`;
              })
            }
          />
          <View style={styles.links}>
            <Link label="Back to sign in" onPress={() => switchTo('sign_in')} />
          </View>
        </>
      ) : (
        <>
          <Text style={[styles.text, { color: theme.muted }]}>
            {codeAccepted
              ? `Code accepted. Choose a new password for ${email.trim()} to finish.`
              : `Enter the code from the email sent to ${email.trim()}, and choose a new password.`}
          </Text>
          {codeAccepted ? null : (
            <Field
              label="Code from the email"
              value={code}
              onChangeText={setCode}
              keyboardType="number-pad"
              autoComplete="one-time-code"
              textContentType="oneTimeCode"
            />
          )}
          {passwordField('New password', true)}
          <Button
            label={busy ? 'Saving...' : 'Set new password'}
            disabled={
              busy || (!codeAccepted && code.trim().length < 6) || !passwordOk
            }
            onPress={() =>
              run(async () => {
                // A code works once, so a retry only saves the password.
                if (!accounts.pendingReset()) {
                  await accounts.verifyResetCode(email, code);
                }
                await accounts.setNewPassword(password);
                switchTo('sign_in');
                return 'Your password was changed.';
              })
            }
          />
          <View style={styles.links}>
            {codeAccepted ? (
              <Link
                label="Cancel and sign out"
                onPress={() =>
                  run(async () => {
                    await accounts.signOut();
                    switchTo('sign_in');
                  })
                }
              />
            ) : (
              <>
                <Link
                  label="Send another code"
                  onPress={() => switchTo('forgot')}
                />
                <Link
                  label="Back to sign in"
                  onPress={() => switchTo('sign_in')}
                />
              </>
            )}
          </View>
        </>
      )}
      {tooShort ? (
        <Text style={[styles.hint, { color: theme.muted }]}>
          At least {MIN_PASSWORD_LENGTH} characters.
        </Text>
      ) : null}
      {info ? <Notice kind="info">{info}</Notice> : null}
      {error ? <Notice kind="error">{error}</Notice> : null}
    </View>
  );
}

const isNew = (mode: Mode) => mode === 'sign_up' || mode === 'reset';

function Field({
  label,
  ...input
}: { label: string } & Omit<TextInputProps, 'style' | 'accessibilityLabel'>) {
  const theme = useTheme();
  return (
    <View style={styles.field}>
      <Text style={[styles.label, { color: theme.muted }]}>{label}</Text>
      <TextInput
        accessibilityLabel={label}
        autoCapitalize="none"
        autoCorrect={false}
        placeholderTextColor={theme.muted}
        style={[
          styles.input,
          {
            color: theme.text,
            borderColor: theme.border,
            backgroundColor: theme.background,
          },
        ]}
        {...input}
      />
    </View>
  );
}

function Button({
  label,
  onPress,
  disabled = false,
  kind = 'primary',
}: {
  label: string;
  onPress: () => void;
  disabled?: boolean;
  kind?: 'primary' | 'secondary';
}) {
  const theme = useTheme();
  const primary = kind === 'primary';
  return (
    <Pressable
      accessibilityRole="button"
      accessibilityState={{ disabled }}
      disabled={disabled}
      onPress={onPress}
      style={[
        styles.button,
        primary
          ? { backgroundColor: theme.accent }
          : [styles.outline, { borderColor: theme.border }],
        disabled && styles.disabled,
      ]}
    >
      <Text
        style={[
          styles.buttonText,
          { color: primary ? theme.onAccent : theme.text },
        ]}
      >
        {label}
      </Text>
    </Pressable>
  );
}

function Link({ label, onPress }: { label: string; onPress: () => void }) {
  const theme = useTheme();
  return (
    <Pressable accessibilityRole="button" onPress={onPress} hitSlop={6}>
      <Text style={[styles.link, { color: theme.accent }]}>{label}</Text>
    </Pressable>
  );
}

const styles = StyleSheet.create({
  text: { fontSize: 14, lineHeight: 20 },
  strong: { fontWeight: '700' },
  field: { marginTop: 12 },
  label: { fontSize: 13, fontWeight: '600', marginBottom: 4 },
  input: {
    borderWidth: 1,
    borderRadius: 12,
    paddingHorizontal: 14,
    paddingVertical: 12,
    fontSize: 16,
  },
  hint: { fontSize: 13, marginTop: 6 },
  button: {
    borderRadius: 14,
    paddingVertical: 13,
    alignItems: 'center',
    marginTop: 14,
  },
  outline: { borderWidth: 1 },
  buttonText: { fontSize: 16, fontWeight: '700' },
  disabled: { opacity: 0.5 },
  links: { flexDirection: 'row', flexWrap: 'wrap', gap: 18, marginTop: 14 },
  link: { fontSize: 14, fontWeight: '700' },
});
