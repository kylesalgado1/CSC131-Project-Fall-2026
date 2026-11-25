import { ReactNode, useEffect } from 'react';
import {
  Modal,
  Pressable,
  StyleProp,
  StyleSheet,
  Text,
  View,
  ViewStyle,
} from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import { Icon, IconName } from './Icon';
import { useTheme } from './theme';

/**
 * The prototype's building blocks (PR #72), drawn with React Native: cards,
 * grouped rows, switches, segmented choices, buttons, page headers, a bottom
 * sheet and a toast.
 */

export function Card({
  children,
  style,
}: {
  children: ReactNode;
  style?: StyleProp<ViewStyle>;
}) {
  const theme = useTheme();
  return (
    <View
      style={[
        styles.card,
        { backgroundColor: theme.card, borderColor: theme.border },
        style,
      ]}
    >
      {children}
    </View>
  );
}

/** The big title at the top of a tab, with an optional line and action. */
export function LargeHeader({
  title,
  subtitle,
  action,
}: {
  title: string;
  subtitle?: string;
  action?: ReactNode;
}) {
  const theme = useTheme();
  return (
    <View style={styles.largeHeader}>
      <View style={styles.largeTitleRow}>
        <Text
          accessibilityRole="header"
          style={[styles.largeTitle, { color: theme.text }]}
        >
          {title}
        </Text>
        {action}
      </View>
      {subtitle ? (
        <Text style={[styles.largeSubtitle, { color: theme.muted }]}>
          {subtitle}
        </Text>
      ) : null}
    </View>
  );
}

/** A page opened from a tab: a back arrow and a centered title. */
export function PageHeader({
  title,
  onBack,
}: {
  title: string;
  onBack: () => void;
}) {
  const theme = useTheme();
  return (
    <View style={styles.pageHeader}>
      <IconButton icon="back" label="Back" onPress={onBack} />
      <Text
        accessibilityRole="header"
        style={[styles.pageTitle, { color: theme.text }]}
      >
        {title}
      </Text>
      <View style={styles.iconButton} />
    </View>
  );
}

export function IconButton({
  icon,
  label,
  onPress,
  filled = false,
  size = 20,
}: {
  icon: IconName;
  label: string;
  onPress: () => void;
  filled?: boolean;
  size?: number;
}) {
  const theme = useTheme();
  return (
    <Pressable
      accessibilityRole="button"
      accessibilityLabel={label}
      onPress={onPress}
      hitSlop={6}
      style={[
        styles.iconButton,
        filled && { backgroundColor: theme.accent },
        !filled && { backgroundColor: theme.chip },
      ]}
    >
      <Icon
        name={icon}
        size={size}
        color={filled ? theme.onAccent : theme.text}
      />
    </Pressable>
  );
}

/** A small uppercase heading above a group of rows. */
export function SectionLabel({ children }: { children: string }) {
  const theme = useTheme();
  return (
    <Text style={[styles.sectionLabel, { color: theme.muted }]}>
      {children}
    </Text>
  );
}

/** Rows grouped on one card, with hairlines between them. */
export function Group({
  label,
  children,
}: {
  label?: string;
  children: ReactNode;
}) {
  const theme = useTheme();
  return (
    <View style={styles.section}>
      {label ? <SectionLabel>{label}</SectionLabel> : null}
      <View
        style={[
          styles.group,
          { backgroundColor: theme.card, borderColor: theme.border },
        ]}
      >
        {children}
      </View>
    </View>
  );
}

