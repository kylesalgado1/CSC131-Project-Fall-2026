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
  isLocalBusiness,
  Spot,
  MAX_SPOT_MILES,
  SPOT_CATEGORIES,
  SpotCategory,
  useNearbySpots,
} from '../hooks/useNearbySpots';
import { formatDuration } from '../lib/format';
import {
  closest,
  formatDistance,
  leaveTime,
  mapsUrl,
  minutesUntil,
  planKind,
  RETURN_BUFFER_MINUTES,
  timeThere,
  Travel,
  travelTo,
} from '../lib/waitPlan';
import { useTheme } from './theme';

interface Props {
  verdict: Verdict;
  baseUrl: string;
  located?: LatLng;
  /** The departure the user confirmed, if any. */
  confirmedAt?: string;
  now?: Date;
  fetchFn?: typeof fetch;
  /** For tests. */
  openUrl?: (url: string) => Promise<unknown>;
}

const kindOf = (spot: Spot) =>
  SPOT_CATEGORIES.find(c => c.id === spot.category)!;

/** The least time worth going anywhere for. */
const SHORTEST_STAY = Math.min(...SPOT_CATEGORIES.map(c => c.minMinutes));
/** The shortest time to departure that leaves room to go somewhere close. */
const SHORTEST_OUTING =
  SHORTEST_STAY + RETURN_BUFFER_MINUTES + 2 * travelTo(0).minutes;

type Reachable = Spot & { travel: Travel; stay: number };

/** The places with enough time there to be worth the trip there and back. */
const fitting = (spots: Spot[], available: number): Reachable[] =>
  spots.flatMap(spot => {
    const travel = travelTo(spot.miles);
    const stay = timeThere(available, travel);
    return stay >= kindOf(spot).minMinutes ? [{ ...spot, travel, stay }] : [];
  });

/**
 * Places nearby to spend a wait at, limited to those that can be visited and
 * returned from before it is time to leave. Shown when the advice is to wait,
 * or that there is no need to leave yet, and not for "Leave now". The
 * departure card above it counts down and holds the reminder.
 */
export function WaitPlan({
  verdict,
  baseUrl,
  located,
  confirmedAt,
  now = new Date(),
  fetchFn,
  openUrl = url => Linking.openURL(url),
}: Props) {
  const theme = useTheme();
  const [openError, setOpenError] = useState(false);
  // Undefined shows every kind of place.
  const [filter, setFilter] = useState<SpotCategory | 'local' | undefined>();
  const waiting = planKind(verdict) !== undefined;
  const leaveAt = leaveTime(verdict, confirmedAt);
  // Unlimited when the time to leave is too far off to say.
  const available = leaveAt ? minutesUntil(leaveAt, now) : Infinity;
  const enoughTime = available >= SHORTEST_OUTING;
  const nearby = useNearbySpots({
    active: waiting && enoughTime,
    baseUrl,
    located,
    fetchFn,
  });

  // Once the departure has come there is no wait left to fill.
  if (!waiting || !located || available <= 0) {
    return null;
  }

  // Offered only when there is a local business to show.
  const anyLocal = nearby.spots.some(isLocalBusiness);
  const localOnly = filter === 'local' && anyLocal;
  const category = filter === 'local' ? undefined : filter;
  const selected = localOnly ? 'local' : category;
  const matches = (spot: Spot) =>
    localOnly
      ? isLocalBusiness(spot)
      : category === undefined || spot.category === category;

  const chosen = SPOT_CATEGORIES.find(c => c.id === category);
  const shown = closest(
    fitting(nearby.spots.filter(matches), available),
    category,
  );
  // Something of this kind is close by, but there is no time to go.
  const tooShort = nearby.spots.some(matches);
  const emptyCategory = localOnly
    ? 'local businesses'
    : category === 'study'
    ? 'study spots'
    : category === 'fitness'
    ? 'gyms'
    : category === 'events'
    ? 'event venues'
    : chosen?.label.toLowerCase();

  const open = async (spot: Reachable) => {
    setOpenError(false);
    try {
      await openUrl(mapsUrl(spot, Platform.OS, spot.travel.mode));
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
      {!enoughTime ? (
        <Text style={[styles.sub, { color: theme.muted }]}>
          You need to leave in {formatDuration(available)}, which is not enough
          time to go anywhere and get back.
        </Text>
      ) : (
        <>
          <Text style={[styles.heading, { color: theme.text }]}>
            Places near you
          </Text>
          {Number.isFinite(available) ? (
            <Text style={[styles.sub, { color: theme.muted }]}>
              {`You need to leave in ${formatDuration(
                available,
              )}. Travel times are estimates.`}
            </Text>
          ) : null}
          <View style={styles.chips}>
            {[
              { id: undefined, label: 'All' },
              ...(anyLocal ? [{ id: 'local' as const, label: 'Local' }] : []),
              ...SPOT_CATEGORIES,
            ].map(option => {
              const on = option.id === selected;
              return (
                <Pressable
                  key={option.label}
                  accessibilityRole="button"
                  accessibilityState={{ selected: on }}
                  onPress={() => setFilter(option.id)}
                  style={[
                    styles.chip,
                    on
                      ? {
                          backgroundColor: theme.accent,
                          borderColor: theme.accent,
                        }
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
              {tooShort
                ? `No ${
                    selected ? emptyCategory : 'places'
                  } nearby leave enough time before you need to leave.`
                : selected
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
                )} away${
                  isLocalBusiness(spot) ? ', local business' : ''
                }, about ${spot.travel.minutes} minute ${
                  spot.travel.mode
                }. Open directions`}
                onPress={() => open(spot)}
                style={[styles.spot, { borderTopColor: theme.border }]}
              >
                <View style={styles.spotText}>
                  <Text style={[styles.spotName, { color: theme.text }]}>
                    {spot.name}
                  </Text>
                  <Text style={[styles.sub, { color: theme.muted }]}>
                    {isLocalBusiness(spot) ? 'Local · ' : ''}
                    {kindOf(spot).noun} · {formatDistance(spot.miles)} ·{' '}
                    {spot.travel.minutes} min {spot.travel.mode}
                    {Number.isFinite(spot.stay)
                      ? ` · about ${formatDuration(spot.stay)} there`
                      : ''}
                  </Text>
                  <Text style={[styles.sub, { color: theme.muted }]}>
                    {spot.address}
                  </Text>
                </View>
                <Text style={[styles.link, { color: theme.accent }]}>
                  Directions
                </Text>
              </Pressable>
            ))
          )}
        </>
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
