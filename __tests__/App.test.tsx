import AsyncStorage from '@react-native-async-storage/async-storage';
import { Linking } from 'react-native';
import ReactTestRenderer, { act } from 'react-test-renderer';
import App from '../App';
import { LatLng, Place, VerdictResponse } from '../src/api/types';
import { dateKey } from '../src/lib/calendarDays';
import { nextOccurrence } from '../src/lib/clockTime';
import { formatTime } from '../src/lib/format';
import { LocationError } from '../src/location/errors';
import * as leaveReminder from '../src/notifications/leaveReminder';
import { sampleResponse } from '../src/samples';
import {
  allText,
  flush,
  hasText,
  press,
  pressExact,
  pressable,
  pressLabeled,
  tapLink,
  typeInto,
} from '../src/testing';
import { QUICK_PICKS } from '../src/trip/quickPicks';
import { Trip } from '../src/trip/types';

// Without native code to report the screen's insets, the real provider
// renders nothing.
jest.mock(
  'react-native-safe-area-context',
  () => require('react-native-safe-area-context/jest/mock').default,
);
// Location needs a phone. Tests pass a `locate` function to the screen.
jest.mock('../src/location/currentLocation', () => ({
  getCurrentLocation: jest.fn(),
  allowLocationExplanationAgain: jest.fn(),
}));

const START = new Date('2026-10-21T14:00:00Z');
const BASE_URL = 'http://192.168.1.5:3000';
const HERE: LatLng = { lat: 38.2383, lng: -122.0402 };
const [SAC_STATE, SFSU] = QUICK_PICKS;
const HOME: Place = {
  id: 'home',
  name: 'Home Street',
  address: '1 Home St, Suisun City, CA',
  lat: 38.25,
  lng: -122.03,
};

type Reply = VerdictResponse | Error;

/** A stand-in backend: answers verdicts in turn, and searches from `places`. */
function backend(replies: Reply[], places: (q: string) => Place[] = () => []) {
  let call = 0;
  const verdicts: Array<{
    origin: LatLng;
    destination: LatLng;
    preferences: unknown;
    arriveBy?: string;
    leaveBy?: string;
    leaveAfter?: string;
  }> = [];
  const searches: URL[] = [];
  const fetchFn = jest.fn(async (raw: string, init?: RequestInit) => {
    const url = new URL(raw);
    if (url.pathname === '/places') {
      searches.push(url);
      return {
        ok: true,
        status: 200,
        json: async () => ({ places: places(url.searchParams.get('q')!) }),
      } as Response;
    }
    verdicts.push(JSON.parse(init!.body as string));
    const reply = replies[Math.min(call++, replies.length - 1)];
    if (reply instanceof Error) {
      throw reply;
    }
    return { ok: true, status: 200, json: async () => reply } as Response;
  });
  return { fetchFn, verdicts, searches };
}

let renderer: ReactTestRenderer.ReactTestRenderer | undefined;

async function open(
  api: ReturnType<typeof backend>,
  locate: jest.Mock = jest.fn().mockResolvedValue(HERE),
  firstVisit = false,
) {
  if (!firstVisit) {
    await AsyncStorage.setItem('waitItOut.welcome.v1', 'done');
  }
  await act(async () => {
    renderer = ReactTestRenderer.create(
      <App
        baseUrl={BASE_URL}
        fetchFn={api.fetchFn as unknown as typeof fetch}
        locate={locate}
      />,
    );
  });
  await flush(1);
  return renderer!.root;
}

/** Switches tabs with the bar at the bottom. */
const goTo = (root: ReactTestRenderer.ReactTestInstance, tab: string) =>
  pressLabeled(root, tab);

/** Picks a made-up answer in Settings, then goes back Home. */
function showSample(root: ReactTestRenderer.ReactTestInstance, label: string) {
  goTo(root, 'Settings');
  press(root, label);
  goTo(root, 'Home');
}

const saveTrip = (trip: Trip) =>
  AsyncStorage.setItem('waitItOut.trip.v1', JSON.stringify(trip));
const campusTrip: Trip = {
  from: { kind: 'place', place: HOME },
  to: SAC_STATE,
};

beforeEach(async () => {
  jest.useFakeTimers();
  jest.setSystemTime(START);
  await AsyncStorage.clear();
});

afterEach(async () => {
  // Take the renderer first: a queued cleanup must not reach a later test's.
  const finished = renderer;
  renderer = undefined;
  await act(async () => {
    finished?.unmount();
  });
  jest.useRealTimers();
});

describe('first launch', () => {
  it('asks where the user is going, and asks nobody anything yet', async () => {
    const api = backend([sampleResponse('leave_now', START)]);
    const locate = jest.fn();
    const root = await open(api, locate);
    expect(allText(root)).toContain('Where are you going?');
    expect(hasText(root, 'Current location')).toBe(true);
    expect(api.fetchFn).not.toHaveBeenCalled();
    expect(locate).not.toHaveBeenCalled(); // no permission prompt before there is a trip
    expect(hasText(root, 'Checking traffic')).toBe(false);
  });

  it('starts a trip from the current location when a well-known place is tapped', async () => {
    const api = backend([sampleResponse('leave_now', START)]);
    const locate = jest.fn().mockResolvedValue(HERE);
    const root = await open(api, locate);
    press(root, SAC_STATE.name);
    await flush(1);
    expect(locate).toHaveBeenCalledTimes(1);
    expect(api.verdicts[0].origin).toEqual(HERE);
    expect(api.verdicts[0].destination).toEqual({
      lat: SAC_STATE.lat,
      lng: SAC_STATE.lng,
    });
    expect(allText(root)).toContain('Leave now');
    expect(hasText(root, 'Where are you going?')).toBe(false);
    expect(hasText(root, SAC_STATE.name)).toBe(true);
  });

  it('says it is finding the location while it waits for the phone', async () => {
    let found!: (p: LatLng) => void;
    const locate = jest.fn(
      () => new Promise<LatLng>(resolve => (found = resolve)),
    );
    const root = await open(
      backend([sampleResponse('leave_now', START)]),
      locate,
    );
    press(root, SAC_STATE.name);
    await flush(1);
    expect(hasText(root, 'Finding your location...')).toBe(true);
    found(HERE);
    await flush();
    expect(hasText(root, 'Finding your location...')).toBe(false);
    expect(allText(root)).toContain('Leave now');
  });
});

