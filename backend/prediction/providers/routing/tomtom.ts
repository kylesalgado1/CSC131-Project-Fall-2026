import { FetchLike } from '../../../util/http';
import { metersToMiles } from '../../../util/geo';
import { formatWithOffset } from '../../calendar';
import {
  pathOffsets,
  RoadSection,
  RouteSections,
  TrafficSection,
} from '../../congestion';
import {
  GuidanceStep,
  guidanceOn,
  roadLabel,
  RouteGuidance,
  SKIP_STEP,
  tomTomManeuver,
} from '../../guidance';
import { LatLng, Route } from '../../types';
import { RoutePath, RoutePathProvider, RoutingError } from './types';

interface TomTomResponse {
  routes?: Array<{
    summary: {
      lengthInMeters: number;
      travelTimeInSeconds: number;
      trafficDelayInSeconds?: number;
      noTrafficTravelTimeInSeconds?: number;
      historicTrafficTravelTimeInSeconds?: number;
      liveTrafficIncidentsTravelTimeInSeconds?: number;
    };
    legs: Array<{ points: Array<{ latitude: number; longitude: number }> }>;
    /** Nothing about this is taken on trust: see parseSections. */
    sections?: unknown;
    /** Nor this: see parseGuidance. */
    guidance?: unknown;
  }>;
}

interface TomTomIncidentsResponse {
  incidents?: Array<{
    geometry?: { coordinates: unknown };
    properties: {
      id?: string;
      magnitudeOfDelay?: number;
      delay?: number | null;
      roadNumbers?: string[];
      events?: Array<{ description?: string }>;
    };
  }>;
}

/** A traffic incident reported by TomTom. */
export interface TomTomIncident {
  id?: string;
  description: string;
  road?: string;
  /** The direction of travel in the road label, such as the W in "I-80 W". */
  compass?: 'N' | 'E' | 'S' | 'W';
  /** 0 unknown, 1 minor, 2 moderate, 3 major, 4 closure or other. */
  magnitude: number;
  delayMinutes: number;
  /** Points along the incident, which may be a single point. */
  points: LatLng[];
}

interface TomTomSearchResponse {
  results?: Array<{
    id?: string;
    poi?: { name?: string; brands?: Array<{ name?: string }> };
    address?: { freeformAddress?: string };
    position?: { lat: number; lon: number };
  }>;
}

/** A place TomTom found for some typed text. */
export interface TomTomPlace {
  id?: string;
  /** The place's name, when it has one (a business, a campus). */
  poiName?: string;
  /** True when TomTom lists a brand for the place, as it does for chains. */
  branded?: boolean;
  /** The full address on one line. */
  address: string;
  position: LatLng;
}

export interface BoundingBox {
  minLat: number;
  minLng: number;
  maxLat: number;
  maxLng: number;
}

export interface TomTomRoute {
  /** The driving path, start to end. */
  points: LatLng[];
  distanceMiles: number;
  /** Travel time with no traffic at all. */
  noTrafficMinutes: number;
  /**
   * True when TomTom itself gave the no-traffic time. When it did not,
   * `noTrafficMinutes` repeats `travelMinutes`, which is no basis for a
   * traffic level.
   */
  noTrafficReported?: boolean;
  /**
   * With a departure time: the typical time for that day and hour, from
   * historical traffic. Without one: the time with traffic right now.
   */
  travelMinutes: number;
  /**
   * Typical traffic for the requested time, from historical data. Without a
   * departure time this is the typical figure for now, which is what live
   * traffic is compared with.
   */
  historicMinutes?: number;
  /**
   * TomTom's own figure for the route's traffic delay, in seconds, when it
   * gave one. Read only by `npm run check-trip -- --sections`, to set beside
   * the live time less the no-traffic time; nothing that serves a trip uses
   * it, since TomTom does not document whether it counts the same delay.
   */
  trafficDelaySeconds?: number;
  /**
   * What TomTom said about the stretches of the path: where the traffic is
   * and which roads the route follows. Only a route asked for without a
   * departure time has it. Absent when TomTom's answer carried no sections,
   * or a traffic section that does not say where it is, and then nothing is
   * known about congestion on the route: that is not the same as a route
   * with no traffic, which has `sections` with an empty `traffic`.
   */
  sections?: RouteSections;
  /**
   * TomTom's turn-by-turn directions, measured along `points`. Only a route
   * asked for without a departure time has them. Absent when TomTom's answer
   * carried none, or any it could not read: never a list with a turn left
   * out.
   */
  guidance?: RouteGuidance;
}

