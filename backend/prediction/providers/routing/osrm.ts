import { fetchJson, FetchLike } from '../../../util/http';
import { metersToMiles } from '../../../util/geo';
import { TtlCache } from '../../../util/ttlCache';
import { pathOffsets } from '../../congestion';
import {
  GuidanceStep,
  guidanceOn,
  osrmManeuver,
  roadLabel,
  RouteGuidance,
} from '../../guidance';
import { LatLng, Route } from '../../types';
import { routeKey } from './routeKey';
import { RoutePath, RoutePathProvider, RoutingError } from './types';

interface OsrmResponse {
  code: string;
  routes?: Array<{
    distance: number;
    duration: number;
    geometry: { coordinates: Array<[number, number]> };
    /** Nothing about this is taken on trust: see osrmGuidance. */
    legs?: unknown;
  }>;
}

const isRecord = (value: unknown): value is Record<string, unknown> =>
  typeof value === 'object' && value !== null;

/**
 * OSRM's turn-by-turn steps for a route, measured along `points`, or null
 * when it gave none it can fully read. A step's maneuver is where the step
 * starts, so it is placed at the distance of the steps before it, scaled
 * from OSRM's length onto the path's. The road is the step's ref when it has
 * one, else its name. A maneuver not known here, or a step that cannot be
 * read, makes the whole answer null, so a turn is never silently missing.
 */
export function osrmGuidance(
  legs: unknown,
  routeDistanceMeters: number,
  points: LatLng[],
): RouteGuidance | null {
  const leg = Array.isArray(legs) ? legs[0] : undefined;
  if (!isRecord(leg) || !Array.isArray(leg.steps) || leg.steps.length === 0) {
    return null;
  }
  if (!(routeDistanceMeters > 0) || points.length < 2) {
    return null;
  }
  const offsets = pathOffsets(points);
  const scale = offsets[offsets.length - 1] / routeDistanceMeters;
  const steps: GuidanceStep[] = [];
  let before = 0;
  for (const step of leg.steps as unknown[]) {
    if (!isRecord(step) || !isRecord(step.maneuver)) {
      return null;
    }
    const { type, modifier } = step.maneuver;
    const distance = step.distance;
    if (
      typeof type !== 'string' ||
      (modifier !== undefined && typeof modifier !== 'string') ||
      typeof distance !== 'number' ||
      !Number.isFinite(distance) ||
      distance < 0
    ) {
      return null;
    }
    const maneuver = osrmManeuver(type, modifier);
    if (!maneuver) {
      return null;
    }
    steps.push({
      atMeters: before * scale,
      maneuver,
      road: roadLabel(step.ref, step.name),
    });
    before += distance;
  }
  return guidanceOn(points, 'osrm', steps);
}

/**
 * Route paths from an OSRM server. The public demo server is for development
 * only: it is rate limited and has no uptime promise. Production should use a
 * keyed service such as TomTom.
 */
export class OsrmPathProvider implements RoutePathProvider {
  constructor(
    private readonly baseUrl = 'https://router.project-osrm.org',
    private readonly fetchFn: FetchLike = url => fetch(url),
  ) {}

  async getPath({ origin, destination }: Route): Promise<RoutePath> {
    const coords = `${origin.lng},${origin.lat};${destination.lng},${destination.lat}`;
    const body = await fetchJson<OsrmResponse>(
      this.fetchFn,
      `${this.baseUrl}/route/v1/driving/${coords}?overview=full&geometries=geojson&steps=true`,
      'OSRM',
      RoutingError,
    );
    const route = body.routes?.[0];
    if (body.code !== 'Ok' || !route) {
      throw new RoutingError(`OSRM found no route (${body.code})`);
    }
    const points = route.geometry.coordinates.map(([lng, lat]) => ({
      lat,
      lng,
    }));
    return {
      points,
      distanceMiles: metersToMiles(route.distance),
      freeFlowMinutes: route.duration / 60,
      source: 'osrm',
      // OSRM knows nothing about traffic: unknown, never "clear".
      congestion: null,
      guidance: osrmGuidance(route.legs, route.distance, points),
    };
  }
}

/** Remembers paths so repeat requests for a trip do not hit the service. */
export class CachedPathProvider implements RoutePathProvider {
  private readonly cache: TtlCache<RoutePath>;

  constructor(
    private readonly inner: RoutePathProvider,
    ttlMs = 6 * 60 * 60_000,
    now: () => number = Date.now,
  ) {
    this.cache = new TtlCache(ttlMs, now);
  }

  getPath(route: Route): Promise<RoutePath> {
    const key = routeKey(route);
    return this.cache.get(key, () => this.inner.getPath(route));
  }
}