it('lists departure times with the recommended one marked, and charts them', async () => {
  await saveTrip(campusTrip);
  const response = sampleResponse('wait', START);
  const root = await open(backend([response]));
  await flush(600);

  press(root, 'See traffic predictions');
  expect(hasText(root, 'Choose a departure')).toBe(true);
  const text = allText(root);
  const at = text.indexOf(formatTime(response.verdict.recommended.departAt));
  expect(text[at + 1]).toBe('Recommended');
  press(root, 'Show traffic chart');
  expect(hasText(root, 'Estimated drive time')).toBe(true);
});

it('loads saved alert preferences and persists changes from Alerts & reminders', async () => {
  const key = 'waitItOut.leaveAlerts.v1';
  await AsyncStorage.setItem(key, JSON.stringify({ enabled: false, lead: 5 }));
  await saveTrip(campusTrip);
  const root = await open(backend([sampleResponse('wait', START)]));
  await flush(600);

  expect(hasText(root, 'Off in Alerts')).toBe(true);
  goTo(root, 'Settings');
  expect(hasText(root, 'Reminders off')).toBe(true);
  press(root, 'Alerts & reminders');
  pressLabeled(root, 'Departure reminders');
  press(root, '15 min before');
  await flush(1);

  expect(JSON.parse((await AsyncStorage.getItem(key))!)).toEqual({
    enabled: true,
    lead: 15,
    traffic: true,
    delay: true,
  });
  pressLabeled(root, 'Back');
  goTo(root, 'Home');
  expect(hasText(root, '15 min before')).toBe(true);
});

describe('choosing places', () => {
  it('reuses both endpoints of a persisted recent trip', async () => {
    await saveTrip(campusTrip);
    await AsyncStorage.setItem(
      'waitItOut.recentTrips.v1',
      JSON.stringify([{ from: { kind: 'place', place: SFSU }, to: HOME }]),
    );
    const api = backend([sampleResponse('leave_now', START)]);
    const root = await open(api);
    await flush(600);

    pressExact(root, `${SFSU.name} → ${HOME.name}`);
    await flush(600);

    expect(api.verdicts.at(-1)).toMatchObject({
      origin: { lat: SFSU.lat, lng: SFSU.lng },
      destination: { lat: HOME.lat, lng: HOME.lng },
    });
    const stored = JSON.parse(
      (await AsyncStorage.getItem('waitItOut.recentTrips.v1'))!,
    );
    expect(stored[0]).toEqual({
      from: { kind: 'place', place: SFSU },
      to: HOME,
    });
  });

  it('starts destination search at three characters, shows up to five ranked suggestions, and uses the pick', async () => {
    const api = backend([sampleResponse('leave_now', START)], q => [
      {
        id: 'csus',
        name: 'California State University, Sacramento',
        address: '6000 J St',
        lat: 38.56,
        lng: -121.42,
      },
      ...Array.from({ length: 5 }, (_, index) => ({
        id: `match-${index + 1}`,
        name: `${q} Plaza ${index + 1}`,
        address: `${index + 1} Main St`,
        lat: 38.3,
        lng: -121.9,
      })),
    ]);
    const root = await open(api);
    press(root, 'Where are you going?');
    expect(hasText(root, 'Where to?')).toBe(true);
    typeInto(root, 'Search for a place or address', 'sa');
    await flush(400);
    expect(api.searches).toHaveLength(0);

    typeInto(root, 'Search for a place or address', 'sac');
    await flush(400);
    expect(api.searches).toHaveLength(1);
    expect(api.searches[0].searchParams.get('q')).toBe('sac');
    for (const index of [1, 2, 3, 4]) {
      expect(allText(root)).toContain(`sac Plaza ${index}`);
    }
    expect(allText(root)).not.toContain('sac Plaza 5');
    expect(api.searches[0].searchParams.has('lat')).toBe(false);
    press(root, 'California State University, Sacramento');
    await flush(1);
    expect(hasText(root, 'Where to?')).toBe(false); // the sheet closed
    expect(api.verdicts[0].destination).toEqual({ lat: 38.56, lng: -121.42 });
    expect(allText(root)).toContain('California State University, Sacramento');
  });

  it("starts from a typed address instead of the phone's position", async () => {
    await saveTrip({ from: { kind: 'current' }, to: SAC_STATE });
    const api = backend([sampleResponse('leave_now', START)], q =>
      q === '1 Home' ? [HOME] : [],
    );
    const locate = jest.fn().mockResolvedValue(HERE);
    const root = await open(api, locate);
    expect(locate).toHaveBeenCalledTimes(1);
    press(root, 'Current location'); // the FROM row
    expect(hasText(root, 'Start from')).toBe(true);
    typeInto(root, 'Search for a place or address', '1 Home');
    await flush(400);
    expect(api.searches[0].searchParams.get('q')).toBe('1 Home');
    press(root, HOME.name);
    await flush(600);
    expect(api.verdicts[1].origin).toEqual({ lat: HOME.lat, lng: HOME.lng });
    expect(locate).toHaveBeenCalledTimes(1); // not asked again
    expect(hasText(root, HOME.name)).toBe(true);
  });

  it("goes back to the phone's position when asked", async () => {
    await saveTrip({ from: { kind: 'place', place: HOME }, to: SAC_STATE });
    const api = backend([sampleResponse('leave_now', START)]);
    const locate = jest.fn().mockResolvedValue(HERE);
    const root = await open(api, locate);
    expect(locate).not.toHaveBeenCalled();
    press(root, HOME.name);
    press(root, 'Use my current location');
    await flush(600);
    expect(locate).toHaveBeenCalledTimes(1);
    expect(api.verdicts[1].origin).toEqual(HERE);
  });

  it('swaps start and destination in one tap, and only when that makes sense', async () => {
    await saveTrip({ from: { kind: 'place', place: HOME }, to: SAC_STATE });
    const api = backend([sampleResponse('leave_now', START)]);
    const root = await open(api);
    pressLabeled(root, 'Swap start and destination');
    await flush(600);
    expect(api.verdicts[1].origin).toEqual({
      lat: SAC_STATE.lat,
      lng: SAC_STATE.lng,
    });
    expect(api.verdicts[1].destination).toEqual({
      lat: HOME.lat,
      lng: HOME.lng,
    });

    await AsyncStorage.clear();
    const fromPhone = await open(backend([sampleResponse('leave_now', START)]));
    expect(
      fromPhone.findAll(
        node => node.props.accessibilityLabel === 'Swap start and destination',
      ),
    ).toHaveLength(0);
  });

  it('remembers places that were used, and shows them first next time', async () => {
    const api = backend([sampleResponse('leave_now', START)]);
    const root = await open(api);
    press(root, SFSU.name);
    await flush(1);
    press(root, SFSU.name); // the TO row, now showing the choice
    expect(allText(root)).toContain('RECENT');
    expect(
      JSON.parse(
        (await AsyncStorage.getItem('waitItOut.recents.v1')) ?? '[]',
      )[0].id,
    ).toBe(SFSU.id);
  });

  it('keeps the old destination when the sheet is cancelled', async () => {
    await saveTrip(campusTrip);
    const root = await open(backend([sampleResponse('leave_now', START)]));
    press(root, SAC_STATE.name);
    press(root, 'Cancel');
    expect(hasText(root, 'Where to?')).toBe(false);
    expect(hasText(root, SAC_STATE.name)).toBe(true);
  });
});

