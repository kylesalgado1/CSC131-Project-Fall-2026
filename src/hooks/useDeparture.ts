import AsyncStorage from '@react-native-async-storage/async-storage';
import { useCallback, useEffect, useRef, useState } from 'react';
import { DepartureOption } from '../api/types';
import { formatDuration, formatTime } from '../lib/format';
import { reminderTime } from '../lib/waitPlan';
import {
  cancelLeaveReminder,
  scheduleLeaveReminder,
} from '../notifications/leaveReminder';

const KEY = 'waitItOut.confirmedDeparture.v1';

/** Minutes before departure to remind, or -1 for no reminder. */
export const REMINDER_CHOICES = [0, 5, 10, 15, -1] as const;
export const NO_REMINDER = -1;

/** A departure the user said they will take, and its reminder. */
export interface ConfirmedDeparture extends DepartureOption {
  /** Which trip, on which day, it is for. */
  tripKey: string;
  /** Minutes before departure to remind, or -1 for none. */
  reminder: number;
  /** True when it was the recommended time, so it follows traffic. */
  follows: boolean;
  /** The scheduled notification, so it can be moved or cancelled. */
  notificationId?: string;
  /** Which departure and reminder the notification was set for. */
  scheduledFor?: string;
}

export interface Reminders {
  schedule(at: Date, body: string): Promise<string>;
  cancel(id: string): Promise<void>;
}

// Looked up on each call, so tests can replace the notification module.
const DEFAULT_REMINDERS: Reminders = {
  schedule: (at, body) => scheduleLeaveReminder(at, body),
  cancel: id => cancelLeaveReminder(id),
};

export const reminderLabel = (minutes: number): string =>
  minutes < 0
    ? 'Off'
    : minutes === 0
    ? 'At departure'
    : `${minutes} min before`;

export const reminderChoiceLabel = (minutes: number): string =>
  minutes < 0
    ? 'No reminder'
    : minutes === 0
    ? 'At departure'
    : `${minutes} minutes before`;

function parse(value: unknown): ConfirmedDeparture | undefined {
  const d = value as Partial<ConfirmedDeparture> | null;
  return d &&
    typeof d.tripKey === 'string' &&
    typeof d.departAt === 'string' &&
    typeof d.arriveAt === 'string' &&
    Number.isFinite(d.driveMinutes) &&
    Number.isFinite(d.reminder)
    ? (d as ConfirmedDeparture)
    : undefined;
}

interface Input {
  /** The trip on screen. A departure confirmed for another trip is hidden. */
  tripKey: string;
  /** Departure reminders are on in Alerts. */
  remindersOn: boolean;
  /** The reminder a new confirmation starts with. */
  defaultLead: number;
  reminders?: Reminders;
  now?: () => Date;
}

/**
 * The departure the user confirmed, saved on the phone, with a real
 * notification scheduled before it. Moving the departure or changing the
 * reminder moves the notification; confirming another trip replaces it.
 */
export function useDeparture({
  tripKey,
  remindersOn,
  defaultLead,
  reminders = DEFAULT_REMINDERS,
  now = () => new Date(),
}: Input) {
  const [saved, setSaved] = useState<ConfirmedDeparture>();
  const [loaded, setLoaded] = useState(false);
  const [error, setError] = useState<string>();
  const latest = useRef({ reminders, now });
  latest.current = { reminders, now };

  useEffect(() => {
    let alive = true;
    AsyncStorage.getItem(KEY)
      .then(text => parse(JSON.parse(text ?? 'null')))
      .catch(() => undefined)
      .then(value => {
        if (alive) {
          setSaved(value);
          setLoaded(true);
        }
      });
    return () => {
      alive = false;
    };
  }, []);

  useEffect(() => {
    if (!loaded) {
      return;
    }
    (saved
      ? AsyncStorage.setItem(KEY, JSON.stringify(saved))
      : AsyncStorage.removeItem(KEY)
    ).catch(() => {});
  }, [saved, loaded]);

  // Keep the notification in step with the departure and its reminder.
  const wanted =
    saved && remindersOn && saved.reminder >= 0
      ? `${saved.departAt}|${saved.reminder}`
      : '';
  useEffect(() => {
    if (!loaded || !saved || (saved.scheduledFor ?? '') === wanted) {
      return;
    }
    const { reminders: r, now: clock } = latest.current;
    const old = saved.notificationId;
    if (old) {
      r.cancel(old).catch(() => {});
    }
    const at = wanted
      ? reminderTime(saved.departAt, clock(), saved.reminder)
      : undefined;
    const settle = (notificationId?: string) =>
      setSaved(current =>
        current && current.departAt === saved.departAt
          ? { ...current, notificationId, scheduledFor: wanted }
          : current,
      );
    if (!at) {
      settle(undefined);
      return;
    }
    let cancelled = false;
    r.schedule(
      at,
      `Leave at ${formatTime(saved.departAt)} to arrive around ${formatTime(
        saved.arriveAt,
      )}. Estimated drive: ${formatDuration(saved.driveMinutes)}.`,
    )
      .then(id => {
        if (cancelled) {
          r.cancel(id).catch(() => {});
        } else {
          setError(undefined);
          settle(id);
        }
      })
      .catch(failure => {
        if (!cancelled) {
          setError(
            failure instanceof Error ? failure.message : String(failure),
          );
          settle(undefined);
        }
      });
    return () => {
      cancelled = true;
    };
  }, [loaded, saved, wanted]);

  const confirm = useCallback(
    (option: DepartureOption, follows: boolean) =>
      setSaved(current => ({
        departAt: option.departAt,
        arriveAt: option.arriveAt,
        driveMinutes: option.driveMinutes,
        tripKey,
        reminder: current?.tripKey === tripKey ? current.reminder : defaultLead,
        follows,
        // Carried over so the old notification is cancelled.
        notificationId: current?.notificationId,
        scheduledFor: current?.scheduledFor,
      })),
    [tripKey, defaultLead],
  );

  const setReminder = useCallback(
    (reminder: number) =>
      setSaved(current => current && { ...current, reminder }),
    [],
  );

  /** Moves the departure, keeping its reminder: traffic changed, or Undo. */
  const move = useCallback(
    (option: DepartureOption) =>
      setSaved(
        current =>
          current && {
            ...current,
            departAt: option.departAt,
            arriveAt: option.arriveAt,
            driveMinutes: option.driveMinutes,
          },
      ),
    [],
  );

  const clear = useCallback(() => {
    setSaved(current => {
      if (current?.notificationId) {
        latest.current.reminders.cancel(current.notificationId).catch(() => {});
      }
      return undefined;
    });
  }, []);

  // Shown until the drive should be over.
  const departure =
    saved &&
    saved.tripKey === tripKey &&
    Date.parse(saved.arriveAt) > now().getTime()
      ? saved
      : undefined;

  return { departure, loaded, error, confirm, setReminder, move, clear };
}
