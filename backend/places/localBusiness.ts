import { LatLng } from '../prediction/types';
import { normalize } from './aliases';
import { isChainName } from './chains';

/**
 * Campuses whose own shops, dining and facilities are not local businesses.
 * Boxes are the extents OpenStreetMap gives for each campus.
 */
const CAMPUSES = [
  // Sacramento State
  { south: 38.5519, north: 38.5685, west: -121.4311, east: -121.4154 },
];

/** Names a university gives its own places, wherever they are. */
const CAMPUS_NAME =
  /\b(university of|state university|(university|college|campus) (bookstore|store))\b/;

/** A name that only says what a place is, so no particular business. */
const GENERIC_NAMES = new Set([
  'bakery',
  'bookstore',
  'cafe',
  'coffee',
  'deli',
  'gym',
  'library',
  'pizza',
  'restaurant',
  'tennis courts',
]);

const onCampus = ({ lat, lng }: LatLng): boolean =>
  CAMPUSES.some(
    c => lat >= c.south && lat <= c.north && lng >= c.west && lng <= c.east,
  );

/**
 * Whether a named place can be pointed out as a local business: it has a name
 * of its own, is not a known chain and does not belong to a campus.
 */
export function isLocalName(name: string, position: LatLng): boolean {
  const plain = normalize(name);
  return (
    !isChainName(name) &&
    !GENERIC_NAMES.has(plain) &&
    !CAMPUS_NAME.test(plain) &&
    !onCampus(position)
  );
}
