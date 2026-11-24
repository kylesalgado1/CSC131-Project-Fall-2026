import { useState } from 'react';
import { Pressable, StyleSheet, Text, View } from 'react-native';
import { Place } from '../api/types';
import { AccountService } from '../auth/accounts';
import { ClockTime, formatClockTime, suggestedTime } from '../lib/clockTime';
import { AccountPanel } from './AccountPanel';
import { TimePickerSheet } from './TimePickerSheet';
import { useTheme } from './theme';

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
  return (
    <View style={styles.container}>
      <View style={[styles.mark, { backgroundColor: theme.accent }]}>
        <Text style={[styles.markText, { color: theme.onAccent }]}>W</Text>
      </View>
      <Text style={[styles.brand, { color: theme.muted }]}>WAIT IT OUT</Text>
      <Text
        accessibilityRole="header"
        style={[styles.title, { color: theme.text }]}
      >
        Less traffic.{'\n'}Better timing.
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
            styles.destination,
            { backgroundColor: theme.background, borderColor: theme.border },
          ]}
        >
          <Text style={{ color: destination ? theme.text : theme.muted }}>
            {destination?.name ?? 'Search for a place or address'} →
          </Text>
        </Pressable>
        {!destination && recents.length > 0 ? (
          <View style={styles.recents}>
            <Text style={{ color: theme.muted }}>Recent destinations</Text>
            {recents.slice(0, 3).map(place => (
              <Pressable
                key={place.id}
                accessibilityRole="button"
                onPress={() => onPick(place)}
                style={styles.recent}
              >
                <Text style={{ color: theme.accent }}>{place.name} ↗</Text>
              </Pressable>
            ))}
          </View>
        ) : null}
        {destination ? (
          <>
            <Text style={[styles.optional, { color: theme.muted }]}>
              Have an arrival time? Optional.
            </Text>
            <Pressable
              accessibilityRole="button"
              onPress={() => setPickingTime(true)}
              style={[styles.destination, { borderColor: theme.border }]}
            >
              <Text style={{ color: theme.accent }}>
                {arriveBy
                  ? `Arrive by ${formatClockTime(arriveBy)}`
                  : '+ Add an arrival time'}
              </Text>
            </Pressable>
            <Pressable
              accessibilityRole="button"
              onPress={onFinish}
              style={[styles.primary, { backgroundColor: theme.accent }]}
            >
              <Text style={[styles.primaryText, { color: theme.onAccent }]}>
                Find my best time →
              </Text>
            </Pressable>
          </>
        ) : null}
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
              <Pressable
                accessibilityRole="button"
                onPress={() => setSigningUp(true)}
                style={[styles.destination, { borderColor: theme.border }]}
              >
                <Text style={{ color: theme.accent }}>+ Create an account</Text>
              </Pressable>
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
        <Text style={{ color: theme.muted }}>Explore first</Text>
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
  container: { paddingTop: 40, paddingBottom: 24 },
  mark: {
    width: 48,
    height: 48,
    borderRadius: 14,
    justifyContent: 'center',
    alignItems: 'center',
  },
  markText: { fontSize: 26, fontWeight: '800' },
  brand: { fontSize: 11, letterSpacing: 2, marginTop: 20, fontWeight: '700' },
  title: {
    fontSize: 38,
    lineHeight: 44,
    fontWeight: '700',
    letterSpacing: -1.3,
    marginTop: 14,
  },
  description: { fontSize: 16, lineHeight: 24, marginTop: 14 },
  card: { padding: 20, borderRadius: 20, borderWidth: 1, marginTop: 32 },
  label: { fontSize: 18, fontWeight: '600' },
  destination: {
    minHeight: 52,
    justifyContent: 'center',
    borderWidth: 1,
    borderRadius: 12,
    padding: 14,
    marginTop: 14,
  },
  optional: { fontSize: 13, marginTop: 24 },
  account: { marginTop: 16 },
  note: { fontSize: 13, lineHeight: 19, marginTop: 8 },
  primary: {
    minHeight: 52,
    justifyContent: 'center',
    alignItems: 'center',
    borderRadius: 12,
    padding: 14,
    marginTop: 20,
  },
  primaryText: { fontSize: 15, fontWeight: '700' },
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
    marginTop: 8,
  },
  recents: { marginTop: 20 },
  recent: { minHeight: 44, justifyContent: 'center' },
});
