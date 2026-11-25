import { ReactElement } from 'react';
import Svg, { Circle, Path, Rect } from 'react-native-svg';
import { useTheme } from './theme';

export type IconName =
  | 'home'
  | 'calendar'
  | 'settings'
  | 'arrow'
  | 'back'
  | 'chevron'
  | 'clock'
  | 'car'
  | 'bell'
  | 'pin'
  | 'plus'
  | 'check'
  | 'close'
  | 'layers'
  | 'user'
  | 'sliders'
  | 'swap';

const SHAPES: Record<IconName, ReactElement> = {
  home: <Path d="m3 10 9-7 9 7v10a1 1 0 0 1-1 1h-5v-7H9v7H4a1 1 0 0 1-1-1Z" />,
  calendar: (
    <>
      <Rect x="3" y="5" width="18" height="16" rx="3" />
      <Path d="M7 3v4m10-4v4M3 11h18M7 15h2m4 0h2m-8 3h2" />
    </>
  ),
  settings: (
    <>
      <Path d="m10 3-1 3-3 1-3 3 2 2-1 3 2 3 3-1 2 4h3l1-3 3-1 3-3-2-2 1-3-2-3-3 1-2-4Z" />
      <Circle cx="12" cy="12" r="3" />
    </>
  ),
  arrow: <Path d="M5 12h14m-6-6 6 6-6 6" />,
  back: <Path d="m14 5-7 7 7 7" />,
  chevron: <Path d="m9 5 7 7-7 7" />,
  clock: (
    <>
      <Circle cx="12" cy="12" r="9" />
      <Path d="M12 7v5l3 2" />
    </>
  ),
  car: <Path d="m4 10 2-6h12l2 6M3 10h18v8H3zM5 18v3m14-3v3M7 14h1m8 0h1" />,
  bell: <Path d="M18 8a6 6 0 0 0-12 0c0 7-3 7-3 9h18c0-2-3-2-3-9M10 21h4" />,
  pin: (
    <>
      <Path d="M19 10c0 5-7 11-7 11S5 15 5 10a7 7 0 1 1 14 0Z" />
      <Circle cx="12" cy="10" r="2" />
    </>
  ),
  plus: <Path d="M12 5v14M5 12h14" />,
  check: <Path d="m5 12 4 4L19 6" />,
  close: <Path d="m6 6 12 12M6 18 18 6" />,
  layers: <Path d="m12 3 10 5-10 5L2 8ZM2 12l10 5 10-5M2 16l10 5 10-5" />,
  user: (
    <>
      <Circle cx="12" cy="8" r="4" />
      <Path d="M4 21c1-4 4-6 8-6s7 2 8 6" />
    </>
  ),
  sliders: <Path d="M4 7h10m4 0h2M4 17h4m4 0h8M14 4v6M8 14v6" />,
  swap: <Path d="M7 4v16m0 0-3-3m3 3 3-3M17 20V4m0 0-3 3m3-3 3 3" />,
};

/** A line icon from the prototype's set, drawn in the given color. */
export function Icon({
  name,
  size = 22,
  color,
}: {
  name: IconName;
  size?: number;
  color?: string;
}) {
  const theme = useTheme();
  return (
    <Svg
      width={size}
      height={size}
      viewBox="0 0 24 24"
      fill="none"
      stroke={color ?? theme.text}
      strokeWidth={1.7}
      strokeLinecap="round"
      strokeLinejoin="round"
      accessibilityElementsHidden
      importantForAccessibility="no-hide-descendants"
    >
      {SHAPES[name]}
    </Svg>
  );
}
