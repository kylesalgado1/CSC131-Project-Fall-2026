import Constants from 'expo-constants';
import { useRef, useState } from 'react';
import { Modal, Pressable, ScrollView, StyleSheet, Text } from 'react-native';
import { SafeAreaProvider, SafeAreaView } from 'react-native-safe-area-context';
import { WebView } from 'react-native-webview';
import type { WebViewMessageEvent } from 'react-native-webview';
import type {
  DashboardMessage,
  DeviceVerdictReply,
} from '../../web/dashboardHost';
import { defaultBaseUrl } from '../api/baseUrl';
import { fetchVerdict } from '../api/client';
import {
  allowLocationExplanationAgain,
  getCurrentLocation,
} from '../location/currentLocation';
import { LocationError, MESSAGES } from '../location/errors';
import { defaultAccounts } from '../auth/supabase';
import { formatDuration, formatTime } from '../lib/format';
import { reminderTime } from '../lib/waitPlan';
import {
  notifyDepartureChange,
  setDashboardReminder,
} from '../notifications/leaveReminder';
import { AccountMode, AccountPanel } from './AccountPanel';
import { useTheme } from './theme';

export function DashboardPreview() {
  const host = Constants.expoConfig?.hostUri?.split(':')[0] ?? 'localhost';
  const origin = `http://${host}:8082`;
  const url = `${origin}/?live=1&expo=1`;
  const theme = useTheme();
  const web = useRef<WebView<object>>(null);
  const pendingLocation = useRef<
    ReturnType<typeof getCurrentLocation> | undefined
  >(undefined);
  const [accountMode, setAccountMode] = useState<AccountMode>();

  async function fetchDeviceVerdict(
    message: Extract<DashboardMessage, { type: 'device-verdict' }>,
  ) {
    const { destination, arriveBy, id } = message;
    if (
      typeof id !== 'string' ||
      !/^\d{1,16}$/.test(id) ||
      !destination ||
      !Number.isFinite(destination.lat) ||
      Math.abs(destination.lat) > 90 ||
      !Number.isFinite(destination.lng) ||
      Math.abs(destination.lng) > 180 ||
      (arriveBy !== undefined &&
        (typeof arriveBy !== 'string' ||
          !Number.isFinite(Date.parse(arriveBy))))
    ) {
      return;
    }

    if (message.retryLocation === true) {
      allowLocationExplanationAgain();
    }
    const locating = pendingLocation.current ?? getCurrentLocation();
    pendingLocation.current = locating;
    const position = await locating
      .catch(error => {
        sendDeviceReply({
          id,
          error:
            error instanceof LocationError
              ? error.message
              : MESSAGES.unavailable,
          locationError: true,
        });
        return undefined;
      })
      .finally(() => {
        if (pendingLocation.current === locating) {
          pendingLocation.current = undefined;
        }
      });
    if (!position) {
      return;
    }
    try {
      const verdict = await fetchVerdict(defaultBaseUrl(), {
        origin: position,
        destination,
        arriveBy,
      });
      sendDeviceReply({ id, verdict });
    } catch (error) {
      sendDeviceReply({
        id,
        error:
          error instanceof Error ? error.message : 'Could not check traffic.',
      });
    }
  }

  function sendDeviceReply(reply: DeviceVerdictReply) {
    web.current?.injectJavaScript(
      `window.dispatchEvent(new CustomEvent('dashboard-device-verdict', { detail: ${JSON.stringify(
        reply,
      )} })); true;`,
    );
  }

  function onMessage({ nativeEvent }: WebViewMessageEvent) {
    if (nativeEvent.url !== url) {
      return;
    }
    let message: DashboardMessage;
    try {
      message = JSON.parse(nativeEvent.data);
    } catch {
      return;
    }
    if (message?.type === 'account') {
      setAccountMode(message.create ? 'sign_up' : 'sign_in');
    } else if (message?.type === 'device-verdict') {
      fetchDeviceVerdict(message).catch(() => {});
    } else if (message?.type === 'reminder') {
      const departure = message.departure;
      const at =
        departure &&
        Number.isFinite(departure.at) &&
        Number.isFinite(departure.drive) &&
        departure.drive >= 0 &&
        [5, 10, 15].includes(departure.lead)
          ? reminderTime(new Date(departure.at), new Date(), departure.lead)
          : undefined;
      const body =
        departure && at
          ? `Leave at ${formatTime(
              new Date(departure.at),
            )}. Estimated drive: ${formatDuration(departure.drive)}.`
          : undefined;
      setDashboardReminder(at, body).catch(error => {
        const detail =
          error instanceof Error
            ? error.message
            : 'Could not set the reminder.';
        web.current?.injectJavaScript(
          `window.dispatchEvent(new CustomEvent('dashboard-reminder-error', { detail: ${JSON.stringify(
            detail,
          )} })); true;`,
        );
      });
    } else if (message?.type === 'departure-change') {
      const { before, after } = message;
      if (
        !Number.isFinite(before) ||
        !Number.isFinite(after) ||
        Math.abs(after - before) < 600_000
      ) {
        return;
      }
      const body =
        after <= Date.now()
          ? 'Your recommended departure moved earlier. Leave now.'
          : `Your recommended departure moved ${
              after < before ? 'earlier' : 'later'
            } to ${formatTime(new Date(after))}.`;
      notifyDepartureChange(body).catch(() => {});
    }
  }

  return (
    <SafeAreaProvider>
      <SafeAreaView style={styles.container}>
        <WebView<object>
          ref={web}
          source={{ uri: url }}
          originWhitelist={[origin]}
          onShouldStartLoadWithRequest={request =>
            request.url === 'about:blank' || request.url === url
          }
          onMessage={onMessage}
        />
        <Modal
          visible={accountMode !== undefined}
          animationType="slide"
          onRequestClose={() => setAccountMode(undefined)}
        >
          <SafeAreaView
            style={[styles.container, { backgroundColor: theme.background }]}
          >
            <ScrollView
              contentContainerStyle={styles.account}
              keyboardShouldPersistTaps="handled"
            >
              <Pressable
                accessibilityRole="button"
                onPress={() => setAccountMode(undefined)}
              >
                <Text style={{ color: theme.accent }}>Back to dashboard</Text>
              </Pressable>
              <Text
                accessibilityRole="header"
                style={[styles.heading, { color: theme.text }]}
              >
                Account
              </Text>
              {accountMode && (
                <AccountPanel
                  accounts={defaultAccounts()}
                  initialMode={accountMode}
                />
              )}
            </ScrollView>
          </SafeAreaView>
        </Modal>
      </SafeAreaView>
    </SafeAreaProvider>
  );
}

const styles = StyleSheet.create({
  container: { flex: 1, backgroundColor: '#10151f' },
  account: { padding: 24, gap: 16 },
  heading: { fontSize: 26, fontWeight: '700' },
});
