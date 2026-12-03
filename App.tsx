import { StatusBar } from 'expo-status-bar';
import { ReactElement, useCallback, useEffect, useMemo, useState } from 'react';
import {
  Linking,
  RefreshControl,
  ScrollView,
  StyleSheet,
  View,
} from 'react-native';
import {
  SafeAreaProvider,
  useSafeAreaInsets,
} from 'react-native-safe-area-context';
import { defaultBaseUrl } from './src/api/baseUrl';
import { DepartureOption, LatLng } from './src/api/types';
import { AccountService } from './src/auth/accounts';
import { defaultAccounts } from './src/auth/supabase';
import {
  AccountPanel,
  accountSummary,
  useAccount,
} from './src/components/AccountPanel';
import { EmptyState } from './src/components/EmptyState';
import { Notice } from './src/components/Notice';
import { PlaceSearchModal } from './src/components/PlaceSearchModal';
import { PreferencesPanel } from './src/components/PreferencesPanel';
import { ReminderSheet } from './src/components/ReminderSheet';
import { SavedPlaces } from './src/components/SavedPlaces';
import { Tab, TabBar, TAB_BAR_SPACE } from './src/components/TabBar';
import { ThemeOverride, useTheme } from './src/components/theme';
import { TimeLimits } from './src/components/TimeLimits';
import { TripCard } from './src/components/TripCard';
import { Card, PageHeader, Toast } from './src/components/ui';
import { WaitPlan } from './src/components/WaitPlan';
import { Welcome } from './src/components/Welcome';
import {
  NO_REMINDER,
  reminderChoiceLabel,
  useDeparture,
} from './src/hooks/useDeparture';
import { useFollowTraffic } from './src/hooks/useFollowTraffic';
import { useStored } from './src/hooks/useStored';
import { useTrip } from './src/hooks/useTrip';
import { useWelcome } from './src/hooks/useWelcome';
import { useVerdict, VerdictSource } from './src/hooks/useVerdict';
import {
  AppPreferences,
  DEFAULT_PREFERENCES,
  loadPreferences,
  savePreferences,
} from './src/lib/appPreferences';
import { dateKey, longDay, parseDateKey } from './src/lib/calendarDays';
import { resolveTime } from './src/lib/clockTime';
import { formatTime } from './src/lib/format';
import { DEFAULT_SETTINGS, VerdictSettings } from './src/lib/request';
import { summarizeSettings } from './src/lib/settingsSummary';
import {
  loadVerdictSettings,
  saveVerdictSettings,
} from './src/lib/verdictSettingsStorage';
import { allowLocationExplanationAgain } from './src/location/currentLocation';
import { LocationError } from './src/location/errors';
import {
  DEFAULT_ALERTS,
  loadAlertSettings,
  saveAlertSettings,
} from './src/notifications/alertSettings';
import { AlertsScreen } from './src/screens/AlertsScreen';
import { HomeScreen, Loading } from './src/screens/HomeScreen';
import { PredictionsScreen } from './src/screens/PredictionsScreen';
import { SettingsScreen } from './src/screens/SettingsScreen';
import { TripDraft, TripEditor } from './src/screens/TripEditor';
import { TripsScreen } from './src/screens/TripsScreen';
import {
  arrivalTime,
  DEFAULT_TRIP_COLOR,
  firstDay,
  happensOn,
  loadScheduledTrips,
  nextOccurrence,
  Occurrence,
  saveScheduledTrips,
  ScheduledTrip,
  WEEKDAYS,
} from './src/trip/scheduled';
import { Start, startLabel, swapped, Trip } from './src/trip/types';

interface Props {
  initialSource?: VerdictSource;
  previewOnboarding?: boolean;
  /** For tests. */
  baseUrl?: string;
  fetchFn?: typeof fetch;
  locate?: () => Promise<LatLng>;
  accounts?: AccountService;
}

/** Pages opened over a tab, with a back arrow. */
type Page =
  | 'main'
  | 'predictions'
  | 'trip'
  | 'places'
  | 'alerts'
  | 'account'
  | 'preferences';

const CLOCK_TICK_MS = 15_000;

const startKey = (start: Start): string =>
  start.kind === 'current'
    ? 'current'
    : `${start.place.lat},${start.place.lng}`;

