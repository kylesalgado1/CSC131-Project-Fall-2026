import {
  addDays,
  CivilDate,
  localTime,
  weekdayOf,
} from '../prediction/calendar';
import {
  attributeDelay,
  routeCongestion,
  TrafficSection,
  withoutRepeats,
} from '../prediction/congestion';
import { TomTomRoute } from '../prediction/providers/routing/tomtom';
import { trafficReading } from '../prediction/traffic';
import { LatLng } from '../prediction/types';

/**
 * Parses "lat,lng". The error does not repeat the value, so a pasted
 * terminal session does not leak a home address.
 */
export function parseCoordinate(text: string, flag: string): LatLng {
  const parts = text.split(',').map(part => part.trim());
  // An empty part would read as 0 and quietly point somewhere wrong.
  const [lat, lng] = parts.map(part => (part === '' ? NaN : Number(part)));
  const valid =
    parts.length === 2 &&
    Number.isFinite(lat) &&
    Number.isFinite(lng) &&
    Math.abs(lat) <= 90 &&
    Math.abs(lng) <= 180;
  if (!valid) {
    throw new Error(
      `${flag} must look like 38.5593,-121.4237 (latitude,longitude)`,
    );
  }
  return { lat, lng };
}

/** Parses "07:00,18:00" into minutes after midnight. */
export function parseTimes(text: string): number[] {
  return text.split(',').map(part => {
    const match = /^(\d{1,2}):(\d{2})$/.exec(part.trim());
    const minutes = match ? Number(match[1]) * 60 + Number(match[2]) : NaN;
    if (!(minutes >= 0 && minutes < 24 * 60) || Number(match?.[2]) > 59) {
      throw new Error('--times must look like 07:00,18:00 (24-hour clock)');
    }
    return minutes;
  });
}

const WEDNESDAY = 3;

/** The next Wednesday after today on the local clock. */
export function nextWednesday(now: Date): CivilDate {
  const today = localTime(now).date;
  const daysAhead = (WEDNESDAY - weekdayOf(today) + 7) % 7 || 7;
  return addDays(today, daysAhead);
}

export const formatClock = (minuteOfDay: number): string =>
  `${String(Math.floor(minuteOfDay / 60)).padStart(2, '0')}:${String(
    minuteOfDay % 60,
  ).padStart(2, '0')}`;

const seconds = (value: number | null | undefined): string =>
  typeof value === 'number' && Number.isFinite(value)
    ? `${Math.round(value)} s`
    : 'not reported';

/**
 * What `--sections` prints about a "now" route (one asked for without a
 * departure time, which is the only kind TomTom says where the traffic is
 * on): how its traffic sections are graded, how much delay they carry, and
 * how much of the trip's delay the zones and minor stretches POST /route
 * would send account for. It is there to tell whether TomTom ties a trip's
 * delay to stretches of it at all.
 *
 * The section delay is added up twice: over every report, and with a second
 * report of the same event over the same points counted once, as the zones
 * and minor stretches count it. Both include sections that could not be
 * placed and delays too small to be sent, so the placed delay can be lower
 * than either for those reasons alone.
 *
 * Only counts, seconds and levels: never a coordinate, an offset or a road
 * name, so the output can be pasted anywhere. The congestion is read along
 * the full path, before POST /route thins it to the points it sends, which
 * can drop a stretch shorter than a meter or so; the numbers can differ from
 * the app's by that much.
 */
export function sectionsSummary(route: TomTomRoute, checkedAt: Date): string[] {
  const { sections } = route;
  if (!sections) {
    return ['TomTom said nothing about the stretches of this route.'];
  }
  const byMagnitude = [0, 1, 2, 3, 4].map(
    magnitude =>
      sections.traffic.filter(section => section.magnitudeOfDelay === magnitude)
        .length,
  );
  const ungraded =
    sections.traffic.length - byMagnitude.reduce((sum, n) => sum + n, 0);
  const delays = (traffic: TrafficSection[]): number[] =>
    traffic.flatMap(({ delaySeconds }) =>
      typeof delaySeconds === 'number' &&
      Number.isFinite(delaySeconds) &&
      delaySeconds > 0
        ? [delaySeconds]
        : [],
    );
  const total = (values: number[]): number =>
    values.reduce((sum, value) => sum + value, 0);
  const reported = delays(sections.traffic);
  const live = Math.round(route.travelMinutes * 60);
  const free = Math.round(route.noTrafficMinutes * 60);
  const lines = [
    `Traffic sections: ${sections.traffic.length} (by magnitude 0-4: ` +
      `${byMagnitude.join(', ')}; none given: ${ungraded}), ` +
      `${reported.length} with a delay`,
    `Delay on the sections, added up, every report: ${seconds(
      total(reported),
    )}`,
    `Same, with a repeated report of one event counted once: ${seconds(
      total(delays(withoutRepeats(sections.traffic))),
    )}`,
    `Live time less no-traffic time: ${
      route.noTrafficReported ? seconds(live - free) : 'not reported'
    }`,
    `TomTom's trafficDelayInSeconds: ${seconds(route.trafficDelaySeconds)}`,
  ];
  const congestion = routeCongestion(
    route.points,
    sections,
    checkedAt,
    'tomtom',
  );
  if (!congestion) {
    return [
      ...lines,
      'Congestion: unknown (a graded stretch could not be placed on the path)',
    ];
  }
  const traffic = route.noTrafficReported
    ? trafficReading(
        route.travelMinutes,
        route.noTrafficMinutes,
        checkedAt,
        'tomtom',
      )
    : null;
  const answer = attributeDelay(congestion, traffic);
  const placed = [...answer.zones, ...answer.minorStretches].reduce(
    (sum, stretch) => sum + (stretch.delaySeconds ?? 0),
    0,
  );
  return [
    ...lines,
    `Delay placed on zones and minor stretches: ${seconds(placed)}`,
    `Delay tied to no stretch: ${
      answer.unmarkedDelaySeconds === null
        ? 'not known'
        : seconds(answer.unmarkedDelaySeconds)
    } ` +
      `(level ${answer.unmarkedLevel ?? 'not known'}, ` +
      `whole trip ${traffic?.level ?? 'not known'})`,
    `Zones: ${answer.zones.length}, minor stretches: ${answer.minorStretches.length}`,
  ];
}
