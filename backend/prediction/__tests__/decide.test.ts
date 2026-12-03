import { decide } from '../decide';
import { addMinutes } from '../../util/time';
import {
  Confidence,
  DEFAULT_PREFERENCES,
  Preferences,
  SlotPrediction,
  TripRequest,
} from '../types';

const NOW = new Date('2026-10-13T17:00:00Z');
const ROUTE = {
  origin: { lat: 38.56, lng: -121.42 },
  destination: { lat: 38.54, lng: -121.74 },
};

/** Drive minutes for the slots at +0, +15, +30, ... */
function slotsOf(drives: number[], confidence: Confidence = 'High') {
  return drives.map<SlotPrediction>((driveMinutes, i) => {
    const departAt = addMinutes(NOW, i * 15);
    return {
      departAt,
      driveMinutes,
      arriveAt: addMinutes(departAt, driveMinutes),
      confidence,
      confidenceReason: `${confidence} reason`,
    };
  });
}

const requestWith = (prefs: Partial<Preferences> = {}): TripRequest => ({
  route: ROUTE,
  now: NOW,
  preferences: { ...DEFAULT_PREFERENCES, ...prefs },
});

// Leaving now takes 60 min. It clears to 32 min by +75 and stays there.
const CLEARING = [60, 55, 50, 44, 38, 32, 32, 32, 32, 32, 32, 32, 32];

