import { useState } from 'react';
import {
  Pressable,
  ScrollView,
  StyleSheet,
  Text,
  useWindowDimensions,
  View,
} from 'react-native';
import App from '../App';
import { ThemeOverride } from '../src/components/theme';
import { VerdictSource } from '../src/hooks/useVerdict';

const scenarios: { label: string; value: VerdictSource }[] = [
  { label: 'Wait it out', value: 'wait' },
  { label: 'Leave now', value: 'leave_now' },
  { label: 'Running late', value: 'late' },
  { label: 'Live / empty state', value: 'live' },
];
const devices = [
  { label: 'Compact', width: 375, height: 667 },
  { label: 'Standard', width: 390, height: 844 },
  { label: 'Large', width: 430, height: 932 },
];

function Option({
  label,
  selected,
  onPress,
}: {
  label: string;
  selected: boolean;
  onPress: () => void;
}) {
  return (
    <Pressable
      accessibilityRole="button"
      accessibilityState={{ selected }}
      onPress={onPress}
      style={[styles.option, selected && styles.selected]}
    >
      <Text style={[styles.optionText, selected && styles.selectedText]}>
        {label}
      </Text>
      {selected && <Text style={styles.selectedText}>●</Text>}
    </Pressable>
  );
}

export default function DesignLab() {
  const [source, setSource] = useState<VerdictSource>('wait');
  const [device, setDevice] = useState(devices[1]);
  const [theme, setTheme] = useState<'light' | 'dark' | 'system'>('system');
  const [onboarding, setOnboarding] = useState(false);
  const [revision, setRevision] = useState(0);
  const { width } = useWindowDimensions();
  const narrow = width < 800;
  return (
    <View style={styles.root}>
      <View style={styles.header}>
        <View style={styles.brand}>
          <View style={styles.logo}>
            <Text style={styles.logoText}>W</Text>
          </View>
          <Text style={styles.brandText}>
            Wait It Out <Text style={styles.labLabel}>/ Design lab</Text>
          </Text>
        </View>
        <Text style={styles.local}>● LOCAL PREVIEW</Text>
      </View>
      <ScrollView
        contentContainerStyle={[styles.workspace, narrow && styles.stacked]}
      >
        <View style={[styles.sidebar, narrow && styles.sidebarNarrow]}>
          <Text style={styles.eyebrow}>YOUR WORKSPACE</Text>
          <Text style={styles.title}>A little room{'\n'}to experiment.</Text>
          <Text style={styles.description}>
            Explore the app’s real screens. Changes to shared components appear
            here and on your phone.
          </Text>
          <Text style={styles.groupTitle}>01 / SCENARIO</Text>
          {scenarios.map(item => (
            <Option
              key={item.value}
              label={item.label}
              selected={source === item.value}
              onPress={() => {
                setOnboarding(false);
                setSource(item.value);
              }}
            />
          ))}
          <Option
            label="First visit / onboarding"
            selected={onboarding}
            onPress={() => {
              setOnboarding(true);
              setSource('live');
              setRevision(value => value + 1);
            }}
          />
          <Text style={styles.groupTitle}>02 / APPEARANCE</Text>
          <View style={styles.row}>
            {(['system', 'light', 'dark'] as const).map(value => (
              <View key={value} style={styles.flex}>
                <Option
                  label={
                    value === 'system'
                      ? 'Device'
                      : value === 'light'
                      ? 'Light'
                      : 'Dark'
                  }
                  selected={theme === value}
                  onPress={() => setTheme(value)}
                />
              </View>
            ))}
          </View>
          <Text style={styles.groupTitle}>03 / VIEWPORT</Text>
          {devices.map(item => (
            <Option
              key={item.label}
              label={`${item.label} · ${item.width} × ${item.height}`}
              selected={device.label === item.label}
              onPress={() => setDevice(item)}
            />
          ))}
          <Pressable
            accessibilityRole="button"
            onPress={() => setRevision(value => value + 1)}
            style={styles.reset}
          >
            <Text style={styles.resetText}>↻ Restart screen</Text>
          </Pressable>
          <Text style={styles.hint}>
            Samples work without the backend. Live traffic and online place
            search require the API. Restart resets screen state; saved trips
            stay on this browser.
          </Text>
        </View>
        <View style={styles.stage}>
          <View style={styles.caption}>
            <Text style={styles.previewLabel}>APP PREVIEW</Text>
            <Text style={styles.dimensions}>
              {device.width} × {device.height} · {theme}
            </Text>
          </View>
          <View
            style={[
              styles.phone,
              {
                width: Math.min(device.width, width - (narrow ? 40 : 380)),
                height: device.height,
              },
            ]}
          >
            <ThemeOverride.Provider
              value={theme === 'system' ? undefined : theme}
            >
              <App
                key={`${source}-${revision}`}
                initialSource={source}
                previewOnboarding={onboarding}
              />
            </ThemeOverride.Provider>
          </View>
          <Text style={styles.stageNote}>
            Interactive preview · scroll inside the screen to explore
          </Text>
        </View>
      </ScrollView>
    </View>
  );
}

