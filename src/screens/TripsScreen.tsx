import { useState } from 'react';
import { Pressable, StyleSheet, Text, View } from 'react-native';
import { Icon } from '../components/Icon';
import { useTheme } from '../components/theme';
import {
  Button,
  Card,
  IconButton,
  LargeHeader,
  Note,
  Segmented,
  TextButton,
} from '../components/ui';
import {
  calendarWeeks,
  dateKey,
  longDay,
  monthTitle,
  parseDateKey,
} from '../lib/calendarDays';
import { formatClockTime } from '../lib/clockTime';
import {
  addDays,
  happensOn,
  repeatLabel,
  ScheduledTrip,
  TRIP_COLORS,
  tripsOn,
} from '../trip/scheduled';
import { startLabel } from '../trip/types';

const WEEKDAY_SHORT = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];

interface Props {
  trips: ScheduledTrip[];
  /** "YYYY-MM-DD" of today. */
  today: string;
  selected: string;
  onSelect: (day: string) => void;
  onAdd: () => void;
  onEdit: (trip: ScheduledTrip) => void;
  onSee: (trip: ScheduledTrip, day: string) => void;
}

const shiftMonth = (day: string, by: number): string => {
  const date = parseDateKey(day);
  const target = new Date(date.getFullYear(), date.getMonth() + by, 1);
  const last = new Date(
    target.getFullYear(),
    target.getMonth() + 1,
    0,
  ).getDate();
  target.setDate(Math.min(date.getDate(), last));
  return dateKey(target);
};

/** Trips planned ahead, on a week or month calendar. */
export function TripsScreen({
  trips,
  today,
  selected,
  onSelect,
  onAdd,
  onEdit,
  onSee,
}: Props) {
  const theme = useTheme();
  const [view, setView] = useState<'week' | 'month'>('week');
  const selectedDate = parseDateKey(selected);
  const weekStart = addDays(selected, -selectedDate.getDay());
  const dayTrips = tripsOn(trips, selected);
  const move = (by: number) =>
    onSelect(
      view === 'week' ? addDays(selected, 7 * by) : shiftMonth(selected, by),
    );

  const dayCell = (day: string, label?: string) => {
    const onDay = trips.filter(trip => happensOn(trip, day));
    const colors = [...new Set(onDay.map(trip => trip.color))];
    const on = day === selected;
    const isToday = day === today;
    return (
      <Pressable
        key={day}
        accessibilityRole="button"
        accessibilityLabel={`${longDay(parseDateKey(day))}${
          onDay.length
            ? `, ${onDay.length} ${onDay.length === 1 ? 'trip' : 'trips'}`
            : ''
        }`}
        accessibilityState={{ selected: on }}
        onPress={() => onSelect(day)}
        style={[
          view === 'week' ? styles.weekDay : styles.monthDay,
          on && { backgroundColor: theme.accent },
          !on && isToday && [styles.today, { borderColor: theme.accent }],
        ]}
      >
        {label ? (
          <Text
            style={[
              styles.dayName,
              { color: on ? theme.onAccent : theme.muted },
            ]}
          >
            {label}
          </Text>
        ) : null}
        <Text
          style={[
            styles.dayNumber,
            { color: on ? theme.onAccent : theme.text },
          ]}
        >
          {parseDateKey(day).getDate()}
        </Text>
        <View style={styles.markers}>
          {colors.map(color => (
            <View
              key={color}
              style={[styles.marker, { backgroundColor: TRIP_COLORS[color] }]}
            />
          ))}
        </View>
      </Pressable>
    );
  };

  return (
    <View>
      <LargeHeader
        title="Trips"
        action={
          <IconButton icon="plus" label="Add trip" onPress={onAdd} filled />
        }
      />
      <View style={styles.views}>
        <Segmented
          options={[
            { value: 'week', label: 'Week' },
            { value: 'month', label: 'Month' },
          ]}
          value={view}
          onChange={setView}
        />
      </View>
      <View style={styles.heading}>
        <IconButton
          icon="back"
          label={`Previous ${view}`}
          onPress={() => move(-1)}
          size={17}
        />
        <Text style={[styles.month, { color: theme.text }]}>
          {monthTitle(selectedDate.getFullYear(), selectedDate.getMonth())}
        </Text>
        <IconButton
          icon="chevron"
          label={`Next ${view}`}
          onPress={() => move(1)}
          size={17}
        />
      </View>
      {view === 'week' ? (
        <View style={styles.week}>
          {Array.from({ length: 7 }, (_, i) =>
            dayCell(addDays(weekStart, i), WEEKDAY_SHORT[i]),
          )}
        </View>
      ) : (
        <View>
          <View style={styles.monthRow}>
            {WEEKDAY_SHORT.map(name => (
              <Text
                key={name}
                style={[styles.monthWeekday, { color: theme.muted }]}
              >
                {name}
              </Text>
            ))}
          </View>
          {calendarWeeks(
            selectedDate.getFullYear(),
            selectedDate.getMonth(),
          ).map((week, w) => (
            <View key={w} style={styles.monthRow}>
              {week.map((cell, i) =>
                cell ? (
                  dayCell(cell.key)
                ) : (
                  <View key={`blank-${i}`} style={styles.monthDay} />
                ),
              )}
            </View>
          ))}
        </View>
      )}
      <View style={styles.dayHeading}>
        <Text
          accessibilityRole="header"
          style={[styles.dayTitle, { color: theme.text }]}
        >
          {selected === today ? 'Today' : longDay(selectedDate)}
        </Text>
        {selected !== today ? (
          <TextButton label="Today" onPress={() => onSelect(today)} />
        ) : null}
      </View>
      {dayTrips.length ? (
        dayTrips.map(trip => (
          <Card key={trip.id} style={styles.trip}>
            <View style={styles.tripTop}>
              <View
                style={[
                  styles.tripIcon,
                  { backgroundColor: TRIP_COLORS[trip.color] },
                ]}
              >
                <Icon name="calendar" size={19} color="#ffffff" />
              </View>
              <View style={styles.tripCopy}>
                <Text style={[styles.tripName, { color: theme.text }]}>
                  {trip.name}
                </Text>
                <Text
                  numberOfLines={1}
                  style={[styles.tripRoute, { color: theme.muted }]}
                >
                  {startLabel(trip.from)} → {trip.to.name}
                </Text>
              </View>
              <TextButton
                label="Edit"
                accessibilityLabel={`Edit ${trip.name}`}
                onPress={() => onEdit(trip)}
              />
            </View>
            <View style={styles.tripTime}>
              <Text style={{ color: theme.text }}>
                Arrive by{' '}
                <Text style={styles.strong}>
                  {formatClockTime(trip.arrival)}
                </Text>
              </Text>
              <Text
                style={[
                  styles.repeat,
                  { backgroundColor: theme.chip, color: theme.muted },
                ]}
              >
                {repeatLabel(trip)}
              </Text>
            </View>
            <Button
              kind="secondary"
              label="See departure"
              icon="arrow"
              onPress={() => onSee(trip, selected)}
            />
          </Card>
        ))
      ) : (
        <View style={styles.empty}>
          <View
            style={[styles.emptyIcon, { backgroundColor: theme.accentSoft }]}
          >
            <Icon name="calendar" size={28} color={theme.accent} />
          </View>
          <Text style={[styles.emptyTitle, { color: theme.text }]}>
            A little room in your day.
          </Text>
          <Text style={[styles.emptyText, { color: theme.muted }]}>
            No drives planned for this date.{'\n'}Add one and leave the timing
            to us.
          </Text>
          <Button label="Plan a trip" icon="plus" onPress={onAdd} />
        </View>
      )}
      <Note>Trips are saved on this phone.</Note>
    </View>
  );
}

