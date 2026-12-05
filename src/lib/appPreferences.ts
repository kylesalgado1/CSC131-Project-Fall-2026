import AsyncStorage from '@react-native-async-storage/async-storage';

const KEY = 'waitItOut.appPreferences.v1';

export interface AppPreferences {
  /** Follow the phone, or always light or dark. */
  theme: 'system' | 'light' | 'dark';
  /** What Home shows: the next planned trip, or the quick drive. */
  home: 'next' | 'quick';
}

export const DEFAULT_PREFERENCES: AppPreferences = {
  theme: 'system',
  home: 'next',
};

export async function loadPreferences(): Promise<AppPreferences> {
  try {
    const saved = JSON.parse((await AsyncStorage.getItem(KEY)) ?? 'null');
    return {
      theme: ['system', 'light', 'dark'].includes(saved?.theme)
        ? saved.theme
        : DEFAULT_PREFERENCES.theme,
      home: ['next', 'quick'].includes(saved?.home)
        ? saved.home
        : DEFAULT_PREFERENCES.home,
    };
  } catch {
    return DEFAULT_PREFERENCES;
  }
}

export async function savePreferences(value: AppPreferences): Promise<void> {
  await AsyncStorage.setItem(KEY, JSON.stringify(value)).catch(() => {});
}