/** A tappable row that opens something: icon, title, detail and a chevron. */
export function Row({
  title,
  detail,
  icon,
  onPress,
  accessory,
}: {
  title: string;
  detail?: string;
  icon?: IconName;
  onPress: () => void;
  accessory?: ReactNode;
}) {
  const theme = useTheme();
  return (
    <Pressable
      accessibilityRole="button"
      onPress={onPress}
      style={[styles.row, { borderBottomColor: theme.border }]}
    >
      {icon ? (
        <View style={[styles.rowIcon, { backgroundColor: theme.accentSoft }]}>
          <Icon name={icon} size={18} color={theme.accent} />
        </View>
      ) : null}
      <View style={styles.rowCopy}>
        <Text style={[styles.rowTitle, { color: theme.text }]}>{title}</Text>
        {detail ? (
          <Text style={[styles.rowDetail, { color: theme.muted }]}>
            {detail}
          </Text>
        ) : null}
      </View>
      {accessory ?? <Icon name="chevron" size={15} color={theme.muted} />}
    </Pressable>
  );
}

/** An on/off row. */
export function Toggle({
  title,
  description,
  value,
  onChange,
  disabled = false,
}: {
  title: string;
  description: string;
  value: boolean;
  onChange: (value: boolean) => void;
  disabled?: boolean;
}) {
  const theme = useTheme();
  return (
    <Pressable
      accessibilityRole="switch"
      accessibilityLabel={title}
      accessibilityState={{ checked: value, disabled }}
      disabled={disabled}
      onPress={() => onChange(!value)}
      style={[
        styles.row,
        { borderBottomColor: theme.border },
        disabled && styles.disabled,
      ]}
    >
      <View style={styles.rowCopy}>
        <Text style={[styles.rowTitle, { color: theme.text }]}>{title}</Text>
        <Text style={[styles.rowDetail, { color: theme.muted }]}>
          {description}
        </Text>
      </View>
      <View
        style={[
          styles.switch,
          { backgroundColor: value ? theme.accent : theme.chip },
        ]}
      >
        <View
          style={[
            styles.knob,
            {
              backgroundColor: value ? theme.onAccent : theme.muted,
            },
            value ? styles.knobOn : styles.knobOff,
          ]}
        />
      </View>
    </Pressable>
  );
}

/** One choice out of a few, side by side. */
export function Segmented<T extends string | number>({
  options,
  value,
  onChange,
}: {
  options: readonly { value: T; label: string }[];
  value: T;
  onChange: (value: T) => void;
}) {
  const theme = useTheme();
  return (
    <View style={[styles.segmented, { backgroundColor: theme.chip }]}>
      {options.map(option => {
        const on = option.value === value;
        return (
          <Pressable
            key={String(option.value)}
            accessibilityRole="button"
            accessibilityState={{ selected: on }}
            onPress={() => onChange(option.value)}
            style={[styles.segment, on && { backgroundColor: theme.card }]}
          >
            <Text
              style={[
                styles.segmentText,
                { color: on ? theme.text : theme.muted },
              ]}
            >
              {option.label}
            </Text>
          </Pressable>
        );
      })}
    </View>
  );
}

/** A radio-style row: title, detail and a ring that fills when chosen. */
export function ChoiceRow({
  title,
  detail,
  selected,
  onPress,
}: {
  title: string;
  detail?: string;
  selected: boolean;
  onPress: () => void;
}) {
  const theme = useTheme();
  return (
    <Pressable
      accessibilityRole="radio"
      accessibilityState={{ selected, checked: selected }}
      onPress={onPress}
      style={[styles.row, { borderBottomColor: theme.border }]}
    >
      <View style={styles.rowCopy}>
        <Text style={[styles.rowTitle, { color: theme.text }]}>{title}</Text>
        {detail ? (
          <Text style={[styles.rowDetail, { color: theme.muted }]}>
            {detail}
          </Text>
        ) : null}
      </View>
      <View
        style={[
          styles.radio,
          { borderColor: selected ? theme.accent : theme.border },
        ]}
      >
        {selected ? (
          <View style={[styles.radioDot, { backgroundColor: theme.accent }]} />
        ) : null}
      </View>
    </Pressable>
  );
}

