import AsyncStorage from '@react-native-async-storage/async-storage';
import { act } from 'react-test-renderer';
import { DepartureOption } from '../../api/types';
import { renderHook } from '../../testing';
import { Reminders, useDeparture } from '../useDeparture';

const NOW = new Date('2026-10-21T14:00:00Z');
const option = (minutes: number): DepartureOption => ({
  departAt: new Date(NOW.getTime() + minutes * 60_000).toISOString(),
  arriveAt: new Date(NOW.getTime() + (minutes + 40) * 60_000).toISOString(),
  driveMinutes: 40,
});

function fakeReminders() {
  let next = 0;
  const reminders: Reminders & {
    schedule: jest.Mock;
    cancel: jest.Mock;
  } = {
    schedule: jest.fn(async () => `n${++next}`),
    cancel: jest.fn(async () => {}),
  };
  return reminders;
}

const settle = () => act(async () => {});

function mount(
  reminders: Reminders,
  input: Partial<Parameters<typeof useDeparture>[0]> = {},
) {
  return renderHook(() =>
    useDeparture({
      tripKey: 'live|campus',
      remindersOn: true,
      defaultLead: 10,
      reminders,
      now: () => NOW,
      ...input,
    }),
  );
}

beforeEach(() => AsyncStorage.clear());

it('schedules a reminder before a confirmed departure', async () => {
  const reminders = fakeReminders();
  const { result } = mount(reminders);
  await settle();
  act(() => result.current.confirm(option(60), true));
  await settle();

  expect(result.current.departure).toMatchObject({
    departAt: option(60).departAt,
    reminder: 10,
    follows: true,
  });
  expect(reminders.schedule).toHaveBeenCalledTimes(1);
  const [at, body] = reminders.schedule.mock.calls[0];
  expect((at as Date).getTime()).toBe(NOW.getTime() + 50 * 60_000);
  expect(body).toContain('Estimated drive: 40 min');
});

it('moves the reminder when the departure or the reminder changes', async () => {
  const reminders = fakeReminders();
  const { result } = mount(reminders);
  await settle();
  act(() => result.current.confirm(option(60), true));
  await settle();
  act(() => result.current.move(option(75)));
  await settle();
  expect(reminders.cancel).toHaveBeenCalledWith('n1');
  expect(reminders.schedule).toHaveBeenCalledTimes(2);

  act(() => result.current.setReminder(-1));
  await settle();
  expect(reminders.cancel).toHaveBeenCalledWith('n2');
  expect(reminders.schedule).toHaveBeenCalledTimes(2);
});

it('sends nothing while departure reminders are off', async () => {
  const reminders = fakeReminders();
  const { result } = mount(reminders, { remindersOn: false });
  await settle();
  act(() => result.current.confirm(option(60), true));
  await settle();
  expect(result.current.departure).toBeDefined();
  expect(reminders.schedule).not.toHaveBeenCalled();
});

it('remembers the departure without scheduling a second reminder', async () => {
  const reminders = fakeReminders();
  const first = mount(reminders);
  await settle();
  act(() => first.result.current.confirm(option(60), true));
  await settle();
  first.unmount();

  const again = mount(reminders);
  await settle();
  expect(again.result.current.departure?.departAt).toBe(option(60).departAt);
  expect(reminders.schedule).toHaveBeenCalledTimes(1);
});

it('belongs to one trip, and goes away once the drive is over', async () => {
  const reminders = fakeReminders();
  const { result, rerender } = mount(reminders);
  await settle();
  act(() => result.current.confirm(option(60), true));
  await settle();

  rerender(() =>
    useDeparture({
      tripKey: 'live|elsewhere',
      remindersOn: true,
      defaultLead: 10,
      reminders,
      now: () => NOW,
    }),
  );
  expect(result.current.departure).toBeUndefined();

  rerender(() =>
    useDeparture({
      tripKey: 'live|campus',
      remindersOn: true,
      defaultLead: 10,
      reminders,
      now: () => new Date(NOW.getTime() + 120 * 60_000),
    }),
  );
  expect(result.current.departure).toBeUndefined();
});

it('shows why a reminder could not be set', async () => {
  const reminders = fakeReminders();
  reminders.schedule.mockRejectedValue(new Error('Notifications are off.'));
  const { result } = mount(reminders);
  await settle();
  act(() => result.current.confirm(option(60), true));
  await settle();
  expect(result.current.error).toBe('Notifications are off.');
});
