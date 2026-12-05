import { normalize } from './aliases';

/**
 * Common US chains, the sort found by a search for somewhere to wait. Used to
 * tell them from local businesses when a source gives no brand. It cannot be
 * complete: add a chain here when one shows up marked as local. Names are
 * written as `chainKey` leaves them.
 */
const CHAINS = [
  // Coffee, tea and sweets
  'starbucks',
  'peets',
  'dutch bros',
  'dunkin',
  'philz coffee',
  'coffee bean tea leaf',
  'tim hortons',
  'krispy kreme',
  'its boba time',
  'kung fu tea',
  'gong cha',
  'sharetea',
  'jamba',
  'smoothie king',
  'baskin robbins',
  'cold stone creamery',
  'dairy queen',
  'yogurtland',
  // Food
  'mcdonalds',
  'burger king',
  'wendys',
  'jack in the box',
  'carls jr',
  'in n out',
  'five guys',
  'shake shack',
  'the habit',
  'sonic drive in',
  'arbys',
  'taco bell',
  'del taco',
  'chipotle',
  'qdoba',
  'el pollo loco',
  'chick fil a',
  'kfc',
  'popeyes',
  'raising canes',
  'wingstop',
  'buffalo wild wings',
  'panda express',
  'subway',
  'jimmy johns',
  'jersey mikes',
  'togos',
  'quiznos',
  'potbelly',
  'firehouse subs',
  'ikes love sandwiches',
  'panera',
  'noahs bagels',
  'einstein bros',
  'pizza hut',
  'dominos',
  'little caesars',
  'papa johns',
  'papa murphys',
  'round table pizza',
  'mountain mikes',
  'mod pizza',
  'blaze pizza',
  'sweetgreen',
  'waba grill',
  'flame broiler',
  'dennys',
  'ihop',
  'applebees',
  'chilis',
  'olive garden',
  'red lobster',
  'red robin',
  'outback steakhouse',
  'cheesecake factory',
  'bjs restaurant',
  'tgi fridays',
  // Stores that serve food or coffee
  '7 eleven',
  'circle k',
  'am pm',
  'ampm',
  'target',
  'walmart',
  // Books
  'barnes noble',
  'half price books',
  'books a million',
  // Fitness
  '24 hour fitness',
  'planet fitness',
  'anytime fitness',
  'la fitness',
  'crunch fitness',
  'golds gym',
  'orangetheory',
  'snap fitness',
  'f45 training',
  'club pilates',
  'pure barre',
  'cyclebar',
  'ymca',
];

/** A name without apostrophes or punctuation: "Peet's Coffee" is "peets coffee". */
const chainKey = (name: string): string => normalize(name.replace(/['’]/g, ''));

/** True when a name is a known chain's, or begins with one. */
export const isChainName = (name: string): boolean => {
  const key = `${chainKey(name)} `;
  return CHAINS.some(chain => key.startsWith(`${chain} `));
};