describe('when the phone cannot say where it is', () => {
  const denied = () =>
    new LocationError('denied', 'Location is turned off for Wait It Out.');

  it('explains, and offers a way forward', async () => {
    await saveTrip({ from: { kind: 'current' }, to: SAC_STATE });
    const root = await open(
      backend([sampleResponse('leave_now', START)]),
      jest.fn().mockRejectedValue(denied()),
    );
    expect(hasText(root, "Can't find your location")).toBe(true);
    expect(hasText(root, 'Location is turned off for Wait It Out.')).toBe(true);
    expect(allText(root)).toEqual(
      expect.arrayContaining([
        'Open Settings',
        'Choose a starting address',
        'Try again',
      ]),
    );
    expect(hasText(root, 'Something went wrong')).toBe(false);
  });

  it("opens the phone's settings", async () => {
    await saveTrip({ from: { kind: 'current' }, to: SAC_STATE });
    const root = await open(
      backend([sampleResponse('leave_now', START)]),
      jest.fn().mockRejectedValue(denied()),
    );
    const settings = jest.spyOn(Linking, 'openSettings').mockResolvedValue();
    try {
      press(root, 'Open Settings');
      expect(settings).toHaveBeenCalledTimes(1);
    } finally {
      settings.mockRestore();
    }
  });

  it('lets the user search for a starting address when permission is denied', async () => {
    await saveTrip({ from: { kind: 'current' }, to: SAC_STATE });
    const api = backend([sampleResponse('leave_now', START)], q =>
      q === '1 Home' ? [HOME] : [],
    );
    const root = await open(api, jest.fn().mockRejectedValue(denied()));
    expect(api.verdicts).toHaveLength(0);
    press(root, 'Choose a starting address');
    expect(hasText(root, 'Start from')).toBe(true);
    typeInto(root, 'Search for a place or address', '1 Home');
    await flush(400);
    press(root, HOME.name);
    await flush(600);
    expect(hasText(root, "Can't find your location")).toBe(false);
    expect(allText(root)).toContain('Leave now');
    expect(hasText(root, HOME.name)).toBe(true);
    expect(api.verdicts[0].origin).toEqual({ lat: HOME.lat, lng: HOME.lng });
  });

  it('can try again, for example after turning location on', async () => {
    await saveTrip({ from: { kind: 'current' }, to: SAC_STATE });
    const locate = jest
      .fn()
      .mockRejectedValueOnce(denied())
      .mockResolvedValue(HERE);
    const root = await open(
      backend([sampleResponse('leave_now', START)]),
      locate,
    );
    expect(hasText(root, "Can't find your location")).toBe(true);
    press(root, 'Try again');
    await flush();
    expect(hasText(root, "Can't find your location")).toBe(false);
    expect(allText(root)).toContain('Leave now');
  });

  it('does not offer Settings for a problem Settings cannot fix', async () => {
    await saveTrip({ from: { kind: 'current' }, to: SAC_STATE });
    const root = await open(
      backend([sampleResponse('leave_now', START)]),
      jest
        .fn()
        .mockRejectedValue(
          new LocationError('unavailable', 'Could not find your location.'),
        ),
    );
    expect(allText(root)).not.toContain('Open Settings');
    expect(allText(root)).toContain('Choose a starting address');
  });
});

