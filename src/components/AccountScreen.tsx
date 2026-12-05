import {
  Keyboard,
  KeyboardAvoidingView,
  Modal,
  Platform,
  Pressable,
  ScrollView,
  StyleSheet,
  Text,
} from 'react-native';
import { SafeAreaProvider, SafeAreaView } from 'react-native-safe-area-context';
import { AccountService } from '../auth/accounts';
import { AccountMode, AccountPanel } from './AccountPanel';
import { useTheme } from './theme';

interface Props {
  accounts?: AccountService;
  mode?: AccountMode;
  backLabel: string;
  onClose: () => void;
  onAuthenticated?: () => void;
}

export function AccountScreen({
  accounts,
  mode,
  backLabel,
  onClose,
  onAuthenticated,
}: Props) {
  const theme = useTheme();
  const close = () => {
    Keyboard.dismiss();
    onClose();
  };

  return (
    <Modal
      visible={mode !== undefined}
      animationType="slide"
      presentationStyle="fullScreen"
      onRequestClose={close}
    >
      <SafeAreaProvider>
        <SafeAreaView
          style={[styles.fill, { backgroundColor: theme.background }]}
        >
          <Pressable
            accessibilityRole="button"
            onPress={close}
            style={[styles.back, { borderBottomColor: theme.border }]}
          >
            <Text style={{ color: theme.accent }}>{backLabel}</Text>
          </Pressable>
          <KeyboardAvoidingView
            style={styles.fill}
            behavior={Platform.OS === 'ios' ? 'padding' : undefined}
          >
            <ScrollView
              contentContainerStyle={styles.form}
              keyboardShouldPersistTaps="handled"
            >
              <Text
                accessibilityRole="header"
                style={[styles.heading, { color: theme.text }]}
              >
                Account
              </Text>
              {mode && (
                <AccountPanel
                  accounts={accounts}
                  initialMode={mode}
                  onAuthenticated={
                    onAuthenticated &&
                    (() => {
                      close();
                      onAuthenticated();
                    })
                  }
                />
              )}
            </ScrollView>
          </KeyboardAvoidingView>
        </SafeAreaView>
      </SafeAreaProvider>
    </Modal>
  );
}

const styles = StyleSheet.create({
  fill: { flex: 1 },
  back: {
    minHeight: 48,
    justifyContent: 'center',
    paddingHorizontal: 24,
    borderBottomWidth: StyleSheet.hairlineWidth,
  },
  form: { padding: 24, gap: 16 },
  heading: { fontSize: 26, fontWeight: '700' },
});