/**
 * The kinds of section asked for with a "now" route. `traffic` marks the
 * stretches with traffic and `importantRoadStretch` names the roads.
 * `travelMode` is the kind TomTom sends when none is asked for; it is asked
 * for by name because a route always has one, so an answer that honoured the
 * request always has sections, traffic or not.
 */
const NOW_SECTION_TYPES = ['traffic', 'importantRoadStretch', 'travelMode'];

export interface TomTomOptions {
  baseUrl?: string;
  /** Minimum gap between requests; the free tier rate limits bursts. */
  minIntervalMs?: number;
  /** Extra attempts after a 429, with a growing wait between them. */
  maxRetries?: number;
  now?: () => number;
  sleep?: (ms: number) => Promise<void>;
}

/**
 * TomTom's routing, traffic incidents and place search. Requests are sent one
 * at a time, spaced out, and retried when TomTom says "too many requests", so
 * everything shares one rate limit. Errors never include the URL, because the
 * URL carries the API key.
 */
export class TomTomClient {
  private chain: Promise<unknown> = Promise.resolve();
  private lastSentAt = -Infinity;
  private readonly baseUrl: string;
  private readonly minIntervalMs: number;
  private readonly maxRetries: number;
  private readonly now: () => number;
  private readonly sleep: (ms: number) => Promise<void>;

  constructor(
    private readonly apiKey: string,
    private readonly fetchFn: FetchLike = url => fetch(url),
    options: TomTomOptions = {},
  ) {
    this.baseUrl = options.baseUrl ?? 'https://api.tomtom.com';
    this.minIntervalMs = options.minIntervalMs ?? 250;
    this.maxRetries = options.maxRetries ?? 2;
    this.now = options.now ?? Date.now;
    this.sleep = options.sleep ?? (ms => new Promise(r => setTimeout(r, ms)));
  }

  /**
   * Route with traffic. Pass `departAt` for a prediction for that time.
   * Without one the route is for right now, and only then is TomTom asked
   * where on the path the traffic is and for turn-by-turn directions: a
   * prediction has no use for either.
   */
  route({ origin, destination }: Route, departAt?: Date): Promise<TomTomRoute> {
    const params = new URLSearchParams({
      key: this.apiKey,
      traffic: 'true',
      travelMode: 'car',
      routeType: 'fastest',
      computeTravelTimeFor: 'all',
    });
    if (departAt) {
      params.set('departAt', formatWithOffset(departAt));
    } else {
      for (const type of NOW_SECTION_TYPES) {
        params.append('sectionType', type);
      }
      // Maneuver codes without spoken text: the app words them itself.
      params.set('instructionsType', 'coded');
    }
    const where = `${origin.lat},${origin.lng}:${destination.lat},${destination.lng}`;
    const url = `${this.baseUrl}/routing/1/calculateRoute/${where}/json?${params}`;
    return this.enqueue(async () =>
      parseRoute(await this.request<TomTomResponse>(url), !departAt),
    );
  }

