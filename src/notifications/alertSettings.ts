import AsyncStorage from '@react-native-async-storage/async-storage';
import { REMINDER_LEAD_MINUTES } from '../lib/waitPlan';

const KEY = 'waitItOut.leaveAlerts.v1';
export const ALERT_LEADS = [5, 10, 15] as const;

export interface AlertSettings {
  enabled: boolean;
  lead: (typeof ALERT_LEADS)[number];
}

const DEFAULT: AlertSettings = { enabled: true, lead: REMINDER_LEAD_MINUTES };

export async function loadAlertSettings(): Promise<AlertSettings> {
  try {
    const saved = JSON.parse((await AsyncStorage.getItem(KEY)) ?? 'null');
    return {
      enabled:
        typeof saved?.enabled === 'boolean' ? saved.enabled : DEFAULT.enabled,
      lead: ALERT_LEADS.find(lead => lead === saved?.lead) ?? DEFAULT.lead,
    };
  } catch {
    return DEFAULT;
  }
}

export async function saveAlertSettings(
  settings: AlertSettings,
): Promise<void> {
  await AsyncStorage.setItem(KEY, JSON.stringify(settings)).catch(() => {});
}
