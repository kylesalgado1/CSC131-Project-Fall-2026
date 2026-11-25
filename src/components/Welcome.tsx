import { useState } from 'react';
import { Pressable, StyleSheet, Text, View } from 'react-native';
import { Place } from '../api/types';
import { AccountService } from '../auth/accounts';
import { ClockTime, formatClockTime, suggestedTime } from '../lib/clockTime';
import { QUICK_PICKS } from '../trip/quickPicks';
import { AccountPanel } from './AccountPanel';
import { Icon } from './Icon';
import { TimePickerSheet } from './TimePickerSheet';
import { useTheme } from './theme';
import { Button, TextButton } from './ui';

interface Props {
  destination?: Place;
  recents: Place[];
  arriveBy?: ClockTime;
  onSearch: () => void;
  onPick: (place: Place) => void;
  onTime: (time: ClockTime | undefined) => void;
  onFinish: () => void;
  /** Undefined when this build has no account server. */
  accounts?: AccountService;
}

/** The first launch: where to, optionally when, and optionally an account. */
export function Welcome({
  destination,
  recents,
  arriveBy,
  onSearch,
  onPick,
  onTime,
  onFinish,
  accounts,
}: Props) {
  const theme = useTheme();
  const [pickingTime, setPickingTime] = useState(false);
  const [signingUp, setSigningUp] = useState(false);
  const picks = (recents.length ? recents : QUICK_PICKS).slice(0, 3);
  return (
    <View style={styles.container}>
      <Text
        accessibilityRole="header"
        style={[styles.title, { color: theme.text }]}
      >
        Less traffic.
      </Text>
      <Text style={[styles.title, { color: theme.accent }]}>
        Better timing.
      </Text>
      <Text style={[styles.description, { color: theme.muted }]}>
        Find the right time to leave, with one clear recommendation.
      </Text>
      <View
        style={[
          styles.card,
          { backgroundColor: theme.card, borderColor: theme.border },
        ]}
      >
        <Text style={[styles.label, { color: theme.text }]}>
          Where are you headed?
        </Text>
        <Pressable
          accessibilityRole="button"
          onPress={onSearch}
          style={[
            styles.field,
            { backgroundColor: theme.background, borderColor: theme.border },
          ]}
        >
          <Icon name="pin" size={18} color={theme.muted} />
          <Text
            numberOfLines={1}
            style={[
              styles.fieldText,
              { color: destination ? theme.text : theme.muted },
            ]}
          >
            {destination?.name ?? 'Search for a place or address'}
          </Text>
        </Pressable>
        {!destination ? (
          <View style={styles.picks}>
            {recents.length ? (
              <Text style={[styles.picksLabel, { color: theme.muted }]}>
                Recent destinations
              </Text>
            ) : null}
            <View style={styles.pickRow}>
              {picks.map(place => (
                <Pressable
                  key={place.id}
                  accessibilityRole="button"
                  onPress={() => onPick(place)}
                  style={[
                    styles.pick,
                    { borderColor: theme.border, backgroundColor: theme.chip },
                  ]}
                >
                  <Text style={[styles.pickText, { color: theme.text }]}>
                    {place.name}
                  </Text>
                </Pressable>
              ))}
            </View>
          </View>
        ) : (
          <>
            {arriveBy ? (
              <View style={styles.arrival}>
                <TextButton
                  label={`Arrive by ${formatClockTime(arriveBy)}`}
                  onPress={() => setPickingTime(true)}
                />
                <TextButton
                  label="Remove"
                  color={theme.muted}
                  onPress={() => onTime(undefined)}
                />
              </View>
            ) : (
              <View style={styles.arrival}>
                <TextButton
                  label="+ Add an arrival time"
                  onPress={() => setPickingTime(true)}
                />
                <Text style={[styles.optional, { color: theme.muted }]}>
                  Have an arrival time? Optional.
                </Text>
              </View>
            )}
          </>
        )}
        <Button
          label="Find my best time"
          icon="arrow"
          disabled={!destination}
          onPress={onFinish}
        />
      </View>
      {accounts ? (
        <View
          style={[
            styles.card,
            styles.account,
            { backgroundColor: theme.card, borderColor: theme.border },
          ]}
        >
          {signingUp ? (
            <AccountPanel accounts={accounts} initialMode="sign_up" />
          ) : (
            <>
              <Text style={[styles.label, { color: theme.text }]}>
                Keep your places with you
              </Text>
              <Text style={[styles.note, { color: theme.muted }]}>
                Optional. Create an account to keep your saved places and
                settings with your email.
              </Text>
              <Button
                kind="secondary"
                label="+ Create an account"
                onPress={() => setSigningUp(true)}
              />
            </>
          )}
        </View>
      ) : null}
      <Text style={[styles.footnote, { color: theme.muted }]}>
        {accounts
          ? 'No questionnaire. Your trips stay handy for next time, with or without an account.'
          : 'No account. No questionnaire. Your trips stay handy for next time.'}
      </Text>
      <Pressable
        accessibilityRole="button"
        onPress={onFinish}
        style={styles.skip}
      >
        <Text style={[styles.skipText, { color: theme.accent }]}>
          Explore first
        </Text>
      </Pressable>
      <TimePickerSheet
        visible={pickingTime}
        title="Arrive by"
        explanation="When do you need to be there? You can change this anytime."
        current={arriveBy}
        fallback={suggestedTime(new Date(), 90)}
        onSet={time => {
          onTime(time);
          setPickingTime(false);
        }}
        onClear={() => {
          onTime(undefined);
          setPickingTime(false);
        }}
        onClose={() => setPickingTime(false)}
      />
    </View>
  );
}

const styles = StyleSheet.create({
  container: { paddingTop: 36, paddingBottom: 24 },
  title: {
    fontSize: 46,
    lineHeight: 50,
    fontWeight: '800',
    letterSpacing: -2,
  },
  description: { fontSize: 16, lineHeight: 24, marginTop: 16 },
  card: { padding: 20, borderRadius: 26, borderWidth: 1, marginTop: 28 },
  account: { marginTop: 14 },
  label: { fontSize: 18, fontWeight: '700' },
  field: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 10,
    minHeight: 54,
    borderWidth: 1,
    borderRadius: 16,
    paddingHorizontal: 14,
    marginTop: 14,
  },
  fieldText: { flex: 1, fontSize: 16 },
  picks: { marginTop: 14 },
  picksLabel: { fontSize: 13, marginBottom: 8 },
  pickRow: { flexDirection: 'row', flexWrap: 'wrap', gap: 8 },
  pick: {
    borderWidth: 1,
    borderRadius: 14,
    paddingHorizontal: 12,
    minHeight: 40,
    justifyContent: 'center',
  },
  pickText: { fontSize: 14, fontWeight: '600' },
  arrival: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    flexWrap: 'wrap',
    gap: 8,
    marginTop: 16,
  },
  optional: { fontSize: 13 },
  note: { fontSize: 13, lineHeight: 19, marginTop: 8 },
  footnote: {
    fontSize: 12,
    lineHeight: 19,
    marginTop: 22,
    textAlign: 'center',
  },
  skip: {
    minHeight: 48,
    alignItems: 'center',
    justifyContent: 'center',
    marginTop: 4,
  },
  skipText: { fontSize: 15, fontWeight: '700' },
});
