import { isChainName } from '../chains';

describe('isChainName', () => {
  it.each([
    'Starbucks',
    'Starbucks Coffee',
    "McDonald's",
    "Peet's Coffee & Tea",
    'Chick-fil-A',
    'In-N-Out Burger',
    '7-Eleven',
    'Barnes & Noble',
  ])('knows %s', name => expect(isChainName(name)).toBe(true));

  it.each([
    'Temple Coffee',
    'Subwayfarer Cafe',
    'Corner Target Practice',
    "Maria's Taqueria",
    '',
  ])('leaves %s alone', name => expect(isChainName(name)).toBe(false));
});
