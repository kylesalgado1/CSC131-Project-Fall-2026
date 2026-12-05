import { Pressable, StyleSheet, Text, View } from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import { Icon, IconName } from './Icon';
import { useTheme } from './theme';

export type Tab = 'home' | 'trips' | 'settings';

const TABS: { value: Tab; icon: IconName; label: string }[] = [
  { value: 'home', icon: 'home', label: 'Home' },
  { value: 'trips', icon: 'calendar', label: 'Trips' },
  { value: 'settings', icon: 'settings', label: 'Settings' },
];

/** The floating navigation pill at the bottom of the screen. */
export function TabBar({
  tab,
  onChange,
}: {
  tab: Tab;
  onChange: (tab: Tab) => void;
}) {
  const theme = useTheme();
  const insets = useSafeAreaInsets();
  return (
    <View
      accessibilityRole="tablist"
      style={[
        styles.bar,
        {
          backgroundColor: theme.raised,
          borderColor: theme.border,
          bottom: Math.max(insets.bottom, 12) + 4,
        },
      ]}
    >
      {TABS.map(item => {
        const on = item.value === tab;
        return (
          <Pressable
            key={item.value}
            accessibilityRole="tab"
            accessibilityLabel={item.label}
            accessibilityState={{ selected: on }}
            onPress={() => onChange(item.value)}
            style={[styles.tab, on && { backgroundColor: theme.accentSoft }]}
          >
            <Icon
              name={item.icon}
              size={21}
              color={on ? theme.accent : theme.muted}
            />
            <Text
              style={[styles.label, { color: on ? theme.accent : theme.muted }]}
            >
              {item.label}
            </Text>
          </Pressable>
        );
      })}
    </View>
  );
}

/** Room to leave under scrolling content so the bar does not cover it. */
export const TAB_BAR_SPACE = 104;

const styles = StyleSheet.create({
  bar: {
    position: 'absolute',
    left: 24,
    right: 24,
    flexDirection: 'row',
    borderRadius: 30,
    borderWidth: 1,
    padding: 6,
    gap: 4,
    shadowColor: '#000',
    shadowOpacity: 0.18,
    shadowRadius: 18,
    shadowOffset: { width: 0, height: 8 },
    elevation: 8,
  },
  tab: {
    flex: 1,
    alignItems: 'center',
    justifyContent: 'center',
    borderRadius: 24,
    paddingVertical: 8,
    gap: 2,
  },
  label: { fontSize: 11, fontWeight: '700' },
});
