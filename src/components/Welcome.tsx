import { useState } from 'react';
import { StyleSheet, Text, View } from 'react-native';
import { AccountService } from '../auth/accounts';
import { AccountScreen } from './AccountScreen';
import { Icon } from './Icon';
import { useTheme } from './theme';
import { Button, TextButton } from './ui';

interface Props {
  onFinish: () => void;
  accounts?: AccountService;
}

export function Welcome({ onFinish, accounts }: Props) {
  const theme = useTheme();
  const [showAccount, setShowAccount] = useState(false);

  return (
    <View style={styles.container}>
      <View
        style={[
          styles.clock,
          { backgroundColor: theme.accentSoft, borderColor: theme.border },
        ]}
      >
        <Icon name="clock" size={30} color={theme.accent} />
      </View>
      <Text
        accessibilityRole="header"
        style={[styles.title, { color: theme.text }]}
      >
        Wait It Out
      </Text>
      <Text style={[styles.description, { color: theme.muted }]}>
        Find the best time to leave with live traffic.
      </Text>
      <View style={styles.actions}>
        <Button
          label="Continue as guest"
          icon="arrow"
          onPress={onFinish}
          style={styles.continue}
        />
        <TextButton label="Sign in" onPress={() => setShowAccount(true)} />
      </View>
      <AccountScreen
        accounts={accounts}
        mode={showAccount ? 'sign_in' : undefined}
        backLabel="Back to welcome"
        onClose={() => setShowAccount(false)}
        onAuthenticated={onFinish}
      />
    </View>
  );
}

const styles = StyleSheet.create({
  container: {
    flexGrow: 1,
    justifyContent: 'center',
    alignItems: 'center',
    paddingVertical: 32,
  },
  clock: {
    width: 64,
    height: 64,
    borderRadius: 20,
    borderWidth: 1,
    alignItems: 'center',
    justifyContent: 'center',
    marginBottom: 24,
  },
  title: {
    fontSize: 46,
    lineHeight: 52,
    fontWeight: '800',
    letterSpacing: -2,
    textAlign: 'center',
  },
  description: {
    fontSize: 16,
    lineHeight: 24,
    marginTop: 14,
    textAlign: 'center',
  },
  actions: {
    width: '100%',
    maxWidth: 320,
    marginTop: 28,
    alignItems: 'center',
  },
  continue: { alignSelf: 'stretch' },
});
