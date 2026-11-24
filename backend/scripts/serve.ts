/**
 * Starts the API. Needs DATABASE_URL (see .env.example).
 *
 *   npm run serve
 *
 * With TOMTOM_API_KEY set, TomTom is the main traffic source: its route,
 * its typical drive time for each departure, and live delay and incidents.
 * PeMS and OSRM take over if TomTom fails. Campus breaks come from
 * config/campus-breaks.json (or CAMPUS_BREAKS_FILE) and are treated like
 * holidays. TRAFFIC_SOURCE=pems skips TomTom
 * entirely, which is handy for comparing the two. OSRM is the public demo
 * server and is for development only. Rain comes from Open-Meteo. With
 * SUPABASE_URL set, GET /me checks Supabase sign-in tokens. PORT defaults
 * to 3000.
 */
import { supabaseVerifier } from '../api/auth';
import { buildServer } from '../api/server';
import { loadCampusBreaks } from '../config/campusBreaks';
import { databaseFromEnv } from '../db/pool';
import { CompositePlaceSearch } from '../places/compositePlaces';
import { PhotonPlaces } from '../places/photonPlaces';
import { CachedPlaceSearch } from '../places/cachedPlaces';
import { TomTomPlaces } from '../places/tomtomPlaces';
import { PlaceSearch } from '../places/types';
import { PredictionProviders } from '../prediction/predict';
import {
  FallbackBaselineProvider,
  FallbackPathProvider,
} from '../prediction/providers/fallback';
import { NoLiveConditions } from '../prediction/providers/live';
import { OpenMeteoWeatherProvider } from '../prediction/providers/openMeteo';
import { PgProfileStore } from '../prediction/providers/pems/pgStore';
import { PemsBaselineProvider } from '../prediction/providers/pems/provider';
import {
  CachedPathProvider,
  OsrmPathProvider,
} from '../prediction/providers/routing/osrm';
import {
  PathRouteResolver,
  PgStationSource,
} from '../prediction/providers/routing/pathResolver';
import { TomTomClient } from '../prediction/providers/routing/tomtom';
import { TomTomTraffic } from '../prediction/providers/routing/tomtomTraffic';
import { CachedWeatherProvider } from '../prediction/providers/weather';

function warnFallback(error: unknown) {
  // TomTom errors never include the request URL, so the key cannot leak here.
  console.warn(
    `TomTom failed, using PeMS: ${
      error instanceof Error ? error.message : error
    }`,
  );
}

async function main() {
  const db = databaseFromEnv();
  const campusBreaks = await loadCampusBreaks(process.env.CAMPUS_BREAKS_FILE);
  const osrm = new CachedPathProvider(new OsrmPathProvider());
  const apiKey = process.env.TOMTOM_API_KEY;
  const useTomTom = Boolean(apiKey) && process.env.TRAFFIC_SOURCE !== 'pems';

  const client = useTomTom ? new TomTomClient(apiKey!) : undefined;
  const tomtom = client
    ? new TomTomTraffic(client, { campusBreaks })
    : undefined;
  // Place search needs no key: Photon (OpenStreetMap) is always on unless
  // PLACE_SEARCH_PHOTON=off, and TomTom joins it when there is a key.
  const placeSources: PlaceSearch[] = [
    ...(client ? [new TomTomPlaces(client)] : []),
    ...(process.env.PLACE_SEARCH_PHOTON === 'off'
      ? []
      : [new PhotonPlaces(process.env.PHOTON_URL)]),
  ];
  const places = new CachedPlaceSearch(new CompositePlaceSearch(placeSources));
  const pems = new PemsBaselineProvider(
    new PgProfileStore(db),
    new PathRouteResolver(
      new PgStationSource(db),
      tomtom ? new FallbackPathProvider(tomtom, osrm, warnFallback) : osrm,
    ),
    { campusBreaks },
  );
  const providers: PredictionProviders = {
    baseline: tomtom
      ? new FallbackBaselineProvider(tomtom, pems, warnFallback)
      : pems,
    live: tomtom ?? new NoLiveConditions(),
    weather: new CachedWeatherProvider(new OpenMeteoWeatherProvider()),
    campusBreaks,
  };
  console.log(
    tomtom
      ? 'Traffic source: TomTom, with PeMS as the fallback'
      : apiKey
      ? 'Traffic source: PeMS only (TRAFFIC_SOURCE=pems)'
      : 'Traffic source: PeMS only (TOMTOM_API_KEY is not set)',
  );

  console.log(`Campus breaks loaded: ${campusBreaks.length}`);

  const supabaseUrl = process.env.SUPABASE_URL;
  console.log(
    supabaseUrl
      ? 'Accounts: Supabase sign-in tokens are checked'
      : 'Accounts: off (SUPABASE_URL is not set)',
  );

  const app = buildServer({
    providers,
    places,
    auth: supabaseUrl ? supabaseVerifier(supabaseUrl) : undefined,
    // Errors only, so Render's logs show what failed (requests are not
    // logged; see buildServer).
    logger: { level: 'error' },
    // On Render a request passes through three proxies (Cloudflare, then two
    // of Render's), measured on the live server: the caller's address is the
    // third X-Forwarded-For entry from the right. Trusting exactly those hops
    // gives the caller's real address; anything earlier in the header is the
    // caller's own claim and is ignored, so a made-up address does not get a
    // fresh rate limit.
    trustProxy: Number(process.env.TRUST_PROXY_HOPS ?? 3),
  });
  const port = Number(process.env.PORT ?? 3000);
  await app.listen({ port, host: '0.0.0.0' });
  console.log(`Listening on port ${port}`);
  const stop = async () => {
    await app.close();
    await db.close();
    process.exit(0);
  };
  process.on('SIGINT', stop);
  process.on('SIGTERM', stop);
}

main().catch(error => {
  console.error(error);
  process.exit(1);
});