  /**
   * Places matching text as it is being typed. `near` ranks closer places
   * first, which matters a lot: "raleys" finds the local store with it and a
   * street in another state without it.
   */
  search(query: string, near?: LatLng, limit = 5): Promise<TomTomPlace[]> {
    const params = new URLSearchParams({
      key: this.apiKey,
      typeahead: 'true',
      limit: String(limit),
      countrySet: 'US',
      language: 'en-US',
    });
    if (near) {
      params.set('lat', String(near.lat));
      params.set('lon', String(near.lng));
    }
    const url = `${this.baseUrl}/search/2/search/${encodeURIComponent(
      query,
    )}.json?${params}`;
    return this.enqueue(async () =>
      parseSearch(await this.request<TomTomSearchResponse>(url)),
    );
  }

  /** Incidents in a box. TomTom limits how large the box may be. */
  incidents(box: BoundingBox): Promise<TomTomIncident[]> {
    const params = new URLSearchParams({
      key: this.apiKey,
      bbox: `${box.minLng},${box.minLat},${box.maxLng},${box.maxLat}`,
      fields:
        '{incidents{geometry{coordinates},properties{id,magnitudeOfDelay,delay,roadNumbers,events{description}}}}',
      language: 'en-GB',
      timeValidityFilter: 'present',
    });
    const url = `${this.baseUrl}/traffic/services/5/incidentDetails?${params}`;
    return this.enqueue(async () =>
      parseIncidents(await this.request<TomTomIncidentsResponse>(url)),
    );
  }

  /** Runs tasks strictly in order, and keeps going after one fails. */
  private enqueue<T>(task: () => Promise<T>): Promise<T> {
    const run = this.chain.then(task, task);
    this.chain = run.catch(() => undefined);
    return run;
  }

  private async request<T>(url: string): Promise<T> {
    for (let attempt = 0; ; attempt++) {
      const wait = this.lastSentAt + this.minIntervalMs - this.now();
      if (wait > 0) {
        await this.sleep(wait);
      }
      this.lastSentAt = this.now();
      const res = await this.fetchFn(url);
      if (res.status === 429 && attempt < this.maxRetries) {
        await this.sleep(1000 * 2 ** attempt);
        continue;
      }
      if (!res.ok) {
        throw new RoutingError(`TomTom request failed: HTTP ${res.status}`);
      }
      return (await res.json()) as T;
    }
  }
}

const isRecord = (value: unknown): value is Record<string, unknown> =>
  typeof value === 'object' && value !== null;

const numberOf = (value: unknown): number | undefined =>
  typeof value === 'number' && Number.isFinite(value) ? value : undefined;

const textOf = (value: unknown): string | undefined =>
  typeof value === 'string' && value.trim() ? value.trim() : undefined;

/** A name TomTom gives as { text }, or the bare string should it send one. */
const labelOf = (value: unknown): string | undefined =>
  textOf(isRecord(value) ? value.text : value);

/**
 * The sections of a route TomTom was asked for, or undefined when its
 * answer says nothing usable about them.
 *
 * TomTom documents the fields of a section but not everything about the
 * list, so this is careful:
 *
 * - It does not say whether `sections` is present when a route has none.
 *   `travelMode` is asked for so that an answer that honoured the request
 *   always has at least one. A missing list, or an empty one, therefore
 *   means the question was not answered: undefined, never "no traffic".
 * - It does not say whether point indexes run over every leg joined
 *   together. They are passed on as they came, as long as they are numbers,
 *   and congestion.ts takes them to index the flattened path, pulls ones off
 *   the end back onto it, and decides what a stretch it cannot place means.
 * - A traffic section without both indexes is traffic somewhere unknown.
 *   Skipping it would leave a list that reads as "no traffic there", so the
 *   whole answer is undefined: nothing is known about congestion.
 * - A section of a kind not asked for, or one that is not an object, or a
 *   road stretch without both indexes, is skipped.
 */
