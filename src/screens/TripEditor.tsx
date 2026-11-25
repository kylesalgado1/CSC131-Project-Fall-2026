import { useState } from 'react';
import { Pressable, StyleSheet, Text, TextInput, View } from 'react-native';
import { LatLng, Place } from '../api/types';
import { Icon } from '../components/Icon';
import { PlaceSearchModal } from '../components/PlaceSearchModal';
import { TimePickerSheet } from '../components/TimePickerSheet';
import { useTheme } from '../components/theme';
import { TripCard } from '../components/TripCard';
import {
  Button,
  Group,
  PageHeader,
  Row,
  Segmented,
  SectionLabel,
} from '../components/ui';
import { longDay, parseDateKey } from '../lib/calendarDays';
import { formatClockTime } from '../lib/clockTime';
import {
  Repeat,
  ScheduledTrip,
  TRIP_COLORS,
  TripColor,
} from '../trip/scheduled';
import { RecentTrip } from '../trip/storage';
import { SavedPlace, Start, startLabel } from '../trip/types';

const DAY_INITIALS = ['S', 'M', 'T', 'W', 'T', 'F', 'S'];
const DAY_NAMES = [
  'Sunday',
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
];

/** A trip being written: the destination may not be chosen yet. */
export type TripDraft = Omit<ScheduledTrip, 'to'> & { to?: Place };

interface Props {
  draft: TripDraft;
  /** True when editing a saved trip, which can then be deleted. */
  existing: boolean;
  recentTrips: RecentTrip[];
  recents: Place[];
  savedPlaces: SavedPlace[];
  baseUrl: string;
  near?: LatLng;
  fetchFn?: typeof fetch;
  onSave: (trip: ScheduledTrip) => void;
  onDelete: () => void;
  onBack: () => void;
}

