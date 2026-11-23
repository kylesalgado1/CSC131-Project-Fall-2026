import type { DepartureOption } from '../api/types';

export function departuresAround(
  slots: DepartureOption[],
  recommended: DepartureOption,
  count: number,
): DepartureOption[] {
  const recommendedAt = Date.parse(recommended.departAt);
  const options = [
    ...slots.filter(slot => Date.parse(slot.departAt) !== recommendedAt),
    recommended,
  ].sort((a, b) => Date.parse(a.departAt) - Date.parse(b.departAt));
  const index = options.indexOf(recommended);
  const start = Math.max(
    0,
    Math.min(index - Math.floor(count / 2), options.length - count),
  );
  return options.slice(start, start + count);
}
