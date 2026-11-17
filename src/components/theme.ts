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
  onAccent: string;
  tone: Record<Tone, string>;
  confidence: Record<Confidence, string>;
}

const LIGHT: Theme = {
  dark: false,
  background: '#f5f6f8',
  card: '#ffffff',
  text: '#171a20',
  muted: '#5a6572',
  border: '#e3e5e9',
  chip: '#e8ecf1',
  accent: '#2563eb',
  onAccent: '#ffffff',
  tone: { go: '#2563eb', wait: '#2563eb', late: '#c2410c' },
  confidence: { High: '#17803d', Medium: '#a16207', Low: '#b42318' },
};

const DARK: Theme = {
  dark: true,
  background: '#0c0f13',
  card: '#171b21',
  text: '#f1f4f8',
  muted: '#9ca6b2',
  border: '#2a3038',
  chip: '#232932',
  accent: '#5b93ff',
  onAccent: '#0c0f13',
  tone: { go: '#78a7ff', wait: '#7aa7ff', late: '#fb923c' },
  confidence: { High: '#4ade80', Medium: '#facc15', Low: '#f87171' },
};

export const ThemeOverride = createContext<'light' | 'dark' | undefined>(
  undefined,
);

export const useTheme = (): Theme => {
  const override = useContext(ThemeOverride);
  const system = useColorScheme();
  return (override ?? system) === 'dark' ? DARK : LIGHT;
};