describe('saved places', () => {
  it('saves, edits and deletes shortcuts, and starts from current location in one tap', async () => {
    await saveTrip({ ...campusTrip, to: SFSU });
    const api = backend([sampleResponse('leave_now', START)], query => {
      if (query === '1 Home') {
        return [HOME];
      }
      return query === 'sac' ? [SAC_STATE] : [];
    });
    const locate = jest.fn().mockResolvedValue(HERE);
    let root = await open(api, locate);

    pressExact(root, 'Add place');
    typeInto(root, 'Place name', 'My shortcut');
    pressLabeled(root, 'Choose saved place address');
    typeInto(root, 'Search for a place or address', '1 Home');
    await flush(400);
    pressLabeled(root, `${HOME.name}, ${HOME.address}`);
    pressExact(root, 'Save place');
    expect(hasText(root, 'Drive to My shortcut')).toBe(true);
    expect(locate).not.toHaveBeenCalled();
    expect(api.verdicts).toHaveLength(1);

    await act(async () => renderer?.unmount());
    root = await open(api, locate);
    pressLabeled(root, 'Edit saved place My shortcut');
    typeInto(root, 'Place name', 'School');
    pressLabeled(root, 'Choose saved place address');
    typeInto(root, 'Search for a place or address', 'sac');
    await flush(400);
    pressLabeled(root, `${SAC_STATE.name}, ${SAC_STATE.address}`);
    pressExact(root, 'Save place');
    expect(hasText(root, 'Drive to My shortcut')).toBe(false);
    expect(hasText(root, 'Drive to School')).toBe(true);

    // Saved names are available in the normal destination picker, even
    // when the server has no result for the shortcut's custom name.
    press(root, SFSU.name);
    typeInto(root, 'Search for a place or address', 'school');
    await flush(400);
    pressLabeled(root, `School, ${SAC_STATE.address}`);
    expect(hasText(root, 'Where to?')).toBe(false);
    expect(hasText(root, HOME.name)).toBe(true);
    expect(hasText(root, SAC_STATE.name)).toBe(true);

    pressLabeled(root, 'Drive to School');
    await flush(600);
    expect(hasText(root, 'Current location')).toBe(true);
    expect(api.verdicts[api.verdicts.length - 1]).toMatchObject({
      origin: HERE,
      destination: { lat: SAC_STATE.lat, lng: SAC_STATE.lng },
    });

    pressLabeled(root, 'Edit saved place School');
    pressExact(root, 'Delete place');
    await act(async () => renderer?.unmount());
    root = await open(api, locate);
    expect(hasText(root, 'Drive to School')).toBe(false);
    expect(hasText(root, SAC_STATE.name)).toBe(true);
  });
});

describe('remembering the trip', () => {
  it('picks up where the user left off, with no taps', async () => {
    await saveTrip(campusTrip);
    const api = backend([sampleResponse('leave_now', START)]);
    const root = await open(api);
    expect(hasText(root, HOME.name)).toBe(true);
    expect(hasText(root, SAC_STATE.name)).toBe(true);
    expect(api.verdicts).toHaveLength(1);
    expect(allText(root)).toContain('Leave now');
  });

  it('saves a new destination for next time', async () => {
    await saveTrip(campusTrip);
    const root = await open(backend([sampleResponse('leave_now', START)]));
    press(root, SAC_STATE.name);
    press(root, SFSU.name);
    await flush(600);
    expect(
      JSON.parse((await AsyncStorage.getItem('waitItOut.trip.v1'))!).to.id,
    ).toBe(SFSU.id);
  });
});

