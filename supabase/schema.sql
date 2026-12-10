-- PauzePraat online: plak dit in Supabase > SQL Editor en klik Run.
-- Login gaat via Supabase Auth (e-mailcode). Pauzetijden meet de server zelf, zodat niemand minuten kan verzinnen.

create table if not exists public.profiles (
  id uuid primary key references auth.users on delete cascade,
  name text not null check (char_length(name) between 2 and 18),
  created_at timestamptz not null default now()
);

create table if not exists public.pauses (
  id bigint generated always as identity primary key,
  user_id uuid not null default auth.uid() references auth.users on delete cascade,
  started_at timestamptz not null default now(),
  ended_at timestamptz,
  mins int,
  squad boolean not null default false
);

alter table public.profiles enable row level security;
alter table public.pauses enable row level security;

-- Namen zijn zichtbaar voor ingelogde leerlingen (voor het klassement); ieder past alleen zijn eigen naam aan.
drop policy if exists "namen lezen" on public.profiles;
create policy "namen lezen" on public.profiles for select to authenticated using (true);
drop policy if exists "eigen naam" on public.profiles;
create policy "eigen naam" on public.profiles for insert to authenticated with check (id = auth.uid());
drop policy if exists "eigen naam wijzigen" on public.profiles;
create policy "eigen naam wijzigen" on public.profiles for update to authenticated using (id = auth.uid());

-- Eigen pauzes lezen mag; schrijven alleen via de functies hieronder.
drop policy if exists "eigen pauzes" on public.pauses;
create policy "eigen pauzes" on public.pauses for select to authenticated using (user_id = auth.uid());

create or replace function public.start_pause() returns bigint
language plpgsql security definer set search_path = public as $$
declare new_id bigint;
begin
  -- een vergeten open pauze sluiten
  update pauses set ended_at = now(), mins = least(30, floor(extract(epoch from now() - started_at) / 60))::int
   where user_id = auth.uid() and ended_at is null;
  insert into pauses (user_id) values (auth.uid()) returning id into new_id;
  return new_id;
end $$;

create or replace function public.end_pause(p_id bigint, p_squad boolean) returns int
language plpgsql security definer set search_path = public as $$
declare m int;
begin
  update pauses
     set ended_at = now(),
         mins = least(30, floor(extract(epoch from now() - started_at) / 60))::int,
         squad = coalesce(p_squad, false)
   where id = p_id and user_id = auth.uid() and ended_at is null
  returning mins into m;
  return coalesce(m, 0);
end $$;

-- Klassement: offline minuten op schooldagen, deze week of in totaal.
create or replace function public.leaderboard(p_period text) returns table(name text, mins bigint, is_me boolean)
language sql stable security definer set search_path = public as $$
  select pr.name, sum(pa.mins)::bigint, pr.id = auth.uid()
    from pauses pa join profiles pr on pr.id = pa.user_id
   where pa.mins >= 2
     and extract(isodow from pa.started_at at time zone 'Europe/Amsterdam') <= 5
     and (p_period = 'totaal' or pa.started_at >= date_trunc('week', now() at time zone 'Europe/Amsterdam') at time zone 'Europe/Amsterdam')
   group by pr.id, pr.name
   order by 2 desc
   limit 50
$$;

-- Tabelrechten (nodig omdat nieuwe tabellen niet automatisch via de API open staan); RLS hierboven beperkt wat mag.
grant select, insert, update on public.profiles to authenticated;
grant select on public.pauses to authenticated;

revoke all on function public.start_pause() from public, anon;
revoke all on function public.end_pause(bigint, boolean) from public, anon;
revoke all on function public.leaderboard(text) from public, anon;
grant execute on function public.start_pause() to authenticated;
grant execute on function public.end_pause(bigint, boolean) to authenticated;
grant execute on function public.leaderboard(text) to authenticated;

-- Beheerders: mogen in de app buiten de pauzetijden testen.
-- Geen policies = de app kan deze tabel niet lezen of wijzigen; alleen my_admin() kijkt erin.
create table if not exists public.admins (email text primary key);
alter table public.admins enable row level security;
create or replace function public.my_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from admins where lower(email) = lower(auth.jwt() ->> 'email'));
$$;
revoke execute on function public.my_admin() from public, anon;
grant execute on function public.my_admin() to authenticated;
-- Admin toevoegen (in de SQL Editor, niet in de app):
--   insert into public.admins values ('jouw@email.nl');

-- Rollen: 'admin' (alles) of 'kantine' (alleen kantine-modus).
alter table public.admins add column if not exists role text not null default 'admin' check (role in ('admin','kantine'));
create or replace function public.my_role() returns text
language sql stable security definer set search_path = public as $$
  select role from admins where lower(email) = lower(auth.jwt() ->> 'email');
$$;
revoke execute on function public.my_role() from public, anon;
grant execute on function public.my_role() to authenticated;
-- Kantine-account toevoegen:  insert into public.admins values ('kantine@school.nl','kantine');

-- Squadtijd op de server: som van squadpauzes (door de server gemeten) min 210 per al gegeven drinkvoucher.
alter table public.profiles add column if not exists drinks int not null default 0;
create or replace function public.squad_mins() returns int
language sql stable security definer set search_path = public as $$
  select (coalesce((select sum(mins) from pauses where user_id = auth.uid() and squad), 0)
        - 210 * coalesce((select drinks from profiles where id = auth.uid()), 0))::int;
$$;
create or replace function public.claim_drink() returns boolean
language plpgsql security definer set search_path = public as $$
begin
  if squad_mins() < 210 then return false; end if;
  update profiles set drinks = drinks + 1 where id = auth.uid();
  return found;
end $$;
revoke execute on function public.squad_mins() from public, anon;
revoke execute on function public.claim_drink() from public, anon;
grant execute on function public.squad_mins() to authenticated;
grant execute on function public.claim_drink() to authenticated;
