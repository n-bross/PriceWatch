-- Hardening from the code audit:
--   * shopping_lists: members may edit list metadata only, never owner_id.
--   * list_members: management authority comes from the canonical list owner
--     (shopping_lists.owner_id), and the owner's own membership can't be
--     removed or demoted by clients.
--   * list_items: created_by must be the inserting user and can't be rewritten;
--     it becomes nullable (ON DELETE SET NULL) so deleting an account no longer
--     fails when that user added items to someone else's list.
--   * match_offers(): ignore offers that haven't started yet and treat
--     %, _ and \ in item names literally in the substring fallback.
--
-- Note: foreign-key cascades run as the table owner, so the column-level
-- grants below don't interfere with ON DELETE CASCADE / SET NULL.

-- ---------------------------------------------------------------------------
-- shopping_lists: restrict client UPDATEs to editable metadata columns.
-- ---------------------------------------------------------------------------
revoke update on public.shopping_lists from anon, authenticated;
grant update (name, color, icon, updated_at) on public.shopping_lists to authenticated;

drop policy "shopping_lists: members can update" on public.shopping_lists;
create policy "shopping_lists: members can update" on public.shopping_lists
  for update
  using (public.is_list_member(id))
  with check (public.is_list_member(id));

-- ---------------------------------------------------------------------------
-- list_members: authority derived from the canonical owner.
-- ---------------------------------------------------------------------------
create or replace function public.is_list_owner(_list_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.shopping_lists
    where id = _list_id and owner_id = auth.uid()
  );
$$;

-- The owner manages *other* members (always as editors). Their own owner
-- membership is created by handle_new_list() and only goes away when the
-- list itself is deleted (cascade), so a list can't end up unmanageable.
drop policy "list_members: owner manages members" on public.list_members;
create policy "list_members: owner manages other members" on public.list_members
  for all
  using (public.is_list_owner(list_id) and user_id <> auth.uid())
  with check (public.is_list_owner(list_id) and user_id <> auth.uid() and role = 'editor');

-- ---------------------------------------------------------------------------
-- list_items: attribution.
-- ---------------------------------------------------------------------------
alter table public.list_items alter column created_by drop not null;
alter table public.list_items drop constraint list_items_created_by_fkey;
alter table public.list_items
  add constraint list_items_created_by_fkey
  foreign key (created_by) references public.profiles (id) on delete set null;

drop policy "list_items: members can write" on public.list_items;

create policy "list_items: members can insert own items" on public.list_items
  for insert
  with check (public.is_list_member(list_id) and created_by = auth.uid());

create policy "list_items: members can update" on public.list_items
  for update
  using (public.is_list_member(list_id))
  with check (public.is_list_member(list_id));

create policy "list_items: members can delete" on public.list_items
  for delete
  using (public.is_list_member(list_id));

-- Clients may not rewrite created_by, move items between lists, or touch ids.
revoke update on public.list_items from anon, authenticated;
grant update (name, quantity, unit, is_checked, position, price_cents, checked_at, updated_at)
  on public.list_items to authenticated;

-- ---------------------------------------------------------------------------
-- match_offers(): active offers only, literal substring fallback.
-- ---------------------------------------------------------------------------
create or replace function public.match_offers(p_names text[])
returns table (
  query_name text,
  offer_id uuid,
  retailer text,
  offer_name text,
  price_cents integer,
  unit text,
  valid_until date,
  similarity real
)
language sql
stable
as $$
  select
    q.name,
    o.id,
    o.retailer,
    o.name,
    o.price_cents,
    o.unit,
    o.valid_until,
    similarity(o.normalized_name, q.norm)
  from (
    select n as name, lower(public.immutable_unaccent(trim(n))) as norm
    from unnest(p_names) as u(n)
  ) as q
  join lateral (
    select *
    from public.offers o
    where o.valid_from <= current_date
      and o.valid_until >= current_date
      and (
        o.normalized_name % q.norm
        or o.normalized_name like
          '%' || replace(replace(replace(q.norm, '\', '\\'), '%', '\%'), '_', '\_') || '%'
          escape '\'
      )
    order by
      similarity(o.normalized_name, q.norm) desc,
      o.price_cents asc
    limit 1
  ) o on true;
$$;