export function Button({
  label,
  onPress,
  kind = 'primary',
  icon,
  disabled = false,
  style,
}: {
  label: string;
  onPress: () => void;
  kind?: 'primary' | 'secondary' | 'danger';
  icon?: IconName;
  disabled?: boolean;
  style?: StyleProp<ViewStyle>;
}) {
  const theme = useTheme();
  const color =
    kind === 'primary'
      ? theme.onAccent
      : kind === 'danger'
      ? theme.danger
      : theme.text;
  return (
    <Pressable
      accessibilityRole="button"
      accessibilityState={{ disabled }}
      disabled={disabled}
      onPress={onPress}
      style={[
        styles.button,
        kind === 'primary'
          ? { backgroundColor: theme.accent }
          : [styles.outlined, { borderColor: theme.border }],
        disabled && styles.disabled,
        style,
      ]}
    >
      <Text style={[styles.buttonText, { color }]}>{label}</Text>
      {icon ? <Icon name={icon} size={17} color={color} /> : null}
    </Pressable>
  );
}

/** A plain accent-colored link. */
export function TextButton({
  label,
  onPress,
  icon,
  disabled = false,
  accessibilityLabel,
  color,
}: {
  label: string;
  onPress: () => void;
  icon?: IconName;
  disabled?: boolean;
  accessibilityLabel?: string;
  color?: string;
}) {
  const theme = useTheme();
  const shown = disabled ? theme.muted : color ?? theme.accent;
  return (
    <Pressable
      accessibilityRole="button"
      accessibilityLabel={accessibilityLabel}
      accessibilityState={{ disabled }}
      disabled={disabled}
      onPress={onPress}
      hitSlop={8}
      style={styles.textButton}
    >
      <Text style={[styles.textButtonText, { color: shown }]}>{label}</Text>
      {icon ? <Icon name={icon} size={15} color={shown} /> : null}
    </Pressable>
  );
}

/** A small note under a section. */
export function Note({ children }: { children: ReactNode }) {
  const theme = useTheme();
  return <Text style={[styles.note, { color: theme.muted }]}>{children}</Text>;
}

/** A panel that slides up from the bottom, over a dimmed screen. */
export function BottomSheet({
  visible,
  title,
  onClose,
  children,
}: {
  visible: boolean;
  title: string;
  onClose: () => void;
  children: ReactNode;
}) {
  const theme = useTheme();
  const insets = useSafeAreaInsets();
  return (
    <Modal
      visible={visible}
      transparent
      animationType="slide"
      onRequestClose={onClose}
    >
      <View style={styles.backdrop}>
        <Pressable
          accessibilityRole="button"
          accessibilityLabel={`Close ${title.toLowerCase()}`}
          style={StyleSheet.absoluteFill}
          onPress={onClose}
        />
        <View
          style={[
            styles.sheet,
            {
              backgroundColor: theme.raised,
              paddingBottom: insets.bottom + 20,
            },
          ]}
        >
          <View style={[styles.handle, { backgroundColor: theme.border }]} />
          <View style={styles.sheetTitle}>
            <Text
              accessibilityRole="header"
              style={[styles.sheetHeading, { color: theme.text }]}
            >
              {title}
            </Text>
            <IconButton
              icon="close"
              label={`Close ${title.toLowerCase()}`}
              onPress={onClose}
              size={18}
            />
          </View>
          {children}
        </View>
      </View>
    </Modal>
  );
}

/** A short message that fades after a few seconds. */
export function Toast({
  message,
  onDone,
}: {
  message?: string;
  onDone: () => void;
}) {
  const theme = useTheme();
  useEffect(() => {
    if (!message) {
      return undefined;
    }
    const timer = setTimeout(onDone, 3500);
    return () => clearTimeout(timer);
  }, [message, onDone]);
  if (!message) {
    return null;
  }
  return (
    <View
      accessibilityLiveRegion="polite"
      pointerEvents="none"
      style={[styles.toast, { backgroundColor: theme.text }]}
    >
      <Text style={[styles.toastText, { color: theme.background }]}>
        {message}
      </Text>
    </View>
  );
}