describe('the answer', () => {
  it('asks the server and shows the answer', async () => {
    await saveTrip(campusTrip);
    const api = backend([sampleResponse('leave_now', START)]);
    const root = await open(api);
    expect((api.fetchFn.mock.calls[0] as unknown as [string])[0]).toBe(
      `${BASE_URL}/verdict`,
    );
    expect(api.verdicts[0]).toMatchObject({
      origin: { lat: HOME.lat, lng: HOME.lng },
      destination: { lat: SAC_STATE.lat, lng: SAC_STATE.lng },
      preferences: { goal: 'balance', minSavingsMinutes: 10 },
    });
    expect(api.verdicts[0].preferences).not.toHaveProperty('maxWaitMinutes');
    expect(allText(root)).toContain('Leave now');
    expect(hasText(root, 'Updated')).toBe(true);
    expect(hasText(root, 'refreshes every 5 minutes')).toBe(true);
    goTo(root, 'Settings');
    expect(hasText(root, `Server: ${BASE_URL}`)).toBe(true);
  });

  it('says what went wrong when the server cannot be reached', async () => {
    await saveTrip(campusTrip);
    const root = await open(backend([new TypeError('Network request failed')]));
    expect(hasText(root, 'Could not reach the server.')).toBe(true);
    expect(hasText(root, 'same Wi-Fi')).toBe(true);
    expect(hasText(root, 'Checking traffic')).toBe(false);
  });

  it('keeps the settings folded away until they are wanted', async () => {
    await saveTrip(campusTrip);
    const root = await open(backend([sampleResponse('leave_now', START)]));
    expect(hasText(root, 'LONGEST I WILL WAIT')).toBe(false);
    goTo(root, 'Settings');
    expect(hasText(root, 'no wait limit · only if it saves 10 min')).toBe(true);
    press(root, 'Trip preferences');
    expect(hasText(root, 'LONGEST I WILL WAIT')).toBe(true);
    expect(hasText(root, 'COMMUTE GOAL')).toBe(true);
    expect(hasText(root, 'Balance')).toBe(true);
    expect(hasText(root, 'Less driving')).toBe(true);
    expect(hasText(root, 'Arrive by')).toBe(true);
  });

  it('sends the preferences the user picks', async () => {
    await saveTrip(campusTrip);
    const api = backend([sampleResponse('leave_now', START)]);
    const root = await open(api);
    goTo(root, 'Settings');
    press(root, 'Trip preferences');
    press(root, '1 hr');
    pressExact(root, 'Less driving');
    pressExact(root, '5 min');
    await flush(600);
    expect(api.verdicts[api.verdicts.length - 1].preferences).toEqual({
      goal: 'minimize_time',
      maxWaitMinutes: 60,
      minSavingsMinutes: 5,
    });
    await act(async () => {
      renderer?.unmount();
    });
    const reopenedApi = backend([sampleResponse('leave_now', START)]);
    await open(reopenedApi);
    expect(reopenedApi.verdicts[0].preferences).toEqual({
      goal: 'minimize_time',
      minSavingsMinutes: 5,
    });
  });

  it('sends a wait limit only when one is chosen, and can go back to none', async () => {
    await saveTrip(campusTrip);
    const api = backend([sampleResponse('leave_now', START)]);
    const root = await open(api);
    const last = () => api.verdicts[api.verdicts.length - 1].preferences;
    goTo(root, 'Settings');
    press(root, 'Trip preferences');
    pressExact(root, '15 min');
    await flush(600);
    expect(last()).toMatchObject({ maxWaitMinutes: 15 });
    pressExact(root, '3 hr');
    await flush(600);
    expect(last()).toMatchObject({ maxWaitMinutes: 180 });
    press(root, 'No limit');
    await flush(600);
    expect(last()).not.toHaveProperty('maxWaitMinutes');
  });

  describe('leave-by and arrive-by times', () => {
    const lastRequest = (api: ReturnType<typeof backend>) =>
      api.verdicts[api.verdicts.length - 1];
    const atNext = (hour: number, minute: number) =>
      nextOccurrence({ hour, minute }, new Date()).toISOString();

    it('start as "Any time" and send no limits', async () => {
      await saveTrip(campusTrip);
      const api = backend([sampleResponse('leave_now', START)]);
      const root = await open(api);
      expect(allText(root).filter(t => t === 'Any time')).toHaveLength(3);
      expect(lastRequest(api)).not.toHaveProperty('arriveBy');
      expect(lastRequest(api)).not.toHaveProperty('leaveBy');
    });

    it('sets an arrive-by time by scrolling the wheels, shows it, and sends it', async () => {
      await saveTrip(campusTrip);
      const api = backend([sampleResponse('leave_now', START)]);
      const root = await open(api);
      press(root, 'Arrive by');
      expect(hasText(root, 'The latest you need to get there.')).toBe(true);
      pressExact(root, '8');
      pressExact(root, '30');
      pressExact(root, 'PM');
      press(root, 'Set arrive by');
      expect(hasText(root, 'The latest you need to get there.')).toBe(false); // the sheet closed
      expect(allText(root)).toContain('8:30 PM');
      await flush(600);
      expect(lastRequest(api).arriveBy).toBe(atNext(20, 30));
      expect(lastRequest(api)).not.toHaveProperty('leaveBy');
    });

    it('sets a leave-by time the same way, and sends it as its own limit', async () => {
      await saveTrip(campusTrip);
      const api = backend([sampleResponse('leave_now', START)]);
      const root = await open(api);
      press(root, 'Leave by');
      expect(hasText(root, 'The app will not tell you to wait past it.')).toBe(
        true,
      );
      pressExact(root, '5');
      pressExact(root, '45');
      pressExact(root, 'PM');
      press(root, 'Set leave by');
      expect(allText(root)).toContain('5:45 PM');
      await flush(600);
      expect(lastRequest(api).leaveBy).toBe(atNext(17, 45));
      expect(lastRequest(api)).not.toHaveProperty('arriveBy');
    });

    it('sets a leave-after time and sends it as the earliest departure', async () => {
      await saveTrip(campusTrip);
      const api = backend([sampleResponse('leave_now', START)]);
      const root = await open(api);
      press(root, 'Leave after');
      expect(hasText(root, 'The earliest you can be on the road')).toBe(true);
      pressExact(root, '5');
      pressExact(root, '45');
      pressExact(root, 'PM');
      press(root, 'Set leave after');
      expect(allText(root)).toContain('5:45 PM');
      await flush(600);
      expect(lastRequest(api).leaveAfter).toBe(atNext(17, 45));
      expect(lastRequest(api)).not.toHaveProperty('leaveBy');
      expect(lastRequest(api)).not.toHaveProperty('arriveBy');
    });

    it('can have both at once', async () => {
      await saveTrip(campusTrip);
      const api = backend([sampleResponse('leave_now', START)]);
      const root = await open(api);
      press(root, 'Leave by');
      press(root, 'Set leave by');
      press(root, 'Arrive by');
      press(root, 'Set arrive by');
      await flush(1200);
      expect(typeof lastRequest(api).leaveBy).toBe('string');
      expect(typeof lastRequest(api).arriveBy).toBe('string');
    });

    it('does not ask the server while the wheels are being turned, only once a time is set', async () => {
      await saveTrip(campusTrip);
      const api = backend([sampleResponse('leave_now', START)]);
      const root = await open(api);
      press(root, 'Arrive by');
      for (const value of ['2', '3', '4', '5', '6']) {
        pressExact(root, value);
        await flush(100);
      }
      await flush(1000);
      expect(api.verdicts).toHaveLength(1);
      press(root, 'Set arrive by');
      await flush(600);
      expect(api.verdicts).toHaveLength(2);
    });

    it('leaves things as they were when the sheet is cancelled', async () => {
      await saveTrip(campusTrip);
      const api = backend([sampleResponse('leave_now', START)]);
      const root = await open(api);
      press(root, 'Arrive by');
      pressExact(root, '9');
      press(root, 'Cancel');
      await flush(1000);
      expect(allText(root).filter(t => t === 'Any time')).toHaveLength(3);
      expect(api.verdicts).toHaveLength(1);
    });

    it('removes a limit with "Any time"', async () => {
      await saveTrip(campusTrip);
      const api = backend([sampleResponse('leave_now', START)]);
      const root = await open(api);
      press(root, 'Leave by');
      press(root, 'Set leave by');
      await flush(600);
      expect(typeof lastRequest(api).leaveBy).toBe('string');
      press(root, 'Leave by');
      pressExact(root, 'Any time'); // the sheet's button, not the card's row
      await flush(600);
      expect(lastRequest(api)).not.toHaveProperty('leaveBy');
      expect(allText(root).filter(t => t === 'Any time')).toHaveLength(3);
    });

    it('opens on the time already set, not a fresh suggestion', async () => {
      await saveTrip(campusTrip);
      const root = await open(backend([sampleResponse('leave_now', START)]));
      press(root, 'Leave by');
      pressExact(root, '3');
      pressExact(root, '15');
      pressExact(root, 'AM');
      press(root, 'Set leave by');
      press(root, 'Leave by');
      expect(hasText(root, '3:15 AM')).toBe(true);
    });

    it('is not asked for before a trip exists, but can still be set', async () => {
      const api = backend([sampleResponse('leave_now', START)]);
      const root = await open(api);
      press(root, 'Arrive by');
      press(root, 'Set arrive by');
      await flush(1000);
      expect(api.fetchFn).not.toHaveBeenCalled();
      expect(hasText(root, 'Where are you going?')).toBe(true);
    });
  });

  it('shows made-up answers, clearly labeled, without calling anything', async () => {
    await saveTrip(campusTrip);
    const api = backend([sampleResponse('leave_now', START)]);
    const root = await open(api);
    showSample(root, 'Sample: Wait');
    await flush(600);
    expect(allText(root)).toContain('Wait 60 minutes');
    expect(hasText(root, 'Sample data')).toBe(true);
    expect(hasText(root, 'refreshes every 5 minutes')).toBe(false);
    expect(api.verdicts).toHaveLength(1);
    showSample(root, 'Sample: Running late');
    await flush(600);
    expect(hasText(root, 'You may arrive about 35 minutes late.')).toBe(true);
  });

  it('shows a sample without asking for GPS, even when it recommends waiting', async () => {
    const locate = jest.fn();
    const root = await open(
      backend([sampleResponse('leave_now', START)]),
      locate,
    );
    showSample(root, 'Sample: Wait');
    await flush(600);
    expect(allText(root)).toContain('Wait 60 minutes');
    expect(hasText(root, 'Where are you going?')).toBe(true); // the trip card still asks
    expect(locate).not.toHaveBeenCalled();
  });
});

