import { StyleSheet, Text, View } from 'react-native';
import Svg, { Circle, Path, Text as SvgText } from 'react-native-svg';
import type { DepartureOption } from '../api/types';
import { formatTime } from '../lib/format';
import { useTheme } from './theme';

const WIDTH = 320;
const HEIGHT = 160;
const LEFT = 30;
const RIGHT = 295;
const TOP = 25;
const BOTTOM = 110;

/** Drive time by departure, as a line, with the recommended time marked. */
export function TrafficChart({
  options,
  recommendedAt,
}: {
  options: DepartureOption[];
  recommendedAt: string;
}) {
  const theme = useTheme();
  if (options.length < 2) {
    return null;
  }
  const drives = options.map(option => option.driveMinutes);
  const min = Math.min(...drives);
  const range = Math.max(1, Math.max(...drives) - min);
  const step = (RIGHT - LEFT - 20) / (options.length - 1);
  const points = options.map((option, i) => ({
    x: LEFT + 10 + i * step,
    y: BOTTOM - ((BOTTOM - TOP) * (option.driveMinutes - min)) / range,
  }));
  const line = points
    .map(({ x, y }, i) => `${i ? 'L' : 'M'}${x} ${y}`)
    .join(' ');
  const recommended = options.findIndex(o => o.departAt === recommendedAt);

  return (
    <View
      accessible
      accessibilityLabel={`Estimated drive time. ${options
        .map(
          o => `${formatTime(o.departAt)}: ${Math.round(o.driveMinutes)} min`,
        )
        .join(', ')}`}
      style={[
        styles.box,
        { backgroundColor: theme.card, borderColor: theme.border },
      ]}
    >
      <Text style={[styles.title, { color: theme.text }]}>
        Estimated drive time <Text style={{ color: theme.muted }}>minutes</Text>
      </Text>
      <Svg width="100%" height={HEIGHT} viewBox={`0 0 ${WIDTH} ${HEIGHT}`}>
        <Path
          d={`M${LEFT} ${TOP - 5}V${BOTTOM + 20}H${RIGHT}M${LEFT} ${
            (TOP + BOTTOM) / 2
          }H${RIGHT}`}
          stroke={theme.border}
          fill="none"
        />
        <Path
          d={`${line}V${BOTTOM + 20}H${points[0].x}Z`}
          fill={theme.accentSoft}
        />
        <Path d={line} stroke={theme.accent} strokeWidth={3} fill="none" />
        {options.map((option, i) => (
          <Circle
            key={option.departAt}
            cx={points[i].x}
            cy={points[i].y}
            r={i === recommended ? 7 : 4.5}
            fill={theme.accent}
            stroke={i === recommended ? theme.text : undefined}
            strokeWidth={i === recommended ? 2 : 0}
          />
        ))}
        {options.map((option, i) => (
          <SvgText
            key={`${option.departAt}-time`}
            x={points[i].x}
            y={HEIGHT - 8}
            fontSize={10}
            fontWeight={i === recommended ? '700' : '400'}
            fill={theme.muted}
            textAnchor="middle"
          >
            {formatTime(option.departAt).replace(/\s?[AP]M$/, '')}
          </SvgText>
        ))}
        {options.map((option, i) => (
          <SvgText
            key={`${option.departAt}-drive`}
            x={points[i].x}
            y={points[i].y - 11}
            fontSize={11}
            fill={theme.text}
            textAnchor="middle"
          >
            {Math.round(option.driveMinutes)}
          </SvgText>
        ))}
      </Svg>
    </View>
  );
}

const styles = StyleSheet.create({
  box: { borderWidth: 1, borderRadius: 20, padding: 14, marginTop: 12 },
  title: { fontSize: 14, fontWeight: '700', marginBottom: 4 },
});
