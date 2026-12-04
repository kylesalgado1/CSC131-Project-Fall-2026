import { act } from 'react-test-renderer';
import { DepartureOption } from '../../api/types';
import { sampleResponse } from '../../samples';
import { renderHook } from '../../testing';
import { ConfirmedDeparture } from '../useDeparture';
import { useFollowTraffic } from '../useFollowTraffic';

const NOW = new Date('2026-10-21T14:00:00Z');
const wait = sampleResponse('wait', NOW);
const confirmed: ConfirmedDeparture = {
  ...wait.verdict.recommended,
  tripKey: 'live|campus',
  reminder: 10,
  follows: true,
};
const shifted = (minutes: number) => {
  const at = (iso: string) =>
    new Date(Date.parse(iso) + minutes * 60_000).toISOString();
  const recommended: DepartureOption = {
    ...wait.verdict.recommended,
    departAt: at(wait.verdict.recommended.departAt),
    arriveAt: at(wait.verdict.recommended.arriveAt),
  };
  return {
    ...wait,
    verdict: {
      ...wait.verdict,
      recommended,
      generatedAt: at(wait.verdict.generatedAt),
    },
  };
};

function follow(alerts = { traffic: true, delay: true }) {
  const move = jest.fn();
  const notify = jest.fn(async (_body: string) => {});
  const hook = renderHook(() =>
    useFollowTraffic({
      response: wait,
      departure: confirmed,
      move,
      alerts,
      tripKey: 'live|campus',
      notify,
    }),
  );
  const answer = (response: typeof wait, departure = confirmed) =>
    hook.rerender(() =>
      useFollowTraffic({
        response,
        departure,
        move,
        alerts,
        tripKey: 'live|campus',
        notify,
      }),
    );
  return { ...hook, move, notify, answer };
}

beforeEach(() => jest.useFakeTimers().setSystemTime(NOW));
afterEach(() => jest.useRealTimers());

it('quietly follows a small move', () => {
  const { result, move, notify, answer } = follow();
  answer(shifted(5));
  expect(move).toHaveBeenCalledWith(shifted(5).verdict.recommended);
  expect(result.current.moved).toBeUndefined();
  expect(notify).not.toHaveBeenCalled();
});

it('reports a move of ten minutes or more, and can be dismissed', () => {
  const { result, notify, answer } = follow();
  answer(shifted(15));
  expect(result.current.moved?.after).toEqual(shifted(15).verdict.recommended);
  expect(notify).toHaveBeenCalledWith(expect.stringContaining('moved later'));
  act(() => result.current.dismiss());
  expect(result.current.moved).toBeUndefined();
});

it('stays quiet about traffic when Traffic updates is off', () => {
  const { result, notify, answer } = follow({ traffic: false, delay: true });
  answer(shifted(15));
  expect(result.current.moved).toBeDefined();
  expect(notify).not.toHaveBeenCalled();
});

it('leaves a departure the user picked themselves where it is', () => {
  const { move, answer } = follow();
  answer(shifted(15), { ...confirmed, follows: false });
  expect(move).not.toHaveBeenCalled();
});

it('warns once when the departure may now arrive late', () => {
  const { notify, answer } = follow();
  const late = { ...wait, verdict: { ...wait.verdict, lateByMinutes: 12 } };
  answer(late);
  answer({ ...late });
  expect(notify).toHaveBeenCalledTimes(1);
  expect(notify).toHaveBeenCalledWith(
    'Heads-up: you may arrive about 12 minutes late.',
  );
});
