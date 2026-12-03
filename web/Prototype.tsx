import { useEffect, useId, useMemo, useRef, useState } from 'react';
import type { FormEvent, ReactNode } from 'react';
import { departuresAround } from '../src/lib/departureWindow';
import type { VerdictResponse } from '../src/api/types';
import {
  demoOrigin,
  expoDashboard,
  livePreview,
  previewPlaces,
  previewVerdict,
} from './previewApi';
import { DashboardLocationError, sendDashboardMessage } from './dashboardHost';
import './prototype.css';

const REMINDER_LEADS = [5, 10, 15];

type Tab = 'home' | 'trips' | 'settings';
type Page = 'main' | 'predictions' | 'edit' | 'places' | 'alerts';
type Repeat = 'Once' | 'Weekdays' | 'Custom';
const tripColors = {
  Blue: '#528bff',
  Purple: '#a578f5',
  Pink: '#ed6399',
  Orange: '#f29a48',
  Green: '#48c490',
} as const;
type TripColor = keyof typeof tripColors;
const defaultTripColor: TripColor = 'Blue';

type Trip = {
  id: string;
  name: string;
  from: string;
  to: string;
  date: string;
  arrival: string;
  repeat: Repeat;
  days: number[];
  color?: TripColor;
};
type RecentTrip = Pick<Trip, 'from' | 'to'>;
type Place = { id: string; name: string; address: string };
type Departure = {
  at: number;
  drive: number;
  confirmed: boolean;
  reminder: number;
};
type Update = { before: Departure; after: Departure };
type Preferences = {
  theme: 'system' | 'light' | 'dark';
  home: 'next' | 'quick';
  departure: boolean;
  reminderLead: number;
  traffic: boolean;
  delay: boolean;
};
type Saved = {
  trips: Trip[];
  places: Place[];
  preferences: Preferences;
  welcomed: boolean;
  recentDestinations: string[];
  recentTrips: RecentTrip[];
  quick: Trip;
  departure: Departure | null;
  departureTrip?: string;
  notice: Update | null;
};
const KEY = livePreview
  ? 'waitItOut.livePrototype.v1'
  : 'waitItOut.localPrototype.v2';
const CURRENT_LOCATION =
  livePreview && !expoDashboard ? demoOrigin : 'Current location';
const samplePlaces = [
  { name: 'Sacramento State', address: '6000 J St, Sacramento' },
  {
    name: 'Sacramento International Airport',
    address: '6900 Airport Blvd, Sacramento',
  },
  { name: 'Sacramento Valley Station', address: '401 I St, Sacramento' },
  { name: 'California State Capitol', address: '1315 10th St, Sacramento' },
  { name: 'Crocker Art Museum', address: '216 O St, Sacramento' },
  { name: 'Golden 1 Center', address: '500 David J Stern Walk, Sacramento' },
];
const localDate = (date = new Date()) =>
  `${date.getFullYear()}-${String(date.getMonth() + 1).padStart(
    2,
    '0',
  )}-${String(date.getDate()).padStart(2, '0')}`;
const parseDate = (date: string) => new Date(`${date}T12:00:00`);
const addDays = (date: string, days: number) => {
  const value = parseDate(date);
  value.setDate(value.getDate() + days);
  return localDate(value);
};
const time = (value: number) =>
  new Date(value).toLocaleTimeString([], {
    hour: 'numeric',
    minute: '2-digit',
  });
const today = () => localDate();
const defaultTrip = (): Trip => ({
  id: 'quick',
  name: 'Quick drive',
  from: CURRENT_LOCATION,
  to: '',
  date: today(),
  arrival: '',
  repeat: 'Once',
  days: [1, 2, 3, 4, 5],
});
const initial = (): Saved => ({
  trips: [],
  places: [
    { id: 'home', name: 'Home', address: 'Suisun City' },
    { id: 'work', name: 'Work', address: 'Sacramento' },
  ],
  preferences: {
    theme: 'dark',
    home: 'next',
    departure: true,
    reminderLead: 10,
    traffic: true,
    delay: true,
  },
  welcomed: false,
  recentDestinations: [],
  recentTrips: [],
  quick: defaultTrip(),
  departure: null,
  notice: null,
});
function read(): Saved {
  try {
    const saved = JSON.parse(localStorage.getItem(KEY) ?? 'null');
    if (
      saved &&
      Array.isArray(saved.trips) &&
      Array.isArray(saved.places) &&
      saved.preferences &&
      saved.quick
    ) {
      return {
        ...initial(),
        ...saved,
        preferences: { ...initial().preferences, ...saved.preferences },
        recentTrips: Array.isArray(saved.recentTrips)
          ? saved.recentTrips
              .filter(
                (trip: RecentTrip | null) =>
                  typeof trip?.from === 'string' &&
                  typeof trip.to === 'string' &&
                  trip.from.trim() &&
                  trip.to.trim(),
              )
              .slice(0, 5)
          : saved.welcomed && saved.quick.from?.trim() && saved.quick.to?.trim()
          ? [{ from: saved.quick.from, to: saved.quick.to }]
          : [],
      };
    }
  } catch {
    /* A fresh prototype also works with storage disabled. */
  }
  return initial();
}
function weekStart(date: string) {
  return addDays(date, -parseDate(date).getDay());
}

function daysInMonth(date: Date) {
  return new Date(date.getFullYear(), date.getMonth() + 1, 0).getDate();
}

function addMonths(date: string, months: number) {
  const day = parseDate(date);
  const target = new Date(day.getFullYear(), day.getMonth() + months, 1, 12);
  target.setDate(Math.min(day.getDate(), daysInMonth(target)));
  return localDate(target);
}

function matches(trip: Trip, date: string) {
  if (date < trip.date) {
    return false;
  }
  const day = parseDate(date).getDay();
  switch (trip.repeat) {
    case 'Once':
      return date === trip.date;
    case 'Weekdays':
      return day >= 1 && day <= 5;
    case 'Custom':
      return trip.days.includes(day);
  }
}
function arrivalAt(trip: Trip, date = trip.date) {
  return new Date(`${date}T${trip.arrival}:00`).getTime();
}
function nextScheduled(trips: Trip[], now: number): Trip | undefined {
  const dates = Array.from({ length: 15 }, (_, index) =>
    addDays(today(), index),
  );
  for (const date of dates) {
    const candidates = trips
      .filter(trip => matches(trip, date) && arrivalAt(trip, date) > now)
      .sort((a, b) => a.arrival.localeCompare(b.arrival));
    if (candidates.length) {
      return { ...candidates[0], date };
    }
  }
  return undefined;
}
const rememberDestination = (recent: string[], destination: string) =>
  [destination, ...recent.filter(value => value !== destination)].slice(0, 3);

function rememberTrip(recent: RecentTrip[], trip: RecentTrip): RecentTrip[] {
  const from = trip.from.trim();
  const to = trip.to.trim();
  if (!from || !to) {
    return recent;
  }
  return [
    { from, to },
    ...recent.filter(
      item =>
        item.from.toLowerCase() !== from.toLowerCase() ||
        item.to.toLowerCase() !== to.toLowerCase(),
    ),
  ].slice(0, 5);
}
function recommend(date: string, arrival: string, now: number): Departure {
  const preferred = arrival
    ? new Date(`${date}T${arrival}:00`).getTime() - 45 * 60000
    : date > localDate(new Date(now))
    ? new Date(`${date}T08:00:00`).getTime()
    : now + 50 * 60000;
  return {
    at: Math.max(now + 5 * 60000, preferred),
    drive: 35,
    confirmed: false,
    reminder: 10,
  };
}

