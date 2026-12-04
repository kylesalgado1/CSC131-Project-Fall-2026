import { useState } from 'react';
import { Pressable, StyleSheet, Text, TextInput, View } from 'react-native';
import { LatLng, Place } from '../api/types';
import { SavedPlace } from '../trip/types';
import { PlaceSearchModal } from './PlaceSearchModal';
import { useTheme } from './theme';

interface Props {
  places: SavedPlace[];
  onChange: (places: SavedPlace[]) => void;
  onStart: (place: Place) => void;
  recents: Place[];
  baseUrl: string;
  near?: LatLng;
  fetchFn?: typeof fetch;
}

interface Draft {
  original?: SavedPlace;
  name: string;
  place?: Place;
}

export function SavedPlaces({
  places,
  onChange,
  onStart,
  recents,
  baseUrl,
  near,
  fetchFn,
}: Props) {
  const theme = useTheme();
  const [draft, setDraft] = useState<Draft>();
  const [picking, setPicking] = useState(false);
  const name = draft?.name.trim() ?? '';
  const duplicate = places.some(
    item =>
      item !== draft?.original &&
      item.name.toLowerCase() === name.toLowerCase(),
  );

  function save() {
    if (!draft?.place || !name || duplicate) {
      return;
    }
    const entry = { name, place: draft.place };
    onChange(
      draft.original
        ? places.map(item => (item === draft.original ? entry : item))
        : [...places, entry],
    );
    setDraft(undefined);
  }

  return (
    <View
      style={[
        styles.card,
        { backgroundColor: theme.card, borderColor: theme.border },
      ]}
    >
      <View style={styles.row}>
        <Text
          accessibilityRole="header"
          style={[styles.title, { color: theme.text }]}
        >
          Saved places
        </Text>
        {!draft ? (
          <Pressable
            accessibilityRole="button"
            style={styles.action}
            onPress={() => setDraft({ name: '' })}
          >
            <Text style={[styles.placeName, { color: theme.accent }]}>
              Add place
            </Text>
          </Pressable>
        ) : null}
      </View>
      {places.map(item => (
        <View
          key={item.name}
          style={[styles.row, styles.place, { borderTopColor: theme.border }]}
        >
          <Pressable
            accessibilityRole="button"
            accessibilityLabel={`Drive to ${item.name}`}
            onPress={() => {
              setDraft(undefined);
              onStart(item.place);
            }}
            style={[styles.action, styles.destination]}
          >
            <Text style={[styles.placeName, { color: theme.text }]}>
              {`Drive to ${item.name}`}
            </Text>
            <Text numberOfLines={2} style={{ color: theme.muted }}>
              {item.place.address}
            </Text>
          </Pressable>
          <Pressable
            accessibilityRole="button"
            accessibilityLabel={`Edit saved place ${item.name}`}
            style={styles.action}
            onPress={() => setDraft({ ...item, original: item })}
          >
            <Text style={{ color: theme.accent }}>Edit</Text>
          </Pressable>
        </View>
      ))}
      {draft ? (
        <View style={[styles.editor, { borderTopColor: theme.border }]}>
          <Text style={{ color: theme.text }}>Place name</Text>
          <TextInput
            accessibilityLabel="Place name"
            placeholder="Home, School, Work"
            placeholderTextColor={theme.muted}
            style={[
              styles.input,
              { borderColor: theme.border, color: theme.text },
            ]}
            value={draft.name}
            onChangeText={value => setDraft({ ...draft, name: value })}
          />
          <Pressable
            accessibilityRole="button"
            accessibilityLabel="Choose saved place address"
            style={[styles.input, styles.action, { borderColor: theme.border }]}
            onPress={() => setPicking(true)}
          >
            <Text style={{ color: theme.accent }}>
              {draft.place
                ? draft.place.address || draft.place.name
                : 'Choose an address'}
            </Text>
          </Pressable>
          {duplicate ? (
            <Text
              accessibilityLiveRegion="polite"
              style={{ color: theme.tone.late }}
            >
              A saved place already uses that name.
            </Text>
          ) : null}
          <View style={styles.actions}>
            <Pressable
              accessibilityRole="button"
              style={styles.action}
              onPress={() => setDraft(undefined)}
            >
              <Text style={{ color: theme.muted }}>Cancel edit</Text>
            </Pressable>
            {draft.original ? (
              <Pressable
                accessibilityRole="button"
                style={styles.action}
                onPress={() => {
                  onChange(places.filter(item => item !== draft.original));
                  setDraft(undefined);
                }}
              >
                <Text style={{ color: theme.tone.late }}>Delete place</Text>
              </Pressable>
            ) : null}
            <Pressable
              accessibilityRole="button"
              disabled={!name || !draft.place || duplicate}
              style={styles.action}
              onPress={save}
            >
              <Text
                style={{
                  color:
                    !name || !draft.place || duplicate
                      ? theme.muted
                      : theme.accent,
                }}
              >
                Save place
              </Text>
            </Pressable>
          </View>
        </View>
      ) : null}
      {picking && draft ? (
        <PlaceSearchModal
          visible
          mode="to"
          onClose={() => setPicking(false)}
          onPick={place => {
            setDraft({ ...draft, place });
            setPicking(false);
          }}
          recents={recents}
          baseUrl={baseUrl}
          near={near}
          fetchFn={fetchFn}
        />
      ) : null}
    </View>
  );
}

const styles = StyleSheet.create({
  card: {
    borderWidth: 1,
    borderRadius: 24,
    marginTop: 14,
    paddingHorizontal: 18,
    paddingVertical: 6,
  },
  row: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    gap: 8,
    minHeight: 48,
  },
  title: { fontSize: 18, fontWeight: '800' },
  placeName: { fontSize: 16, fontWeight: '700' },
  action: {
    minHeight: 44,
    minWidth: 44,
    justifyContent: 'center',
    paddingHorizontal: 4,
  },
  destination: { flex: 1, paddingVertical: 7 },
  place: { borderTopWidth: StyleSheet.hairlineWidth },
  editor: {
    gap: 8,
    borderTopWidth: StyleSheet.hairlineWidth,
    paddingVertical: 12,
  },
  input: {
    minHeight: 48,
    paddingHorizontal: 14,
    borderWidth: 1,
    borderRadius: 14,
  },
  actions: {
    flexDirection: 'row',
    flexWrap: 'wrap',
    justifyContent: 'flex-end',
    gap: 12,
  },
});