function Screen({
  baseUrl = defaultBaseUrl(),
  fetchFn,
  locate,
  initialSource = 'live',
  previewOnboarding = false,
  accounts = defaultAccounts(),
  preferences,
  onPreferences,
}: Props & {
  preferences: AppPreferences;
  onPreferences: (value: AppPreferences) => void;
}) {
  const theme = useTheme();
  const insets = useSafeAreaInsets();
  const {
    trip,
    recents,
    recentTrips,
    savedPlaces,
    setSavedPlaces,
    ready,
    setFrom,
    setTo,
    swap,
  } = useTrip();
  const [source, setSource] = useState<VerdictSource>(initialSource);
  const { account } = useAccount(accounts);
  const [settings, setSettings, settingsReady] = useStored<VerdictSettings>(
    loadVerdictSettings,
    saveVerdictSettings,
    DEFAULT_SETTINGS,
  );
  const [alertSettings, setAlerts] = useStored(
    loadAlertSettings,
    saveAlertSettings,
    DEFAULT_ALERTS,
  );

  const {
    welcome,
    finish: finishWelcome,
    replay: replayWelcome,
  } = useWelcome(previewOnboarding);

  // Trips planned ahead.
  const [scheduled, setScheduled] = useStored<ScheduledTrip[]>(
    loadScheduledTrips,
    saveScheduledTrips,
    [],
  );

  const [now, setNow] = useState(() => new Date());
  useEffect(() => {
    const timer = setInterval(() => setNow(new Date()), CLOCK_TICK_MS);
    return () => clearInterval(timer);
  }, []);
  const today = dateKey(now);

  const [tab, setTab] = useState<Tab>('home');
  const [page, setPage] = useState<Page>('main');
  const [selectedDay, setSelectedDay] = useState(today);
  const [editing, setEditing] = useState<{
    draft: TripDraft;
    existing: boolean;
  }>();
  // A planned trip the user chose to see on Home, and whether they asked
  // for a quick drive instead of the next planned one.
  const [chosen, setChosen] = useState<{ id: string; day: string }>();
  const [quick, setQuick] = useState(false);
  const [picking, setPicking] = useState<'from' | 'to' | undefined>();
  const [reminderOpen, setReminderOpen] = useState(false);
  const [toast, setToast] = useState<string>();
  const clearToast = useCallback(() => setToast(undefined), []);
  // Where the phone last was, used to rank place search results.
  const [located, setLocated] = useState<LatLng | undefined>();

  // What Home shows: a planned trip the user picked, the next planned trip,
  // or the quick drive.
  const chosenTrip = chosen
    ? scheduled.find(
        item => item.id === chosen.id && happensOn(item, chosen.day),
      )
    : undefined;
  const occurrence: Occurrence | undefined = quick
    ? undefined
    : chosenTrip && chosen
    ? { trip: chosenTrip, day: chosen.day }
    : preferences.home === 'next'
    ? nextOccurrence(scheduled, now)
    : undefined;
  const homeTrip: Trip = occurrence
    ? { from: occurrence.trip.from, to: occurrence.trip.to }
    : trip;
  const occurrenceId = occurrence
    ? `${occurrence.trip.id}@${occurrence.day}`
    : undefined;
  const occurrenceArrival = occurrence
    ? JSON.stringify(arrivalTime(occurrence.trip, occurrence.day))
    : undefined;
  const homeSettings = useMemo<VerdictSettings>(
    () =>
      occurrenceArrival
        ? {
            ...settings,
            arriveBy: JSON.parse(occurrenceArrival),
            leaveAfter: undefined,
            leaveBy: undefined,
          }
        : settings,
    [settings, occurrenceArrival],
  );
  const tripKey = `${source}|${
    occurrenceId ??
    `quick|${startKey(homeTrip.from)}|${
      homeTrip.to ? `${homeTrip.to.lat},${homeTrip.to.lng}` : ''
    }`
  }`;

  const state = useVerdict({
    source,
    trip:
      source === 'live' && (welcome !== false || !settingsReady)
        ? { ...homeTrip, to: undefined }
        : homeTrip,
    settings: homeSettings,
    baseUrl,
    fetchFn,
    locate,
    onLocated: setLocated,
  });
  const { response, loading, error, updatedAt, change } = state;
  const near = trip.from.kind === 'place' ? trip.from.place : trip.to;
  const waitOrigin =
    homeTrip.from.kind === 'place' ? homeTrip.from.place : located;
  const live = source === 'live';
  const locationError = error instanceof LocationError ? error : undefined;

  const remindersOn = alertSettings.enabled;
  const defaultReminder = remindersOn ? alertSettings.lead : NO_REMINDER;
  const departures = useDeparture({
    tripKey,
    remindersOn,
    defaultLead: defaultReminder,
  });
  const { departure } = departures;

  // A confirmed recommended departure follows traffic, with Undo.
  const { moved, dismiss: dismissMoved } = useFollowTraffic({
    response,
    departure,
    move: departures.move,
    alerts: alertSettings,
    tripKey,
  });

  const openTab = (next: Tab) => {
    setTab(next);
    setPage('main');
  };
  const newTrip = (from?: Partial<TripDraft>) => {
    setEditing({
      existing: false,
      draft: {
        id: `trip-${Date.now()}`,
        name: '',
        from: { kind: 'current' },
        date: selectedDay < today ? today : selectedDay,
        arrival: { hour: 9, minute: 0 },
        repeat: 'once',
        days: WEEKDAYS,
        color: DEFAULT_TRIP_COLOR,
        ...from,
      },
    });
    setPage('trip');
  };
  const saveScheduled = (saved: ScheduledTrip) => {
    setScheduled(current => [
      ...current.filter(item => item.id !== saved.id),
      saved,
    ]);
    setSelectedDay(firstDay(saved, today));
    setTab('trips');
    setPage('main');
    setToast('Trip saved.');
  };
  const deleteScheduled = (id: string) => {
    setScheduled(current => current.filter(item => item.id !== id));
    if (chosen?.id === id) {
      setChosen(undefined);
    }
    setTab('trips');
    setPage('main');
    setToast('Trip deleted.');
  };
  const confirm = (option: DepartureOption, recommended: boolean) => {
    if (Date.parse(option.departAt) <= Date.now()) {
      setToast('That departure has passed. Choose a later time.');
      return;
    }
    departures.confirm(option, recommended);
    dismissMoved();
    setTab('home');
    setPage('main');
    setToast('Departure confirmed.');
  };

  const homeTitle = occurrence ? occurrence.trip.name : 'Departure planner';
  const homeDay = occurrence ? parseDateKey(occurrence.day) : now;

  const notices = (
    <>
      {!live ? (
        <Notice kind="info" title="Sample data">
          This is a made-up answer to show what the screen looks like. It is not
          live traffic, and it ignores the trip above.
        </Notice>
      ) : null}
      {moved ? (
        <Notice
          kind="update"
          title="Traffic has changed"
          actions={[
            {
              label: 'Undo',
              onPress: () => {
                departures.confirm(moved.before, false);
                dismissMoved();
                setToast('Previous departure restored.');
              },
            },
          ]}
        >
          {`Departure moved to ${formatTime(
            moved.after.departAt,
          )}. Your reminder moved too.`}
        </Notice>
      ) : change ? (
        <Notice kind="update" title="Advice changed">
          {change}
        </Notice>
      ) : null}
      {locationError ? (
        <Notice
          kind="error"
          title="Can't find your location"
          actions={[
            ...(locationError.problem === 'denied'
              ? [
                  {
                    label: 'Open Settings',
                    onPress: () => Linking.openSettings(),
                  },
                ]
              : []),
            {
              label: 'Choose a starting address',
              onPress: () => setPicking('from'),
            },
            {
              label: 'Try again',
              onPress: () => {
                allowLocationExplanationAgain();
                state.refresh();
              },
            },
          ]}
        >
          {locationError.message}
        </Notice>
      ) : error ? (
        <Notice
          kind="error"
          title={response ? 'Could not refresh' : 'Something went wrong'}
        >
          {response
            ? `${error.message} Showing the last answer.`
            : error.message}
        </Notice>
      ) : null}
    </>
  );

  const placeholder =
    !ready || welcome === undefined ? (
      <Loading text="" />
    ) : live && !homeTrip.to ? (
      <EmptyState
        onChooseDestination={() => setPicking('to')}
        onPick={place => {
          setQuick(true);
          setTo(place);
        }}
        onSchedule={() => newTrip()}
      />
    ) : loading && !error ? (
      <Loading
        text={
          state.locating
            ? 'Finding your location...'
            : 'Checking traffic for the next three hours...'
        }
      />
    ) : null;

  const route = (
    <>
      <TripCard
        fromLabel={startLabel(homeTrip.from)}
        fromIsCurrent={homeTrip.from.kind === 'current'}
        locating={state.locating}
        toLabel={homeTrip.to?.name}
        onPressFrom={() =>
          occurrence ? editScheduled(occurrence.trip) : setPicking('from')
        }
        onPressTo={() =>
          occurrence ? editScheduled(occurrence.trip) : setPicking('to')
        }
        onSwap={!occurrence && swapped(trip) ? swap : undefined}
        recentTrips={occurrence ? [] : recentTrips}
        onRecentTrip={recent => setTo(recent.to, recent.from)}
      />
      {occurrence ? null : (
        <TimeLimits
          leaveAfter={settings.leaveAfter}
          leaveBy={settings.leaveBy}
          arriveBy={settings.arriveBy}
          onChange={(field, time) =>
            setSettings(current => ({ ...current, [field]: time }))
          }
        />
      )}
      {ready ? (
        <SavedPlaces
          places={savedPlaces}
          onChange={setSavedPlaces}
          onStart={place => {
            setQuick(true);
            setTo(place, { kind: 'current' });
          }}
          recents={recents}
          baseUrl={baseUrl}
          near={near}
          fetchFn={fetchFn}
        />
      ) : null}
    </>
  );

  function editScheduled(item: ScheduledTrip) {
    setEditing({ draft: item, existing: true });
    setPage('trip');
  }

  const arriveBy = homeSettings.arriveBy
    ? resolveTime(homeSettings.arriveBy, now)
    : undefined;

  const showWelcome = ready && welcome === true && (previewOnboarding || live);
  let body: ReactElement;
  if (showWelcome) {
    body = (
      <Welcome
        onFinish={() => {
          finishWelcome();
          openTab('home');
        }}
        accounts={accounts}
      />
    );
  } else if (page === 'predictions' && response && homeTrip.to) {
    body = (
      <PredictionsScreen
        fromLabel={startLabel(homeTrip.from)}
        toLabel={homeTrip.to.name}
        response={response}
        confirmedAt={departure?.departAt}
        arriveBy={arriveBy}
        reminder={
          remindersOn
            ? reminderChoiceLabel(departure?.reminder ?? defaultReminder)
            : 'Off in Alerts'
        }
        now={now}
        onChoose={confirm}
        onEditReminder={() => setReminderOpen(true)}
        onBack={() => setPage('main')}
      />
    );
  } else if (page === 'trip' && editing) {
    body = (
      <TripEditor
        key={editing.draft.id}
        draft={editing.draft}
        existing={editing.existing}
        recentTrips={recentTrips}
        recents={recents}
        savedPlaces={savedPlaces}
        baseUrl={baseUrl}
        near={near}
        fetchFn={fetchFn}
        onSave={saveScheduled}
        onDelete={() => deleteScheduled(editing.draft.id)}
        onBack={() => setPage('main')}
      />
    );
  } else if (page === 'places') {
    body = (
      <>
        <PageHeader title="Saved places" onBack={() => setPage('main')} />
        <SavedPlaces
          places={savedPlaces}
          onChange={setSavedPlaces}
          onStart={place => {
            setQuick(true);
            setTo(place, { kind: 'current' });
            openTab('home');
          }}
          recents={recents}
          baseUrl={baseUrl}
          near={near}
          fetchFn={fetchFn}
        />
      </>
    );
  } else if (page === 'alerts') {
    body = (
      <AlertsScreen
        settings={alertSettings}
        onChange={setAlerts}
        onBack={() => setPage('main')}
      />
    );
  } else if (page === 'account') {
    body = (
      <>
        <PageHeader title="Account" onBack={() => setPage('main')} />
        <Card>
          <AccountPanel accounts={accounts} />
        </Card>
      </>
    );
  } else if (page === 'preferences') {
    body = (
      <>
        <PageHeader title="Trip preferences" onBack={() => setPage('main')} />
        <Card>
          <PreferencesPanel settings={settings} onChange={setSettings} />
        </Card>
      </>
    );
  } else if (tab === 'trips') {
    body = (
      <TripsScreen
        trips={scheduled}
        today={today}
        selected={selectedDay}
        onSelect={setSelectedDay}
        onAdd={() => newTrip()}
        onEdit={editScheduled}
        onSee={(item, day) => {
          setChosen({ id: item.id, day });
          setQuick(false);
          openTab('home');
        }}
      />
    );
  } else if (tab === 'settings') {
    body = (
      <SettingsScreen
        preferences={preferences}
        onPreferences={onPreferences}
        savedPlaceCount={savedPlaces.length}
        alertsSummary={
          alertSettings.enabled
            ? `Reminders ${alertSettings.lead} min before departure`
            : 'Reminders off'
        }
        accountSummary={accountSummary(accounts, account)}
        tripSummary={summarizeSettings(settings)}
        onOpen={setPage}
        source={source}
        onSource={setSource}
        onShowWelcome={() => {
          // The welcome only shows over live traffic.
          setSource('live');
          replayWelcome();
          openTab('home');
        }}
        baseUrl={baseUrl}
      />
    );
  } else {
    body = (
      <HomeScreen
        title={homeTitle}
        subtitle={longDay(homeDay)}
        onQuickDrive={
          occurrence
            ? () => {
                setChosen(undefined);
                setQuick(true);
              }
            : undefined
        }
        notices={notices}
        placeholder={placeholder}
        response={response}
        departure={departure}
        remindersOff={!remindersOn}
        defaultReminder={defaultReminder}
        reminderError={departures.error}
        now={now}
        onConfirm={option => confirm(option, true)}
        onChange={() => setPage('predictions')}
        onEditReminder={() => setReminderOpen(true)}
        updatedAt={updatedAt}
        live={live}
        refreshing={state.refreshing}
        onRefresh={state.refresh}
        waitPlan={
          response ? (
            <WaitPlan
              verdict={response.verdict}
              baseUrl={baseUrl}
              located={live ? waitOrigin : undefined}
              confirmedAt={departure?.departAt}
              now={now}
              fetchFn={fetchFn}
            />
          ) : null
        }
        onScheduleAgain={
          !occurrence && trip.to
            ? () =>
                newTrip({
                  name: trip.to!.name,
                  from: trip.from,
                  to: trip.to,
                  date: today,
                  arrival: settings.arriveBy
                    ? {
                        hour: settings.arriveBy.hour,
                        minute: settings.arriveBy.minute,
                      }
                    : { hour: 9, minute: 0 },
                })
            : undefined
        }
        route={route}
      />
    );
  }

  const showTabs = !(welcome === true && ready) && page === 'main';

  return (
    <View style={[styles.fill, { backgroundColor: theme.background }]}>
      <ScrollView
        key={`${tab}-${page}`}
        style={styles.fill}
        contentContainerStyle={[
          styles.content,
          showWelcome && styles.welcomeContent,
          {
            paddingTop: insets.top + 12,
            paddingBottom: insets.bottom + (showTabs ? TAB_BAR_SPACE : 0) + 32,
          },
        ]}
        keyboardShouldPersistTaps="handled"
        refreshControl={
          !showWelcome && tab === 'home' && page === 'main' ? (
            <RefreshControl
              refreshing={state.refreshing && !loading}
              onRefresh={state.refresh}
            />
          ) : undefined
        }
      >
        {body}
      </ScrollView>
      {showTabs ? <TabBar tab={tab} onChange={openTab} /> : null}
      <Toast message={toast} onDone={clearToast} />
      <ReminderSheet
        visible={reminderOpen}
        current={departure?.reminder ?? defaultReminder}
        onClose={() => setReminderOpen(false)}
        onSave={minutes => {
          departures.setReminder(minutes);
          setReminderOpen(false);
          setToast(
            minutes === NO_REMINDER
              ? 'Reminder turned off.'
              : 'Reminder saved.',
          );
        }}
      />
      <PlaceSearchModal
        visible={picking !== undefined}
        mode={picking ?? 'to'}
        onClose={() => setPicking(undefined)}
        onPick={place => {
          if (picking === 'from') {
            setFrom({ kind: 'place', place });
          } else {
            setQuick(true);
            setTo(place);
          }
          setPicking(undefined);
        }}
        onPickCurrent={() => {
          allowLocationExplanationAgain();
          setFrom({ kind: 'current' });
          setPicking(undefined);
        }}
        recents={recents}
        savedPlaces={picking === 'to' ? savedPlaces : undefined}
        baseUrl={baseUrl}
        near={near}
        fetchFn={fetchFn}
      />
    </View>
  );
}

function Themed(props: Props) {
  const [preferences, setPreferences] = useStored(
    loadPreferences,
    savePreferences,
    DEFAULT_PREFERENCES,
  );
  return (
    <ThemeOverride.Provider
      value={preferences.theme === 'system' ? undefined : preferences.theme}
    >
      <Bar />
      <Screen
        {...props}
        preferences={preferences}
        onPreferences={setPreferences}
      />
    </ThemeOverride.Provider>
  );
}

function Bar() {
  const theme = useTheme();
  return <StatusBar style={theme.dark ? 'light' : 'dark'} />;
}

export default function App(props: Props) {
  return (
    <SafeAreaProvider>
      <Themed {...props} />
    </SafeAreaProvider>
  );
}

const styles = StyleSheet.create({
  fill: { flex: 1 },
  content: { paddingHorizontal: 20 },
  welcomeContent: { flexGrow: 1 },
});
