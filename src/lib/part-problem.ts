import { partsNotCountable } from '@/lib/quantity-rules';
import { baseQtyByShape } from '@/lib/shape-quantities';
import type { ProductUnit } from '@/lib/stacks/product-units';

/** Weighed or measured goods have no smallest one, so any part of them can be recorded. */
const MEASURED = ['kg', 'g', 'litre', 'cl', 'metre', 'yard'];

/** What to say when a part is ticked that the stock cannot be counted in, or null. */
export function partProblem(units: ProductUnit[], u: ProductUnit): string | null {
  if (!u.isSold || units.some((x) => MEASURED.includes(x.name.toLowerCase()))) return null;
  const size = baseQtyByShape(units)[u.storeUnitId] ?? 0;
  // An empty "how many" is asked for in its own words; this is about a size that is known.
  if (size <= 0) return null;
  const parts = partsNotCountable(size, u);
  if (parts.length === 0) return null;
  const name = u.name.toLowerCase();
  const part = parts[0] === 0.5 ? 'Half a' : parts[0] === 0.25 ? 'A quarter of a' : 'Three quarters of a';
  return size === 1
    ? `${part} ${name} can't be sold yet. Add the smaller shape inside it, like a piece, and say how many one ${name} holds.`
    : `${part} ${name} of ${size} does not come out whole, so it can't be sold.`;
}
