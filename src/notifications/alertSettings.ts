import AsyncStorage from '@react-native-async-storage/async-storage';
import { REMINDER_LEAD_MINUTES } from '../lib/waitPlan';

const KEY = 'waitItOut.leaveAlerts.v1';
export const ALERT_LEADS = [5, 10, 15] as const;

export interface AlertSettings {
  /** Departure reminders: a nudge before it is time to go. */
  enabled: boolean;
  /** The reminder a newly confirmed departure starts with. */
  lead: (typeof ALERT_LEADS)[number];
  /** A notification when traffic moves a confirmed departure. */
  traffic: boolean;
  /** A notification when a confirmed departure may now arrive late. */
  delay: boolean;
}

export const DEFAULT_ALERTS: AlertSettings = {
  enabled: true,
  lead: REMINDER_LEAD_MINUTES,
  traffic: true,
  delay: true,
};

const flag = (value: unknown, fallback: boolean): boolean =>
  typeof value === 'boolean' ? value : fallback;

export async function loadAlertSettings(): Promise<AlertSettings> {
  try {
    const saved = JSON.parse((await AsyncStorage.getItem(KEY)) ?? 'null');
    return {
      enabled: flag(saved?.enabled, DEFAULT_ALERTS.enabled),
      lead:
        ALERT_LEADS.find(lead => lead === saved?.lead) ?? DEFAULT_ALERTS.lead,
      traffic: flag(saved?.traffic, DEFAULT_ALERTS.traffic),
      delay: flag(saved?.delay, DEFAULT_ALERTS.delay),
    };
  } catch {
    return DEFAULT_ALERTS;
  }
}

export async function saveAlertSettings(
  settings: AlertSettings,
): Promise<void> {
  await AsyncStorage.setItem(KEY, JSON.stringify(settings)).catch(() => {});
}
