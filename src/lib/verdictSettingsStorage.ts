import AsyncStorage from '@react-native-async-storage/async-storage';
import { COMMUTE_GOALS, DEFAULT_SETTINGS, VerdictSettings } from './request';

const KEY = 'waitItOut.verdictPreferences.v1';

export async function loadVerdictSettings(): Promise<VerdictSettings> {
  try {
    const saved = JSON.parse((await AsyncStorage.getItem(KEY)) ?? 'null');
    return {
      goal:
        COMMUTE_GOALS.find(({ value }) => value === saved?.goal)?.value ??
        DEFAULT_SETTINGS.goal,
      minSavingsMinutes:
        Number.isInteger(saved?.minSavingsMinutes) &&
        saved.minSavingsMinutes >= 0 &&
        saved.minSavingsMinutes <= 180
          ? saved.minSavingsMinutes
          : DEFAULT_SETTINGS.minSavingsMinutes,
    };
  } catch {
    return DEFAULT_SETTINGS;
  }
}

export async function saveVerdictSettings({
  goal,
  minSavingsMinutes,
}: VerdictSettings): Promise<void> {
  await AsyncStorage.setItem(
    KEY,
    JSON.stringify({ goal, minSavingsMinutes }),
  ).catch(() => {});
}
