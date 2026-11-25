import { useEffect, useState } from 'react';
import { StyleSheet, Text, View } from 'react-native';
import { REMINDER_CHOICES, reminderChoiceLabel } from '../hooks/useDeparture';
import { useTheme } from './theme';
import { BottomSheet, Button, ChoiceRow, Note } from './ui';

interface Props {
  visible: boolean;
  /** The reminder now set: minutes before, or -1 for none. */
  current: number;
  onSave: (minutes: number) => void;
  onClose: () => void;
}

/** "Departure reminder": how long before leaving to be nudged. */
export function ReminderSheet({ visible, current, onSave, onClose }: Props) {
  const theme = useTheme();
  const [draft, setDraft] = useState(current);
  useEffect(() => {
    if (visible) {
      setDraft(current);
    }
  }, [visible, current]);
  return (
    <BottomSheet visible={visible} title="Departure reminder" onClose={onClose}>
      <Text style={[styles.text, { color: theme.muted }]}>
        A little nudge before you hit the road.
      </Text>
      <View
        style={[
          styles.choices,
          { borderColor: theme.border, backgroundColor: theme.card },
        ]}
      >
        {REMINDER_CHOICES.map(value => (
          <ChoiceRow
            key={value}
            title={reminderChoiceLabel(value)}
            selected={draft === value}
            onPress={() => setDraft(value)}
          />
        ))}
      </View>
      <Button
        label="Save reminder"
        icon="check"
        onPress={() => onSave(draft)}
      />
      <Note>Sent as a notification on this phone.</Note>
    </BottomSheet>
  );
}

const styles = StyleSheet.create({
  text: { fontSize: 15, marginTop: 6, marginBottom: 12 },
  choices: { borderWidth: 1, borderRadius: 18, overflow: 'hidden' },
});