const styles = StyleSheet.create({
  views: { marginTop: 14 },
  heading: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    marginTop: 16,
  },
  month: { fontSize: 16, fontWeight: '700' },
  week: { flexDirection: 'row', gap: 6, marginTop: 12 },
  weekDay: {
    flex: 1,
    alignItems: 'center',
    borderRadius: 16,
    paddingVertical: 10,
    minHeight: 72,
  },
  monthRow: { flexDirection: 'row', gap: 4, marginTop: 4 },
  monthWeekday: {
    flex: 1,
    textAlign: 'center',
    fontSize: 11,
    fontWeight: '700',
    marginTop: 8,
  },
  monthDay: {
    flex: 1,
    alignItems: 'center',
    borderRadius: 12,
    paddingVertical: 6,
    minHeight: 46,
  },
  today: { borderWidth: 1 },
  dayName: { fontSize: 11, fontWeight: '700' },
  dayNumber: { fontSize: 17, fontWeight: '800', marginTop: 2 },
  markers: { flexDirection: 'row', gap: 3, marginTop: 5, minHeight: 6 },
  marker: { width: 6, height: 6, borderRadius: 3 },
  dayHeading: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    marginTop: 26,
  },
  dayTitle: { fontSize: 22, fontWeight: '800' },
  trip: { paddingBottom: 4 },
  tripTop: { flexDirection: 'row', alignItems: 'center', gap: 12 },
  tripIcon: {
    width: 42,
    height: 42,
    borderRadius: 14,
    alignItems: 'center',
    justifyContent: 'center',
  },
  tripCopy: { flex: 1 },
  tripName: { fontSize: 17, fontWeight: '800' },
  tripRoute: { fontSize: 14, marginTop: 2 },
  tripTime: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    marginTop: 16,
  },
  strong: { fontWeight: '800' },
  repeat: {
    fontSize: 12,
    fontWeight: '700',
    borderRadius: 10,
    overflow: 'hidden',
    paddingHorizontal: 10,
    paddingVertical: 4,
  },
  empty: { alignItems: 'center', paddingVertical: 28 },
  emptyIcon: {
    width: 64,
    height: 64,
    borderRadius: 22,
    alignItems: 'center',
    justifyContent: 'center',
  },
  emptyTitle: { fontSize: 20, fontWeight: '800', marginTop: 16 },
  emptyText: {
    fontSize: 15,
    lineHeight: 22,
    textAlign: 'center',
    marginTop: 8,
  },
});
