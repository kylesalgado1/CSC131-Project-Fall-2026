import { StyleSheet, Text, View } from 'react-native';
import type { DepartureOption } from '../api/types';
import { departuresAround } from '../lib/departureWindow';
import { formatTime } from '../lib/format';
import { Collapsible } from './Collapsible';
import { useTheme } from './theme';

export function DepartureChart({
  slots,
  recommended,
}: {
  slots: DepartureOption[];
  recommended: DepartureOption;
}) {
  const theme = useTheme();
  const options = departuresAround(slots, recommended, 5);
  const maxDrive = Math.max(1, ...options.map(option => option.driveMinutes));

  return (
    <Collapsible
      title="Departure chart"
      summary={`Recommended departure at ${formatTime(recommended.departAt)}`}
    >
      {options.map(option => {
        const isRecommended = option === recommended;
        const color = isRecommended ? theme.accent : theme.muted;
        return (
          <View key={option.departAt} style={styles.row}>
            <Text style={[styles.time, { color: theme.text }]}>
              {formatTime(option.departAt)}
              {isRecommended ? ' · Recommended' : ''}
            </Text>
            <View style={styles.measure}>
              <View style={[styles.track, { backgroundColor: theme.chip }]}>
                <View
                  style={[
                    styles.bar,
                    {
                      backgroundColor: color,
                      width: `${(100 * option.driveMinutes) / maxDrive}%`,
                    },
                  ]}
                />
              </View>
              <Text style={[styles.duration, { color: theme.text }]}>
                {option.driveMinutes} min
              </Text>
            </View>
          </View>
        );
      })}
    </Collapsible>
  );
}

const styles = StyleSheet.create({
  row: { marginTop: 8 },
  time: { fontWeight: '600' },
  measure: { flexDirection: 'row', alignItems: 'center', gap: 10 },
  track: { flex: 1, borderRadius: 4, overflow: 'hidden' },
  bar: { height: 8, borderRadius: 4 },
  duration: { width: 52, textAlign: 'right' },
});
