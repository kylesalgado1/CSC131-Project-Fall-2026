import AsyncStorage from '@react-native-async-storage/async-storage';
import { QUICK_PICKS } from '../quickPicks';
import {
  addDays,
  firstDay,
  happensOn,
  loadScheduledTrips,
  nextOccurrence,
  saveScheduledTrips,
  ScheduledTrip,
  tripsOn,
} from '../scheduled';

const [SAC_STATE] = QUICK_PICKS;

// 2026-10-21 is a Wednesday.
const trip = (change: Partial<ScheduledTrip> = {}): ScheduledTrip => ({
  id: 'class',
  name: 'Class',
  from: { kind: 'current' },
  to: SAC_STATE,
  date: '2026-10-21',
  arrival: { hour: 9, minute: 0 },
  repeat: 'once',
  days: [],
  color: 'Blue',
  ...change,
});

describe('which days a trip happens', () => {
  it('happens once on its day only', () => {
    expect(happensOn(trip(), '2026-10-21')).toBe(true);
    expect(happensOn(trip(), '2026-10-22')).toBe(false);
  });

  it('repeats on weekdays from its start, skipping the weekend', () => {
    const weekdays = trip({ repeat: 'weekdays' });
    expect(happensOn(weekdays, '2026-10-20')).toBe(false); // before it starts
    expect(happensOn(weekdays, '2026-10-23')).toBe(true); // Friday
    expect(happensOn(weekdays, '2026-10-24')).toBe(false); // Saturday
    expect(happensOn(weekdays, '2026-10-26')).toBe(true); // Monday
  });

  it('repeats on the chosen days of the week', () => {
    const tueThu = trip({ repeat: 'custom', days: [2, 4] });
    expect(happensOn(tueThu, '2026-10-21')).toBe(false); // Wednesday
    expect(happensOn(tueThu, '2026-10-22')).toBe(true); // Thursday
    expect(happensOn(tueThu, '2026-10-27')).toBe(true); // Tuesday
  });

  it('lists a day by arrival time', () => {
    const late = trip({ id: 'late', arrival: { hour: 17, minute: 0 } });
    const early = trip({ id: 'early', arrival: { hour: 7, minute: 30 } });
    expect(tripsOn([late, early], '2026-10-21').map(t => t.id)).toEqual([
      'early',
      'late',
    ]);
  });

  it('finds the first day a repeat happens', () => {
    expect(firstDay(trip({ repeat: 'custom', days: [1] }), '2026-10-21')).toBe(
      '2026-10-26',
    );
    expect(addDays('2026-10-31', 1)).toBe('2026-11-01');
  });
});

describe('the next trip', () => {
  const weekdays = trip({ repeat: 'weekdays' });

  it('is today while there is still time to arrive', () => {
    expect(
      nextOccurrence([weekdays], new Date(2026, 9, 21, 8, 0)),
    ).toMatchObject({ day: '2026-10-21' });
  });

  it('moves on once today has passed, over the weekend', () => {
    expect(
      nextOccurrence([weekdays], new Date(2026, 9, 23, 9, 30)),
    ).toMatchObject({ day: '2026-10-26' });
  });

  it('is nothing when no trip is coming up', () => {
    expect(nextOccurrence([trip()], new Date(2026, 9, 22))).toBeUndefined();
  });
});

describe('saving trips', () => {
  beforeEach(() => AsyncStorage.clear());

  it('keeps them across launches', async () => {
    await saveScheduledTrips([trip({ repeat: 'custom', days: [1, 3] })]);
    expect(await loadScheduledTrips()).toEqual([
      trip({ repeat: 'custom', days: [1, 3] }),
    ]);
  });

  it('drops damaged entries rather than failing', async () => {
    await AsyncStorage.setItem(
      'waitItOut.scheduledTrips.v1',
      JSON.stringify([trip(), { id: 'broken' }, null]),
    );
    expect(await loadScheduledTrips()).toEqual([trip()]);
    await AsyncStorage.setItem('waitItOut.scheduledTrips.v1', 'not json');
    expect(await loadScheduledTrips()).toEqual([]);
  });
});