/** "New trip" and "Edit trip": a drive planned ahead, once or on repeat. */
export function TripEditor({
  draft: initial,
  existing,
  recentTrips,
  recents,
  savedPlaces,
  baseUrl,
  near,
  fetchFn,
  onSave,
  onDelete,
  onBack,
}: Props) {
  const theme = useTheme();
  const [draft, setDraft] = useState<TripDraft>(initial);
  const [picking, setPicking] = useState<'from' | 'to'>();
  const [timing, setTiming] = useState(false);
  const update = (change: Partial<TripDraft>) =>
    setDraft(current => ({ ...current, ...change }));
  const canSave =
    !!draft.to && (draft.repeat !== 'custom' || draft.days.length > 0);
  const swap =
    draft.from.kind === 'place' && draft.to
      ? () =>
          update({
            from: { kind: 'place', place: draft.to! },
            to: (draft.from as Extract<Start, { kind: 'place' }>).place,
          })
      : undefined;

  return (
    <View>
      <PageHeader title={existing ? 'Edit trip' : 'New trip'} onBack={onBack} />
      <Text style={[styles.intro, { color: theme.muted }]}>
        Make a plan. We'll help with the timing.
      </Text>

      {recentTrips.length > 0 ? (
        <Group label="RECENT TRIPS">
          {recentTrips.map(recent => (
            <Row
              key={`${startLabel(recent.from)}-${recent.to.id}`}
              title={recent.to.name}
              detail={`From ${startLabel(recent.from)}`}
              icon="clock"
              onPress={() => update({ from: recent.from, to: recent.to })}
            />
          ))}
        </Group>
      ) : null}

      <View style={styles.section}>
        <SectionLabel>TRIP NAME · OPTIONAL</SectionLabel>
        <TextInput
          accessibilityLabel="Trip name"
          value={draft.name}
          onChangeText={name => update({ name })}
          placeholder="Work, dinner, a day out..."
          placeholderTextColor={theme.muted}
          style={[
            styles.input,
            {
              color: theme.text,
              backgroundColor: theme.card,
              borderColor: theme.border,
            },
          ]}
        />
      </View>

      <TripCard
        fromLabel={startLabel(draft.from)}
        fromIsCurrent={draft.from.kind === 'current'}
        locating={false}
        toLabel={draft.to?.name}
        onPressFrom={() => setPicking('from')}
        onPressTo={() => setPicking('to')}
        onSwap={swap}
      />

      <View style={styles.section}>
        <SectionLabel>
          {draft.repeat === 'once' ? 'ARRIVE BY' : 'ARRIVE BY · STARTING'}
        </SectionLabel>
        <Pressable
          accessibilityRole="button"
          accessibilityLabel="Change the arrival time"
          onPress={() => setTiming(true)}
          style={[
            styles.when,
            { backgroundColor: theme.card, borderColor: theme.border },
          ]}
        >
          <Icon name="clock" size={20} color={theme.accent} />
          <Text style={[styles.whenText, { color: theme.text }]}>
            {formatClockTime(draft.arrival)} ·{' '}
            {longDay(parseDateKey(draft.date))}
          </Text>
          <Text style={[styles.edit, { color: theme.accent }]}>Edit</Text>
        </Pressable>
      </View>

      <View style={styles.section}>
        <SectionLabel>REPEAT</SectionLabel>
        <Segmented<Repeat>
          options={[
            { value: 'once', label: 'Once' },
            { value: 'weekdays', label: 'Weekdays' },
            { value: 'custom', label: 'Custom' },
          ]}
          value={draft.repeat}
          onChange={repeat =>
            update({
              repeat,
              // Start a custom repeat on the trip's own weekday.
              ...(repeat === 'custom' && draft.days.length === 0
                ? { days: [parseDateKey(draft.date).getDay()] }
                : {}),
            })
          }
        />
        {draft.repeat === 'weekdays' ? (
          <Text style={[styles.hint, { color: theme.muted }]}>
            Repeats Monday through Friday.
          </Text>
        ) : null}
        {draft.repeat === 'custom' ? (
          <View style={styles.days}>
            {DAY_INITIALS.map((initialLetter, day) => {
              const on = draft.days.includes(day);
              return (
                <Pressable
                  key={DAY_NAMES[day]}
                  accessibilityRole="button"
                  accessibilityLabel={DAY_NAMES[day]}
                  accessibilityState={{ selected: on }}
                  onPress={() =>
                    update({
                      days: on
                        ? draft.days.filter(d => d !== day)
                        : [...draft.days, day].sort(),
                    })
                  }
                  style={[
                    styles.day,
                    on
                      ? { backgroundColor: theme.accent }
                      : [styles.outlined, { borderColor: theme.border }],
                  ]}
                >
                  <Text
                    style={[
                      styles.dayText,
                      { color: on ? theme.onAccent : theme.text },
                    ]}
                  >
                    {initialLetter}
                  </Text>
                </Pressable>
              );
            })}
          </View>
        ) : null}
      </View>

      <View style={styles.section}>
        <SectionLabel>TRIP COLOR</SectionLabel>
        <View style={styles.colors}>
          {(Object.keys(TRIP_COLORS) as TripColor[]).map(color => {
            const on = draft.color === color;
            return (
              <Pressable
                key={color}
                accessibilityRole="radio"
                accessibilityLabel={color}
                accessibilityState={{ selected: on, checked: on }}
                onPress={() => update({ color })}
                style={[
                  styles.swatch,
                  { backgroundColor: TRIP_COLORS[color] },
                  on && [styles.swatchOn, { borderColor: theme.text }],
                ]}
              />
            );
          })}
        </View>
      </View>

      <View
        style={[
          styles.summary,
          { backgroundColor: theme.accentSoft, borderColor: theme.border },
        ]}
      >
        <Icon name="clock" size={18} color={theme.accent} />
        <Text style={[styles.summaryText, { color: theme.text }]}>
          Your departure is based on the arrival time you choose, with live
          traffic once the day comes.
        </Text>
      </View>

      <Button
        label="Save trip"
        icon="check"
        disabled={!canSave}
        onPress={() =>
          draft.to &&
          onSave({
            ...draft,
            to: draft.to,
            name: draft.name.trim() || draft.to.name,
          })
        }
      />
      {existing ? (
        <Button kind="danger" label="Delete trip" onPress={onDelete} />
      ) : null}

      <PlaceSearchModal
        visible={picking !== undefined}
        mode={picking ?? 'to'}
        onClose={() => setPicking(undefined)}
        onPick={place => {
          update(
            picking === 'from'
              ? { from: { kind: 'place', place } }
              : { to: place },
          );
          setPicking(undefined);
        }}
        onPickCurrent={() => {
          update({ from: { kind: 'current' } });
          setPicking(undefined);
        }}
        recents={recents}
        savedPlaces={picking === 'to' ? savedPlaces : undefined}
        baseUrl={baseUrl}
        near={near}
        fetchFn={fetchFn}
      />
      <TimePickerSheet
        visible={timing}
        title="Arrive by"
        explanation={
          draft.repeat === 'once'
            ? 'When do you need to be there?'
            : 'When do you need to be there, and from which day?'
        }
        current={{ ...draft.arrival, date: draft.date }}
        fallback={draft.arrival}
        onSet={time => {
          update({
            arrival: { hour: time.hour, minute: time.minute },
            ...(time.date ? { date: time.date } : {}),
          });
          setTiming(false);
        }}
        onClear={() => setTiming(false)}
        onClose={() => setTiming(false)}
      />
    </View>
  );
}

const styles = StyleSheet.create({
  intro: { fontSize: 15, marginTop: 6 },
  section: { marginTop: 22 },
  input: {
    borderWidth: 1,
    borderRadius: 16,
    paddingHorizontal: 16,
    paddingVertical: 14,
    fontSize: 16,
  },
  when: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 12,
    borderWidth: 1,
    borderRadius: 16,
    paddingHorizontal: 16,
    minHeight: 56,
  },
  whenText: { flex: 1, fontSize: 16, fontWeight: '700' },
  edit: { fontSize: 14, fontWeight: '700' },
  hint: { fontSize: 13, marginTop: 8 },
  days: {
    flexDirection: 'row',
    justifyContent: 'space-between',
    marginTop: 12,
  },
  day: {
    width: 40,
    height: 40,
    borderRadius: 20,
    alignItems: 'center',
    justifyContent: 'center',
  },
  outlined: { borderWidth: 1 },
  swatchOn: { borderWidth: 3 },
  dayText: { fontSize: 15, fontWeight: '700' },
  colors: { flexDirection: 'row', gap: 14 },
  swatch: { width: 36, height: 36, borderRadius: 18 },
  summary: {
    flexDirection: 'row',
    gap: 10,
    borderRadius: 16,
    borderWidth: 1,
    padding: 14,
    marginTop: 22,
  },
  summaryText: { flex: 1, fontSize: 14, lineHeight: 20 },
});