function Icon({ name, size = 22 }: { name: string; size?: number }) {
  const paths: Record<string, ReactNode> = {
    home: (
      <>
        <path d="m3 10 9-7 9 7v10a1 1 0 0 1-1 1h-5v-7H9v7H4a1 1 0 0 1-1-1Z" />
      </>
    ),
    calendar: (
      <>
        <rect x="3" y="5" width="18" height="16" rx="3" />
        <path d="M7 3v4m10-4v4M3 11h18M7 15h2m4 0h2m-8 3h2" />
      </>
    ),
    settings: (
      <>
        <path d="m10 3-1 3-3 1-3 3 2 2-1 3 2 3 3-1 2 4h3l1-3 3-1 3-3-2-2 1-3-2-3-3 1-2-4Z" />
        <circle cx="12" cy="12" r="3" />
      </>
    ),
    arrow: <path d="M5 12h14m-6-6 6 6-6 6" />,
    back: <path d="m14 5-7 7 7 7" />,
    chevron: <path d="m9 5 7 7-7 7" />,
    clock: (
      <>
        <circle cx="12" cy="12" r="9" />
        <path d="M12 7v5l3 2" />
      </>
    ),
    car: (
      <>
        <path d="m4 10 2-6h12l2 6M3 10h18v8H3zM5 18v3m14-3v3M7 14h1m8 0h1" />
      </>
    ),
    person: (
      <>
        <circle cx="12" cy="8" r="3" />
        <path d="M5 21v-2a7 7 0 0 1 14 0v2" />
      </>
    ),
    bell: (
      <>
        <path d="M18 8a6 6 0 0 0-12 0c0 7-3 7-3 9h18c0-2-3-2-3-9M10 21h4" />
      </>
    ),
    pin: (
      <>
        <path d="M19 10c0 5-7 11-7 11S5 15 5 10a7 7 0 1 1 14 0Z" />
        <circle cx="12" cy="10" r="2" />
      </>
    ),
    plus: <path d="M12 5v14M5 12h14" />,
    check: <path d="m5 12 4 4L19 6" />,
    close: <path d="m6 6 12 12M6 18 18 6" />,
    layers: (
      <>
        <path d="m12 3 10 5-10 5L2 8ZM2 12l10 5 10-5M2 16l10 5 10-5" />
      </>
    ),
  };
  return (
    <svg
      width={size}
      height={size}
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth="1.7"
      strokeLinecap="round"
      strokeLinejoin="round"
      aria-hidden="true"
    >
      {paths[name] ?? paths.pin}
    </svg>
  );
}
function RouteMap({ trip, onEdit }: { trip: Trip; onEdit: () => void }) {
  return (
    <div className="route-map">
      <svg
        viewBox="0 0 400 245"
        preserveAspectRatio="xMidYMid slice"
        role="img"
        aria-label={`Sample route preview from ${trip.from} to ${
          trip.to || 'your destination'
        }. Schematic map, not a navigable route.`}
      >
        <defs>
          <pattern
            id="blocks"
            width="54"
            height="40"
            patternTransform="rotate(-18)"
            patternUnits="userSpaceOnUse"
          >
            <rect width="54" height="40" fill="var(--map)" />
            <path
              d="M0 0h54v40H0Z"
              fill="none"
              stroke="var(--map-road)"
              strokeWidth="6"
            />
          </pattern>
        </defs>
        <rect width="400" height="245" fill="url(#blocks)" />
        <path
          d="M290-20c-90 70 18 98-70 161s-85 84-79 120"
          stroke="var(--map-water)"
          fill="none"
          strokeWidth="26"
        />
        <path
          d="m-20 181 170-42 104-5 166-65M85-30l21 135 49 164"
          stroke="var(--map-road)"
          fill="none"
          strokeWidth="15"
        />
        <path
          d="m-20 181 170-42 104-5 166-65M85-30l21 135 49 164"
          stroke="var(--map-edge)"
          fill="none"
          strokeWidth="2"
        />
        <path
          d="M34 210h60v35H34ZM312 143h73v58h-73ZM10 75h55v35H10Z"
          fill="var(--map-park)"
          rx="10"
        />
        <text x="270" y="214" className="map-label">
          SACRAMENTO
        </text>
        <text x="25" y="163" className="map-small">
          West Sacramento
        </text>
        <text x="264" y="116" className="map-small">
          Midtown
        </text>
        <path
          d="M105 203 144 181Q158 178 162 164L175 151Q181 139 197 140L262 137Q278 137 281 123L289 109"
          fill="none"
          stroke="var(--map-halo)"
          strokeWidth="10"
        />
        <path
          d="M105 203 144 181Q158 178 162 164L175 151Q181 139 197 140L262 137Q278 137 281 123L289 109"
          fill="none"
          stroke="var(--map-route)"
          strokeWidth="5"
          strokeLinecap="round"
        />
        <circle
          cx="105"
          cy="203"
          r="8"
          fill="var(--map-route)"
          stroke="var(--map-halo)"
          strokeWidth="3"
        />
        <circle
          cx="289"
          cy="109"
          r="8"
          fill="var(--map-route)"
          stroke="var(--map-halo)"
          strokeWidth="3"
        />
      </svg>
      <div className="route-fields">
        <button onClick={onEdit} aria-label="Edit starting location">
          <span className="route-dot" />
          <span>
            <small>From</small>
            <strong>{trip.from}</strong>
          </span>
          <span className="edit-label">Edit</span>
        </button>
        <button onClick={onEdit} aria-label="Edit destination">
          <Icon name="pin" size={14} />
          <span>
            <small>To</small>
            <strong>{trip.to || 'Where are you headed?'}</strong>
          </span>
          <span className="edit-label">Edit</span>
        </button>
      </div>
      <span className="map-demo">Schematic · sample route</span>
      <button className="map-edit" onClick={onEdit} aria-label="Edit trip">
        <Icon name="layers" size={16} />
      </button>
    </div>
  );
}
function Section({ children, label }: { children: ReactNode; label?: string }) {
  return (
    <section className="settings-section">
      {label && <h3 className="section-label">{label}</h3>}
      <div className="group">{children}</div>
    </section>
  );
}
function Row({
  title,
  detail,
  icon,
  onClick,
}: {
  title: string;
  detail?: string;
  icon?: string;
  onClick: () => void;
}) {
  return (
    <button type="button" className="setting-row" onClick={onClick}>
      {icon && (
        <span className="row-icon">
          <Icon name={icon} size={19} />
        </span>
      )}
      <span className="row-copy">
        {title}
        {detail && <small>{detail}</small>}
      </span>
      <Icon name="chevron" size={15} />
    </button>
  );
}
function Toggle({
  title,
  description,
  value,
  onChange,
}: {
  title: string;
  description: string;
  value: boolean;
  onChange: () => void;
}) {
  return (
    <button
      className="toggle-row"
      role="switch"
      aria-checked={value}
      onClick={onChange}
    >
      <span>
        <strong>{title}</strong>
        <small>{description}</small>
      </span>
      <span className={`switch ${value ? 'on' : ''}`}>
        <span />
      </span>
    </button>
  );
}

function PlaceField({
  label,
  value,
  savedPlaces = [],
  onChange,
  autoFocus,
  id,
}: {
  label: string;
  value: string;
  savedPlaces?: Place[];
  onChange: (value: string) => void;
  autoFocus?: boolean;
  id?: string;
}) {
  const fieldId = useId();
  const inputId = id ?? fieldId;
  const [open, setOpen] = useState(false);
  const query = value.trim().toLowerCase();
  const [liveMatches, setLiveMatches] = useState<{
    query: string;
    places: { name: string; address: string }[];
    failed?: boolean;
  }>();
  useEffect(() => {
    if (!livePreview || !open || query.length < 3) {
      return;
    }
    const controller = new AbortController();
    const timer = window.setTimeout(() => {
      previewPlaces(query, controller.signal)
        .then(places => setLiveMatches({ query, places }))
        .catch(() => {
          if (!controller.signal.aborted) {
            setLiveMatches({ query, places: [], failed: true });
          }
        });
    }, 250);
    return () => {
      window.clearTimeout(timer);
      controller.abort();
    };
  }, [open, query]);
  const savedMatches = savedPlaces.filter(place =>
    `${place.name} ${place.address}`.toLowerCase().includes(query),
  );
  const addressMatches =
    query.length < 3
      ? []
      : livePreview
      ? liveMatches?.query === query
        ? liveMatches.places
        : []
      : samplePlaces
          .filter(place =>
            `${place.name} ${place.address}`.toLowerCase().includes(query),
          )
          .slice(0, 5);
  const showSuggestions =
    open && (savedMatches.length > 0 || addressMatches.length > 0);

  return (
    <div
      className="place-field"
      onBlur={event => {
        if (!event.currentTarget.contains(event.relatedTarget)) {
          setOpen(false);
        }
      }}
      onKeyDown={event => {
        if (event.key === 'Escape' && showSuggestions) {
          event.stopPropagation();
          setOpen(false);
          document.getElementById(inputId)?.focus();
        }
      }}
    >
      <label htmlFor={inputId}>{label}</label>
      <input
        id={inputId}
        required
        autoFocus={autoFocus}
        autoComplete="off"
        placeholder="Place or address"
        value={value}
        onFocus={() => setOpen(true)}
        onChange={event => {
          onChange(event.target.value);
          setOpen(true);
        }}
      />
      {open &&
        query.length >= 3 &&
        liveMatches?.query === query &&
        liveMatches.failed && (
          <p role="status">Address search is temporarily unavailable.</p>
        )}
      {showSuggestions && (
        <div className="place-suggestions">
          {[
            { label: 'Saved places', places: savedMatches, useName: true },
            {
              label: livePreview ? 'Addresses' : 'Sample addresses',
              places: addressMatches,
              useName: false,
            },
          ].map(
            group =>
              group.places.length > 0 && (
                <div key={group.label} role="group" aria-label={group.label}>
                  <p>{group.label}</p>
                  {group.places.map(place => (
                    <button
                      type="button"
                      key={place.name + place.address}
                      onMouseDown={event => event.preventDefault()}
                      onClick={() => {
                        onChange(group.useName ? place.name : place.address);
                        document.getElementById(inputId)?.focus();
                        setOpen(false);
                      }}
                    >
                      <strong>{place.name}</strong>
                      <small>{place.address}</small>
                    </button>
                  ))}
                </div>
              ),
          )}
        </div>
      )}
    </div>
  );
}

