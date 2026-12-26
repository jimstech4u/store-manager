-- 0282 - A part is only offered when it can be counted
--
-- Palace Garden lodge's receipt (26 Dec) stopped at the payment: "this product is counted in whole units
-- - -0.5000 is not valid". It was half a Can of Coke Can. The Can is that item's only shape, worth one, so
-- half of it is half of the smallest thing the shop counts. The till had offered the half because the
-- shop ticked "Halves too", and the first anybody heard of it was after the money was agreed, in a
-- message that did not say which of twenty items it meant.
--
--   1. The two readers of what a shape is sold in (`product_sale_units_for`: the till, corrections;
--      `product_selling_units`: the WhatsApp agent, lists) offer a part only when it comes out whole.
--      The shop's tick is kept as it is; once the shape says what it holds, the half is back by itself.
--   2. The refusal names the item and says what to do.
--
-- Both readers are the live definitions (0104, 0138) with the three part columns changed, nothing else.

-- Stops if the live functions are not the ones this was written and tested against (or this has run already).
do $pre$
declare v_bad text;
begin
  select string_agg(w.n, ', ') into v_bad
    from (values ('product_sale_units_for', '04b85a8ffdd0f229b37d6a012dafc0fa'),
                 ('product_selling_units', '4fd99df824ceb9649703faf43042b0ee'),
                 ('tg_check_fraction', '0e137ddfb3d2ef26cf88eb68c223d6ea')) w(n, m)
   where not exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname = w.n
                        and md5(replace(p.prosrc, chr(13), '')) = w.m);
  if v_bad is not null then raise exception 'not as expected: %', v_bad; end if;
end;
$pre$;

create or replace function public.part_is_whole(p_base_unit text, p_base_qty qty, p_part numeric)
returns boolean
language sql
stable
set search_path = public, pg_temp
as $$
  select coalesce((select u.allows_fraction from public.units u where u.code = p_base_unit), true)
      or p_base_qty * p_part = trunc(p_base_qty * p_part);
$$;

revoke all on function public.part_is_whole(text, qty, numeric) from public, anon, authenticated;

create or replace function public.product_sale_units_for(p_product_id uuid)
returns table (
  id                  uuid,
  name                text,
  base_qty            qty,
  price               money_amt,
  whole_digit         boolean,
  allow_quarter       boolean,
  allow_half          boolean,
  allow_three_quarter boolean,
  is_returnable       boolean,
  is_deposit          boolean
)
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select su.id, su.name, su.base_qty, su.price,
         su.whole_digit, su.allow_quarter and public.part_is_whole(p.base_unit, su.base_qty, 0.25), (su.allow_half or su.allow_quarter) and public.part_is_whole(p.base_unit, su.base_qty, 0.5)
           and (su.allow_half or not public.part_is_whole(p.base_unit, su.base_qty, 0.25)), su.allow_three_quarter and public.part_is_whole(p.base_unit, su.base_qty, 0.75),
         /*
          * THE SHAPE'S OWN ANSWER, not the product's.
          *
          * This was `exists (select 1 from product_returnables where product_id = ...)`, which is
          * true of every shape on a product that has any pool at all. A shop selling Goldberg by
          * the crate and by the bottle got "comes back" on both whether or not it had said so.
          */
         coalesce(pu.is_returnable, false),
         /*
          * And whether money is held against it.
          *
          * On the shape since 0080 and read by nothing until now. A crate and a bottle can each
          * hold a deposit, separately — which is the whole reason a shop ticks them separately.
          */
         coalesce(pu.is_deposit, false)
    from public.product_sale_units su
    join public.products p on p.id = su.product_id
    left join public.product_units pu on pu.id = su.id
   where su.product_id = p_product_id
     and public.is_store_member(p.store_id)
   order by su.sort_order, su.base_qty desc;
$$;