function parseSections(raw: unknown): RouteSections | undefined {
  if (!Array.isArray(raw) || raw.length === 0) {
    return undefined;
  }
  const traffic: TrafficSection[] = [];
  const roads: RoadSection[] = [];
  for (const section of raw) {
    if (!isRecord(section)) {
      continue;
    }
    // "TRAFFIC" and "IMPORTANT_ROAD_STRETCH", however they are spelled.
    const type = String(section.sectionType)
      .toUpperCase()
      .replace(/[^A-Z]/g, '');
    const startPointIndex = numberOf(section.startPointIndex);
    const endPointIndex = numberOf(section.endPointIndex);
    if (startPointIndex === undefined || endPointIndex === undefined) {
      if (type === 'TRAFFIC') {
        return undefined;
      }
      continue;
    }
    if (type === 'TRAFFIC') {
      traffic.push({
        startPointIndex,
        endPointIndex,
        simpleCategory: textOf(section.simpleCategory),
        magnitudeOfDelay: numberOf(section.magnitudeOfDelay),
        delaySeconds: numberOf(section.delayInSeconds),
        eventId: textOf(section.eventId),
      });
    } else if (type === 'IMPORTANTROADSTRETCH') {
      roads.push({
        startPointIndex,
        endPointIndex,
        importance: numberOf(section.importantRoadStretchIndex) ?? Infinity,
        roadNumbers: (Array.isArray(section.roadNumbers)
          ? section.roadNumbers
          : []
        ).flatMap(one => labelOf(one) ?? []),
        streetName: labelOf(section.streetName),
      });
    }
  }
  return { traffic, roads };
}

/**
 * TomTom's turn-by-turn directions for a route, measured along `points`, or
 * undefined when its answer has none it can fully read.
 *
 * - Each instruction is placed at its `pointIndex` on the path, measured
 *   with pathOffsets, which is exact on the drawn path. Without a usable
 *   index its `routeOffsetInMeters` is scaled from TomTom's length onto the
 *   path's. With neither, the whole answer is undefined.
 * - Waypoint instructions are left out. A maneuver code not known here, an
 *   instruction that is not an object, or one without a code makes the whole
 *   answer undefined, so a turn is never silently missing.
 * - The road is the first non-blank road number, else the street.
 */
function parseGuidance(
  raw: unknown,
  points: LatLng[],
  routeLengthMeters: number,
): RouteGuidance | undefined {
  if (!isRecord(raw) || !Array.isArray(raw.instructions)) {
    return undefined;
  }
  const instructions: unknown[] = raw.instructions;
  if (instructions.length === 0 || points.length < 2) {
    return undefined;
  }
  const offsets = pathOffsets(points);
  const pathLength = offsets[offsets.length - 1];
  if (!(pathLength > 0)) {
    return undefined;
  }
  const steps: GuidanceStep[] = [];
  for (const instruction of instructions) {
    if (!isRecord(instruction) || typeof instruction.maneuver !== 'string') {
      return undefined;
    }
    const maneuver = tomTomManeuver(
      instruction.maneuver.trim().toUpperCase(),
      numberOf(instruction.turnAngleInDecimalDegrees),
      textOf(instruction.drivingSide),
    );
    if (maneuver === undefined) {
      return undefined;
    }
    if (maneuver === SKIP_STEP) {
      continue;
    }
    const index = numberOf(instruction.pointIndex);
    const routeOffset = numberOf(instruction.routeOffsetInMeters);
    let atMeters: number;
    if (
      index !== undefined &&
      Number.isInteger(index) &&
      index >= 0 &&
      index < points.length
    ) {
      atMeters = offsets[index];
    } else if (routeOffset !== undefined && routeLengthMeters > 0) {
      atMeters = (routeOffset / routeLengthMeters) * pathLength;
    } else {
      return undefined;
    }
    steps.push({
      atMeters,
      maneuver,
      road: roadLabel(
        ...(Array.isArray(instruction.roadNumbers)
          ? instruction.roadNumbers
          : []),
        instruction.street,
      ),
    });
  }
  return guidanceOn(points, 'tomtom', steps) ?? undefined;
}

