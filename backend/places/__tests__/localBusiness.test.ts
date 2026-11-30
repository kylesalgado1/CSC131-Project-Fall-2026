import { isLocalName } from '../localBusiness';

const downtown = { lat: 38.5767, lng: -121.4934 };

describe('isLocalName', () => {
  it.each(['Temple Coffee Roasters', "Taqueria Maya's", 'College Town Pizza'])(
    'takes %s for a local business',
    name => expect(isLocalName(name, downtown)).toBe(true),
  );

  it.each([
    'Starbucks',
    'Bookstore',
    'Tennis Courts',
    'University of the Pacific Bookstore',
    'College Bookstore',
  ])('does not take %s for one', name =>
    expect(isLocalName(name, downtown)).toBe(false),
  );

  it('leaves out places on the Sacramento State campus', () => {
    const wellness = { lat: 38.55697, lng: -121.42354 };
    expect(isLocalName('The Well', wellness)).toBe(false);
  });

  it('keeps a business just off campus', () => {
    const cafeRolle = { lat: 38.56825, lng: -121.43647 };
    expect(isLocalName('Cafe Rolle', cafeRolle)).toBe(true);
  });
});
