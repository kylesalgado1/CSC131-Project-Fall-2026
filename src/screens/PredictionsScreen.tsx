import { useState } from 'react';
import { Pressable, StyleSheet, Text, View } from 'react-native';
import { DepartureOption, VerdictResponse } from '../api/types';
import { Icon } from '../components/Icon';
import { TrafficChart } from '../components/TrafficChart';
import { useTheme } from '../components/theme';
import { Button, Note, PageHeader, TextButton } from '../components/ui';
import { departuresAround } from '../lib/departureWindow';
import { formatDuration, formatTime } from '../lib/format';

interface Props {
  fromLabel: string;
  toLabel: string;
  response: VerdictResponse;
  /** The departure already confirmed, if any. */
  confirmedAt?: string;
  /** The arrive-by deadline, if there is one. */
  arriveBy?: Date;
  reminder: string;
  now: Date;
  onChoose: (option: DepartureOption, recommended: boolean) => void;
  onEditReminder: () => void;
  onBack: () => void;
}

/** How many departures to list around the recommended one. */
export const PREDICTION_COUNT = 6;

/** "Choose a departure": the times around the recommended one, to confirm. */
export function PredictionsScreen({
  fromLabel,
  toLabel,
  response,
  confirmedAt,
  arriveBy,
  reminder,
  now,
  onChoose,
  onEditReminder,
  onBack,
}: Props) {
  const theme = useTheme();
  const [chart, setChart] = useState(false);
  const { recommended } = response.verdict;
  const options = departuresAround(
    response.slots,
    recommended,
    PREDICTION_COUNT,
  );

  return (
    <View>
      <PageHeader title="Choose a departure" onBack={onBack} />
      <Text style={[styles.description, { color: theme.muted }]}>
        {fromLabel} → {toLabel}
        {'\n'}Traffic estimates for your drive.
      </Text>
      <View style={styles.columns}>
        {['Departure', 'Drive', 'Arrival'].map(label => (
          <Text key={label} style={[styles.column, { color: theme.muted }]}>
            {label}
          </Text>
        ))}
      </View>
      <View
        style={[
          styles.list,
          { backgroundColor: theme.card, borderColor: theme.border },
        ]}
      >
        {options.map(option => {
          const isRecommended = option.departAt === recommended.departAt;
          const passed = Date.parse(option.departAt) <= now.getTime();
          const late =
            arriveBy !== undefined &&
            Date.parse(option.arriveAt) > arriveBy.getTime();
          const chosen = option.departAt === confirmedAt;
          const tag = chosen
            ? 'Your departure'
            : isRecommended
            ? 'Recommended'
            : passed
            ? 'Already passed'
            : late
            ? 'After deadline'
            : undefined;
          return (
            <Pressable
              key={option.departAt}
              accessibilityRole="button"
              accessibilityState={{ disabled: passed, selected: chosen }}
              disabled={passed}
              onPress={() => onChoose(option, isRecommended)}
              style={[
                styles.row,
                { borderBottomColor: theme.border },
                (isRecommended || chosen) && {
                  backgroundColor: theme.accentSoft,
                },
                passed && styles.passed,
              ]}
            >
              <View style={styles.cell}>
                <Text style={[styles.time, { color: theme.text }]}>
                  {formatTime(option.departAt)}
                </Text>
                {tag ? (
                  <Text
                    style={[
                      styles.tag,
                      {
                        color:
                          late && !isRecommended && !chosen
                            ? theme.tone.late
                            : theme.accent,
                      },
                    ]}
                  >
                    {tag}
                  </Text>
                ) : null}
              </View>
              <Text style={[styles.cell, styles.drive, { color: theme.text }]}>
                {formatDuration(option.driveMinutes)}
              </Text>
              <View style={[styles.cell, styles.arrival]}>
                <Text style={{ color: theme.muted }}>
                  {formatTime(option.arriveAt)}
                </Text>
                <Icon name="chevron" size={13} color={theme.muted} />
              </View>
            </Pressable>
          );
        })}
      </View>
      <View
        style={[
          styles.reminder,
          { backgroundColor: theme.card, borderColor: theme.border },
        ]}
      >
        <Icon name="bell" size={18} color={theme.accent} />
        <Text style={[styles.reminderText, { color: theme.text }]}>
          Reminder: {reminder}
        </Text>
        <TextButton
          label="Edit"
          accessibilityLabel="Edit reminder"
          onPress={onEditReminder}
        />
      </View>
      <Button
        kind="secondary"
        label={chart ? 'Hide traffic chart' : 'Show traffic chart'}
        icon="layers"
        onPress={() => setChart(on => !on)}
      />
      {chart ? (
        <TrafficChart options={options} recommendedAt={recommended.departAt} />
      ) : null}
      <Note>
        Tap a time to confirm it. You can change your departure or reminder
        anytime.
      </Note>
    </View>
  );
}

const styles = StyleSheet.create({
  description: { fontSize: 15, lineHeight: 22, marginTop: 8 },
  columns: {
    flexDirection: 'row',
    paddingHorizontal: 16,
    marginTop: 20,
    marginBottom: 8,
  },
  column: { flex: 1, fontSize: 12, fontWeight: '700' },
  list: { borderWidth: 1, borderRadius: 20, overflow: 'hidden' },
  row: {
    flexDirection: 'row',
    alignItems: 'center',
    minHeight: 64,
    paddingHorizontal: 16,
    borderBottomWidth: StyleSheet.hairlineWidth,
  },
  passed: { opacity: 0.45 },
  cell: { flex: 1 },
  time: { fontSize: 16, fontWeight: '700' },
  tag: { fontSize: 12, fontWeight: '700', marginTop: 2 },
  drive: { fontSize: 15, fontWeight: '700' },
  arrival: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'flex-end',
    gap: 6,
  },
  reminder: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 10,
    borderWidth: 1,
    borderRadius: 18,
    padding: 14,
    marginTop: 14,
  },
  reminderText: { flex: 1, fontSize: 15 },
});