const styles = StyleSheet.create({
  root: { flex: 1, backgroundColor: '#f6f7f9' },
  header: {
    minHeight: 76,
    paddingHorizontal: 28,
    paddingVertical: 18,
    borderBottomWidth: 1,
    borderBottomColor: '#e2e5ea',
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    flexWrap: 'wrap',
    gap: 12,
  },
  brand: { flexDirection: 'row', alignItems: 'center', gap: 12 },
  logo: {
    backgroundColor: '#1d293b',
    borderRadius: 10,
    width: 36,
    height: 36,
    alignItems: 'center',
    justifyContent: 'center',
  },
  logoText: { color: '#ffffff', fontWeight: '800', fontSize: 20 },
  brandText: { color: '#1d293b', fontWeight: '700', fontSize: 16 },
  labLabel: { color: '#667085', fontWeight: '400' },
  local: { fontSize: 10, letterSpacing: 1.5, color: '#2563eb' },
  workspace: { flexDirection: 'row', flexGrow: 1, alignItems: 'flex-start' },
  stacked: { flexDirection: 'column' },
  sidebar: { width: 300, padding: 28 },
  sidebarNarrow: { width: '100%' },
  eyebrow: { fontSize: 10, letterSpacing: 2, color: '#667085', marginTop: 8 },
  title: {
    fontSize: 30,
    lineHeight: 35,
    letterSpacing: -1,
    fontWeight: '600',
    color: '#1d293b',
    marginTop: 16,
  },
  description: {
    fontSize: 13,
    lineHeight: 21,
    color: '#667085',
    marginTop: 14,
  },
  groupTitle: {
    fontSize: 10,
    letterSpacing: 1.5,
    color: '#667085',
    marginTop: 30,
    marginBottom: 12,
  },
  option: {
    paddingHorizontal: 12,
    paddingVertical: 12,
    borderRadius: 8,
    borderWidth: 1,
    borderColor: '#dfe3ea',
    marginBottom: 7,
    flexDirection: 'row',
    justifyContent: 'space-between',
    alignItems: 'center',
  },
  selected: { backgroundColor: '#eaf0ff', borderColor: '#a9bff5' },
  optionText: { fontSize: 12, color: '#626b7b' },
  selectedText: { color: '#2457c5', fontSize: 12, fontWeight: '600' },
  row: { flexDirection: 'row', gap: 8 },
  flex: { flex: 1 },
  reset: { paddingVertical: 14, marginTop: 12 },
  resetText: { color: '#2457c5', fontSize: 13, fontWeight: '600' },
  hint: { color: '#6b7280', fontSize: 11, lineHeight: 18 },
  stage: {
    flex: 1,
    alignItems: 'center',
    alignSelf: 'stretch',
    padding: 24,
    paddingBottom: 48,
    backgroundColor: '#edf0f5',
    minHeight: 950,
  },
  caption: {
    width: '100%',
    flexDirection: 'row',
    justifyContent: 'space-between',
    marginBottom: 24,
  },
  previewLabel: { color: '#697386', fontSize: 10, letterSpacing: 1.5 },
  dimensions: { color: '#697386', fontSize: 11 },
  phone: {
    borderRadius: 28,
    borderWidth: 6,
    borderColor: '#222936',
    overflow: 'hidden',
    backgroundColor: '#f3f5f8',
    boxShadow: '0 20px 60px #1d293b20',
  },
  stageNote: { color: '#697386', fontSize: 11, marginTop: 22 },
});
