import { ReactNode } from 'react';
import {
  ActivityIndicator,
  Pressable,
  StyleSheet,
  Text,
  View,
} from 'react-native';
import { DepartureOption, VerdictResponse } from '../api/types';
import { Attribution } from '../components/Attribution';
import { Icon } from '../components/Icon';
import { useTheme } from '../components/theme';
import { Button, TextButton } from '../components/ui';
import { VerdictCard } from '../components/VerdictCard';
import { ConfirmedDeparture, reminderLabel } from '../hooks/useDeparture';
import { departuresAround } from '../lib/departureWindow';
import { formatDuration, formatTime } from '../lib/format';
import { startsLater } from '../lib/verdictView';
import { minutesUntil } from '../lib/waitPlan';

interface Props {
  title: string;
  subtitle: string;
  /** Shown when Home is on a planned trip: go back to a quick drive. */
  onQuickDrive?: () => void;
  /** Notices: sample data, traffic changes, errors. */
  notices: ReactNode;
  /** The empty state or spinner, when there is no answer yet. */
  placeholder: ReactNode;
  response?: VerdictResponse;
  departure?: ConfirmedDeparture;
  /** Reminders are off in Alerts & reminders. */
  remindersOff: boolean;
  /** The reminder a confirmation starts with. */
  defaultReminder: number;
  reminderError?: string;
  now: Date;
  onConfirm: (option: DepartureOption) => void;
  onChange: () => void;
  onEditReminder: () => void;
  updatedAt?: Date;
  live: boolean;
  refreshing: boolean;
  onRefresh: () => void;
  /** "While you wait": places nearby. */
  waitPlan: ReactNode;
  /** Offered for a quick drive: plan it again in Trips. */
  onScheduleAgain?: () => void;
  /** The From/To card, time limits and saved places. */
  route: ReactNode;
}

/** True when the advice is a departure the user can confirm. */
export const confirmable = (response: VerdictResponse): boolean => {
  const { verdict } = response;
  return (
    verdict.action === 'wait' ||
    verdict.action === 'leave_later' ||
    (verdict.action === 'leave_now' && startsLater(verdict))
  );
};

/** Home: the departure to take, other times, and the trip itself. */
export function HomeScreen({
  title,
  subtitle,
  onQuickDrive,
  notices,
  placeholder,
  response,
  departure,
  remindersOff,
  defaultReminder,
  reminderError,
  now,
  onConfirm,
  onChange,
  onEditReminder,
  updatedAt,
  live,
  refreshing,
  onRefresh,
  waitPlan,
  onScheduleAgain,
  route,
}: Props) {
  const theme = useTheme();
  const canConfirm = response ? confirmable(response) : false;
  const others =
    response && response.verdict.action !== 'no_rush'
      ? departuresAround(response.slots, response.verdict.recommended, 5)
          .filter(
            option =>
              option.departAt !==
                (departure?.departAt ??
                  response.verdict.recommended.departAt) &&
              Date.parse(option.departAt) > now.getTime(),
          )
          .slice(0, 2)
      : [];

  return (
    <View>
      <View style={styles.header}>
        <Text
          accessibilityRole="header"
          style={[styles.title, { color: theme.text }]}
        >
          {title}
        </Text>
        <Text style={[styles.subtitle, { color: theme.muted }]}>
          {subtitle}
        </Text>
        {onQuickDrive ? (
          <TextButton label="Plan a different drive" onPress={onQuickDrive} />
        ) : null}
      </View>

      {notices}
      {placeholder}

      {response ? (
        <View style={styles.verdict}>
          <VerdictCard
            verdict={response.verdict}
            confirmed={
              departure && {
                ...departure,
                minutesLeft: minutesUntil(departure.departAt, now),
              }
            }
          >
            {canConfirm || departure ? (
              <View style={[styles.reminder, { borderTopColor: theme.border }]}>
                <Icon name="bell" size={17} color={theme.accent} />
                <Text style={[styles.reminderText, { color: theme.text }]}>
                  Reminder{' '}
                  <Text style={styles.strong}>
                    {remindersOff
                      ? 'Off in Alerts'
                      : reminderLabel(departure?.reminder ?? defaultReminder)}
                  </Text>
                </Text>
                {departure && !remindersOff ? (
                  <TextButton
                    label="Edit"
                    accessibilityLabel="Edit reminder"
                    onPress={onEditReminder}
                  />
                ) : null}
              </View>
            ) : null}
            {reminderError ? (
              <Text style={[styles.error, { color: theme.danger }]}>
                {reminderError}
              </Text>
            ) : null}
            {departure ? (
              <Button
                kind="secondary"
                label="Change departure"
                icon="arrow"
                onPress={onChange}
              />
            ) : canConfirm ? (
              <Button
                label="Confirm departure"
                icon="arrow"
                onPress={() => onConfirm(response.verdict.recommended)}
              />
            ) : null}
            {updatedAt ? (
              <View style={styles.footer}>
                <Text style={[styles.updated, { color: theme.muted }]}>
                  Updated {formatTime(updatedAt)}
                  {live ? ' · refreshes every 5 minutes' : ''}
                </Text>
                <TextButton
                  label={refreshing ? 'Refreshing...' : 'Refresh now'}
                  onPress={onRefresh}
                  disabled={refreshing}
                />
              </View>
            ) : null}
          </VerdictCard>

          {others.length > 0 ? (
            <View style={styles.section}>
              <View style={styles.sectionHeading}>
                <Text style={[styles.sectionTitle, { color: theme.text }]}>
                  Other departure times
                </Text>
                <Text style={[styles.sectionHint, { color: theme.muted }]}>
                  Drive time
                </Text>
              </View>
              {others.map(option => (
                <Pressable
                  key={option.departAt}
                  accessibilityRole="button"
                  onPress={onChange}
                  style={[
                    styles.option,
                    { backgroundColor: theme.card, borderColor: theme.border },
                  ]}
                >
                  <Text style={[styles.optionTime, { color: theme.text }]}>
                    {formatTime(option.departAt)}
                  </Text>
                  <Text style={[styles.optionDrive, { color: theme.muted }]}>
                    {formatDuration(option.driveMinutes)}
                  </Text>
                  <Icon name="chevron" size={14} color={theme.muted} />
                </Pressable>
              ))}
              <View style={styles.link}>
                <TextButton
                  label="See traffic predictions"
                  icon="arrow"
                  onPress={onChange}
                />
              </View>
            </View>
          ) : null}
          {waitPlan}
        </View>
      ) : null}

      {onScheduleAgain ? (
        <Pressable
          accessibilityRole="button"
          onPress={onScheduleAgain}
          style={[
            styles.prompt,
            { backgroundColor: theme.card, borderColor: theme.border },
          ]}
        >
          <View
            style={[styles.promptIcon, { backgroundColor: theme.accentSoft }]}
          >
            <Icon name="calendar" size={20} color={theme.accent} />
          </View>
          <View style={styles.promptCopy}>
            <Text style={[styles.promptTitle, { color: theme.text }]}>
              Making this drive again?
            </Text>
            <Text style={[styles.promptText, { color: theme.muted }]}>
              Plan it ahead in Trips.
            </Text>
          </View>
          <Icon name="plus" size={18} color={theme.accent} />
        </Pressable>
      ) : null}

      {route}
      {response && live ? <Attribution /> : null}
    </View>
  );
}

