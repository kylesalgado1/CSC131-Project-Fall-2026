import { useState } from 'react';
import {
  ActivityIndicator,
  Linking,
  Platform,
  Pressable,
  StyleSheet,
  Text,
  View,
} from 'react-native';
import { LatLng, Verdict } from '../api/types';
import {
  Spot,
  MAX_SPOT_MILES,
  SPOT_CATEGORIES,
  SpotCategory,
  useNearbySpots,
} from '../hooks/useNearbySpots';
import { closest, formatDistance, mapsUrl, planKind } from '../lib/waitPlan';
import { useTheme } from './theme';

interface Props {
  verdict: Verdict;
  baseUrl: string;
  located?: LatLng;
  locate?: () => Promise<LatLng>;
  fetchFn?: typeof fetch;
  /** For tests. */
  openUrl?: (url: string) => Promise<unknown>;
}

const nounOf = (spot: Spot) =>
  SPOT_CATEGORIES.find(c => c.id === spot.category)?.noun ?? 'Place';

/**
 * Places nearby to spend a wait at. Shown when the advice is to wait, or that
 * there is no need to leave yet, and not for "Leave now". The departure card
 * above it counts down and holds the reminder.
 */
export function WaitPlan({
  verdict,
  baseUrl,
  located,
  locate,
  fetchFn,
  openUrl = url => Linking.openURL(url),
}: Props) {
  const theme = useTheme();
  const [openError, setOpenError] = useState(false);
  // Undefined shows every kind of place.
  const [category, setCategory] = useState<SpotCategory | undefined>();
  const waiting = planKind(verdict) !== undefined;
  const nearby = useNearbySpots({
    active: waiting,
    baseUrl,
    located,
    locate,
    fetchFn,
  });

  if (!waiting) {
    return null;
  }

  const chosen = SPOT_CATEGORIES.find(c => c.id === category);
  const shown = closest(nearby.spots, category);
  const emptyCategory =
    category === 'study'
      ? 'study spots'
      : category === 'fitness'
      ? 'gyms'
      : category === 'events'
      ? 'event venues'
      : chosen?.label.toLowerCase();

  const open = async (spot: Spot) => {
    setOpenError(false);
    try {
      await openUrl(mapsUrl(spot, Platform.OS));
    } catch {
      setOpenError(true);
    }
  };

  return (
    <View
      style={[
        styles.card,
        { backgroundColor: theme.card, borderColor: theme.border },
      ]}
    >
      <Text
        accessibilityRole="header"
        style={[styles.title, { color: theme.text }]}
      >
        While you wait
      </Text>
      <Text style={[styles.heading, { color: theme.text }]}>
        Places near you
      </Text>
      <View style={styles.chips}>
        {[{ id: undefined, label: 'All' }, ...SPOT_CATEGORIES].map(option => {
          const on = option.id === category;
          return (
            <Pressable
              key={option.label}
              accessibilityRole="button"
              accessibilityState={{ selected: on }}
              onPress={() => setCategory(option.id)}
              style={[
                styles.chip,
                on
                  ? { backgroundColor: theme.accent, borderColor: theme.accent }
                  : { borderColor: theme.border },
              ]}
            >
              <Text
                style={[
                  styles.chipText,
                  { color: on ? theme.onAccent : theme.text },
                ]}
              >
                {option.label}
              </Text>
            </Pressable>
          );
        })}
      </View>
      {nearby.loading ? (
        <ActivityIndicator color={theme.accent} style={styles.loading} />
      ) : nearby.error ? (
        <Text style={[styles.sub, { color: theme.muted }]}>
          Could not look for places. {nearby.error.message}
        </Text>
      ) : shown.length === 0 ? (
        <Text style={[styles.sub, { color: theme.muted }]}>
          {category
            ? `No ${emptyCategory} within ${MAX_SPOT_MILES} miles.`
            : `Nothing found within ${MAX_SPOT_MILES} miles.`}
        </Text>
      ) : (
        shown.map(spot => (
          <Pressable
            key={spot.id}
            accessibilityRole="button"
            accessibilityLabel={`${spot.name}, ${formatDistance(
              spot.miles,
            )} away. Open directions`}
            onPress={() => open(spot)}
            style={[styles.spot, { borderTopColor: theme.border }]}
          >
            <View style={styles.spotText}>
              <Text style={[styles.spotName, { color: theme.text }]}>
                {spot.name}
              </Text>
              <Text style={[styles.sub, { color: theme.muted }]}>
                {nounOf(spot)} · {formatDistance(spot.miles)} · {spot.address}
              </Text>
            </View>
            <Text style={[styles.link, { color: theme.accent }]}>
              Directions
            </Text>
          </Pressable>
        ))
      )}
      {openError ? (
        <Text style={[styles.error, { color: theme.danger }]}>
          Could not open Maps.
        </Text>
      ) : null}
    </View>
  );
}

const styles = StyleSheet.create({
  card: { borderRadius: 24, borderWidth: 1, padding: 20, marginTop: 14 },
  title: { fontSize: 18, fontWeight: '800' },
  heading: { fontSize: 15, fontWeight: '700', marginTop: 12 },
  sub: { fontSize: 14, lineHeight: 20, marginTop: 4 },
  link: { fontSize: 15, fontWeight: '700' },
  error: { fontSize: 14, marginTop: 8 },
  chips: { flexDirection: 'row', flexWrap: 'wrap', gap: 8, marginTop: 10 },
  chip: {
    borderWidth: 1,
    borderRadius: 16,
    paddingVertical: 6,
    paddingHorizontal: 12,
  },
  chipText: { fontSize: 14, fontWeight: '600' },
  loading: { marginVertical: 14 },
  spot: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 12,
    paddingVertical: 12,
    marginTop: 8,
    borderTopWidth: StyleSheet.hairlineWidth,
  },
  spotText: { flex: 1 },
  spotName: { fontSize: 16, fontWeight: '600' },
});
