/** A PART IS OFFERED ONLY WHEN IT CAN BE COUNTED - half a Coke Can stopped a payment (26 Dec). */
import { describe, expect, it } from 'vitest';
import { partProblem } from '@/lib/part-problem';
import { partsNotCountable } from '@/lib/quantity-rules';
import type { ProductUnit } from '@/lib/stacks/product-units';

const rules = (half: boolean, quarter = false, threeQuarter = false) => ({
  wholeDigit: true, allowHalf: half, allowQuarter: quarter, allowThreeQuarter: threeQuarter,
});
const unit = (over: Partial<ProductUnit>): ProductUnit => ({
  id: null, storeUnitId: 'can', name: 'Can', plural: 'Cans', baseQty: 1, isBought: true, isSold: true, isCounted: true,
  isDeposit: false, sellPrice: '12000', isReturnable: false, ...rules(true), definedAgainst: null, definedQty: '', ...over,
});
const piece = unit({ storeUnitId: 'piece', name: 'Piece', plural: 'Pieces', isSold: false, isBought: false, ...rules(false) });

describe('partsNotCountable', () => {
  it('refuses the half of one, and takes the half of 24', () => {
    expect(partsNotCountable(1, rules(true))).toEqual([0.5]);
    expect(partsNotCountable(24, rules(true, true, true))).toEqual([]);
  });
  it('takes the half of 2 but not its quarter', () => {
    expect(partsNotCountable(2, rules(true, true))).toEqual([0.25]);
  });
  it('says nothing about a thing that is weighed', () => {
    expect(partsNotCountable(1, { ...rules(true), wholeDigit: false })).toEqual([]);
  });
});

describe('partProblem, on the item form', () => {
  it('asks for the smaller shape when a lone can is sold in halves', () => {
    expect(partProblem([unit({})], unit({}))).toMatch(/^Half a can can't be sold yet/);
  });
  it('is gone as soon as the form says the can holds 24 pieces, before any save', () => {
    const can = unit({ definedAgainst: 'piece', definedQty: '24' });
    expect(partProblem([can, piece], can)).toBeNull();
  });
  it('waits while how many is still being typed', () => {
    const can = unit({ definedAgainst: 'piece', definedQty: '' });
    expect(partProblem([can, piece], can)).toBeNull();
  });
  it('leaves goods sold by the kilogram alone', () => {
    const kg = unit({ storeUnitId: 'kg', name: 'Kg', plural: 'Kg' });
    expect(partProblem([kg], kg)).toBeNull();
  });
});
