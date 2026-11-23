import { StyleSheet, Switch, Text, View } from 'react-native';
import { ALERT_LEADS, AlertSettings } from '../notifications/alertSettings';
import { Chip } from './Chip';
import { useTheme } from './theme';

export function AlertSettingsPanel({
  settings,
  onChange,
}: {
  settings: AlertSettings;
  onChange: (settings: AlertSettings) => void;
}) {
  const theme = useTheme();
  return (
    <View>
      <View style={styles.row}>
        <Text style={{ color: theme.text }}>Leave alerts</Text>
        <Switch
          accessibilityLabel="Leave alerts"
          value={settings.enabled}
          onValueChange={enabled => onChange({ ...settings, enabled })}
        />
      </View>
      {settings.enabled && (
        <>
          <Text style={[styles.lead, { color: theme.muted }]}>
            Remind me before departure
          </Text>
          <View style={styles.chips}>
            {ALERT_LEADS.map(lead => (
              <Chip
                key={lead}
                label={`${lead} min`}
                selected={settings.lead === lead}
                onPress={() => onChange({ ...settings, lead })}
              />
            ))}
          </View>
        </>
      )}
    </View>
  );
}

const styles = StyleSheet.create({
  row: {
    flexDirection: 'row',
    justifyContent: 'space-between',
    alignItems: 'center',
  },
  lead: { fontWeight: '600', marginVertical: 8 },
  chips: { flexDirection: 'row', flexWrap: 'wrap' },
});