/** The spinner shown while the first answer loads. */
export function Loading({ text }: { text: string }) {
  const theme = useTheme();
  return (
    <View style={styles.loading}>
      <ActivityIndicator color={theme.accent} />
      <Text style={[styles.loadingText, { color: theme.muted }]}>{text}</Text>
    </View>
  );
}

const styles = StyleSheet.create({
  header: { paddingTop: 8, paddingBottom: 4, alignItems: 'flex-start' },
  title: { fontSize: 32, fontWeight: '800', letterSpacing: -1 },
  subtitle: { fontSize: 15, marginTop: 2, marginBottom: 4 },
  verdict: { marginTop: 14 },
  reminder: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 10,
    borderTopWidth: StyleSheet.hairlineWidth,
    paddingTop: 14,
    marginTop: 16,
  },
  reminderText: { flex: 1, fontSize: 15 },
  strong: { fontWeight: '800' },
  error: { fontSize: 13, marginTop: 8 },
  footer: {
    flexDirection: 'row',
    justifyContent: 'space-between',
    alignItems: 'center',
    marginTop: 14,
  },
  updated: { fontSize: 12, flex: 1 },
  section: { marginTop: 22 },
  sectionHeading: {
    flexDirection: 'row',
    justifyContent: 'space-between',
    alignItems: 'baseline',
    marginBottom: 8,
  },
  sectionTitle: { fontSize: 18, fontWeight: '800' },
  sectionHint: { fontSize: 13 },
  option: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 10,
    borderWidth: 1,
    borderRadius: 18,
    paddingHorizontal: 16,
    minHeight: 56,
    marginTop: 8,
  },
  optionTime: { flex: 1, fontSize: 16, fontWeight: '700' },
  optionDrive: { fontSize: 15 },
  link: { marginTop: 10 },
  prompt: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 12,
    borderWidth: 1,
    borderRadius: 22,
    padding: 16,
    marginTop: 18,
  },
  promptIcon: {
    width: 42,
    height: 42,
    borderRadius: 14,
    alignItems: 'center',
    justifyContent: 'center',
  },
  promptCopy: { flex: 1 },
  promptTitle: { fontSize: 16, fontWeight: '800' },
  promptText: { fontSize: 13, marginTop: 2 },
  loading: { alignItems: 'center', paddingVertical: 36 },
  loadingText: { marginTop: 10, fontSize: 14 },
});
