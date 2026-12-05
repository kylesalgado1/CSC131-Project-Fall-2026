import AsyncStorage from '@react-native-async-storage/async-storage';
import * as Notifications from 'expo-notifications';
import { notifyDepartureChange, setDashboardReminder } from '../leaveReminder';

jest.mock('expo-notifications', () => ({
  getPermissionsAsync: jest.fn(async () => ({ granted: true })),
  scheduleNotificationAsync: jest.fn(async () => 'change-id'),
  cancelScheduledNotificationAsync: jest.fn(async () => undefined),
  SchedulableTriggerInputTypes: { DATE: 'date' },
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

it('replaces and cancels the dashboard reminder in order', async () => {
  const schedule = jest.mocked(Notifications.scheduleNotificationAsync);
  schedule
    .mockClear()
    .mockResolvedValueOnce('first')
    .mockResolvedValueOnce('second');
  const first = new Date(Date.now() + 60_000);
  const second = new Date(first.getTime() + 60_000);

  await Promise.all([
    setDashboardReminder(first, 'First departure'),
    setDashboardReminder(second, 'Updated departure'),
    setDashboardReminder(),
  ]);

  expect(schedule).toHaveBeenCalledTimes(2);
  expect(schedule.mock.calls[1][0].trigger).toEqual(
    expect.objectContaining({ date: second }),
  );
  expect(
    Notifications.cancelScheduledNotificationAsync,
  ).toHaveBeenNthCalledWith(1, 'first');
  expect(
    Notifications.cancelScheduledNotificationAsync,
  ).toHaveBeenNthCalledWith(2, 'second');
  expect(
    await AsyncStorage.getItem('waitItOut.dashboardReminderId.v1'),
  ).toBeNull();
});