describe('keeping the answer fresh', () => {
  it('moves a confirmed departure with traffic, and alerts only after it moves ten minutes', async () => {
    const schedule = jest
      .spyOn(leaveReminder, 'scheduleLeaveReminder')
      .mockResolvedValue('reminder');
    const cancel = jest
      .spyOn(leaveReminder, 'cancelLeaveReminder')
      .mockResolvedValue();
    const notify = jest
      .spyOn(leaveReminder, 'notifyDepartureChange')
      .mockResolvedValue();
    try {
      await saveTrip(campusTrip);
      const samples = [0, 5, 15].map(minutes =>
        sampleResponse('wait', new Date(START.getTime() + minutes * 60_000)),
      );
      const root = await open(backend(samples));
      await flush(600);
      press(root, 'Confirm departure');
      await flush(1);
      expect(schedule).toHaveBeenCalledTimes(1);
      expect(hasText(root, 'YOUR DEPARTURE IS SET')).toBe(true);

      await flush(5 * 60_000);
      expect(notify).not.toHaveBeenCalled();
      await flush(5 * 60_000);
      expect(notify).toHaveBeenCalledTimes(1);
      expect(notify).toHaveBeenCalledWith(
        `Traffic changed, so your departure moved later to ${formatTime(
          samples[2].verdict.recommended.departAt,
        )}.`,
      );
      // The reminder moved with it, and Undo puts the old time back.
      expect(cancel).toHaveBeenCalled();
      expect(hasText(root, 'Traffic has changed')).toBe(true);
      press(root, 'Undo');
      await flush(1);
      expect(hasText(root, 'Traffic has changed')).toBe(false);
    } finally {
      const finished = renderer;
      renderer = undefined;
      await act(async () => finished?.unmount());
      schedule.mockRestore();
      cancel.mockRestore();
      notify.mockRestore();
    }
  });

  it('asks again every five minutes while open', async () => {
    await saveTrip(campusTrip);
    const api = backend([sampleResponse('leave_now', START)]);
    await open(api);
    await flush(4 * 60_000);
    expect(api.verdicts).toHaveLength(1);
    await flush(60_000);
    expect(api.verdicts).toHaveLength(2);
    await flush(5 * 60_000);
    expect(api.verdicts).toHaveLength(3);
  });

  it('follows the phone: each refresh asks where it is now', async () => {
    await saveTrip({ from: { kind: 'current' }, to: SAC_STATE });
    const moved: LatLng = { lat: 38.4, lng: -121.7 };
    const locate = jest
      .fn()
      .mockResolvedValueOnce(HERE)
      .mockResolvedValue(moved);
    const api = backend([sampleResponse('leave_now', START)]);
    await open(api, locate);
    await flush(5 * 60_000);
    expect(api.verdicts.map(v => v.origin)).toEqual([HERE, moved]);
  });

  it('updates the "last updated" time', async () => {
    await saveTrip(campusTrip);
    const root = await open(backend([sampleResponse('leave_now', START)]));
    const before = allText(root).find(t => t.startsWith('Updated'));
    await flush(5 * 60_000);
    expect(allText(root).find(t => t.startsWith('Updated'))).not.toEqual(
      before,
    );
  });

  it('highlights it when the best time to leave moves by 5 minutes or more', async () => {
    await saveTrip(campusTrip);
    const first = sampleResponse('wait', START);
    const second = sampleResponse(
      'wait',
      new Date(START.getTime() + 5 * 60_000),
    );
    const root = await open(backend([first, second]));
    expect(hasText(root, 'Advice changed')).toBe(false);
    await flush(5 * 60_000);
    expect(hasText(root, 'Advice changed')).toBe(true);
    expect(hasText(root, 'moved later')).toBe(true);
  });

  it('stays quiet when the advice is the same', async () => {
    await saveTrip(campusTrip);
    const answer = sampleResponse('wait', START);
    const root = await open(backend([answer, answer]));
    await flush(5 * 60_000);
    expect(hasText(root, 'Advice changed')).toBe(false);
  });

  it('keeps the last answer on screen if a refresh fails', async () => {
    await saveTrip(campusTrip);
    const root = await open(
      backend([sampleResponse('wait', START), new TypeError('offline')]),
    );
    await flush(5 * 60_000);
    expect(allText(root)).toContain('Wait 60 minutes');
    expect(hasText(root, 'Could not refresh')).toBe(true);
  });

  it('refreshes on demand', async () => {
    await saveTrip(campusTrip);
    const api = backend([sampleResponse('leave_now', START)]);
    const root = await open(api);
    press(root, 'Refresh now');
    await flush();
    expect(api.verdicts).toHaveLength(2);
  });

  it('does not carry an old answer into a different trip', async () => {
    await saveTrip(campusTrip);
    const root = await open(
      backend([
        sampleResponse('wait', START),
        sampleResponse('leave_now', START),
      ]),
    );
    expect(allText(root)).toContain('Wait 60 minutes');
    press(root, SAC_STATE.name);
    press(root, SFSU.name);
    expect(allText(root)).not.toContain('Wait 60 minutes'); // gone straight away
    await flush(600);
    expect(allText(root)).toContain('Leave now');
  });
});

