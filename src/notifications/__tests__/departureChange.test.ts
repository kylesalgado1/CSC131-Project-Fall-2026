import AsyncStorage from '@react-native-async-storage/async-storage';
import * as Notifications from 'expo-notifications';
import { notifyDepartureChange } from '../leaveReminder';

jest.mock('expo-notifications', () => ({
  getPermissionsAsync: jest.fn(async () => ({ granted: true })),
  scheduleNotificationAsync: jest.fn(async () => 'change-id'),
  setNotificationHandler: jest.fn(),
  setNotificationChannelAsync: jest.fn(async () => ({})),
  AndroidImportance: { HIGH: 4 },
}));

it('honors the saved cooldown and serializes simultaneous alerts', async () => {
  const start = new Date('2026-11-23T16:00:00Z').getTime();
  jest.useFakeTimers().setSystemTime(start);
  try {
    await AsyncStorage.setItem(
      'waitItOut.departureChangeAlertAt.v1',
      String(start - 5 * 60_000),
    );
    await notifyDepartureChange('Still within the cooldown');
    expect(Notifications.scheduleNotificationAsync).not.toHaveBeenCalled();

    jest.setSystemTime(start + 10 * 60_000);
    await Promise.all([
      notifyDepartureChange('Departure moved earlier.'),
      notifyDepartureChange('Duplicate update.'),
    ]);
    expect(Notifications.scheduleNotificationAsync).toHaveBeenCalledTimes(1);
    expect(Notifications.scheduleNotificationAsync).toHaveBeenCalledWith(
      expect.objectContaining({
        content: {
          title: 'Departure time changed',
          body: 'Departure moved earlier.',
        },
      }),
    );
    await notifyDepartureChange('Inside the new cooldown');
    expect(Notifications.scheduleNotificationAsync).toHaveBeenCalledTimes(1);
  } finally {
    jest.useRealTimers();
  }
});
