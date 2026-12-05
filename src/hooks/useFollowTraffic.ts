import { useEffect, useRef, useState } from 'react';
import { DepartureOption, VerdictResponse } from '../api/types';
import { formatTime } from '../lib/format';
import { AlertSettings } from '../notifications/alertSettings';
import { notifyDepartureChange } from '../notifications/leaveReminder';
import { ConfirmedDeparture } from './useDeparture';

/** A move this big is news: a notice with Undo, and a notification. */
const NOTICE_MINUTES = 10;

interface Input {
  response?: VerdictResponse;
  departure?: ConfirmedDeparture;
  /** Moves the confirmed departure, keeping its reminder. */
  move: (option: DepartureOption) => void;
  alerts: Pick<AlertSettings, 'traffic' | 'delay'>;
  /** The trip on screen. A notice from another trip is dropped. */
  tripKey: string;
  notify?: (body: string) => Promise<void>;
}

/**
 * Keeps a confirmed recommended departure on the recommended time as traffic
 * changes. A move of ten minutes or more is returned, for a notice with Undo,
 * and sent as a notification when Traffic updates is on. A departure that
 * may now arrive late is sent once, when Delay alerts is on.
 */
export function useFollowTraffic({
  response,
  departure,
  move,
  alerts,
  tripKey,
  notify = body => notifyDepartureChange(body),
}: Input) {
  const [moved, setMoved] = useState<{
    before: DepartureOption;
    after: DepartureOption;
  }>();
  useEffect(() => {
    setMoved(undefined);
  }, [tripKey]);

  const followed = useRef<string | undefined>(undefined);
  useEffect(() => {
    if (
      !response ||
      !departure?.follows ||
      response.verdict.action === 'no_rush'
    ) {
      return;
    }
    const next = response.verdict.recommended;
    if (
      next.departAt === departure.departAt ||
      followed.current === response.verdict.generatedAt
    ) {
      return;
    }
    followed.current = response.verdict.generatedAt;
    const shift =
      (Date.parse(next.departAt) - Date.parse(departure.departAt)) / 60_000;
    move(next);
    if (Math.abs(shift) < NOTICE_MINUTES) {
      return;
    }
    setMoved({ before: departure, after: next });
    if (alerts.traffic) {
      notify(
        Date.parse(next.departAt) <= Date.now()
          ? 'Traffic changed. Leave now.'
          : `Traffic changed, so your departure moved ${
              shift < 0 ? 'earlier' : 'later'
            } to ${formatTime(next.departAt)}.`,
      ).catch(() => {});
    }
    // Only a new answer should move the departure.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [response]);

  const warnedLate = useRef<string | undefined>(undefined);
  const lateBy = response?.verdict.lateByMinutes;
  useEffect(() => {
    if (
      !departure ||
      lateBy === undefined ||
      !alerts.delay ||
      warnedLate.current === departure.departAt
    ) {
      return;
    }
    warnedLate.current = departure.departAt;
    notify(`Heads-up: you may arrive about ${lateBy} minutes late.`).catch(
      () => {},
    );
    // The notifier is fixed for the life of the screen.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [departure, lateBy, alerts.delay]);

  return { moved, dismiss: () => setMoved(undefined) };
}