describe('decide', () => {
  it('recommends waiting when it saves enough', () => {
    const v = decide(slotsOf(CLEARING), requestWith({ goal: 'minimize_time' }));
    expect(v.action).toBe('wait');
    expect(v.waitMinutes).toBe(75);
    expect(v.minutesSaved).toBe(28);
    expect(v.arrivalDelayMinutes).toBe(47);
    expect(v.reason).toBe(
      "Wait 75 minutes: you'll save 28 minutes in traffic and you arrive 47 minutes later.",
    );
  });

  it('reports savings and delay as the difference from leaving now', () => {
    const v = decide(slotsOf(CLEARING), requestWith({ goal: 'minimize_time' }));
    expect(v.minutesSaved).toBe(
      v.leaveNow.driveMinutes - v.recommended.driveMinutes,
    );
    const nowArrival = v.leaveNow.arriveAt.getTime();
    const recArrival = v.recommended.arriveAt.getTime();
    expect(v.arrivalDelayMinutes).toBe(
      Math.round((recArrival - nowArrival) / 60_000),
    );
  });

  it('returns whole minutes', () => {
    const v = decide(slotsOf(CLEARING), requestWith());
    for (const n of [v.waitMinutes, v.minutesSaved, v.arrivalDelayMinutes]) {
      expect(Number.isInteger(n)).toBe(true);
    }
  });

  it('says leave now when no wait saves the minimum', () => {
    const v = decide(
      slotsOf([40, 38, 36, 35, 34, 33, 33, 33, 33, 33, 33, 33, 33]),
      requestWith(),
    );
    expect(v.action).toBe('leave_now');
    expect(v.waitMinutes).toBe(0);
    expect(v.minutesSaved).toBe(0);
    expect(v.reason).toBe("Traffic won't improve much in the next 3 hours.");
  });

  it('honors a custom minimum savings', () => {
    const slots = slotsOf([40, 36, 33, 33, 33, 33, 33, 33, 33, 33, 33, 33, 33]);
    expect(decide(slots, requestWith({ goal: 'minimize_time' })).action).toBe(
      'leave_now',
    );
    const v = decide(
      slots,
      requestWith({ goal: 'minimize_time', minSavingsMinutes: 5 }),
    );
    expect(v.action).toBe('wait');
    expect(v.minutesSaved).toBe(7);
  });

  it('balances driving time against arriving later', () => {
    const slots = slotsOf([60, 45, 41, 41, 41, 33, 33]);
    const wait = (goal: Preferences['goal']) =>
      decide(slots, requestWith({ goal })).waitMinutes;
    expect(wait('minimize_time')).toBe(75);
    expect(wait('balance')).toBe(30);
    expect(wait('arrive_by')).toBe(15);
  });

  it('recommends leaving now when Balance finds no wait above the minimum', () => {
    const slots = slotsOf([42, 34, 34, 34, 34, 34, 34]);
    const prefs = { goal: 'balance' as const, arriveBy: addMinutes(NOW, 100) };
    expect(decide(slots, requestWith(prefs)).action).toBe('leave_now');
    expect(
      decide(slots, requestWith({ ...prefs, minSavingsMinutes: 5 }))
        .waitMinutes,
    ).toBe(15);
  });

  it('never recommends a wait longer than the maximum', () => {
    const v = decide(
      slotsOf(CLEARING),
      requestWith({ goal: 'minimize_time', maxWaitMinutes: 45 }),
    );
    expect(v.waitMinutes).toBeLessThanOrEqual(45);
    expect(v.waitMinutes).toBe(45);
    expect(v.minutesSaved).toBe(16);
  });

  it('has no wait limit unless one is given', () => {
    const v = decide(slotsOf(CLEARING), requestWith({ goal: 'minimize_time' }));
    expect(DEFAULT_PREFERENCES.maxWaitMinutes).toBeUndefined();
    expect(v.waitMinutes).toBe(75); // waits as long as it takes to clear
    expect(v.reason).not.toContain('maximum');
  });

  it('explains when only a longer wait would help', () => {
    const v = decide(
      slotsOf(CLEARING),
      requestWith({ goal: 'minimize_time', maxWaitMinutes: 15 }),
    );
    expect(v.action).toBe('leave_now');
    expect(v.reason).toContain('15 minutes maximum');
  });

  it('prefers a shorter wait when arriving soon matters and there is no deadline', () => {
    // Waiting 90 saves the most (28) but arrives 62 minutes later.
    // Waiting 15 saves 15 with no arrival delay.
    const slots = slotsOf([60, 45, 40, 38, 36, 34, 32, 32, 32, 32, 32, 32, 32]);
    const minimize = decide(slots, requestWith({ goal: 'minimize_time' }));
    const balance = decide(slots, requestWith({ goal: 'arrive_by' }));
    expect(minimize.waitMinutes).toBe(90);
    expect(balance.action).toBe('wait');
    expect(balance.waitMinutes).toBe(15);
  });

  it('leaves now with an arrive-by goal and no deadline when the delay outweighs the saving', () => {
    // Saves 10 minutes but only by waiting 60: delay 50, weighted 25 > 10.
    const v = decide(
      slotsOf([50, 50, 50, 50, 40, 40, 40, 40, 40, 40, 40, 40, 40]),
      requestWith({ goal: 'arrive_by' }),
    );
    expect(v.action).toBe('leave_now');
  });

  describe('leave-by limit', () => {
    const min = (minutes: number) => addMinutes(NOW, minutes);
    const fastest = { goal: 'minimize_time' as const };

    it('stops a wait from going past it', () => {
      // Waiting 75 would save the most, but the user must be on the road by 45.
      const v = decide(
        slotsOf(CLEARING),
        requestWith({ ...fastest, leaveBy: min(50) }),
      );
      expect(v.action).toBe('wait');
      expect(v.waitMinutes).toBe(45);
      expect(v.minutesSaved).toBe(16);
    });

    it('allows leaving at exactly the leave-by time, but not a minute later', () => {
      const at = (limit: number) =>
        decide(
          slotsOf(CLEARING),
          requestWith({ ...fastest, leaveBy: min(limit) }),
        ).waitMinutes;
      expect(at(45)).toBe(45);
      expect(at(44)).toBe(30);
    });

    it('says so when the leave-by time is what stops a better wait', () => {
      const v = decide(
        slotsOf(CLEARING),
        requestWith({ ...fastest, leaveBy: min(10) }),
      );
      expect(v.action).toBe('leave_now');
      expect(v.reason).toBe(
        'Waiting longer would save more, but that is past your leave-by time.',
      );
    });

    it('changes nothing when it is beyond everything the app looks at', () => {
      const without = decide(slotsOf(CLEARING), requestWith(fastest));
      const far = decide(
        slotsOf(CLEARING),
        requestWith({ ...fastest, leaveBy: min(600) }),
      );
      expect(far).toEqual(without);
    });

    it('still lets the user leave now when the time has already passed', () => {
      const v = decide(
        slotsOf(CLEARING),
        requestWith({ ...fastest, leaveBy: min(-30) }),
      );
      expect(v.action).toBe('leave_now');
      expect(v.waitMinutes).toBe(0);
    });

    it('does not blame it when waiting would not help anyway', () => {
      const flat = slotsOf([
        40, 38, 36, 35, 34, 33, 33, 33, 33, 33, 33, 33, 33,
      ]);
      const v = decide(flat, requestWith({ ...fastest, leaveBy: min(10) }));
      expect(v.reason).toBe("Traffic won't improve much in the next 3 hours.");
    });

    it('works with the maximum wait: the stricter of the two wins', () => {
      const wait = (maxWaitMinutes: number, leaveBy: Date) =>
        decide(
          slotsOf(CLEARING),
          requestWith({ ...fastest, maxWaitMinutes, leaveBy }),
        ).waitMinutes;
      expect(wait(60, min(30))).toBe(30);
      expect(wait(30, min(60))).toBe(30);
    });

    it('can leave a late arrival standing when the only on-time wait is too late', () => {
      // Waiting 15 minutes gets there at 65, in time for a 66 deadline. Leaving
      // now arrives at 70.
      const slots = slotsOf([
        70, 50, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30,
      ]);
      const deadline = min(66);
      const free = decide(slots, requestWith({ arriveBy: deadline }));
      expect(free.action).toBe('wait');
      expect(free.waitMinutes).toBe(15);
      const limited = decide(
        slots,
        requestWith({ arriveBy: deadline, leaveBy: min(10) }),
      );
      expect(limited.action).toBe('leave_now');
      expect(limited.lateByMinutes).toBe(4);
    });
  });

  describe('room to spare before the deadline', () => {
    const min = (minutes: number) => addMinutes(NOW, minutes);

    it('says how much room there is when there is time to spare', () => {
      const v = decide(
        slotsOf(CLEARING.map(() => 40)),
        requestWith({ arriveBy: min(120) }),
      );
      // Steady traffic and 80 minutes before the latest departure: no rush.
      expect(v.action).toBe('no_rush');
      expect(v.deadline?.arriveBy).toEqual(min(120));
      expect(v.deadline?.marginMinutes).toBe(80);
    });

    it('finds the last departure that still makes it', () => {
      // 40-minute drives, deadline 120 minutes out: leave by +80.
      const v = decide(
        slotsOf(CLEARING.map(() => 40)),
        requestWith({ arriveBy: min(120) }),
      );
      expect(v.deadline?.latestDeparture?.departAt).toEqual(min(75));
      expect(v.deadline?.latestDeparture?.arriveAt).toEqual(min(115));
    });

    it('measures the room from the option it recommends', () => {
      const v = decide(
        slotsOf(CLEARING),
        requestWith({ goal: 'minimize_time', arriveBy: min(170) }),
      );
      expect(v.action).toBe('wait');
      expect(v.deadline?.marginMinutes).toBe(
        170 - v.waitMinutes - v.recommended.driveMinutes,
      );
    });

    it('has no latest departure when the forecast ends before the deadline', () => {
      // Slots run 3 hours, every one arrives in time, and the deadline is later:
      // there is nothing to plan yet, so no deadline details are given.
      const v = decide(
        slotsOf(CLEARING.map(() => 40)),
        requestWith({ goal: 'minimize_time', arriveBy: min(400) }),
      );
      expect(v.action).toBe('no_rush');
      expect(v.deadline).toBeUndefined();
    });

    it('is absent without a deadline, and when the deadline cannot be met', () => {
      expect(decide(slotsOf(CLEARING), requestWith()).deadline).toBeUndefined();
      const late = decide(
        slotsOf(CLEARING),
        requestWith({ arriveBy: min(20) }),
      );
      expect(late.lateByMinutes).toBeDefined();
      expect(late.deadline).toBeUndefined();
    });
  });

  describe('steady traffic with a deadline a couple of hours away', () => {
    const min = (minutes: number) => addMinutes(NOW, minutes);
    // A 56 minute drive easing to 51 and staying there, like a late-evening
    // trip to the city: waiting saves 5 minutes, under the 10 minute minimum.
    const EVENING = [56, 54, 52, 51, 51, 51, 51, 51, 51, 51, 51, 51, 51];

    it('says there is no rush, with the window, instead of leave now', () => {
      const v = decide(
        slotsOf(EVENING),
        requestWith({ goal: 'minimize_time', arriveBy: min(125) }),
      );
      expect(v.action).toBe('no_rush');
      expect(v.waitMinutes).toBe(0);
      expect(v.recommended).toEqual(v.leaveNow);
      expect(v.reason).toBe(
        'Traffic is steady, so waiting will not cut your driving much. You have 1 hour before you need to leave to make your deadline, so there is no need to go yet.',
      );
      expect(v.deadline?.latestDeparture?.departAt).toEqual(min(60));
      expect(v.deadline?.marginMinutes).toBe(125 - 56);
    });

    it('answers the arrive-by goal with the latest departure that still has room to spare', () => {
      // Arriving 10 minutes early at the latest means leaving at +60.
      const v = decide(
        slotsOf(EVENING),
        requestWith({ goal: 'arrive_by', arriveBy: min(125) }),
      );
      expect(v.action).toBe('leave_later');
      expect(v.recommended.departAt).toEqual(min(60));
      expect(v.deadline?.marginMinutes).toBe(14);
      expect(v.reason).toBe(
        'Your deadline is 2 hr 5 min away. Leaving in 1 hour still gets you there with 14 minutes to spare.',
      );
    });

    it('still says leave now with little room: 15 minutes before the latest departure', () => {
      const v = decide(
        slotsOf(EVENING),
        requestWith({ goal: 'minimize_time', arriveBy: min(80) }),
      );
      expect(v.action).toBe('leave_now');
    });

    it('still says leave now when a leave-by time leaves under 30 minutes', () => {
      const v = decide(
        slotsOf(EVENING),
        requestWith({
          goal: 'minimize_time',
          arriveBy: min(125),
          leaveBy: min(20),
        }),
      );
      expect(v.action).toBe('leave_now');
    });

    it('still waits when waiting saves enough', () => {
      const v = decide(
        slotsOf(CLEARING),
        requestWith({ goal: 'minimize_time', arriveBy: min(170) }),
      );
      expect(v.action).toBe('wait');
    });

    it('is unchanged without a deadline', () => {
      const v = decide(
        slotsOf(EVENING),
        requestWith({ goal: 'minimize_time' }),
      );
      expect(v.action).toBe('leave_now');
      expect(v.reason).toBe("Traffic won't improve much in the next 3 hours.");
    });
  });

  describe('a deadline far beyond the forecast', () => {
    // These plans are about leaving as late as the deadline allows, which is
    // the Arrive by goal. Tests of other goals say so themselves.
    const farRequest = (prefs: Partial<Preferences> = {}) =>
      requestWith({ goal: 'arrive_by', ...prefs });
    const min = (minutes: number) => addMinutes(NOW, minutes);
    /** 15-minute slots to 3 hours, then every 30, out to `last` minutes. */
    function longSlots(driveAt: (offset: number) => number, last: number) {
      const offsets = [];
      for (let o = 0; o <= 180; o += 15) offsets.push(o);
      for (let o = 210; o <= last; o += 30) offsets.push(o);
      return offsets.map<SlotPrediction>(offset => {
        const driveMinutes = driveAt(offset);
        const departAt = min(offset);
        return {
          departAt,
          driveMinutes,
          arriveAt: addMinutes(departAt, driveMinutes),
          confidence: 'High',
          confidenceReason: 'High reason',
        };
      });
    }

    it('recommends the latest departure that arrives with 10 minutes to spare', () => {
      // Deadline at +300, 60-minute drives: leave at +230 to arrive at +290.
      const v = decide(
        longSlots(() => 60, 330),
        farRequest({ arriveBy: min(300) }),
      );
      expect(v.action).toBe('leave_later');
      expect(v.recommended.departAt).toEqual(min(210)); // slots are 30 apart: +240 would arrive at +300, with no spare
      expect(v.waitMinutes).toBe(210);
      expect(v.deadline?.marginMinutes).toBe(30);
      expect(v.deadline?.latestDeparture?.departAt).toEqual(min(240));
      expect(v.reason).toBe(
        'Your deadline is 5 hours away, so there is no rush. Leaving in 3 hr 30 min still gets you there with 30 minutes to spare.',
      );
    });

    it('caps a far-off deadline plan at the maximum wait', () => {
      const v = decide(
        longSlots(() => 60, 330),
        farRequest({ arriveBy: min(300), maxWaitMinutes: 30 }),
      );
      expect(v.action).toBe('leave_later');
      expect(v.waitMinutes).toBe(30);
      expect(v.reason).toMatch(/within your maximum wait/);
    });

    it('leaves now when a far-off forecast has no later slot within the cap', () => {
      const v = decide(
        longSlots(() => 60, 330).filter(
          slot => slot.departAt.getTime() !== min(15).getTime(),
        ),
        farRequest({ arriveBy: min(300), maxWaitMinutes: 15 }),
      );
      expect(v.action).toBe('leave_now');
      expect(v.waitMinutes).toBe(0);
    });

    it('does not recommend a farther quiet slot outside the cap', () => {
      const v = decide(
        longSlots(minutes => (minutes >= 60 ? 35 : 60), 330),
        farRequest({
          arriveBy: min(300),
          goal: 'minimize_time',
          maxWaitMinutes: 30,
        }),
      );
      expect(v.action).toBe('leave_now');
      expect(v.waitMinutes).toBe(0);
    });

    it('stops at the leave-by time, and says so', () => {
      const v = decide(
        longSlots(() => 60, 330),
        farRequest({ arriveBy: min(300), leaveBy: min(200) }),
      );
      expect(v.action).toBe('leave_later');
      expect(v.recommended.departAt).toEqual(min(180)); // the last slot at or before +200
      expect(v.reason).toMatch(/as late as your leave-by time allows\.$/);
    });

    it('does not use the plan when leave-by has already passed', () => {
      const v = decide(
        longSlots(() => 60, 330),
        farRequest({ arriveBy: min(300), leaveBy: min(-5) }),
      );
      expect(v.action).toBe('leave_now');
    });

    it('for least driving, picks the quietest time, preferring the later of ties', () => {
      // Drives are 90 at +60..+120 and 60 otherwise; leaving now takes 90.
      const slots = longSlots(o => (o <= 120 ? 90 : 60), 330);
      const v = decide(
        slots,
        farRequest({ goal: 'minimize_time', arriveBy: min(300) }),
      );
      expect(v.action).toBe('leave_later');
      expect(v.recommended.driveMinutes).toBe(60);
      expect(v.recommended.departAt).toEqual(min(210));
      expect(v.reason).toBe(
        'Traffic is lightest if you leave in 3 hr 30 min: 60 minutes of driving instead of 90.',
      );
    });

    it('for least driving, says no rush when waiting would not save anything', () => {
      const v = decide(
        longSlots(() => 60, 330),
        farRequest({ goal: 'minimize_time', arriveBy: min(300) }),
      );
      expect(v.action).toBe('no_rush');
      expect(v.deadline?.latestDeparture?.departAt).toEqual(min(240));
    });

    it('is not used for least driving when the deadline is within 3 hours, though there is still no rush', () => {
      const v = decide(
        longSlots(() => 60, 330),
        farRequest({ goal: 'minimize_time', arriveBy: min(150) }),
      );
      expect(v.action).toBe('no_rush');
      expect(v.waitMinutes).toBe(0);
    });

    it('is used for the arrive-by goal even when the deadline is within 3 hours', () => {
      // A 60 minute drive, arriving 10 minutes early at the latest: leave at +75.
      const v = decide(
        longSlots(() => 60, 330),
        farRequest({ arriveBy: min(150) }),
      );
      expect(v.action).toBe('leave_later');
      expect(v.recommended.departAt).toEqual(min(75));
      expect(v.waitMinutes).toBe(75);
    });

    describe('past what can be planned', () => {
      // 12 hours of slots, deadline 20 hours out: no way to tell the last time.
      const farOff = () =>
        decide(
          longSlots(() => 60, 720),
          farRequest({ arriveBy: min(1200) }),
        );

      it('says there is no rush instead of leave now', () => {
        const v = farOff();
        expect(v.action).toBe('no_rush');
        expect(v.waitMinutes).toBe(0);
        expect(v.recommended).toEqual(v.leaveNow);
        expect(v.minutesSaved).toBe(0);
        expect(v.deadline).toBeUndefined();
        expect(v.notes).toEqual([]);
      });

      it('says how far off the deadline is and when a plan will appear', () => {
        // Deadline in 20 hours; a plan is possible 12 hours (plus the 60 minute
        // drive) before it, so in 7 hours.
        expect(farOff().reason).toBe(
          'Your deadline is 20 hours away, too far ahead to plan a departure. There is no need to leave yet. A plan will appear once the deadline is within 12 hours, in about 7 hours.',
        );
      });

      it('also says there is no rush when waiting saves too little driving', () => {
        // Leaving now takes 60; the quietest later time takes 55, a saving of
        // 5, under the 10 minute minimum. Nothing is worth recommending.
        const v = decide(
          longSlots(o => (o === 0 ? 60 : 55), 330),
          farRequest({ goal: 'minimize_time', arriveBy: min(300) }),
        );
        expect(v.action).toBe('no_rush');
        expect(v.reason).toBe(
          'Waiting would save at most 5 minutes of driving, under your 10 minutes minimum, so when you leave hardly matters. Your deadline is 5 hours away, so there is no need to leave yet.',
        );
        expect(v.recommended).toEqual(v.leaveNow);
        expect(v.deadline?.latestDeparture?.departAt).toEqual(min(240));
        expect(v.deadline?.marginMinutes).toBe(240);
      });

      it('says leave now when leaving now is clearly the quietest time, no rush when it barely differs', () => {
        const v = decide(
          longSlots(o => 40 + o / 30, 330),
          farRequest({ goal: 'minimize_time', arriveBy: min(300) }),
        );
        // Traffic only creeps up (8 minutes by the latest departure, under the
        // 10 minute minimum), so waiting costs little: still no rush.
        expect(v.action).toBe('no_rush');
      });

      it('says leave now when traffic builds a lot before the deadline', () => {
        const v = decide(
          longSlots(o => 40 + o / 10, 330),
          farRequest({ goal: 'minimize_time', arriveBy: min(300) }),
        );
        expect(v.action).toBe('leave_now');
        expect(v.reason).toMatch(/^Traffic builds later/);
      });

      it('plans normally once the deadline is within reach', () => {
        const v = decide(
          longSlots(() => 60, 720),
          farRequest({ arriveBy: min(700) }),
        );
        expect(v.action).toBe('leave_later');
      });

      it('does not apply without a deadline or within the usual forecast', () => {
        expect(decide(slotsOf(CLEARING), farRequest()).action).not.toBe(
          'no_rush',
        );
        // A deadline 60 minutes out with a 40 minute drive leaves only 20
        // minutes before the latest departure: too tight to call it no rush.
        const near = decide(
          slotsOf(CLEARING.map(() => 40)),
          farRequest({ arriveBy: min(60) }),
        );
        expect(near.action).toBe('leave_now');
      });

      it('still says you will be late when leaving now misses the deadline', () => {
        const v = decide(
          longSlots(() => 2000, 720),
          farRequest({ arriveBy: min(1200) }),
        );
        expect(v.action).not.toBe('no_rush');
        expect(v.lateByMinutes).toBeGreaterThan(0);
      });
    });

    it('does not plan ahead when leaving now already misses the deadline', () => {
      const v = decide(
        longSlots(() => 400, 330),
        farRequest({ arriveBy: min(300) }),
      );
      expect(v.action).not.toBe('leave_later');
      expect(v.lateByMinutes).toBeGreaterThan(0);
    });
  });

  describe('arrival deadline', () => {
    it('never recommends an arrival after the deadline', () => {
      // Leaving now arrives 18:00. Deadline 18:50 rules out waiting past +75.
      const deadline = new Date('2026-10-13T18:50:00Z');
      const v = decide(
        slotsOf(CLEARING),
        requestWith({ goal: 'arrive_by', arriveBy: deadline }),
      );
      expect(v.recommended.arriveAt.getTime()).toBeLessThanOrEqual(
        deadline.getTime(),
      );
      // Leaving at +75 would arrive at +107, within 10 minutes of the
      // deadline at +110, so the plan is the departure at +60.
      expect(v.action).toBe('leave_later');
      expect(v.waitMinutes).toBe(60);
    });

    it('applies the deadline to every goal', () => {
      const deadline = new Date('2026-10-13T18:50:00Z');
      for (const goal of ['minimize_time', 'arrive_by'] as const) {
        const v = decide(
          slotsOf(CLEARING),
          requestWith({ goal, arriveBy: deadline }),
        );
        expect(v.recommended.arriveAt.getTime()).toBeLessThanOrEqual(
          deadline.getTime(),
        );
      }
    });

    it('says leave now and how late when nothing meets the deadline', () => {
      const deadline = new Date('2026-10-13T17:45:00Z');
      const v = decide(
        slotsOf(CLEARING),
        requestWith({ goal: 'arrive_by', arriveBy: deadline }),
      );
      expect(v.action).toBe('leave_now');
      expect(v.lateByMinutes).toBe(15);
      expect(v.reason).toBe('Leave now, you may be late by about 15 minutes.');
    });

    it('recommends waiting when leaving now would be late but later is on time', () => {
      // Leaving now arrives 18:10, after the 18:05 deadline. Waiting 15
      // minutes and driving 50 arrives exactly 18:05.
      const slots = slotsOf([
        70, 50, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30,
      ]);
      const deadline = new Date('2026-10-13T18:05:00Z');
      const v = decide(
        slots,
        requestWith({ goal: 'arrive_by', arriveBy: deadline }),
      );
      expect(v.action).toBe('wait');
      expect(v.waitMinutes).toBe(15);
      expect(v.recommended.arriveAt.getTime()).toBeLessThanOrEqual(
        deadline.getTime(),
      );
    });
  });

  describe('confidence', () => {
    it('uses the lower of leave-now and recommended confidence', () => {
      const slots = slotsOf(CLEARING);
      slots[0].confidence = 'Medium';
      slots[0].confidenceReason = 'now is medium';
      const v = decide(slots, requestWith({ goal: 'minimize_time' }));
      expect(v.confidence).toBe('Medium');
      expect(v.confidenceReason).toBe('now is medium');
    });

    it('is Low when the recommended slot is Low', () => {
      const slots = slotsOf(CLEARING);
      slots[5].confidence = 'Low';
      const v = decide(slots, requestWith({ goal: 'minimize_time' }));
      expect(v.recommended.driveMinutes).toBe(32);
      expect(v.confidence).toBe('Low');
    });
  });

  describe('the Arrive by goal with a deadline inside the forecast', () => {
    const min = (minutes: number) => addMinutes(NOW, minutes);
    const arriveBy = (prefs: Partial<Preferences> = {}) =>
      requestWith({ goal: 'arrive_by', ...prefs });
    const FLAT = Array(13).fill(30);

    it('leaves as late as still arrives with 10 minutes to spare', () => {
      // Deadline +180, a 30 minute drive: the last departure with 10 minutes
      // in hand is +135, arriving at +165.
      const v = decide(slotsOf(FLAT), arriveBy({ arriveBy: min(180) }));
      expect(v.action).toBe('leave_later');
      expect(v.recommended.departAt).toEqual(min(135));
      expect(v.recommended.arriveAt).toEqual(min(165));
      expect(v.deadline?.marginMinutes).toBe(15);
    });

    it('keeps to the same plan as traffic builds later, instead of leaving now', () => {
      // 30 minutes until +90, then 45: +120 arrives at +165; +135 would be late.
      const slots = slotsOf([
        30, 30, 30, 30, 30, 30, 30, 45, 45, 45, 45, 45, 45,
      ]);
      const v = decide(slots, arriveBy({ arriveBy: min(180) }));
      expect(v.action).toBe('leave_later');
      expect(v.recommended.departAt).toEqual(min(120));
      // Least driving would go now, because traffic only gets worse.
      const fastest = decide(
        slots,
        requestWith({ goal: 'minimize_time', arriveBy: min(180) }),
      );
      expect(fastest.action).toBe('leave_now');
    });

    it('still respects a leave-by time', () => {
      const v = decide(
        slotsOf(FLAT),
        arriveBy({ arriveBy: min(180), leaveBy: min(60) }),
      );
      expect(v.action).toBe('leave_later');
      expect(v.recommended.departAt).toEqual(min(60));
      expect(v.reason).toContain('as late as your leave-by time allows');
    });

    it('leaves now when there is no room to wait', () => {
      const v = decide(slotsOf(FLAT), arriveBy({ arriveBy: min(35) }));
      expect(v.action).toBe('leave_now');
    });

    it('still says it is late when leaving now misses the deadline', () => {
      const v = decide(slotsOf(FLAT), arriveBy({ arriveBy: min(20) }));
      expect(v.lateByMinutes).toBe(10);
    });

    it('does not change least driving', () => {
      const v = decide(
        slotsOf(FLAT),
        requestWith({ goal: 'minimize_time', arriveBy: min(180) }),
      );
      expect(v.action).toBe('no_rush');
    });
  });

  describe('leave after', () => {
    // The user cannot leave for two hours, so every slot starts then.
    const START = addMinutes(NOW, 120);
    const min = (minutes: number) => addMinutes(START, minutes);
    function slotsFrom(drives: number[]) {
      return drives.map<SlotPrediction>((driveMinutes, i) => {
        const departAt = min(i * 15);
        return {
          departAt,
          driveMinutes,
          arriveAt: addMinutes(departAt, driveMinutes),
          confidence: 'High',
          confidenceReason: 'High reason',
        };
      });
    }
    const EVENING = [56, 54, 52, 51, 51, 51, 51, 51, 51, 51, 51, 51, 51];

    it('measures a wait from the earliest departure, not from now', () => {
      // The wait is 75 minutes after 12:00 PM; the two hours before it are not
      // part of the trade.
      const v = decide(slotsFrom(CLEARING), requestWith());
      expect(v.action).toBe('wait');
      expect(v.waitMinutes).toBe(75);
      expect(v.minutesSaved).toBe(28);
      expect(v.arrivalDelayMinutes).toBe(47);
      expect(v.leaveNow.departAt).toEqual(START);
      expect(v.reason).toBe(
        "Wait until 1:15 PM: you'll save 28 minutes in traffic and you arrive 47 minutes later.",
      );
    });

    it('applies the longest wait from the earliest departure too', () => {
      // 75 minutes after 12:00 PM fits a 90 minute limit, though it is more
      // than 3 hours from now. A 15 minute limit rules it out.
      const fits = decide(
        slotsFrom(CLEARING),
        requestWith({ maxWaitMinutes: 90 }),
      );
      expect(fits.action).toBe('wait');
      const blocked = decide(
        slotsFrom(CLEARING),
        requestWith({ maxWaitMinutes: 15 }),
      );
      expect(blocked.action).toBe('leave_now');
      expect(blocked.reason).toContain('15 minutes maximum');
    });

    it('says when to leave, not "now", when traffic builds', () => {
      const v = decide(
        slotsFrom([30, 30, 30, 30, 30, 30, 30, 45, 45, 45, 45, 45, 45]),
        requestWith({ goal: 'minimize_time', arriveBy: min(170) }),
      );
      expect(v.action).toBe('leave_now');
      expect(v.leaveNow.departAt).toEqual(START);
      expect(v.reason).toBe(
        'Traffic builds later, up to 45 minutes of driving instead of 30, so leaving at 12:00 PM is best.',
      );
    });

    it('measures the room before the latest departure from the earliest one', () => {
      const v = decide(
        slotsFrom(EVENING),
        requestWith({ goal: 'minimize_time', arriveBy: min(125) }),
      );
      expect(v.action).toBe('no_rush');
      expect(v.reason).toContain('You have 1 hour after 12:00 PM before');
    });

    it('says when leaving at that time would be late', () => {
      const v = decide(
        slotsFrom(Array(13).fill(60)),
        requestWith({ arriveBy: min(30) }),
      );
      expect(v.lateByMinutes).toBe(30);
      expect(v.reason).toBe(
        'Leave at 12:00 PM, you may be late by about 30 minutes.',
      );
    });

    it('plans an arrive-by departure from the earliest time on', () => {
      // Ready at 12:00 PM, a 5:00 PM-style deadline three hours on.
      const v = decide(
        slotsFrom(Array(13).fill(30)),
        requestWith({ goal: 'arrive_by', arriveBy: min(180) }),
      );
      expect(v.action).toBe('leave_later');
      expect(v.recommended.departAt).toEqual(min(135));
      expect(v.reason).toBe(
        'Your deadline is 5 hours away. Leaving at 2:15 PM still gets you there with 15 minutes to spare.',
      );
    });
  });
});
