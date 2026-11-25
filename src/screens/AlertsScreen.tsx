import { StyleSheet, Text, View } from 'react-native';
import { useTheme } from '../components/theme';
import {
  Group,
  Note,
  PageHeader,
  Segmented,
  SectionLabel,
  Toggle,
} from '../components/ui';
import { ALERT_LEADS, AlertSettings } from '../notifications/alertSettings';

interface Props {
  settings: AlertSettings;
  onChange: (settings: AlertSettings) => void;
  onBack: () => void;
}

/** "Stay one step ahead": which notifications the app sends. */
export function AlertsScreen({ settings, onChange, onBack }: Props) {
  const theme = useTheme();
  const set = (change: Partial<AlertSettings>) =>
    onChange({ ...settings, ...change });
  return (
    <View>
      <PageHeader title="Alerts & reminders" onBack={onBack} />
      <Text style={[styles.eyebrow, { color: theme.accent }]}>
        A HEADS-UP, WHEN IT HELPS
      </Text>
      <Text
        accessibilityRole="header"
        style={[styles.title, { color: theme.text }]}
      >
        Stay one step ahead.
      </Text>
      <Group>
        <Toggle
          title="Departure reminders"
          description="A nudge before it's time to go."
          value={settings.enabled}
          onChange={enabled => set({ enabled })}
        />
        <Toggle
          title="Traffic updates"
          description="Know when conditions move your departure."
          value={settings.traffic}
          onChange={traffic => set({ traffic })}
        />
        <Toggle
          title="Delay alerts"
          description="A heads-up if you may arrive late."
          value={settings.delay}
          onChange={delay => set({ delay })}
        />
      </Group>
      {settings.enabled ? (
        <View style={styles.section}>
          <SectionLabel>REMIND ME BY DEFAULT</SectionLabel>
          <Segmented
            options={ALERT_LEADS.map(lead => ({
              value: lead,
              label: `${lead} min before`,
            }))}
            value={settings.lead}
            onChange={lead => set({ lead })}
          />
        </View>
      ) : null}
      <Note>
        Notifications come from this phone. When you confirm a departure, its
        reminder moves with traffic. Undo puts the earlier time back.
      </Note>
    </View>
  );
}

const styles = StyleSheet.create({
  eyebrow: {
    fontSize: 12,
    fontWeight: '800',
    letterSpacing: 1.3,
    marginTop: 18,
  },
  title: { fontSize: 28, fontWeight: '800', marginTop: 6, letterSpacing: -0.6 },
  section: { marginTop: 22 },
});