export default function Prototype() {
  const [saved, setSaved] = useState<Saved>(read);
  const [tab, setTab] = useState<Tab>('home');
  const [page, setPage] = useState<Page>('main');
  const [welcome, setWelcome] = useState(!saved.welcomed);
  const [welcomeArrival, setWelcomeArrival] = useState(
    Boolean(saved.quick.arrival),
  );
  const [now, setNow] = useState(Date.now());
  const [selectedDate, setSelectedDate] = useState(today());
  const [calendarView, setCalendarView] = useState<'week' | 'month'>('week');
  const [draft, setDraft] = useState<Trip>(defaultTrip);
  const [editMode, setEditMode] = useState<'quick' | 'schedule'>('quick');
  const [reminderOpen, setReminderOpen] = useState(false);
  const [reminderDraft, setReminderDraft] = useState(10);
  const [chart, setChart] = useState(false);
  const [toast, setToast] = useState('');
  const [viewport, setViewport] = useState<
    'responsive' | 'standard' | 'compact' | 'large'
  >('responsive');
  const [systemDark, setSystemDark] = useState(
    () => window.matchMedia('(prefers-color-scheme: dark)').matches,
  );
  const [placeDraft, setPlaceDraft] = useState<Place | null>(null);
  const [activeScheduled, setActiveScheduled] = useState<{
    id: string;
    date: string;
  } | null>(null);
  const [showQuick, setShowQuick] = useState(false);
  const modalOpen = reminderOpen || placeDraft !== null;
  useEffect(() => {
    if (!modalOpen) {
      return;
    }
    const previous = document.activeElement as HTMLElement | null;
    const dialog = document.querySelector<HTMLElement>(
      '.phone-shell [role=dialog]',
    );
    const focusable = () => [
      ...(dialog?.querySelectorAll<HTMLElement>(
        'button:not(:disabled), input:not(:disabled)',
      ) ?? []),
    ];
    focusable()[0]?.focus();
    const handleKey = (event: KeyboardEvent) => {
      if (event.key === 'Escape') {
        setReminderOpen(false);
        setPlaceDraft(null);
      }
      if (event.key === 'Tab') {
        const elements = focusable();
        const target = event.shiftKey
          ? elements[elements.length - 1]
          : elements[0];
        if (
          event.shiftKey
            ? document.activeElement === elements[0]
            : document.activeElement === elements[elements.length - 1]
        ) {
          event.preventDefault();
          target?.focus();
        }
      }
    };
    document.addEventListener('keydown', handleKey);
    return () => {
      document.removeEventListener('keydown', handleKey);
      previous?.focus();
    };
  }, [modalOpen]);
  useEffect(() => {
    try {
      localStorage.setItem(KEY, JSON.stringify(saved));
    } catch {
      /* State remains usable for this session. */
    }
  }, [saved]);
  useEffect(() => {
    const timer = setInterval(() => setNow(Date.now()), 1000);
    return () => clearInterval(timer);
  }, []);
  useEffect(() => {
    const query = window.matchMedia('(prefers-color-scheme: dark)');
    const update = () => setSystemDark(query.matches);
    query.addEventListener('change', update);
    return () => query.removeEventListener('change', update);
  }, []);
  useEffect(() => {
    if (!toast) {
      return;
    }
    const timer = setTimeout(() => setToast(''), 3500);
    return () => clearTimeout(timer);
  }, [toast]);
  const dark =
    saved.preferences.theme === 'dark' ||
    (saved.preferences.theme === 'system' && systemDark);
  const next = nextScheduled(saved.trips, now);
  const selectedScheduled = saved.trips.find(
    trip =>
      activeScheduled?.id === trip.id && matches(trip, activeScheduled.date),
  );
  const trip =
    !showQuick && selectedScheduled && activeScheduled
      ? { ...selectedScheduled, date: activeScheduled.date }
      : !showQuick && saved.preferences.home === 'next' && next
      ? next
      : saved.quick;
  const tripKey = `${trip.id}:${trip.date}:${trip.from}:${trip.to}:${trip.arrival}`;
  const [liveResult, setLiveResult] = useState<{
    key: string;
    response?: VerdictResponse;
    error?: string;
    locationError?: boolean;
  }>();
  const [retry, setRetry] = useState(0);
  const retryLocation = useRef(false);
  const startingPlace = trip.from.trim();
  const useCurrentLocation =
    startingPlace === 'Current location' ||
    (!expoDashboard && startingPlace === demoOrigin);
  const useDemoOrigin = useCurrentLocation && !expoDashboard;
  const resolvePlace = (name: string) =>
    saved.places.find(place => place.name.toLowerCase() === name.toLowerCase())
      ?.address ?? name;
  const fromQuery = resolvePlace(startingPlace);
  const toQuery = resolvePlace(trip.to.trim());
  const deadline = trip.arrival ? arrivalAt(trip) : undefined;
  const liveKey = JSON.stringify([tripKey, fromQuery, toQuery]);
  useEffect(() => {
    if (!livePreview || welcome || !toQuery) {
      return;
    }
    const controller = new AbortController();
    const retryPermission = retryLocation.current;
    retryLocation.current = false;
    previewVerdict(
      fromQuery,
      toQuery,
      useCurrentLocation,
      deadline,
      controller.signal,
      retryPermission,
    )
      .then(response => {
        if (!controller.signal.aborted) {
          setLiveResult({ key: liveKey, response });
        }
      })
      .catch(error => {
        if (!controller.signal.aborted) {
          setLiveResult(current => ({
            key: liveKey,
            response: current?.key === liveKey ? current.response : undefined,
            error: error.message,
            locationError: error instanceof DashboardLocationError,
          }));
        }
      });
    return () => controller.abort();
  }, [
    deadline,
    fromQuery,
    liveKey,
    retry,
    toQuery,
    useCurrentLocation,
    welcome,
  ]);
  useEffect(() => {
    if (!livePreview || welcome || !toQuery) {
      return;
    }
    const refresh = () => {
      if (document.visibilityState === 'visible') {
        setRetry(value => value + 1);
      }
    };
    const interval = window.setInterval(refresh, 5 * 60_000);
    document.addEventListener('visibilitychange', refresh);
    return () => {
      window.clearInterval(interval);
      document.removeEventListener('visibilitychange', refresh);
    };
  }, [toQuery, welcome]);
  const liveTrip = liveResult?.key === liveKey ? liveResult : undefined;
  const liveVerdict = liveTrip?.response?.verdict;
  const savedTripMatches =
    saved.departureTrip === (livePreview ? liveKey : tripKey) ||
    (livePreview &&
      saved.departureTrip?.startsWith(liveKey.slice(0, -1) + ','));
  const trafficNotice = savedTripMatches ? saved.notice : null;
  const [estimateAnchor, setEstimateAnchor] = useState(Date.now);
  const sampleEstimate = useMemo(
    () =>
      recommend(trip.date, trip.arrival, Math.max(estimateAnchor, Date.now())),
    [trip.date, trip.arrival, estimateAnchor],
  );
  useEffect(() => {
    if (!livePreview && sampleEstimate.at <= now) {
      setEstimateAnchor(now);
    }
  }, [sampleEstimate.at, now]);
  const estimate = liveVerdict
    ? {
        ...sampleEstimate,
        at: Date.parse(liveVerdict.recommended.departAt),
        drive: liveVerdict.recommended.driveMinutes,
      }
    : sampleEstimate;
  const matchingDeparture = savedTripMatches ? saved.departure : null;
  const departure =
    matchingDeparture?.confirmed ||
    (matchingDeparture && matchingDeparture.at > now)
      ? matchingDeparture
      : {
          ...estimate,
          reminder:
            matchingDeparture?.reminder ?? saved.preferences.reminderLead,
        };
  const reminderAt =
    !welcome &&
    departure.confirmed &&
    saved.preferences.departure &&
    REMINDER_LEADS.includes(departure.reminder)
      ? departure.at
      : undefined;
  const reminderDrive = reminderAt ? departure.drive : undefined;
  const reminderLead = reminderAt ? departure.reminder : undefined;
  useEffect(() => {
    if (expoDashboard) {
      sendDashboardMessage({
        type: 'reminder',
        departure:
          reminderAt &&
          reminderDrive !== undefined &&
          reminderLead !== undefined
            ? { at: reminderAt, drive: reminderDrive, lead: reminderLead }
            : undefined,
      });
    }
  }, [reminderAt, reminderDrive, reminderLead]);
  useEffect(() => {
    const showError = (event: Event) =>
      setToast((event as CustomEvent<string>).detail);
    window.addEventListener('dashboard-reminder-error', showError);
    return () =>
      window.removeEventListener('dashboard-reminder-error', showError);
  }, []);
  const previousRecommendation = useRef<{ key: string; at: number }>(undefined);
  useEffect(() => {
    if (!liveVerdict || liveVerdict.action === 'no_rush') {
      previousRecommendation.current = undefined;
      return;
    }
    const after = Date.parse(liveVerdict.recommended.departAt);
    const previous = previousRecommendation.current;
    previousRecommendation.current = { key: liveKey, at: after };
    if (
      !previous ||
      previous.key !== liveKey ||
      Math.abs(after - previous.at) < 600_000 ||
      !saved.preferences.traffic ||
      !matchingDeparture?.confirmed ||
      matchingDeparture.at !== previous.at
    ) {
      return;
    }
    const updated = {
      ...matchingDeparture,
      at: after,
      drive: liveVerdict.recommended.driveMinutes,
    };
    setSaved(current =>
      current.departure === matchingDeparture
        ? {
            ...current,
            departure: updated,
            notice: { before: matchingDeparture, after: updated },
          }
        : current,
    );
    if (
      expoDashboard &&
      saved.preferences.departure &&
      REMINDER_LEADS.includes(matchingDeparture.reminder)
    ) {
      sendDashboardMessage({
        type: 'departure-change',
        before: previous.at,
        after,
      });
    }
  }, [
    liveKey,
    liveVerdict,
    matchingDeparture,
    saved.preferences.departure,
    saved.preferences.traffic,
  ]);

  const validDeparture = departure.at > now;
  const minutes = Math.max(0, Math.ceil((departure.at - now) / 60000));
  const countdown =
    minutes >= 60
      ? `${Math.floor(minutes / 60)} hr${
          minutes % 60 ? ` ${minutes % 60} min` : ''
        }`
      : `${minutes} ${minutes === 1 ? 'minute' : 'minutes'}`;
  const changePreferences = (value: Partial<Preferences>) =>
    setSaved(current => ({
      ...current,
      preferences: { ...current.preferences, ...value },
    }));
  function navigate(nextTab: Tab) {
    setTab(nextTab);
    setPage('main');
    setPlaceDraft(null);
  }
  function editTrip(mode: 'quick' | 'schedule', value?: Trip) {
    setEditMode(mode);
    setDraft(
      value ?? {
        ...defaultTrip(),
        id: `trip-${Date.now()}`,
        name: '',
        date: selectedDate < today() ? today() : selectedDate,
      },
    );
    setPage('edit');
  }
  function saveTrip(event: FormEvent) {
    event.preventDefault();
    if (editMode === 'schedule') {
      const existing = saved.trips.find(item => item.id === draft.id);
      const viewedDate =
        tab === 'home' && trip.id === draft.id ? trip.date : selectedDate;
      const keepViewedDate =
        existing && matches(existing, viewedDate) && matches(draft, viewedDate);
      setSaved(current => ({
        ...current,
        recentTrips: rememberTrip(current.recentTrips, draft),
        trips: [
          ...current.trips.filter(item => item.id !== draft.id),
          { ...draft, name: draft.name || draft.to },
        ],
        departure: null,
        notice: null,
      }));
      if (keepViewedDate) {
        setSelectedDate(viewedDate);
      } else {
        const start =
          draft.repeat !== 'Once' && draft.date < today()
            ? today()
            : draft.date;
        const firstDate = Array.from({ length: 7 }, (_, index) =>
          addDays(start, index),
        ).find(date => matches(draft, date));
        setSelectedDate(firstDate ?? draft.date);
      }
      setTab('trips');
      setActiveScheduled(null);
      setShowQuick(false);
      setToast('Trip saved on this browser.');
    } else {
      setSaved(current => ({
        ...current,
        quick: { ...draft, id: 'quick', to: draft.to.trim() },
        recentTrips: rememberTrip(current.recentTrips, draft),
        recentDestinations: rememberDestination(
          current.recentDestinations,
          draft.to.trim(),
        ),
        departure: null,
        notice: null,
      }));
      setShowQuick(true);
      setActiveScheduled(null);
      setTab('home');
    }
    setPage('main');
  }
  function driveTo(place: Place) {
    const quick = { ...defaultTrip(), to: place.name };
    setSaved(current => ({
      ...current,
      quick,
      recentTrips: rememberTrip(current.recentTrips, quick),
      recentDestinations: rememberDestination(
        current.recentDestinations,
        place.name,
      ),
      departure: null,
      notice: null,
    }));
    setActiveScheduled(null);
    setShowQuick(true);
    navigate('home');
  }
  function openNewPlace() {
    setPlaceDraft({ id: `place-${Date.now()}`, name: '', address: '' });
  }
  function finishWelcome(event: FormEvent) {
    event.preventDefault();
    setSaved(current => ({
      ...current,
      welcomed: true,
      recentTrips: rememberTrip(current.recentTrips, current.quick),
      quick: { ...current.quick, date: today(), to: current.quick.to.trim() },
      recentDestinations: rememberDestination(
        current.recentDestinations,
        current.quick.to.trim(),
      ),
      departure: null,
      notice: null,
    }));
    setWelcome(false);
    setShowQuick(true);
    if (!livePreview) {
      setToast('Your sample departure is ready.');
    }
  }
  function selectDeparture(value: Departure) {
    if (value.at <= Date.now()) {
      setToast('That departure has passed. Choose a future time.');
      return;
    }
    setSaved(current => ({
      ...current,
      departure: { ...value, confirmed: true },
      departureTrip: livePreview ? liveKey : tripKey,
      notice: null,
    }));
    setPage('main');
    setTab('home');
    setToast(
      expoDashboard
        ? 'Departure confirmed.'
        : 'Departure confirmed. Reminder is simulated.',
    );
  }
  function simulateTraffic() {
    if (livePreview || !trip.to || !departure.confirmed || !validDeparture) {
      setToast('Confirm a future departure first to preview a traffic update.');
      return;
    }
    const after = {
      ...departure,
      at: Math.max(now + 60000, departure.at - 10 * 60000),
      drive: departure.drive + 10,
    };
    setSaved(current => ({
      ...current,
      departure: after,
      departureTrip: livePreview ? liveKey : tripKey,
      notice: { before: departure, after },
    }));
  }
  function undoUpdate() {
    if (saved.notice) {
      setSaved(current => ({
        ...current,
        departure: current.notice!.before,
        notice: null,
      }));
      setToast('Previous departure restored. Automatic updates stay on.');
    }
  }
  function openReminder() {
    setReminderDraft(departure.reminder);
    setReminderOpen(true);
  }
  const reminderLabel =
    !saved.preferences.departure || departure.reminder < 0
      ? 'Off'
      : departure.reminder === 0
      ? 'At departure'
      : `${departure.reminder} min before`;
  function alternatives() {
    if (livePreview) {
      return liveTrip?.response && liveVerdict
        ? departuresAround(
            liveTrip.response.slots,
            liveVerdict.recommended,
            4,
          ).map(slot => ({
            ...departure,
            at: Date.parse(slot.departAt),
            drive: slot.driveMinutes,
          }))
        : [];
    }
    return [-30, -15, 0, 15].map((offset, index) => {
      const drive = [58, 44, estimate.drive, 38][index];
      return { ...departure, at: estimate.at + offset * 60000, drive };
    });
  }
  function pageHeader(title: string, back: () => void = () => setPage('main')) {
    return (
      <header className="page-header">
        <button className="icon-button" aria-label="Back" onClick={back}>
          <Icon name="back" />
        </button>
        <h1>{title}</h1>
        <span className="header-spacer" />
      </header>
    );
  }
  function renderWelcome() {
    return (
      <div className="welcome-page">
        <div className="welcome-intro">
          <h1>
            Less traffic.
            <br />
            <span>Better timing.</span>
          </h1>
          <p>Find the right time to leave, with one clear recommendation.</p>
        </div>
        <div className="welcome-illustration">
          <RouteMap
            trip={saved.quick}
            onEdit={() => document.getElementById('welcome-to')?.focus()}
          />
        </div>
        <div className="welcome-actions">
          <form onSubmit={finishWelcome}>
            <PlaceField
              id="welcome-to"
              label="Where are you headed?"
              value={saved.quick.to}
              savedPlaces={saved.places}
              onChange={to =>
                setSaved(current => ({
                  ...current,
                  quick: { ...current.quick, to },
                }))
              }
            />
            <div className="quick-picks">
              {(saved.recentDestinations.length
                ? saved.recentDestinations
                : [
                    ...saved.places.slice(0, 2).map(place => place.name),
                    'Sacramento State',
                  ]
              ).map(place => (
                <button
                  key={place}
                  type="button"
                  onClick={() =>
                    setSaved(current => ({
                      ...current,
                      quick: { ...current.quick, to: place },
                    }))
                  }
                >
                  {place}
                </button>
              ))}
            </div>
            {saved.quick.to.trim() &&
              (welcomeArrival ? (
                <label className="arrival-input">
                  Arrive by{' '}
                  <input
                    type="time"
                    value={saved.quick.arrival}
                    onChange={event =>
                      setSaved(current => ({
                        ...current,
                        quick: {
                          ...current.quick,
                          arrival: event.target.value,
                        },
                      }))
                    }
                  />
                  <button
                    type="button"
                    className="text-button"
                    onClick={() => {
                      setWelcomeArrival(false);
                      setSaved(current => ({
                        ...current,
                        quick: { ...current.quick, arrival: '' },
                      }));
                    }}
                  >
                    Remove
                  </button>
                </label>
              ) : (
                <button
                  className="text-button arrival-add"
                  type="button"
                  onClick={() => setWelcomeArrival(true)}
                >
                  + Add an arrival time <span>Optional</span>
                </button>
              ))}
            <button
              className="primary"
              type="submit"
              disabled={!saved.quick.to.trim()}
            >
              Find my best time <Icon name="arrow" size={18} />
            </button>
          </form>
          <button
            className="welcome-skip text-button"
            onClick={() => {
              setWelcome(false);
              setSaved(current => ({ ...current, welcomed: true }));
            }}
          >
            Continue as guest
          </button>
          {expoDashboard && (
            <div className="welcome-account-actions">
              <button
                type="button"
                className="text-button"
                onClick={() =>
                  sendDashboardMessage({ type: 'account', create: true })
                }
              >
                Create an account
              </button>
              <button
                type="button"
                className="text-button"
                onClick={() => sendDashboardMessage({ type: 'account' })}
              >
                Sign in
              </button>
            </div>
          )}
        </div>
      </div>
    );
  }
  function renderHome() {
    return (
      <div className="home-dashboard">
        <header className="home-header">
          <h1>{trip.id === 'quick' ? 'Departure planner' : trip.name}</h1>
          <p>
            {parseDate(trip.date).toLocaleDateString([], {
              weekday: 'long',
              month: 'short',
              day: 'numeric',
            })}
          </p>
        </header>
        <div className="home-content">
          {!trip.to ? (
            <section className="card empty-home">
              <span className="empty-symbol">
                <Icon name="pin" size={26} />
              </span>
              <h2>Where to next?</h2>
              <p>Choose a destination. We’ll find a better time to leave.</p>
              <button
                className="primary"
                onClick={() => editTrip('quick', saved.quick)}
              >
                Plan a quick drive <Icon name="arrow" size={18} />
              </button>
              <button
                className="text-button centered"
                onClick={() => editTrip('schedule')}
              >
                Schedule a future trip
              </button>
            </section>
          ) : livePreview &&
            (!liveVerdict || liveVerdict.action === 'no_rush') ? (
            <section className="card empty-home" role="status">
              <h2>
                {liveTrip?.error
                  ? 'Trip estimate unavailable'
                  : liveVerdict
                  ? 'No need to leave yet'
                  : 'Checking traffic…'}
              </h2>
              <p>
                {liveTrip?.error ??
                  liveVerdict?.reason ??
                  'Getting a live departure estimate.'}
              </p>
              {liveTrip?.error && (
                <>
                  <button
                    className="primary"
                    onClick={() => {
                      retryLocation.current = Boolean(liveTrip.locationError);
                      setRetry(value => value + 1);
                    }}
                  >
                    Try again
                  </button>
                  <button
                    className="text-button"
                    onClick={() =>
                      editTrip(trip.id === 'quick' ? 'quick' : 'schedule', trip)
                    }
                  >
                    {liveTrip.locationError
                      ? 'Choose a starting address'
                      : 'Edit trip'}
                  </button>
                </>
              )}
            </section>
          ) : (
            <>
              {trafficNotice && (
                <aside className="traffic-notice" role="status">
                  <span className="notice-icon">
                    <Icon name="car" size={20} />
                  </span>
                  <div>
                    <strong>Departure time changed</strong>
                    <p>Departure moved to {time(trafficNotice.after.at)}.</p>
                  </div>
                  <button onClick={undoUpdate}>Undo</button>
                </aside>
              )}
              <section
                className={`card departure-card ${
                  departure.confirmed ? 'confirmed' : ''
                }`}
              >
                <div className="card-kicker">
                  <span className="kicker-icon">
                    <Icon
                      name={departure.confirmed ? 'check' : 'clock'}
                      size={15}
                    />
                  </span>
                  {departure.confirmed
                    ? 'YOUR DEPARTURE IS SET'
                    : 'YOUR BEST TIME TO LEAVE'}
                </div>
                <h2>
                  {departure.confirmed ? (
                    minutes === 0 ? (
                      'Time to head out'
                    ) : (
                      <>
                        Leaving in
                        <br />
                        <span>{countdown}</span>
                      </>
                    )
                  ) : liveVerdict?.action === 'leave_now' ? (
                    'Leave now'
                  ) : (
                    <>
                      Leave at
                      <br />
                      <span>{time(departure.at)}</span>
                    </>
                  )}
                </h2>
                <p className="departure-reason">
                  {departure.confirmed
                    ? `${time(departure.at)} departure · You’re all set.`
                    : liveVerdict?.reason ??
                      'Shortest estimated drive among the sample departures.'}
                </p>
                {trip.arrival &&
                  departure.at + departure.drive * 60000 > arrivalAt(trip) && (
                    <p className="arrival-warning">
                      This departure is estimated to miss your{' '}
                      {time(arrivalAt(trip))} arrival deadline.
                    </p>
                  )}
                <div className="trip-metrics">
                  <div>
                    <Icon name="car" size={20} />
                    <span>
                      <strong>{departure.drive} min</strong>
                      <small>Drive time</small>
                    </span>
                  </div>
                  <span className="metric-divider" />
                  <div>
                    <Icon name="pin" size={20} />
                    <span>
                      <strong>
                        {time(departure.at + departure.drive * 60000)}
                      </strong>
                      <small>Estimated arrival</small>
                    </span>
                  </div>
                </div>
                <div className="reminder-line">
                  <Icon name="bell" size={17} />
                  <span>
                    Reminder <strong>{reminderLabel}</strong>
                  </span>
                  <button className="text-button" onClick={openReminder}>
                    Edit
                  </button>
                </div>
                {departure.confirmed ? (
                  <button
                    className="secondary"
                    onClick={() => setPage('predictions')}
                  >
                    Change departure <Icon name="arrow" size={16} />
                  </button>
                ) : liveVerdict?.action === 'leave_now' ? null : (
                  <button
                    className="primary"
                    onClick={() => selectDeparture(departure)}
                  >
                    Confirm departure <Icon name="arrow" size={18} />
                  </button>
                )}
                <small className="demo-footnote">
                  {livePreview
                    ? `Backend estimate${
                        useDemoOrigin ? ' · Suisun City demo start' : ''
                      }${expoDashboard ? '' : ' · Reminder preview only'}`
                    : 'Sample estimate · Reminder preview only'}
                </small>
              </section>
              <section className="other-times">
                <div className="section-heading">
                  <h2>Other departure times</h2>
                  <span>Drive time</span>
                </div>
                <div className="time-list">
                  {alternatives()
                    .filter(
                      option => option.at !== departure.at && option.at > now,
                    )
                    .slice(0, 2)
                    .map(option => (
                      <button
                        className="time-option"
                        key={option.at}
                        onClick={() => {
                          setPage('predictions');
                        }}
                      >
                        <span>{time(option.at)}</span>
                        <span>
                          {option.drive} min <Icon name="chevron" size={14} />
                        </span>
                      </button>
                    ))}
                </div>
                <button
                  className="text-button predictions-link"
                  onClick={() => setPage('predictions')}
                >
                  See traffic predictions <Icon name="arrow" size={16} />
                </button>
                {livePreview && (
                  <button
                    className="text-button"
                    onClick={() => setRetry(value => value + 1)}
                  >
                    Refresh traffic
                  </button>
                )}
                {liveTrip?.error && (
                  <p className="subtle-note" role="status">
                    {liveTrip.error}
                  </p>
                )}
              </section>
              {trip.id === 'quick' && (
                <button
                  className="schedule-prompt"
                  onClick={() =>
                    editTrip('schedule', {
                      ...trip,
                      id: `trip-${Date.now()}`,
                      name: trip.to,
                      arrival: trip.arrival || '09:00',
                    })
                  }
                >
                  <span className="schedule-icon">
                    <Icon name="calendar" />
                  </span>
                  <span>
                    <strong>Making this drive again?</strong>
                    <small>Plan it ahead in Trips.</small>
                  </span>
                  <Icon name="plus" size={18} />
                </button>
              )}
            </>
          )}
        </div>
        <div className="home-route">
          <RouteMap
            trip={trip}
            onEdit={() => {
              const series = saved.trips.find(item => item.id === trip.id);
              editTrip(series ? 'schedule' : 'quick', series ?? saved.quick);
            }}
          />
          <section
            className="card home-saved-places"
            aria-labelledby="home-saved-title"
          >
            <div className="section-heading">
              <h2 id="home-saved-title">Saved places</h2>
              <button className="text-button" onClick={openNewPlace}>
                Add place
              </button>
            </div>
            {renderSavedPlaceRows()}
          </section>
        </div>
      </div>
    );
  }
  function renderTrips() {
    const monthView = calendarView === 'month';
    const selectedDay = parseDate(selectedDate);
    const firstDate = monthView
      ? `${selectedDate.slice(0, 7)}-01`
      : weekStart(selectedDate);
    const dates = Array.from(
      { length: monthView ? daysInMonth(selectedDay) : 7 },
      (_, index) => addDays(firstDate, index),
    );
    const moveCalendar = (direction: number) =>
      setSelectedDate(date =>
        monthView ? addMonths(date, direction) : addDays(date, 7 * direction),
      );
    const dayTrips = saved.trips
      .filter(item => matches(item, selectedDate))
      .sort((a, b) => a.arrival.localeCompare(b.arrival));
    return (
      <div className="interior-page">
        <header className="large-header">
          <div>
            <h1>Trips</h1>
            <button
              className="add-button"
              aria-label="Add trip"
              onClick={() => editTrip('schedule')}
            >
              <Icon name="plus" />
            </button>
          </div>
        </header>
        <div
          className="segmented calendar-views"
          role="group"
          aria-label="Calendar view"
        >
          {(['week', 'month'] as const).map(view => (
            <button
              key={view}
              aria-pressed={calendarView === view}
              className={calendarView === view ? 'selected' : ''}
              onClick={() => setCalendarView(view)}
            >
              {view === 'week' ? 'Week' : 'Month'}
            </button>
          ))}
        </div>
        <div className="calendar-heading">
          <button
            className="icon-button"
            aria-label={`Previous ${calendarView}`}
            onClick={() => moveCalendar(-1)}
          >
            <Icon name="back" size={17} />
          </button>
          <strong aria-live="polite">
            {selectedDay.toLocaleDateString([], {
              month: 'long',
              year: 'numeric',
            })}
          </strong>
          <button
            className="icon-button"
            aria-label={`Next ${calendarView}`}
            onClick={() => moveCalendar(1)}
          >
            <Icon name="chevron" size={17} />
          </button>
        </div>
        <div className={`calendar-strip${monthView ? ' calendar-month' : ''}`}>
          {monthView &&
            ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'].map(day => (
              <small key={day} className="calendar-weekday" aria-hidden="true">
                {day}
              </small>
            ))}
          {dates.map((date, index) => {
            const trips = saved.trips.filter(item => matches(item, date));
            const colors = new Set(
              trips.map(item => item.color ?? defaultTripColor),
            );
            return (
              <button
                key={date}
                style={
                  monthView && index === 0
                    ? { gridColumnStart: parseDate(date).getDay() + 1 }
                    : undefined
                }
                aria-pressed={selectedDate === date}
                aria-label={parseDate(date).toLocaleDateString([], {
                  weekday: 'long',
                  month: 'long',
                  day: 'numeric',
                })}
                aria-describedby={
                  trips.length ? `trip-count-${date}` : undefined
                }
                onClick={() => setSelectedDate(date)}
              >
                {!monthView && (
                  <small>
                    {parseDate(date).toLocaleDateString([], {
                      weekday: 'short',
                    })}
                  </small>
                )}
                <strong>{parseDate(date).getDate()}</strong>
                <span className="trip-markers" aria-hidden="true">
                  {[...colors].map(color => (
                    <span
                      key={color}
                      style={{ backgroundColor: tripColors[color] }}
                    />
                  ))}
                </span>
                <span className="calendar-trip-count" id={`trip-count-${date}`}>
                  {trips.length > 0
                    ? `${trips.length} ${trips.length === 1 ? 'trip' : 'trips'}`
                    : ''}
                </span>
              </button>
            );
          })}
        </div>
        <div className="day-heading">
          <h2>
            {selectedDate === today()
              ? 'Today'
              : parseDate(selectedDate).toLocaleDateString([], {
                  weekday: 'long',
                  month: 'short',
                  day: 'numeric',
                })}
          </h2>
          <button
            className="text-button"
            onClick={() => setSelectedDate(today())}
          >
            Today
          </button>
        </div>
        {dayTrips.length ? (
          dayTrips.map(item => (
            <article className="card scheduled-card" key={item.id}>
              <div className="scheduled-top">
                <span
                  className="schedule-icon trip-color-icon"
                  style={{
                    backgroundColor: tripColors[item.color ?? defaultTripColor],
                  }}
                >
                  <Icon name="calendar" size={20} />
                </span>
                <div>
                  <h3>{item.name}</h3>
                  <p>
                    {item.from} → {item.to}
                  </p>
                </div>
                <button
                  className="text-button"
                  onClick={() => editTrip('schedule', item)}
                  aria-label={`Edit ${item.name}`}
                >
                  Edit
                </button>
              </div>
              <div className="scheduled-time">
                <span>
                  Arrive by{' '}
                  <strong>{time(arrivalAt(item, selectedDate))}</strong>
                </span>
                <span className="repeat-tag">
                  {item.repeat === 'Once'
                    ? 'One time'
                    : item.repeat === 'Weekdays'
                    ? 'Mon–Fri'
                    : 'Custom repeat'}
                </span>
              </div>
              <button
                className="secondary"
                onClick={() => {
                  setActiveScheduled({ id: item.id, date: selectedDate });
                  setShowQuick(false);
                  setSaved(current => ({
                    ...current,
                    departure: null,
                    notice: null,
                  }));
                  setTab('home');
                }}
              >
                See departure <Icon name="arrow" size={16} />
              </button>
            </article>
          ))
        ) : (
          <div className="empty-trips">
            <span className="empty-symbol">
              <Icon name="calendar" size={30} />
            </span>
            <h2>A little room in your day.</h2>
            <p>
              No drives planned for this date.
              <br />
              Add one and leave the timing to us.
            </p>
            <button className="primary" onClick={() => editTrip('schedule')}>
              Plan a trip <Icon name="plus" size={17} />
            </button>
          </div>
        )}
        <p className="subtle-note">Trips are saved only in this browser.</p>
      </div>
    );
  }
  function renderSettings() {
    return (
      <div className="interior-page settings-page">
        <header className="large-header">
          <h1>Settings</h1>
          <p>A few preferences. A smoother routine.</p>
        </header>
        <Section>
          {expoDashboard && (
            <Row
              title="Account"
              detail="Create an account or sign in"
              icon="person"
              onClick={() => sendDashboardMessage({ type: 'account' })}
            />
          )}

          <Row
            title="Saved places"
            detail={`${saved.places.length} saved places`}
            icon="pin"
            onClick={() => setPage('places')}
          />
          <Row
            title="Alerts & reminders"
            detail="Departure and traffic preferences"
            icon="bell"
            onClick={() => setPage('alerts')}
          />
        </Section>
        <Section label="APPEARANCE">
          <div className="segmented">
            {(['system', 'light', 'dark'] as const).map(value => (
              <button
                key={value}
                aria-pressed={saved.preferences.theme === value}
                className={saved.preferences.theme === value ? 'selected' : ''}
                onClick={() => changePreferences({ theme: value })}
              >
                {value === 'system'
                  ? 'Device'
                  : value === 'light'
                  ? 'Light'
                  : 'Dark'}
              </button>
            ))}
          </div>
        </Section>
        <Section label="HOME OPENS TO">
          {(
            [
              {
                value: 'next',
                title: 'Next scheduled trip',
                detail: 'Have your next departure ready.',
              },
              {
                value: 'quick',
                title: 'Quick trip planning',
                detail: 'Start with somewhere new.',
              },
            ] as const
          ).map(item => (
            <button
              className="choice-row"
              key={item.value}
              aria-pressed={saved.preferences.home === item.value}
              onClick={() => {
                changePreferences({ home: item.value });
                setShowQuick(false);
                setActiveScheduled(null);
                setSaved(current => ({
                  ...current,
                  departure: null,
                  notice: null,
                }));
              }}
            >
              <span>
                <strong>{item.title}</strong>
                <small>{item.detail}</small>
              </span>
              <span
                className={`radio ${
                  saved.preferences.home === item.value ? 'checked' : ''
                }`}
              />
            </button>
          ))}
        </Section>
        <p className="subtle-note">
          No upcoming trip? Home opens to quick planning.
        </p>
        <Section label="ABOUT THIS PREVIEW">
          <div className="about-preview">
            <span className="demo-tag">LOCAL PROTOTYPE</span>
            <p>
              {expoDashboard
                ? 'Live traffic estimates and device reminders. Routes are schematic.'
                : livePreview
                ? 'Live traffic estimates. Routes are schematic and reminders are simulated.'
                : 'Sample maps, drive times, and reminders.'}
            </p>
            <button
              className="text-button"
              onClick={() => {
                setWelcome(true);
                setWelcomeArrival(false);
                setPage('main');
                setTab('home');
              }}
            >
              Replay quick start <Icon name="arrow" size={14} />
            </button>
          </div>
        </Section>
      </div>
    );
  }
  function renderEditor() {
    const existing = saved.trips.find(item => item.id === draft.id);
    const minDate =
      existing && existing.date < today() ? existing.date : today();
    return (
      <div className="editor-page">
        {pageHeader(
          editMode === 'schedule'
            ? existing
              ? 'Edit trip'
              : 'New trip'
            : 'Edit drive',
        )}
        <form onSubmit={saveTrip}>
          <p className="form-intro">
            {editMode === 'schedule'
              ? 'Make a plan. We’ll help with the timing.'
              : 'A new destination, a better departure.'}
          </p>
          {saved.recentTrips.length > 0 && (
            <Section label="Recent trips">
              {saved.recentTrips.map(({ from, to }) => (
                <Row
                  key={JSON.stringify([from, to])}
                  title={to}
                  detail={`From ${from}`}
                  icon="clock"
                  onClick={() =>
                    setDraft(current => ({ ...current, from, to }))
                  }
                />
              ))}
            </Section>
          )}
          {editMode === 'schedule' && (
            <label>
              Trip name <span>Optional</span>
              <input
                value={draft.name}
                placeholder="Work, dinner, a day out…"
                onChange={event =>
                  setDraft(current => ({
                    ...current,
                    name: event.target.value,
                  }))
                }
              />
            </label>
          )}
          <div className="form-group">
            <PlaceField
              label="From"
              value={draft.from}
              onChange={from => setDraft(current => ({ ...current, from }))}
            />
            {draft.from !== CURRENT_LOCATION && (
              <button
                className="text-button use-current-location"
                type="button"
                onClick={() =>
                  setDraft(current => ({ ...current, from: CURRENT_LOCATION }))
                }
              >
                {livePreview && !expoDashboard
                  ? 'Use Suisun City demo start'
                  : 'Use current location'}
              </button>
            )}
            <PlaceField
              label="To"
              value={draft.to}
              savedPlaces={saved.places}
              autoFocus={!draft.to}
              onChange={to => setDraft(current => ({ ...current, to }))}
            />
          </div>
          <button
            className="text-button swap-route"
            type="button"
            disabled={
              !draft.from.trim() ||
              !draft.to.trim() ||
              draft.from === 'Current location'
            }
            onClick={() =>
              setDraft(current => ({
                ...current,
                from: current.to,
                to: current.from,
              }))
            }
          >
            Swap start and destination
          </button>
          <div className="form-pair">
            <label>
              {editMode === 'schedule' && draft.repeat !== 'Once'
                ? 'Start date'
                : 'Date'}
              <input
                required
                type="date"
                min={minDate}
                value={draft.date}
                onChange={event =>
                  setDraft(current => ({
                    ...current,
                    date: event.target.value,
                  }))
                }
              />
            </label>
            <label>
              Arrive by <span>{editMode === 'quick' ? 'Optional' : ''}</span>
              <input
                required={editMode === 'schedule'}
                type="time"
                value={draft.arrival}
                onChange={event =>
                  setDraft(current => ({
                    ...current,
                    arrival: event.target.value,
                  }))
                }
              />
            </label>
          </div>
          {editMode === 'schedule' && (
            <fieldset>
              <legend>Repeat</legend>
              <div className="segmented">
                {(['Once', 'Weekdays', 'Custom'] as const).map(value => (
                  <button
                    key={value}
                    type="button"
                    aria-pressed={draft.repeat === value}
                    className={draft.repeat === value ? 'selected' : ''}
                    onClick={() =>
                      setDraft(current => ({ ...current, repeat: value }))
                    }
                  >
                    {value}
                  </button>
                ))}
              </div>
              {draft.repeat === 'Weekdays' && (
                <p className="subtle-note">Repeats Monday through Friday.</p>
              )}
              {draft.repeat === 'Custom' && (
                <div className="custom-days">
                  {['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'].map(
                    (day, index) => (
                      <button
                        key={day}
                        type="button"
                        aria-label={day}
                        aria-pressed={draft.days.includes(index)}
                        onClick={() =>
                          setDraft(current => ({
                            ...current,
                            days: current.days.includes(index)
                              ? current.days.filter(value => value !== index)
                              : [...current.days, index],
                          }))
                        }
                      >
                        {day.slice(0, 1)}
                      </button>
                    ),
                  )}
                </div>
              )}
            </fieldset>
          )}
          {editMode === 'schedule' && (
            <fieldset>
              <legend>Trip color</legend>
              <div className="trip-color-options">
                {(Object.keys(tripColors) as TripColor[]).map(color => (
                  <label key={color}>
                    <input
                      type="radio"
                      name="trip-color"
                      checked={(draft.color ?? defaultTripColor) === color}
                      onChange={() =>
                        setDraft(current => ({ ...current, color }))
                      }
                    />
                    <span
                      className="trip-color-swatch"
                      style={{ backgroundColor: tripColors[color] }}
                      aria-hidden="true"
                    />
                    {color}
                  </label>
                ))}
              </div>
            </fieldset>
          )}
          <div className="form-summary">
            <Icon name="clock" size={18} />
            <p>
              {editMode === 'schedule'
                ? livePreview
                  ? 'Your departure is based on the arrival time you choose.'
                  : 'Your departure is based on the arrival time you choose. Drive times in this preview are simulated.'
                : 'Your arrival deadline helps us find a departure that fits. Leave it blank if your time is flexible.'}
            </p>
          </div>
          <button
            className="primary"
            type="submit"
            disabled={draft.repeat === 'Custom' && draft.days.length === 0}
          >
            {editMode === 'schedule' ? 'Save trip' : 'Find my best time'}
            <Icon name="check" size={18} />
          </button>
          {existing && (
            <button
              className="danger-button"
              type="button"
              onClick={() => {
                setSaved(current => ({
                  ...current,
                  trips: current.trips.filter(item => item.id !== draft.id),
                  departure: null,
                  notice: null,
                }));
                setActiveScheduled(null);
                setTab('trips');
                setPage('main');
                setToast('Trip deleted.');
              }}
            >
              Delete trip
            </button>
          )}
        </form>
      </div>
    );
  }
  function renderPredictions() {
    const options = alternatives();
    const driveTimes = options.map(option => option.drive);
    const min = Math.min(...driveTimes);
    const range = Math.max(1, Math.max(...driveTimes) - min);
    const points = options.map((option, index) => ({
      x: 35 + index * 80,
      y: livePreview
        ? 100 - (75 * (option.drive - min)) / range
        : [25, 57, 83, 75][index],
    }));
    const line = points
      .map(({ x, y }, index) => `${index ? 'L' : 'M'}${x} ${y}`)
      .join(' ');
    return (
      <div className="predictions-page">
        {pageHeader('Choose a departure')}
        <div className="page-padding">
          <p className="page-description">
            {trip.from} → {trip.to}
            <br />
            {livePreview
              ? 'Backend traffic estimates for your drive.'
              : 'Sample traffic estimates for your drive.'}
          </p>
          <div className="prediction-columns">
            <span>Departure</span>
            <span>Drive</span>
            <span>Arrival</span>
          </div>
          <div className="prediction-list">
            {options.map(option => (
              <button
                key={option.at}
                className={`prediction-row ${
                  option.at === estimate.at ? 'recommended' : ''
                }`}
                disabled={option.at <= now}
                onClick={() => selectDeparture(option)}
              >
                <span>
                  <strong>{time(option.at)}</strong>
                  {(option.at <= now ||
                    option.at === estimate.at ||
                    (trip.arrival &&
                      option.at + option.drive * 60000 > arrivalAt(trip))) && (
                    <small>
                      {option.at === estimate.at
                        ? 'Recommended'
                        : option.at <= now
                        ? 'Already passed'
                        : 'After deadline'}
                    </small>
                  )}
                </span>
                <strong>{option.drive} min</strong>
                <span>
                  {time(option.at + option.drive * 60000)}
                  <Icon name="chevron" size={13} />
                </span>
              </button>
            ))}
          </div>
          <div className="prediction-reminder">
            <Icon name="bell" size={18} />
            <span>Reminder: {reminderLabel}</span>
            <button className="text-button" onClick={openReminder}>
              Edit
            </button>
          </div>
          <button
            className="secondary chart-toggle"
            aria-expanded={chart}
            onClick={() => setChart(value => !value)}
          >
            {chart ? 'Hide' : 'Show'} traffic chart{' '}
            <Icon name="layers" size={17} />
          </button>
          {chart && (
            <div className="traffic-chart">
              <p>
                Estimated drive time <span>minutes</span>
              </p>
              <svg
                viewBox="0 0 320 160"
                role="img"
                aria-label={`Recommended departure at ${time(
                  estimate.at,
                )}. Drive times in minutes: ${driveTimes.join(', ')}`}
              >
                <path
                  d="M30 20v110h265M30 70h265M30 20h265"
                  stroke="var(--border)"
                  fill="none"
                />
                <path d={line && `${line}V130H35Z`} fill="var(--blue-soft)" />
                <path
                  d={line}
                  stroke="var(--blue)"
                  strokeWidth="3"
                  fill="none"
                />
                {options.map((option, index) => (
                  <g key={option.at}>
                    <circle
                      cx={points[index].x}
                      cy={points[index].y}
                      r={option.at === estimate.at ? 7 : 5}
                      fill="var(--blue)"
                      stroke={
                        option.at === estimate.at ? 'currentColor' : undefined
                      }
                      strokeWidth={option.at === estimate.at ? 2 : undefined}
                    />
                    <text
                      x={points[index].x}
                      y="149"
                      textAnchor="middle"
                      fontWeight={option.at === estimate.at ? 700 : undefined}
                    >
                      {time(option.at)}
                    </text>
                    <text
                      x={points[index].x}
                      y={points[index].y - 10}
                      textAnchor="middle"
                    >
                      {option.drive}
                    </text>
                  </g>
                ))}
              </svg>
            </div>
          )}
          <p className="subtle-note">
            Tap a time to confirm it. You can change your departure or reminder
            anytime.
          </p>
        </div>
      </div>
    );
  }
  function renderSavedPlaceRows() {
    return saved.places.map(place => (
      <div className="saved-place-row" key={place.id}>
        <button className="saved-place-drive" onClick={() => driveTo(place)}>
          <Icon name="pin" size={17} />
          <span>
            <strong>Drive to {place.name}</strong>
            <small>{place.address}</small>
          </span>
        </button>
        <button
          className="text-button"
          aria-label={`Edit saved place ${place.name}`}
          onClick={() => setPlaceDraft(place)}
        >
          Edit
        </button>
      </div>
    ));
  }
  function renderPlaces() {
    return (
      <div>
        {pageHeader('Saved places')}
        <div className="page-padding">
          <Section>
            {renderSavedPlaceRows()}
            <Row title="Add a place" icon="plus" onClick={openNewPlace} />
          </Section>
        </div>
      </div>
    );
  }
  function renderAlerts() {
    return (
      <div>
        {pageHeader('Alerts & reminders')}
        <div className="page-padding">
          <span className="eyebrow">A HEADS-UP, WHEN IT HELPS</span>
          <h2>Stay one step ahead.</h2>
          <Section>
            <Toggle
              title="Departure reminders"
              description="A nudge before it’s time to go."
              value={saved.preferences.departure}
              onChange={() =>
                setSaved(current => ({
                  ...current,
                  preferences: {
                    ...current.preferences,
                    departure: !current.preferences.departure,
                  },
                  departure:
                    current.preferences.departure && current.departure
                      ? { ...current.departure, reminder: -1 }
                      : current.departure,
                }))
              }
            />
            <Toggle
              title="Traffic updates"
              description="Know when conditions change."
              value={saved.preferences.traffic}
              onChange={() =>
                changePreferences({ traffic: !saved.preferences.traffic })
              }
            />
            <Toggle
              title="Delay alerts"
              description="Save your preference for future delay notifications."
              value={saved.preferences.delay}
              onChange={() =>
                changePreferences({ delay: !saved.preferences.delay })
              }
            />
          </Section>
          {saved.preferences.departure && (
            <Section label="REMIND ME BEFORE DEPARTURE">
              <div className="segmented">
                {REMINDER_LEADS.map(lead => (
                  <button
                    key={lead}
                    aria-pressed={saved.preferences.reminderLead === lead}
                    className={
                      saved.preferences.reminderLead === lead ? 'selected' : ''
                    }
                    onClick={() =>
                      setSaved(current => ({
                        ...current,
                        preferences: {
                          ...current.preferences,
                          reminderLead: lead,
                        },
                        departure:
                          current.departure && current.departure.reminder >= 0
                            ? { ...current.departure, reminder: lead }
                            : current.departure,
                      }))
                    }
                  >
                    {lead} min
                  </button>
                ))}
              </div>
            </Section>
          )}
          {!livePreview && (
            <Section label="AUTOMATIC DEPARTURE UPDATES">
              <div className="about-preview">
                <span className="auto-label">
                  <Icon name="check" size={16} /> Always on for confirmed
                  departures
                </span>
                <p>
                  When sample traffic changes, the departure and reminder move
                  together. Undo restores the previous time; future updates
                  remain on.
                </p>
                <button className="secondary" onClick={simulateTraffic}>
                  Preview a traffic update <Icon name="arrow" size={16} />
                </button>
              </div>
            </Section>
          )}
          <p className="subtle-note">
            {expoDashboard
              ? 'Departure reminders and traffic updates use device notifications.'
              : 'This browser preview simulates notifications.'}
          </p>
        </div>
      </div>
    );
  }
  return (
    <div className={`prototype-workspace ${dark ? 'dark-preview' : ''}`}>
      <header className="preview-toolbar" inert={modalOpen}>
        <a
          href={
            expoDashboard ? '/?live=1&expo=1' : livePreview ? '/?live=1' : '/'
          }
          className="preview-wordmark"
        >
          <Icon name="car" size={18} /> Wait It Out{' '}
          <span>{livePreview ? 'Live preview' : 'Web demo'}</span>
        </a>
        <div className="preview-tools">
          <select
            aria-label="Preview layout"
            value={viewport}
            onChange={event =>
              setViewport(event.target.value as typeof viewport)
            }
          >
            <option value="responsive">Responsive</option>
            <option value="compact">Compact · 375</option>
            <option value="standard">Standard · 390</option>
            <option value="large">Large · 430</option>
          </select>
          {!livePreview && (
            <button onClick={simulateTraffic}>Simulate traffic</button>
          )}
          <button
            onClick={() => {
              setWelcomeArrival(Boolean(saved.quick.arrival));
              setWelcome(true);
            }}
          >
            First visit
          </button>
        </div>
      </header>
      <main
        className={`phone-shell ${viewport}${
          !welcome && page === 'main' ? ' has-nav' : ''
        }`}
        data-theme={dark ? 'dark' : 'light'}
      >
        <div className="status-bar" aria-hidden="true">
          <span>
            {new Date(now).toLocaleTimeString([], {
              hour: 'numeric',
              minute: '2-digit',
            })}
          </span>
          <div className="camera-pill" />
          <span className="status-symbols">
            ▮▮▮ <span>◔</span>
            <span className="battery" />
          </span>
        </div>
        <div
          inert={modalOpen}
          className={`phone-scroll ${welcome ? 'welcome-scroll' : ''}`}
          key={`${welcome}-${page}-${tab}`}
        >
          {welcome
            ? renderWelcome()
            : page === 'edit'
            ? renderEditor()
            : page === 'predictions'
            ? renderPredictions()
            : page === 'places'
            ? renderPlaces()
            : page === 'alerts'
            ? renderAlerts()
            : tab === 'home'
            ? renderHome()
            : tab === 'trips'
            ? renderTrips()
            : renderSettings()}
        </div>
        {!welcome && page === 'main' && (
          <nav
            inert={modalOpen}
            className="floating-nav"
            aria-label="Main navigation"
          >
            {(
              [
                { value: 'home', icon: 'home', label: 'Home' },
                { value: 'trips', icon: 'calendar', label: 'Trips' },
                { value: 'settings', icon: 'settings', label: 'Settings' },
              ] as const
            ).map(item => (
              <button
                key={item.value}
                className={tab === item.value ? 'active' : ''}
                aria-current={tab === item.value ? 'page' : undefined}
                onClick={() => navigate(item.value)}
              >
                <Icon name={item.icon} size={21} />
                <span>{item.label}</span>
              </button>
            ))}
          </nav>
        )}
        <div className="home-indicator" aria-hidden="true" />
        {toast && (
          <div className="toast" role="status">
            {toast}
          </div>
        )}
        {reminderOpen && (
          <div
            className="sheet-backdrop"
            onClick={() => setReminderOpen(false)}
          >
            <section
              className="bottom-sheet"
              role="dialog"
              aria-modal="true"
              aria-labelledby="reminder-title"
              onClick={event => event.stopPropagation()}
              onKeyDown={event => {
                if (event.key === 'Escape') {
                  setReminderOpen(false);
                }
              }}
            >
              <div className="sheet-handle" />
              <div className="sheet-title">
                <h2 id="reminder-title">Departure reminder</h2>
                <button
                  className="icon-button"
                  aria-label="Close reminder"
                  onClick={() => setReminderOpen(false)}
                  autoFocus
                >
                  <Icon name="close" size={19} />
                </button>
              </div>
              <p>A little nudge before you hit the road.</p>
              {[...REMINDER_LEADS, -1].map(value => (
                <label key={value} className="reminder-choice">
                  <span>
                    {value < 0
                      ? 'No reminder'
                      : value === 0
                      ? 'At departure'
                      : `${value} minutes before`}
                  </span>
                  <input
                    type="radio"
                    name="reminder"
                    checked={reminderDraft === value}
                    onChange={() => setReminderDraft(value)}
                  />
                </label>
              ))}
              <button
                className="primary"
                onClick={() => {
                  setSaved(current => ({
                    ...current,
                    departure: { ...departure, reminder: reminderDraft },
                    departureTrip: livePreview ? liveKey : tripKey,
                  }));
                  setReminderOpen(false);
                  setToast(
                    'Reminder preference saved. No real notification is sent.',
                  );
                }}
              >
                Save reminder <Icon name="check" size={17} />
              </button>
              <small className="demo-footnote">
                {expoDashboard
                  ? 'Uses device notifications'
                  : 'Browser preview · Simulated notification'}
              </small>
            </section>
          </div>
        )}
        {placeDraft && (
          <div className="sheet-backdrop">
            <form
              className="bottom-sheet place-sheet"
              role="dialog"
              aria-modal="true"
              aria-labelledby="place-title"
              onSubmit={event => {
                event.preventDefault();
                const name = placeDraft.name.trim();
                const address = placeDraft.address.trim();
                if (!name || !address) {
                  return;
                }
                const entry = { ...placeDraft, name, address };
                setSaved(current => ({
                  ...current,
                  places: current.places.some(item => item.id === entry.id)
                    ? current.places.map(item =>
                        item.id === entry.id ? entry : item,
                      )
                    : [...current.places, entry],
                }));
                setPlaceDraft(null);
              }}
            >
              <div className="sheet-handle" />
              <div className="sheet-title">
                <h2 id="place-title">Saved place</h2>
                <button
                  type="button"
                  className="icon-button"
                  aria-label="Close saved place"
                  onClick={() => setPlaceDraft(null)}
                >
                  <Icon name="close" size={19} />
                </button>
              </div>
              <label>
                Name
                <input
                  required
                  autoFocus
                  placeholder="Home, School, Work"
                  value={placeDraft.name}
                  onChange={event => {
                    const name = event.target.value;
                    event.currentTarget.setCustomValidity(
                      saved.places.some(
                        item =>
                          item.id !== placeDraft.id &&
                          item.name.toLowerCase() === name.trim().toLowerCase(),
                      )
                        ? 'A saved place already uses that name.'
                        : '',
                    );
                    setPlaceDraft(current => current && { ...current, name });
                  }}
                />
              </label>
              <PlaceField
                label="Address"
                value={placeDraft.address}
                onChange={address =>
                  setPlaceDraft(current => current && { ...current, address })
                }
              />
              <button
                className="primary"
                type="submit"
                disabled={!placeDraft.name.trim() || !placeDraft.address.trim()}
              >
                Save place <Icon name="check" size={17} />
              </button>
              {saved.places.some(item => item.id === placeDraft.id) && (
                <button
                  type="button"
                  className="danger-button"
                  onClick={() => {
                    setSaved(current => ({
                      ...current,
                      places: current.places.filter(
                        item => item.id !== placeDraft.id,
                      ),
                    }));
                    setPlaceDraft(null);
                  }}
                >
                  Remove place
                </button>
              )}
            </form>
          </div>
        )}
      </main>
      <footer className="studio-footer">
        {livePreview
          ? expoDashboard
            ? 'Backend traffic estimates · Schematic routes · Device reminders'
            : 'Backend traffic estimates · Schematic routes · Simulated reminders'
          : 'Sample locations, routes and traffic · Simulated reminders · Saved in this browser'}
      </footer>
    </div>
  );
}