function parseRoute(body: TomTomResponse, withSections: boolean): TomTomRoute {
  const route = body.routes?.[0];
  if (!route) {
    throw new RoutingError('TomTom found no route');
  }
  const { summary } = route;
  const points = route.legs.flatMap(leg =>
    leg.points.map(p => ({ lat: p.latitude, lng: p.longitude })),
  );
  const guidance = withSections
    ? parseGuidance(route.guidance, points, summary.lengthInMeters)
    : undefined;
  return {
    points,
    distanceMiles: metersToMiles(summary.lengthInMeters),
    noTrafficMinutes:
      (summary.noTrafficTravelTimeInSeconds ?? summary.travelTimeInSeconds) /
      60,
    noTrafficReported: typeof summary.noTrafficTravelTimeInSeconds === 'number',
    travelMinutes: summary.travelTimeInSeconds / 60,
    historicMinutes:
      summary.historicTrafficTravelTimeInSeconds === undefined
        ? undefined
        : summary.historicTrafficTravelTimeInSeconds / 60,
    // Left out when there is none, as guidance is. A diagnostic only.
    ...(numberOf(summary.trafficDelayInSeconds) === undefined
      ? {}
      : { trafficDelaySeconds: summary.trafficDelayInSeconds }),
    // A prediction's answer may carry the travel-mode sections TomTom sends
    // unasked; they say nothing about traffic, so they are not read.
    sections: withSections ? parseSections(route.sections) : undefined,
    // Left out when there is none, as sections are.
    ...(guidance ? { guidance } : {}),
  };
}

function parseSearch(body: TomTomSearchResponse): TomTomPlace[] {
  return (body.results ?? []).flatMap(r =>
    r.position && r.address?.freeformAddress
      ? [
          {
            id: r.id,
            poiName: r.poi?.name,
            ...(r.poi?.brands?.length ? { branded: true } : {}),
            address: r.address.freeformAddress,
            position: { lat: r.position.lat, lng: r.position.lon },
          },
        ]
      : [],
  );
}

/** GeoJSON gives a point as [lng, lat] and a line as a list of those. */
function pointsOf(coordinates: unknown): LatLng[] {
  if (!Array.isArray(coordinates)) {
    return [];
  }
  if (typeof coordinates[0] === 'number') {
    return [{ lat: coordinates[1] as number, lng: coordinates[0] }];
  }
  return coordinates.flatMap(pointsOf);
}

function parseIncidents(body: TomTomIncidentsResponse): TomTomIncident[] {
  return (body.incidents ?? []).map(({ geometry, properties: p }) => ({
    id: p.id,
    description: (p.events ?? [])
      .map(e => e.description)
      .filter(Boolean)
      .join('; '),
    road: p.roadNumbers?.[0],
    compass: /\s([NESW])$/.exec(p.roadNumbers?.[0] ?? '')?.[1] as
      | TomTomIncident['compass']
      | undefined,
    magnitude: p.magnitudeOfDelay ?? 0,
    delayMinutes: (p.delay ?? 0) / 60,
    points: pointsOf(geometry?.coordinates),
  }));
}

/**
 * Route paths, and the no-traffic time, from TomTom. It keeps no record of
 * when TomTom answered, so it reports no traffic level and no congestion:
 * both are left absent, which a client reads as unknown. TomTomTraffic is
 * the provider that reports them.
 */
export class TomTomPathProvider implements RoutePathProvider {
  constructor(private readonly client: TomTomClient) {}

  async getPath(route: Route): Promise<RoutePath> {
    const { points, distanceMiles, noTrafficMinutes, guidance } =
      await this.client.route(route);
    return {
      points,
      distanceMiles,
      freeFlowMinutes: noTrafficMinutes,
      source: 'tomtom',
      guidance: guidance ?? null,
    };
  }
}
