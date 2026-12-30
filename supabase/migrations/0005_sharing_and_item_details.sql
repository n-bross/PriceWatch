-- Sharing by invitation code, and the item details the redesigned list uses.
--   * list_items: category and store picked by the user, and the exact GSA product.
--   * list_invites: codes for joining a list. Clients never read this table; everything
--     goes through the functions below, so codes can't be listed or guessed by scanning.

alter table public.list_items
  add column if not exists category text check (char_length(category) <= 40),
  add column if not exists store text check (char_length(store) <= 60),
  add column if not exists product_key text check (char_length(product_key) <= 300);

grant update (category, store, product_key) on public.list_items to authenticated;

create table public.list_invites (
  code text primary key,
  list_id uuid not null references public.shopping_lists (id) on delete cascade,
  created_by uuid not null references public.profiles (id) on delete cascade,
  expires_at timestamptz not null default now() + interval '7 days'
);

create index list_invites_list_id_idx on public.list_invites (list_id);

alter table public.list_invites enable row level security;
revoke all on public.list_invites from anon, authenticated;

-- Owner only. 32^10 possible codes; letters that look alike are left out.
create function public.create_list_invite(p_list_id uuid)
returns text
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $$
declare
  alphabet constant text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  bytes bytea := gen_random_bytes(10);
  new_code text := '';
begin
  if not public.is_list_owner(p_list_id) then
    raise exception 'Nur der Besitzer kann andere einladen.' using errcode = '42501';
  end if;
  for i in 0..9 loop
    new_code := new_code || substr(alphabet, get_byte(bytes, i) % 32 + 1, 1);
  end loop;
  delete from public.list_invites where expires_at < now();
  insert into public.list_invites (code, list_id, created_by) values (new_code, p_list_id, auth.uid());
  return new_code;
end;
$$;

create function public.join_list(p_code text)
returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  target uuid;
begin
  if auth.uid() is null then
    raise exception 'Bitte zuerst anmelden.' using errcode = '42501';
  end if;
  select list_id into target from public.list_invites
  where code = upper(trim(p_code)) and expires_at > now();
  if target is null then
    raise exception 'Der Code ist ungültig oder abgelaufen.' using errcode = 'P0002';
  end if;
  insert into public.list_members (list_id, user_id, role)
  values (target, auth.uid(), 'editor')
  on conflict (list_id, user_id) do nothing;
  return target;
end;
$$;

-- Members see who else is on the list: the chosen name, otherwise the part of the address before the @.
create function public.list_people(p_list_id uuid)
returns table (user_id uuid, name text, role text)
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select m.user_id,
         coalesce(nullif(p.display_name, ''), nullif(split_part(u.email, '@', 1), ''), 'Gast'),
         m.role
  from public.list_members m
  join public.profiles p on p.id = m.user_id
  join auth.users u on u.id = m.user_id
  where m.list_id = p_list_id and public.is_list_member(p_list_id)
  order by m.role desc, m.invited_at;
$$;

create function public.leave_list(p_list_id uuid)
returns void
language sql
security definer
set search_path = public, pg_temp
as $$
  delete from public.list_members
  where list_id = p_list_id and user_id = auth.uid() and role <> 'owner';
$$;

-- Whoever was removed must not come back with the old code.
create function public.drop_list_invites()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  delete from public.list_invites where list_id = old.list_id;
  return old;
end;
$$;

create trigger on_list_member_removed
  after delete on public.list_members
  for each row execute function public.drop_list_invites();

revoke execute on function public.drop_list_invites() from public, anon, authenticated;
revoke execute on function public.create_list_invite(uuid), public.join_list(text), public.list_people(uuid), public.leave_list(uuid) from public, anon;
grant execute on function public.create_list_invite(uuid), public.join_list(text), public.list_people(uuid), public.leave_list(uuid) to authenticated;