export const styles = StyleSheet.create({
  card: { borderRadius: 24, borderWidth: 1, padding: 20, marginTop: 14 },
  largeHeader: { paddingTop: 8, paddingBottom: 6 },
  largeTitleRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
  },
  largeTitle: { fontSize: 34, fontWeight: '800', letterSpacing: -1 },
  largeSubtitle: { fontSize: 15, marginTop: 4 },
  pageHeader: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    paddingVertical: 6,
  },
  pageTitle: { fontSize: 17, fontWeight: '700' },
  iconButton: {
    width: 40,
    height: 40,
    borderRadius: 20,
    alignItems: 'center',
    justifyContent: 'center',
  },
  section: { marginTop: 22 },
  sectionLabel: {
    fontSize: 12,
    fontWeight: '700',
    letterSpacing: 1.2,
    marginBottom: 8,
    marginLeft: 4,
  },
  group: { borderRadius: 20, borderWidth: 1, overflow: 'hidden' },
  row: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 12,
    minHeight: 60,
    paddingHorizontal: 16,
    paddingVertical: 12,
    borderBottomWidth: StyleSheet.hairlineWidth,
  },
  rowIcon: {
    width: 36,
    height: 36,
    borderRadius: 12,
    alignItems: 'center',
    justifyContent: 'center',
  },
  rowCopy: { flex: 1 },
  rowTitle: { fontSize: 16, fontWeight: '600' },
  rowDetail: { fontSize: 13, lineHeight: 18, marginTop: 2 },
  switch: {
    width: 50,
    height: 30,
    borderRadius: 15,
    padding: 3,
    justifyContent: 'center',
  },
  knob: { width: 24, height: 24, borderRadius: 12 },
  knobOn: { alignSelf: 'flex-end' },
  knobOff: { alignSelf: 'flex-start' },
  outlined: { borderWidth: 1 },
  segmented: {
    flexDirection: 'row',
    borderRadius: 14,
    padding: 4,
    gap: 4,
  },
  segment: {
    flex: 1,
    minHeight: 38,
    borderRadius: 10,
    alignItems: 'center',
    justifyContent: 'center',
  },
  segmentText: { fontSize: 14, fontWeight: '700' },
  radio: {
    width: 22,
    height: 22,
    borderRadius: 11,
    borderWidth: 2,
    alignItems: 'center',
    justifyContent: 'center',
  },
  radioDot: { width: 10, height: 10, borderRadius: 5 },
  button: {
    minHeight: 54,
    borderRadius: 16,
    paddingHorizontal: 18,
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'center',
    gap: 8,
    marginTop: 16,
  },
  buttonText: { fontSize: 16, fontWeight: '700' },
  textButton: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 4,
    minHeight: 32,
  },
  textButtonText: { fontSize: 15, fontWeight: '700' },
  disabled: { opacity: 0.45 },
  note: { fontSize: 13, lineHeight: 19, marginTop: 14, textAlign: 'center' },
  backdrop: {
    flex: 1,
    justifyContent: 'flex-end',
    backgroundColor: 'rgba(4, 10, 20, 0.55)',
  },
  sheet: {
    borderTopLeftRadius: 28,
    borderTopRightRadius: 28,
    paddingHorizontal: 20,
    paddingTop: 10,
  },
  handle: {
    width: 40,
    height: 5,
    borderRadius: 3,
    alignSelf: 'center',
    marginBottom: 10,
  },
  sheetTitle: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
  },
  sheetHeading: { fontSize: 20, fontWeight: '800' },
  toast: {
    position: 'absolute',
    left: 20,
    right: 20,
    bottom: 110,
    borderRadius: 16,
    paddingHorizontal: 16,
    paddingVertical: 14,
  },
  toastText: { fontSize: 14, fontWeight: '600', textAlign: 'center' },
});