describe('weather credit', () => {
  it('credits Open-Meteo under a live answer, saying the data was changed', async () => {
    await saveTrip(campusTrip);
    const root = await open(backend([sampleResponse('leave_now', START)]));
    expect(hasText(root, 'Weather data by Open-Meteo.com')).toBe(true);
    expect(hasText(root, 'CC BY 4.0')).toBe(true);
    expect(hasText(root, 'Changed: rain forecasts')).toBe(true);
  });

  it('does not credit it before there is an answer, or on made-up samples', async () => {
    await saveTrip(campusTrip);
    const root = await open(backend([new TypeError('offline')]));
    expect(hasText(root, 'Open-Meteo')).toBe(false);
    showSample(root, 'Sample: Wait');
    await flush(600);
    expect(hasText(root, 'Open-Meteo')).toBe(false);
  });

  it('links to Open-Meteo and to the license', async () => {
    await saveTrip(campusTrip);
    const opened = jest.spyOn(Linking, 'openURL').mockResolvedValue();
    try {
      const root = await open(backend([sampleResponse('leave_now', START)]));
      tapLink(root, 'Weather data by Open-Meteo.com');
      tapLink(root, 'CC BY 4.0');
      expect(opened.mock.calls.map(c => c[0])).toEqual([
        'https://open-meteo.com/',
        'https://creativecommons.org/licenses/by/4.0/',
      ]);
    } finally {
      opened.mockRestore();
    }
  });

  it('survives a link that cannot be opened', async () => {
    await saveTrip(campusTrip);
    const opened = jest
      .spyOn(Linking, 'openURL')
      .mockRejectedValue(new Error('no app to open this'));
    try {
      const root = await open(backend([sampleResponse('leave_now', START)]));
      tapLink(root, 'Open-Meteo.com');
      await flush();
      expect(allText(root)).toContain('Leave now');
    } finally {
      opened.mockRestore();
    }
  });
});

describe('welcome onboarding', () => {
  it('remembers completed onboarding on the next launch', async () => {
    const api = backend([sampleResponse('leave_now', START)]);
    const locate = jest.fn().mockResolvedValue(HERE);
    const root = await open(api, locate, true);
    expect(
      hasText(root, 'Find the best time to leave with live traffic.'),
    ).toBe(true);
    expect(locate).not.toHaveBeenCalled();
    expect(api.fetchFn).not.toHaveBeenCalled();
    press(root, 'Continue as guest');
    await flush(1);
    expect(hasText(root, 'Where are you going?')).toBe(true);
    expect(await AsyncStorage.getItem('waitItOut.welcome.v1')).toBe('done');
    await act(async () => {
      renderer?.unmount();
    });
    const reopened = await open(api, locate, true);
    expect(
      hasText(reopened, 'Find the best time to leave with live traffic.'),
    ).toBe(false);
    expect(hasText(reopened, 'Where are you going?')).toBe(true);
  });

  it('lets a guest plan a trip and get a recommendation', async () => {
    const api = backend([sampleResponse('leave_now', START)]);
    const locate = jest.fn().mockResolvedValue(HERE);
    const root = await open(api, locate, true);
    press(root, 'Continue as guest');
    await flush(1);
    expect(hasText(root, 'Where are you going?')).toBe(true);
    expect(await AsyncStorage.getItem('waitItOut.welcome.v1')).toBe('done');
    expect(locate).not.toHaveBeenCalled();

    press(root, SAC_STATE.name);
    await flush(1);
    expect(api.verdicts[0].origin).toEqual(HERE);
    expect(hasText(root, 'YOUR BEST TIME TO LEAVE')).toBe(true);
  });
  it('can be shown again from the demo options', async () => {
    const api = backend([sampleResponse('leave_now', START)]);
    const root = await open(api, jest.fn(), true);
    press(root, 'Continue as guest');
    await flush(1);
    expect(
      hasText(root, 'Find the best time to leave with live traffic.'),
    ).toBe(false);

    goTo(root, 'Settings');
    press(root, 'Show welcome again');
    await flush(1);
    expect(
      hasText(root, 'Find the best time to leave with live traffic.'),
    ).toBe(true);
  });
});

describe('trips planned ahead', () => {
  const classTrip = {
    id: 'class',
    name: 'Class',
    from: { kind: 'current' },
    to: SAC_STATE,
    date: dateKey(START),
    arrival: { hour: 23, minute: 30 },
    repeat: 'weekdays',
    days: [],
    color: 'Green',
  };

  it('plans a trip in Trips, then shows its departure on Home', async () => {
    const api = backend([sampleResponse('wait', START)]);
    const root = await open(api);
    goTo(root, 'Trips');
    expect(hasText(root, 'A little room in your day.')).toBe(true);

    press(root, 'Plan a trip');
    expect(hasText(root, 'New trip')).toBe(true);
    expect(pressable(root, 'Save trip').props.disabled).toBe(true);
    pressLabeled(root, 'Choose a destination.');
    press(root, SAC_STATE.name);
    typeInto(root, 'Trip name', 'Class');
    press(root, 'Weekdays');
    press(root, 'Save trip');
    await flush(1);

    expect(hasText(root, 'Trip saved.')).toBe(true);
    expect(hasText(root, 'Mon–Fri')).toBe(true);
    const saved = JSON.parse(
      (await AsyncStorage.getItem('waitItOut.scheduledTrips.v1'))!,
    );
    expect(saved).toEqual([
      expect.objectContaining({ name: 'Class', repeat: 'weekdays' }),
    ]);

    press(root, 'See departure');
    await flush(600);
    expect(hasText(root, 'Class')).toBe(true);
    const last = api.verdicts[api.verdicts.length - 1];
    expect(last.destination).toEqual({
      lat: SAC_STATE.lat,
      lng: SAC_STATE.lng,
    });
    expect(typeof last.arriveBy).toBe('string');
  });

  it('opens Home on the next planned trip, unless told to plan quick drives', async () => {
    await AsyncStorage.setItem(
      'waitItOut.scheduledTrips.v1',
      JSON.stringify([classTrip]),
    );
    const api = backend([sampleResponse('wait', START)]);
    const root = await open(api);
    await flush(600);
    expect(allText(root)).toContain('Class');
    expect(api.verdicts[0].arriveBy).toBeDefined();

    goTo(root, 'Settings');
    press(root, 'Quick trip planning');
    goTo(root, 'Home');
    expect(allText(root)).toContain('Departure planner');
    expect(
      JSON.parse((await AsyncStorage.getItem('waitItOut.appPreferences.v1'))!),
    ).toEqual({ theme: 'system', home: 'quick' });
  });

  it('deletes a planned trip', async () => {
    await AsyncStorage.setItem(
      'waitItOut.scheduledTrips.v1',
      JSON.stringify([classTrip]),
    );
    const root = await open(backend([sampleResponse('wait', START)]));
    goTo(root, 'Trips');
    pressLabeled(root, 'Edit Class');
    press(root, 'Delete trip');
    await flush(1);
    expect(hasText(root, 'Trip deleted.')).toBe(true);
    expect(hasText(root, 'A little room in your day.')).toBe(true);
  });
});

