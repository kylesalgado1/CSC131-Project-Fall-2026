import AsyncStorage from '@react-native-async-storage/async-storage';
import { Platform } from 'react-native';

const CHANNEL = 'leave-reminder';

/** Why a reminder could not be set, in words a person can act on. */
export class ReminderError extends Error {
  constructor(message: string) {
    super(message);
    this.name = 'ReminderError';
  }
}

/**
 * Loaded on first use, not at startup: importing expo-notifications in
 * Expo Go on Android prints a warning about push notifications, which this
 * app does not use.
 */
const notifications = (): typeof import('expo-notifications') =>
  require('expo-notifications');

let ready = false;

/** Show reminders even while the app is open, and set up Android's channel. */
async function prepare(): Promise<void> {
  if (ready) {
    return;
  }
  const Notifications = notifications();
  Notifications.setNotificationHandler({
    handleNotification: async () => ({
      shouldShowBanner: true,
      shouldShowList: true,
      shouldPlaySound: true,
      shouldSetBadge: false,
    }),
  });
  if (Platform.OS === 'android') {
    await Notifications.setNotificationChannelAsync(CHANNEL, {
      name: 'Time to leave',
      importance: Notifications.AndroidImportance.HIGH,
    });
  }
  ready = true;
}

/**
 * Schedules a local notification, asking for permission the first time.
 * Returns an id to cancel it with. Nothing leaves the phone.
 */
export async function scheduleLeaveReminder(
  at: Date,
  body: string,
): Promise<string> {
  await prepare();
  const Notifications = notifications();
  let permission = await Notifications.getPermissionsAsync();
  if (!permission.granted && permission.canAskAgain) {
    permission = await Notifications.requestPermissionsAsync();
  }
  if (!permission.granted) {
    throw new ReminderError(
      'Notifications are turned off for Wait It Out. Turn them on in Settings to get a reminder.',
    );
  }
  return Notifications.scheduleNotificationAsync({
    content: { title: 'Departure reminder', body },
    trigger: {
      type: Notifications.SchedulableTriggerInputTypes.DATE,
      date: at,
      channelId: CHANNEL,
    },
  });
}

export async function cancelLeaveReminder(id: string): Promise<void> {
  const Notifications = notifications();
  await Notifications.cancelScheduledNotificationAsync(id);
}

const CHANGE_ALERT_KEY = 'waitItOut.departureChangeAlertAt.v1';
const CHANGE_ALERT_COOLDOWN = 15 * 60_000;
let sendingChange = false;
let lastChangeAlert = 0;

/** Send at most one departure update in fifteen minutes, across trips and relaunches. */
export async function notifyDepartureChange(body: string): Promise<void> {
  if (sendingChange) {
    return;
  }
  sendingChange = true;
  try {
    const saved = await AsyncStorage.getItem(CHANGE_ALERT_KEY).catch(
      () => null,
    );
    if (
      Date.now() - Math.max(Number(saved) || 0, lastChangeAlert) <
      CHANGE_ALERT_COOLDOWN
    ) {
      return;
    }

    await prepare();
    const Notifications = notifications();
    if (!(await Notifications.getPermissionsAsync()).granted) {
      return;
    }
    await Notifications.scheduleNotificationAsync({
      content: { title: 'Departure time changed', body },
      trigger: Platform.OS === 'android' ? { channelId: CHANNEL } : null,
    });
    lastChangeAlert = Date.now();
    await AsyncStorage.setItem(CHANGE_ALERT_KEY, String(lastChangeAlert)).catch(
      () => {},
    );
  } finally {
    sendingChange = false;
  }
}

const DASHBOARD_REMINDER_KEY = 'waitItOut.dashboardReminderId.v1';
let dashboardReminderQueue = Promise.resolve();
let dashboardReminderId: string | undefined;

/** Replace the one reminder managed by the Expo dashboard. */
export function setDashboardReminder(at?: Date, body?: string): Promise<void> {
  const update = async () => {
    const previous =
      dashboardReminderId ??
      (await AsyncStorage.getItem(DASHBOARD_REMINDER_KEY).catch(() => null));
    if (previous) {
      await cancelLeaveReminder(previous);
      dashboardReminderId = undefined;
      await AsyncStorage.removeItem(DASHBOARD_REMINDER_KEY).catch(() => {});
    }
    if (at && body && at.getTime() > Date.now()) {
      dashboardReminderId = await scheduleLeaveReminder(at, body);
      await AsyncStorage.setItem(
        DASHBOARD_REMINDER_KEY,
        dashboardReminderId,
      ).catch(() => {});
    }
  };
  const result = dashboardReminderQueue.then(update);
  dashboardReminderQueue = result.catch(() => {});
  return result;
}
