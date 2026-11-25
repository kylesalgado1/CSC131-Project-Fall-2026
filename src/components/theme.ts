import { useColorScheme } from 'react-native';
import { createContext, useContext } from 'react';
import { Confidence } from '../api/types';
import { Tone } from '../lib/verdictView';

export interface Theme {
  dark: boolean;
  background: string;
  card: string;
  text: string;
  muted: string;
  border: string;
  chip: string;
  accent: string;
  /** A pale wash of the accent, behind selected rows and icons. */
  accentSoft: string;
  onAccent: string;
  /** Destructive actions such as "Delete trip". */
  danger: string;
  /** The floating tab bar and bottom sheets. */
  raised: string;
  tone: Record<Tone, string>;
  confidence: Record<Confidence, string>;
}

const LIGHT: Theme = {
  dark: false,
  background: '#edf2f7',
  card: '#ffffff',
  text: '#152e48',
  muted: '#4f6177',
  border: '#d5dfe9',
  chip: '#e4ebf2',
  accent: '#0969da',
  accentSoft: '#edf5ff',
  onAccent: '#ffffff',
  danger: '#b42318',
  raised: '#ffffff',
  tone: { go: '#0969da', wait: '#0969da', late: '#c2410c' },
  confidence: { High: '#17803d', Medium: '#a16207', Low: '#b42318' },
};

const DARK: Theme = {
  dark: true,
  background: '#090e19',
  card: '#111b2b',
  text: '#eff4fa',
  muted: '#a2b1c2',
  border: '#29384b',
  chip: '#1a283b',
  accent: '#77f4dd',
  accentSoft: '#163331',
  onAccent: '#06231f',
  danger: '#f87171',
  raised: '#16233a',
  tone: { go: '#77f4dd', wait: '#77f4dd', late: '#fb923c' },
  confidence: { High: '#4ade80', Medium: '#facc15', Low: '#f87171' },
};

/** Forces light or dark, such as from the Appearance setting. */
export const ThemeOverride = createContext<'light' | 'dark' | undefined>(
  undefined,
);

export const useTheme = (): Theme => {
  const override = useContext(ThemeOverride);
  const system = useColorScheme();
  return (override ?? system) === 'dark' ? DARK : LIGHT;
};
