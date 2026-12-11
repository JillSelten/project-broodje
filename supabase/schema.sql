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

-- Squadnamen: wie ingelogd is meldt zich bij de squadcode; leden zien elkaars accountnaam.
create table if not exists public.squad_members (
  code text not null,
  user_id uuid not null default auth.uid() references auth.users on delete cascade,
  is_host boolean not null default false,
  joined_at timestamptz not null default now(),
  primary key (code, user_id)
);
alter table public.squad_members enable row level security; -- geen policies: alleen via de functies
create or replace function public.squad_join(p_code text, p_host boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if p_code !~ '^\d{6}$' then return; end if;
  if p_host then delete from squad_members where code = p_code; end if; -- nieuwe squad met dezelfde code: oude leden weg
  insert into squad_members (code, user_id, is_host) values (p_code, auth.uid(), p_host)
  on conflict (code, user_id) do update set is_host = excluded.is_host, joined_at = now();
end $$;
create or replace function public.squad_names(p_code text) returns table(name text, is_host boolean, is_me boolean)
language sql stable security definer set search_path = public as $$
  select p.name, m.is_host, m.user_id = auth.uid()
    from squad_members m join profiles p on p.id = m.user_id
   where m.code = p_code and m.joined_at > now() - interval '1 hour'
     and exists (select 1 from squad_members x where x.code = p_code and x.user_id = auth.uid())
   order by m.is_host desc, m.joined_at;
$$;
revoke execute on function public.squad_join(text, boolean) from public, anon;
revoke execute on function public.squad_names(text) from public, anon;
grant execute on function public.squad_join(text, boolean) to authenticated;
grant execute on function public.squad_names(text) to authenticated;

-- Klassement eerlijk: de app stuurt de vastgezette minuten mee; de server neemt nooit meer dan de echte duur (max 30).
create or replace function public.end_pause(p_id bigint, p_squad boolean, p_mins int) returns int
language plpgsql security definer set search_path = public as $$
declare m int;
begin
  update pauses
     set ended_at = now(),
         mins = greatest(0, least(30, coalesce(p_mins, 0), floor(extract(epoch from now() - started_at) / 60)::int)),
         squad = coalesce(p_squad, false)
   where id = p_id and user_id = auth.uid() and ended_at is null
  returning mins into m;
  return coalesce(m, 0);
end $$;
revoke all on function public.end_pause(bigint, boolean, int) from public, anon;
grant execute on function public.end_pause(bigint, boolean, int) to authenticated;
-- Een vergeten (niet afgesloten) pauze telt niet mee.
create or replace function public.start_pause() returns bigint
language plpgsql security definer set search_path = public as $$
declare new_id bigint;
begin
  update pauses set ended_at = now(), mins = 0 where user_id = auth.uid() and ended_at is null;
  insert into pauses (user_id) values (auth.uid()) returning id into new_id;
  return new_id;
end $$;

-- Klassement met squadtijd erbij.
drop function if exists public.leaderboard(text);
create function public.leaderboard(p_period text) returns table(name text, mins bigint, squad_mins bigint, is_me boolean)
language sql stable security definer set search_path = public as $$
  select pr.name, sum(pa.mins)::bigint, coalesce(sum(pa.mins) filter (where pa.squad), 0)::bigint, pr.id = auth.uid()
    from pauses pa join profiles pr on pr.id = pa.user_id
   where pa.mins >= 2
     and extract(isodow from pa.started_at at time zone 'Europe/Amsterdam') <= 5
     and (p_period = 'totaal' or pa.started_at >= date_trunc('week', now() at time zone 'Europe/Amsterdam') at time zone 'Europe/Amsterdam')
   group by pr.id, pr.name
   order by 2 desc
   limit 50
$$;
revoke all on function public.leaderboard(text) from public, anon;
grant execute on function public.leaderboard(text) to authenticated;

-- 2FA: admin- en kantinerechten alleen met een 2FA-sessie (aal2). Zonder 2FA krijgt de app 'admin_mfa'/'kantine_mfa'
-- terug en moet de gebruiker eerst 2FA instellen of de code invullen.
create or replace function public.my_role() returns text
language sql stable security definer set search_path = public as $$
  select case when coalesce(auth.jwt() ->> 'aal', 'aal1') = 'aal2' then role else role || '_mfa' end
  from admins where lower(email) = lower(auth.jwt() ->> 'email');
$$;
create or replace function public.my_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select public.my_role() = 'admin';
$$;

-- Admin wijzigt het e-mailadres van een account (bijv. leerling heeft een nieuwe mail). Geen mail nodig.
create or replace function public.admin_change_email(p_old text, p_new text) returns text
language plpgsql security definer set search_path = public, auth as $$
declare uid uuid; nw text := lower(trim(p_new));
begin
  if coalesce(public.my_role(), '') <> 'admin' then raise exception 'Alleen voor admins met 2FA'; end if;
  if nw !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'Ongeldig e-mailadres'; end if;
  if exists (select 1 from auth.users where lower(email) = nw) then raise exception 'Dit e-mailadres heeft al een account'; end if;
  select id into uid from auth.users where lower(email) = lower(trim(p_old));
  if uid is null then raise exception 'Geen account met dit e-mailadres'; end if;
  update auth.users set email = nw, updated_at = now() where id = uid;
  update auth.identities set identity_data = identity_data || jsonb_build_object('email', nw), updated_at = now()
    where user_id = uid and provider = 'email';
  update public.admins set email = nw where lower(email) = lower(trim(p_old));
  return 'ok';
end $$;
revoke execute on function public.admin_change_email(text, text) from public, anon;
grant execute on function public.admin_change_email(text, text) to authenticated;

-- E-mailaanvragen: een ingelogde leerling vraagt een nieuw adres aan; een admin (met 2FA) keurt goed of af.
-- Check: alleen wie met wachtwoord is ingelogd kan voor zijn eigen account aanvragen; admin ziet naam + oud + nieuw adres.
create table if not exists public.email_requests (
  id bigserial primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  old_email text not null,
  new_email text not null,
  created_at timestamptz not null default now(),
  status text not null default 'open'
);
alter table public.email_requests enable row level security; -- geen policies: alleen via de functies hieronder

create or replace function public.request_email_change(p_new text) returns text
language plpgsql security definer set search_path = public, auth as $$
declare nw text := lower(trim(p_new)); oud text;
begin
  if auth.uid() is null then raise exception 'Log eerst in'; end if;
  if nw !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'Ongeldig e-mailadres'; end if;
  select email into oud from auth.users where id = auth.uid();
  if lower(oud) = nw then raise exception 'Dit is al je e-mailadres'; end if;
  if exists (select 1 from auth.users where lower(email) = nw) then raise exception 'Dit e-mailadres heeft al een account'; end if;
  update public.email_requests set status = 'vervangen' where user_id = auth.uid() and status = 'open';
  insert into public.email_requests(user_id, old_email, new_email) values (auth.uid(), oud, nw);
  return 'ok';
end $$;

create or replace function public.admin_email_requests()
returns table(id bigint, name text, old_email text, new_email text, created_at timestamptz)
language plpgsql security definer set search_path = public as $$
begin
  if coalesce(public.my_role(), '') <> 'admin' then raise exception 'Alleen voor admins met 2FA'; end if;
  return query select r.id, p.name, r.old_email, r.new_email, r.created_at
    from public.email_requests r left join public.profiles p on p.id = r.user_id
    where r.status = 'open' order by r.created_at;
end $$;

create or replace function public.admin_handle_email_request(p_id bigint, p_ok boolean) returns text
language plpgsql security definer set search_path = public, auth as $$
declare r public.email_requests;
begin
  if coalesce(public.my_role(), '') <> 'admin' then raise exception 'Alleen voor admins met 2FA'; end if;
  select * into r from public.email_requests where id = p_id and status = 'open';
  if r.id is null then raise exception 'Aanvraag niet gevonden of al afgehandeld'; end if;
  if p_ok then
    -- het account moet nog het oude adres hebben, anders is er intussen iets veranderd
    if not exists (select 1 from auth.users where id = r.user_id and lower(email) = lower(r.old_email)) then
      raise exception 'Het account heeft intussen een ander e-mailadres'; end if;
    perform public.admin_change_email(r.old_email, r.new_email);
  end if;
  update public.email_requests set status = case when p_ok then 'goedgekeurd' else 'afgewezen' end where id = p_id;
  return 'ok';
end $$;

revoke execute on function public.request_email_change(text) from public, anon;
revoke execute on function public.admin_email_requests() from public, anon;
revoke execute on function public.admin_handle_email_request(bigint, boolean) from public, anon;
grant execute on function public.request_email_change(text) to authenticated;
grant execute on function public.admin_email_requests() to authenticated;
grant execute on function public.admin_handle_email_request(bigint, boolean) to authenticated;

-- E-mailaanvraag met reden (de app controleert vooraf ook het wachtwoord).
alter table public.email_requests add column if not exists reason text;
drop function if exists public.request_email_change(text);
create or replace function public.request_email_change(p_new text, p_reason text) returns text
language plpgsql security definer set search_path = public, auth as $$
declare nw text := lower(trim(p_new)); oud text; rd text := left(trim(coalesce(p_reason, '')), 200);
begin
  if auth.uid() is null then raise exception 'Log eerst in'; end if;
  if nw !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'Ongeldig e-mailadres'; end if;
  if char_length(rd) < 5 then raise exception 'Vul een reden in'; end if;
  select email into oud from auth.users where id = auth.uid();
  if lower(oud) = nw then raise exception 'Dit is al je e-mailadres'; end if;
  if exists (select 1 from auth.users where lower(email) = nw) then raise exception 'Dit e-mailadres heeft al een account'; end if;
  update public.email_requests set status = 'vervangen' where user_id = auth.uid() and status = 'open';
  insert into public.email_requests(user_id, old_email, new_email, reason) values (auth.uid(), oud, nw, rd);
  return 'ok';
end $$;
drop function if exists public.admin_email_requests();
create function public.admin_email_requests()
returns table(id bigint, name text, old_email text, new_email text, reason text, created_at timestamptz)
language plpgsql security definer set search_path = public as $$
begin
  if coalesce(public.my_role(), '') <> 'admin' then raise exception 'Alleen voor admins met 2FA'; end if;
  return query select r.id, p.name, r.old_email, r.new_email, r.reason, r.created_at
    from public.email_requests r left join public.profiles p on p.id = r.user_id
    where r.status = 'open' order by r.created_at;
end $$;
revoke execute on function public.request_email_change(text, text) from public, anon;
revoke execute on function public.admin_email_requests() from public, anon;
grant execute on function public.request_email_change(text, text) to authenticated;
grant execute on function public.admin_email_requests() to authenticated;

-- Rol via het account (auth.uid), niet via het e-mailadres in het token: blijft goed na een e-mailwijziging.
create or replace function public.my_role() returns text
language sql stable security definer set search_path = public as $$
  select case when coalesce(auth.jwt() ->> 'aal', 'aal1') = 'aal2' then a.role else a.role || '_mfa' end
  from admins a join auth.users u on lower(u.email) = lower(a.email)
  where u.id = auth.uid();
$$;