describe('confirming a departure', () => {
  it('sets a reminder that can be changed or turned off', async () => {
    const schedule = jest
      .spyOn(leaveReminder, 'scheduleLeaveReminder')
      .mockResolvedValue('reminder');
    const cancel = jest
      .spyOn(leaveReminder, 'cancelLeaveReminder')
      .mockResolvedValue();
    try {
      await saveTrip(campusTrip);
      const root = await open(backend([sampleResponse('wait', START)]));
      await flush(600);
      expect(hasText(root, '10 min before')).toBe(true);
      press(root, 'Confirm departure');
      await flush(1);
      expect(schedule).toHaveBeenCalledTimes(1);
      expect(hasText(root, 'Leaving in 1 hr')).toBe(true);

      pressLabeled(root, 'Edit reminder');
      press(root, 'No reminder');
      press(root, 'Save reminder');
      await flush(1);
      expect(cancel).toHaveBeenCalledWith('reminder');
      expect(hasText(root, 'Reminder turned off.')).toBe(true);
    } finally {
      const finished = renderer;
      renderer = undefined;
      await act(async () => finished?.unmount());
      schedule.mockRestore();
      cancel.mockRestore();
    }
  });

  it('confirms another time from the list of departures', async () => {
    jest.spyOn(leaveReminder, 'scheduleLeaveReminder').mockResolvedValue('r');
    await saveTrip(campusTrip);
    const response = sampleResponse('wait', START);
    const root = await open(backend([response]));
    await flush(600);
    press(root, 'See traffic predictions');
    const later = response.slots.find(
      slot =>
        Date.parse(slot.departAt) >
        Date.parse(response.verdict.recommended.departAt),
    )!;
    press(root, formatTime(later.departAt));
    await flush(1);
    expect(hasText(root, 'YOUR DEPARTURE IS SET')).toBe(true);
    expect(hasText(root, `${formatTime(later.departAt)} departure`)).toBe(true);
    (leaveReminder.scheduleLeaveReminder as jest.Mock).mockRestore();
  });
});

describe('appearance', () => {
  it('saves a light or dark choice', async () => {
    const root = await open(backend([sampleResponse('wait', START)]));
    goTo(root, 'Settings');
    press(root, 'Dark');
    await flush(1);
    expect(
      JSON.parse((await AsyncStorage.getItem('waitItOut.appPreferences.v1'))!),
    ).toEqual({ theme: 'dark', home: 'next' });
  });
});

describe('accounts', () => {
  it('signs in and out from Settings → Account', async () => {
    type Listener = (account?: { id: string; email?: string }) => void;
    const listeners = new Set<Listener>();
    let signedIn: { id: string; email?: string } | undefined;
    const announce = (account?: { id: string; email?: string }) => {
      signedIn = account;
      listeners.forEach(listener => listener(account));
    };
    const accounts = {
      current: jest.fn(async () => signedIn),
      onChange: jest.fn((next: Listener) => {
        listeners.add(next);
        return () => {
          listeners.delete(next);
        };
      }),
      signIn: jest.fn(async () =>
        announce({ id: 'u1', email: 'sam@example.com' }),
      ),
      signUp: jest.fn(async () => 'confirm_email' as const),
      signOut: jest.fn(async () => announce(undefined)),
      sendResetCode: jest.fn(async () => {}),
      resendConfirmation: jest.fn(async () => {}),
      verifyResetCode: jest.fn(async () => {}),
      setNewPassword: jest.fn(async () => {}),
      pendingReset: () => undefined,
      accessToken: jest.fn(async () => undefined),
    };
    await AsyncStorage.setItem('waitItOut.welcome.v1', 'done');
    await act(async () => {
      renderer = ReactTestRenderer.create(
        <App
          baseUrl={BASE_URL}
          fetchFn={backend([]).fetchFn as unknown as typeof fetch}
          locate={jest.fn()}
          accounts={accounts}
        />,
      );
    });
    await flush(1);
    const root = renderer!.root;
    goTo(root, 'Settings');
    expect(
      hasText(root, 'Not signed in. The app works without an account.'),
    ).toBe(true);
    press(root, 'Account');
    await flush(1); // the panel reads the saved session first
    typeInto(root, 'Email', 'sam@example.com');
    typeInto(root, 'Password', 'hunter22');
    await act(async () => {
      pressable(root, 'Sign in').props.onPress();
    });
    expect(accounts.signIn).toHaveBeenCalledWith('sam@example.com', 'hunter22');
    expect(hasText(root, 'sam@example.com')).toBe(true);

    pressLabeled(root, 'Back');
    expect(hasText(root, 'Signed in as sam@example.com')).toBe(true);
    press(root, 'Account');
    await flush(1);
    await act(async () => {
      pressable(root, 'Sign out').props.onPress();
    });
    expect(accounts.signOut).toHaveBeenCalled();
  });
});
