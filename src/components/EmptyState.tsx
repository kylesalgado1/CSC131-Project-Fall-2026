import { Pressable, StyleSheet, Text, View } from 'react-native';
import { Place } from '../api/types';
import { QUICK_PICKS } from '../trip/quickPicks';
import { Icon } from './Icon';
import { useTheme } from './theme';
import { Button, TextButton } from './ui';

interface Props {
  onChooseDestination: () => void;
  onPick: (place: Place) => void;
  /** Opens the editor for a trip planned ahead. */
  onSchedule?: () => void;
}

/** What Home shows before a destination is chosen: "Where to next?" */
export function EmptyState({ onChooseDestination, onPick, onSchedule }: Props) {
  const theme = useTheme();
  return (
    <View
      style={[
        styles.box,
        { backgroundColor: theme.card, borderColor: theme.border },
      ]}
    >
      <View style={[styles.symbol, { backgroundColor: theme.accentSoft }]}>
        <Icon name="pin" size={26} color={theme.accent} />
      </View>
      <Text style={[styles.title, { color: theme.text }]}>
        Where are you going?
      </Text>
      <Text style={[styles.text, { color: theme.muted }]}>
        Choose a destination. We'll find a better time to leave.
      </Text>
      <View style={styles.picks}>
        {QUICK_PICKS.map(place => (
          <Pressable
            key={place.id}
            accessibilityRole="button"
            onPress={() => onPick(place)}
            style={[
              styles.pick,
              { backgroundColor: theme.chip, borderColor: theme.border },
            ]}
          >
            <Text style={[styles.pickText, { color: theme.text }]}>
              {place.name}
            </Text>
          </Pressable>
        ))}
      </View>
      <Button
        label="Search for a place"
        icon="arrow"
        onPress={onChooseDestination}
        style={styles.button}
      />
      {onSchedule ? (
        <View style={styles.schedule}>
          <TextButton label="Schedule a future trip" onPress={onSchedule} />
        </View>
      ) : null}
    </View>
  );
}

const styles = StyleSheet.create({
  box: {
    borderWidth: 1,
    borderRadius: 28,
    padding: 22,
    marginTop: 14,
    alignItems: 'center',
  },
  symbol: {
    width: 58,
    height: 58,
    borderRadius: 20,
    alignItems: 'center',
    justifyContent: 'center',
  },
  title: { fontSize: 24, fontWeight: '800', marginTop: 16 },
  text: {
    fontSize: 15,
    lineHeight: 22,
    marginTop: 6,
    textAlign: 'center',
  },
  picks: {
    flexDirection: 'row',
    flexWrap: 'wrap',
    justifyContent: 'center',
    gap: 8,
    marginTop: 16,
  },
  pick: {
    borderWidth: 1,
    borderRadius: 14,
    paddingHorizontal: 12,
    minHeight: 40,
    justifyContent: 'center',
  },
  pickText: { fontSize: 14, fontWeight: '600' },
  button: { alignSelf: 'stretch' },
  schedule: { marginTop: 12 },
});
