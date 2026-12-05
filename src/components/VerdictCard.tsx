import { ReactNode } from 'react';
import { StyleSheet, Text, View } from 'react-native';
import { DepartureOption, Verdict } from '../api/types';
import { formatDuration, formatTime, plural } from '../lib/format';
import {
  deadlineLines,
  headline,
  toneOf,
  tradeoffLines,
} from '../lib/verdictView';
import { ConfidenceBadge } from './ConfidenceBadge';
import { Icon } from './Icon';
import { useTheme } from './theme';

interface Props {
  verdict: Verdict;
  /** The departure the user confirmed, when they have. */
  confirmed?: DepartureOption & { minutesLeft: number };
  /** The reminder line and buttons, under the numbers. */
  children?: ReactNode;
  /** For tests: pin the clock's locale and time zone. */
  timeOptions?: { locale?: string; timeZone?: string };
}

/** The departure the numbers describe: the one to take, if there is one. */
function shownDeparture(verdict: Verdict): DepartureOption | undefined {
  switch (verdict.action) {
    case 'no_rush':
      return verdict.deadline?.latestDeparture;
    case 'leave_now':
      return verdict.leaveNow;
    default:
      return verdict.recommended;
  }
}

/**
 * The answer, styled as the prototype's departure card: when to leave, why,
 * the drive and arrival, and how sure the app is. Once the user confirms a
 * departure it counts down to it instead. Stories 2-1 to 2-5.
 */
export function VerdictCard({
  verdict,
  confirmed,
  children,
  timeOptions,
}: Props) {
  const theme = useTheme();
  const tone = theme.tone[toneOf(verdict)];
  const tradeoff = tradeoffLines(verdict);
  const deadline = deadlineLines(verdict, timeOptions);
  const departure = confirmed ?? shownDeparture(verdict);

  return (
    <View
      style={[
        styles.card,
        {
          backgroundColor: theme.card,
          borderColor: confirmed ? theme.accent : theme.border,
        },
      ]}
    >
      <View style={styles.kicker}>
        <View
          style={[styles.kickerIcon, { backgroundColor: theme.accentSoft }]}
        >
          <Icon
            name={confirmed ? 'check' : 'clock'}
            size={14}
            color={theme.accent}
          />
        </View>
        <Text style={[styles.eyebrow, { color: theme.muted }]}>
          {confirmed ? 'YOUR DEPARTURE IS SET' : 'YOUR BEST TIME TO LEAVE'}
        </Text>
      </View>
      <Text
        accessibilityRole="header"
        style={[styles.headline, { color: confirmed ? theme.text : tone }]}
      >
        {confirmed
          ? confirmed.minutesLeft <= 0
            ? 'Time to head out'
            : `Leaving in ${formatDuration(confirmed.minutesLeft)}`
          : headline(verdict, timeOptions)}
      </Text>
      <Text style={[styles.reason, { color: theme.muted }]}>
        {confirmed
          ? `${formatTime(
              confirmed.departAt,
              timeOptions,
            )} departure · You're all set.`
          : verdict.reason}
      </Text>

      {verdict.lateByMinutes !== undefined ? (
        <Text style={[styles.warning, { color: theme.tone.late }]}>
          You may arrive about {plural(verdict.lateByMinutes, 'minute')} late.
        </Text>
      ) : null}

      {departure ? (
        <View style={[styles.metrics, { backgroundColor: theme.background }]}>
          <View style={styles.metric}>
            <Icon name="car" size={20} color={theme.accent} />
            <View>
              <Text style={[styles.metricValue, { color: theme.text }]}>
                {formatDuration(departure.driveMinutes)}
              </Text>
              <Text style={[styles.metricLabel, { color: theme.muted }]}>
                Drive time
              </Text>
            </View>
          </View>
          <View style={[styles.divider, { backgroundColor: theme.border }]} />
          <View style={styles.metric}>
            <Icon name="pin" size={20} color={theme.accent} />
            <View>
              <Text style={[styles.metricValue, { color: theme.text }]}>
                {formatTime(departure.arriveAt, timeOptions)}
              </Text>
              <Text style={[styles.metricLabel, { color: theme.muted }]}>
                Estimated arrival
              </Text>
            </View>
          </View>
        </View>
      ) : null}

      {deadline.length > 0 ? (
        <View style={styles.lines}>
          {deadline.map(line => (
            <Text key={line} style={[styles.line, { color: theme.text }]}>
              {line}
            </Text>
          ))}
        </View>
      ) : null}

      {tradeoff.length > 0 ? (
        <View style={styles.lines}>
          {tradeoff.map(line => (
            <Text key={line} style={[styles.line, { color: theme.muted }]}>
              {line}
            </Text>
          ))}
        </View>
      ) : null}

      {verdict.notes.map(note => (
        <Text key={note} style={[styles.note, { color: theme.muted }]}>
          {note}
        </Text>
      ))}

      <View style={styles.confidence}>
        <ConfidenceBadge
          confidence={verdict.confidence}
          reason={verdict.confidenceReason}
        />
      </View>
      {children}
    </View>
  );
}

const styles = StyleSheet.create({
  card: { borderRadius: 28, borderWidth: 1, padding: 22 },
  kicker: { flexDirection: 'row', alignItems: 'center', gap: 8 },
  kickerIcon: {
    width: 26,
    height: 26,
    borderRadius: 13,
    alignItems: 'center',
    justifyContent: 'center',
  },
  eyebrow: { fontSize: 11, letterSpacing: 1.4, fontWeight: '800' },
  headline: {
    fontSize: 40,
    lineHeight: 44,
    fontWeight: '800',
    letterSpacing: -1.2,
    marginTop: 14,
  },
  reason: { fontSize: 15, lineHeight: 22, marginTop: 8 },
  warning: { fontSize: 15, fontWeight: '700', marginTop: 10 },
  metrics: {
    flexDirection: 'row',
    alignItems: 'center',
    borderRadius: 18,
    paddingVertical: 14,
    paddingHorizontal: 14,
    marginTop: 18,
  },
  metric: { flex: 1, flexDirection: 'row', alignItems: 'center', gap: 10 },
  metricValue: { fontSize: 17, fontWeight: '800' },
  metricLabel: { fontSize: 12, marginTop: 1 },
  divider: { width: 1, alignSelf: 'stretch', marginHorizontal: 10 },
  lines: { marginTop: 14 },
  line: { fontSize: 14, lineHeight: 21 },
  note: { fontSize: 13, lineHeight: 19, marginTop: 10 },
  confidence: { marginTop: 14 },
});