create or replace function public.product_selling_units(p_store_id uuid)
returns table (
  product_id     uuid,
  product_unit_id uuid,
  unit_name      text,
  unit_plural    text,
  base_qty       qty,
  is_default     boolean,
  on_hand_units  qty,
  cost_per_unit  unit_cost,
  avg_cost_per_unit unit_cost,
  price_per_unit money_amt,
  is_returnable  boolean,
  whole_digit    boolean,
  allow_quarter  boolean,
  allow_half     boolean,
  allow_three_quarter boolean,
  on_hand_base   qty,
  is_counted     boolean,
  is_deposit     boolean,
  is_sold        boolean,
  is_bought      boolean
)
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select
    p.id,
    pu.id,
    su.name,
    su.plural,
    pu.base_qty,
    /*
     * THE ONE TO LEAD WITH: the largest shape the item has a role for.
     *
     * This used to lead with whatever was ticked "counted", falling back to the largest when
     * nothing was. Counting stopped being a tick in 0138 — every shape has it, because a shape
     * exists precisely because the shop has a word for it — so that expression is now true for
     * every row and every shape would claim to lead.
     *
     * The fallback was the whole rule all along. A distributor that names crates and bottles thinks
     * in crates, and "99 crates 8 bottles" says the big word first.
     */
    pu.base_qty = max(pu.base_qty) over (partition by p.id),
    coalesce(onhand.qty, 0) / pu.base_qty,
    public.dearest_live_cost(p.id) * pu.base_qty,
    p.avg_unit_cost * pu.base_qty,
    pu.sell_price,
    pu.is_returnable,
    pu.whole_digit,
    pu.allow_quarter and public.part_is_whole(p.base_unit, pu.base_qty, 0.25),
    (pu.allow_half or pu.allow_quarter) and public.part_is_whole(p.base_unit, pu.base_qty, 0.5)
           and (pu.allow_half or not public.part_is_whole(p.base_unit, pu.base_qty, 0.25)),
    pu.allow_three_quarter and public.part_is_whole(p.base_unit, pu.base_qty, 0.75),
    coalesce(onhand.qty, 0),
    pu.is_counted,
    pu.is_deposit,
    pu.is_sold,
    pu.is_bought
  from public.products p
  join public.product_units pu
    on pu.product_id = p.id
   /*
    * ANY ROLE, not just sold. A shape with no role at all is one the shop has stopped using and
    * has not deleted; leaving it out keeps it from reappearing in a stock sentence.
    */
   and (pu.is_sold or pu.is_bought or pu.is_counted or pu.is_deposit)
  join public.store_units su on su.id = pu.store_unit_id
  left join lateral (
    select sum(m.qty_delta) as qty
      from public.stock_movements m
     where m.product_id = p.id
  ) onhand on true
  where p.store_id = p_store_id
    and p.status = 'active'
    and public.is_store_member(p_store_id)
  order by p.name, pu.base_qty desc;
$$;

create or replace function public.tg_check_fraction()
returns trigger
language plpgsql
as $$
declare
  v_allows boolean;
  v_name   text;
begin
  select u.allows_fraction, p.name into v_allows, v_name
  from public.products p
  join public.units u on u.code = p.base_unit
  where p.id = new.product_id;

  if not coalesce(v_allows, true) and new.qty_delta <> trunc(new.qty_delta) then
    raise exception '% can only be counted in whole ones, so a part of one cannot be recorded. In its '
      'shapes, add the smaller one inside it and say how many it holds, or sell a whole one.',
      coalesce(v_name, 'This item')
      using errcode = '22023';
  end if;
  return new;
end;
$$;

do $check$
declare n int;
begin
  select count(*) into n from pg_proc pr join pg_namespace ns on ns.oid = pr.pronamespace
   where ns.nspname = 'public' and pr.proname in ('product_sale_units_for', 'product_selling_units', 'tg_check_fraction');
  if n <> 3 then
    raise exception 'expected one of each function, found % in all', n;
  end if;
end;
$check$;

notify pgrst, 'reload schema';
