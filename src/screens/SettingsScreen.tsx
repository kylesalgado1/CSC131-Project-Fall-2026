import { Linking, StyleSheet, Text, View } from 'react-native';
import { DemoPanel } from '../components/DemoPanel';
import { useTheme } from '../components/theme';
import {
  ChoiceRow,
  Group,
  LargeHeader,
  Note,
  Row,
  Segmented,
  SectionLabel,
} from '../components/ui';
import { VerdictSource } from '../hooks/useVerdict';
import { AppPreferences } from '../lib/appPreferences';

interface Props {
  preferences: AppPreferences;
  onPreferences: (value: AppPreferences) => void;
  savedPlaceCount: number;
  alertsSummary: string;
  accountSummary: string;
  tripSummary: string;
  onOpen: (page: 'places' | 'alerts' | 'account' | 'preferences') => void;
  source: VerdictSource;
  onSource: (source: VerdictSource) => void;
  onShowWelcome: () => void;
  baseUrl: string;
}

/** "A few preferences. A smoother routine." */
export function SettingsScreen({
  preferences,
  onPreferences,
  savedPlaceCount,
  alertsSummary,
  accountSummary,
  tripSummary,
  onOpen,
  source,
  onSource,
  onShowWelcome,
  baseUrl,
}: Props) {
  const theme = useTheme();
  return (
    <View>
      <LargeHeader
        title="Settings"
        subtitle="A few preferences. A smoother routine."
      />
      <Group>
        <Row
          title="Saved places"
          detail={
            savedPlaceCount === 1
              ? '1 saved place'
              : `${savedPlaceCount} saved places`
          }
          icon="pin"
          onPress={() => onOpen('places')}
        />
        <Row
          title="Alerts & reminders"
          detail={alertsSummary}
          icon="bell"
          onPress={() => onOpen('alerts')}
        />
        <Row
          title="Account"
          detail={accountSummary}
          icon="user"
          onPress={() => onOpen('account')}
        />
        <Row
          title="Trip preferences"
          detail={tripSummary}
          icon="sliders"
          onPress={() => onOpen('preferences')}
        />
      </Group>

      <View style={styles.section}>
        <SectionLabel>APPEARANCE</SectionLabel>
        <Segmented
          options={[
            { value: 'system', label: 'Device' },
            { value: 'light', label: 'Light' },
            { value: 'dark', label: 'Dark' },
          ]}
          value={preferences.theme}
          onChange={value => onPreferences({ ...preferences, theme: value })}
        />
      </View>

      <Group label="HOME OPENS TO">
        <ChoiceRow
          title="Next scheduled trip"
          detail="Have your next departure ready."
          selected={preferences.home === 'next'}
          onPress={() => onPreferences({ ...preferences, home: 'next' })}
        />
        <ChoiceRow
          title="Quick trip planning"
          detail="Start with somewhere new."
          selected={preferences.home === 'quick'}
          onPress={() => onPreferences({ ...preferences, home: 'quick' })}
        />
      </Group>
      <Note>No upcoming trip? Home opens to quick planning.</Note>

      <Group label="PRIVACY">
        <Row
          title="Device location settings"
          detail="Manage permission or enter a starting address in your trip."
          icon="pin"
          onPress={() => Linking.openSettings()}
        />
      </Group>
      <Note>
        Trip logging is off. Your planned and recent trips are saved on this
        device.
      </Note>

      <Group label="DEMO OPTIONS">
        <View style={styles.demo}>
          <DemoPanel
            source={source}
            onChange={onSource}
            onShowWelcome={onShowWelcome}
          />
          {source === 'live' ? (
            <Text style={[styles.server, { color: theme.muted }]}>
              Server: {baseUrl}
            </Text>
          ) : null}
        </View>
      </Group>
    </View>
  );
}

const styles = StyleSheet.create({
  section: { marginTop: 22 },
  demo: { padding: 16 },
  server: { fontSize: 12, marginTop: 12 },
});
