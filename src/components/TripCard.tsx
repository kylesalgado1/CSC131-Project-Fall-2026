import {
  ActivityIndicator,
  Pressable,
  StyleSheet,
  Text,
  View,
} from 'react-native';
import { RecentTrip, recentTripKey } from '../trip/storage';
import { startLabel } from '../trip/types';
import { Icon } from './Icon';
import { useTheme } from './theme';

interface Props {
  fromLabel: string;
  /** True when the start is the phone's position. */
  fromIsCurrent: boolean;
  /** True while waiting for the phone to say where it is. */
  locating: boolean;
  toLabel?: string;
  onPressFrom: () => void;
  onPressTo: () => void;
  /** Absent when there is nothing sensible to swap. */
  onSwap?: () => void;
  recentTrips?: RecentTrip[];
  onRecentTrip?: (trip: RecentTrip) => void;
}

/**
 * Where from and where to, with one tap on either to change it. The
 * prototype's route card, without a map: the app does not draw real routes.
 */
export function TripCard({
  fromLabel,
  fromIsCurrent,
  locating,
  toLabel,
  onPressFrom,
  onPressTo,
  onSwap,
  recentTrips = [],
  onRecentTrip,
}: Props) {
  const theme = useTheme();
  return (
    <View
      style={[
        styles.card,
        { backgroundColor: theme.card, borderColor: theme.border },
      ]}
    >
      <Pressable
        accessibilityRole="button"
        accessibilityLabel={`Start: ${fromLabel}. Tap to change.`}
        onPress={onPressFrom}
        style={styles.row}
      >
        <View style={styles.marker}>
          <View style={[styles.dot, { borderColor: theme.accent }]} />
        </View>
        <View style={styles.text}>
          <Text style={[styles.label, { color: theme.muted }]}>From</Text>
          <Text numberOfLines={1} style={[styles.value, { color: theme.text }]}>
            {fromLabel}
          </Text>
        </View>
        {fromIsCurrent && locating ? (
          <ActivityIndicator color={theme.accent} />
        ) : (
          <Text style={[styles.edit, { color: theme.accent }]}>Edit</Text>
        )}
      </Pressable>

      <View style={[styles.line, { backgroundColor: theme.border }]} />

      <Pressable
        accessibilityRole="button"
        accessibilityLabel={
          toLabel
            ? `Destination: ${toLabel}. Tap to change.`
            : 'Choose a destination.'
        }
        onPress={onPressTo}
        style={styles.row}
      >
        <View style={styles.marker}>
          <Icon name="pin" size={16} color={theme.accent} />
        </View>
        <View style={styles.text}>
          <Text style={[styles.label, { color: theme.muted }]}>To</Text>
          <Text
            numberOfLines={1}
            style={[
              styles.value,
              { color: toLabel ? theme.text : theme.muted },
            ]}
          >
            {toLabel ?? 'Where are you going?'}
          </Text>
        </View>
        <Text style={[styles.edit, { color: theme.accent }]}>Edit</Text>
      </Pressable>

      {onSwap ? (
        <Pressable
          accessibilityRole="button"
          accessibilityLabel="Swap start and destination"
          onPress={onSwap}
          style={[styles.swap, { backgroundColor: theme.chip }]}
        >
          <Icon name="swap" size={18} color={theme.text} />
        </Pressable>
      ) : null}
      {recentTrips.length > 0 && onRecentTrip && (
        <View style={[styles.recent, { borderColor: theme.border }]}>
          <Text style={[styles.recentLabel, { color: theme.muted }]}>
            RECENT TRIPS
          </Text>
          {recentTrips.map(recent => (
            <Pressable
              accessibilityRole="button"
              key={recentTripKey(recent)}
              onPress={() => onRecentTrip(recent)}
              style={styles.recentRow}
            >
              <Icon name="clock" size={16} color={theme.muted} />
              <Text style={[styles.recentText, { color: theme.text }]}>
                {startLabel(recent.from)} → {recent.to.name}
              </Text>
            </Pressable>
          ))}
        </View>
      )}
    </View>
  );
}

const styles = StyleSheet.create({
  card: {
    borderWidth: 1,
    borderRadius: 24,
    marginTop: 14,
    paddingHorizontal: 16,
    paddingVertical: 6,
  },
  row: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 12,
    minHeight: 60,
    paddingRight: 52,
  },
  marker: { width: 20, alignItems: 'center' },
  dot: { width: 12, height: 12, borderRadius: 6, borderWidth: 3 },
  text: { flex: 1 },
  label: { fontSize: 12, fontWeight: '600' },
  value: { fontSize: 17, fontWeight: '700', marginTop: 1 },
  edit: { fontSize: 14, fontWeight: '700' },
  line: { height: StyleSheet.hairlineWidth, marginLeft: 32 },
  swap: {
    position: 'absolute',
    right: 14,
    top: 46,
    width: 38,
    height: 38,
    borderRadius: 19,
    alignItems: 'center',
    justifyContent: 'center',
  },
  recent: {
    borderTopWidth: StyleSheet.hairlineWidth,
    paddingTop: 12,
    paddingBottom: 4,
  },
  recentLabel: { fontSize: 11, fontWeight: '800', letterSpacing: 1.2 },
  recentRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 10,
    minHeight: 44,
  },
  recentText: { fontSize: 15, flex: 1 },
});
