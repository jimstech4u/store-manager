-- 0283 - Coke Can is a Can of 24 Pieces, like the shop's other cans
--
-- With the owner's explicit yes (26 Dec, "Yes, 24 pieces"): it re-says past stock rows, as 0272 did for Zetar.
--
-- Coke Can was added on 3 Oct, after 0230 gave every can the Can of 24 and the Piece, so it kept a lone
-- Can worth one and half of it could not be recorded. Every Coke Can quantity held in base units is
-- multiplied by 24 and every cost per base unit divided by 24. The stock, the money and the receipts are
-- the same facts: 6 cans on the shelf read 6 cans (144 pieces), and a receipt still prints "2 Cans"
-- because it prints the shape as entered. The open order for Palace Garden lodge then goes through.
--
-- Every row is copied to _rebase_backup_0283 first. Triggers stand down only inside this transaction, and
-- only Coke Can's rows change. It stops, changing nothing, if the item is not as it was found.

create table if not exists public._rebase_backup_0283 (
  tbl      text not null,
  row      jsonb not null,
  saved_at timestamptz not null default now()
);
alter table public._rebase_backup_0283 enable row level security;
revoke all on public._rebase_backup_0283 from public, anon, authenticated;

do $coke$
declare
  v_item  constant uuid := '216bccb2-2637-40dd-92ae-62d4ce09ec04';
  v_can   constant uuid := '4b8a0dcf-91d3-4f1d-b072-7ac04c29ee17';
  v_holds constant int  := 24;
  v_store uuid;
  v_unit  uuid;
  v_piece uuid;
  v_was   numeric;
  v_now   numeric;
begin
  -- Nothing else may sell, deliver or count this item while it is re-said.
  select store_id into v_store from public.products where id = v_item and name = 'Coke Can' for update;
  if v_store is null then raise exception 'Coke Can is not in the shop; stopping'; end if;
  lock table public.stock_movements, public.sale_lines, public.stock_layers, public.stock_periods in share row exclusive mode;

  if (select count(*) from public.product_units where product_id = v_item) <> 1
     or not exists (select 1 from public.product_units
                     where id = v_can and product_id = v_item and base_qty = 1 and defined_against_id is null) then
    raise exception 'Coke Can does not have its one Can of one any more; stopping';
  end if;
  select id into v_unit from public.store_units where store_id = v_store and name = 'Piece' and status = 'active';
  if v_unit is null then raise exception 'The shop has no Piece unit; stopping'; end if;

  select coalesce(sum(qty_delta), 0) into v_was from public.stock_movements where product_id = v_item;

  insert into public._rebase_backup_0283 (tbl, row)
  select 'stock_movements', to_jsonb(x) from public.stock_movements x where x.product_id = v_item
  union all select 'sale_lines', to_jsonb(x) from public.sale_lines x where x.product_id = v_item
  union all select 'purchase_lines', to_jsonb(x) from public.purchase_lines x where x.product_id = v_item
  union all select 'stock_layers', to_jsonb(x) from public.stock_layers x where x.product_id = v_item
  union all select 'stock_periods', to_jsonb(x) from public.stock_periods x where x.product_id = v_item
  union all select 'product_units', to_jsonb(x) from public.product_units x where x.product_id = v_item
  union all select 'variance_resolutions', to_jsonb(x) from public.variance_resolutions x
             where x.stock_period_id in (select id from public.stock_periods where product_id = v_item)
  union all select 'products', to_jsonb(x) from public.products x where x.id = v_item;

  -- The Piece: counted, neither bought nor sold, never halved. The other cans' row (0230).
  insert into public.product_units
    (product_id, store_unit_id, base_qty, is_bought, is_sold, sell_price, is_returnable,
     whole_digit, allow_quarter, allow_half, allow_three_quarter, sort_order, is_counted, is_deposit)
  values
    (v_item, v_unit, 1, false, false, null, false, true, false, false, false, 1, true, false)
  returning id into v_piece;

  execute 'set local session_replication_role = replica';

  update public.stock_movements
     set qty_delta = qty_delta * v_holds, unit_cost = unit_cost / v_holds,
         balance_before = balance_before * v_holds, balance_after = balance_after * v_holds
   where product_id = v_item;
  update public.sale_lines
     set base_qty = base_qty * v_holds, unit_cost_at_sale = unit_cost_at_sale / v_holds
   where product_id = v_item;
  -- The cost as entered stays per can; the landed cost is per base unit. No free ones were delivered.
  update public.purchase_lines
     set base_qty = base_qty * v_holds, unit_cost_landed = unit_cost_landed / v_holds
   where product_id = v_item;
  update public.stock_layers
     set qty_base = qty_base * v_holds, remaining_base = remaining_base * v_holds, unit_cost = unit_cost / v_holds
   where product_id = v_item;
  update public.stock_periods
     set opening_qty = opening_qty * v_holds, receiving_qty = receiving_qty * v_holds, sales_qty = sales_qty * v_holds,
         damaged_qty = damaged_qty * v_holds, other_qty = other_qty * v_holds,
         expected_at_count = expected_at_count * v_holds, actual_closing_qty = actual_closing_qty * v_holds
   where product_id = v_item;
  update public.variance_resolutions
     set qty = qty * v_holds
   where stock_period_id in (select id from public.stock_periods where product_id = v_item);
  update public.products
     set avg_unit_cost = avg_unit_cost / v_holds, low_stock_threshold = low_stock_threshold * v_holds
   where id = v_item;
  update public.product_units
     set defined_against_id = v_piece, defined_qty = v_holds, base_qty = v_holds
   where id = v_can;

  execute 'set local session_replication_role = origin';
  perform public.sync_sale_units(v_item);

  select coalesce(sum(qty_delta), 0) into v_now from public.stock_movements where product_id = v_item;
  if v_now <> v_was * v_holds then
    raise exception 'Coke Can came to % pieces, not %; stopping', v_now, v_was * v_holds;
  end if;
  if exists (select 1 from public.sale_lines l where l.product_id = v_item and l.base_qty <> l.entered_qty * v_holds) then
    raise exception 'a Coke Can receipt line no longer equals its cans; stopping';
  end if;
end;
$coke$;

notify pgrst, 'reload schema';
