-- NOTE-APP by AHT the best 2026 : incolla tutto in Supabase > SQL Editor > Run
create table if not exists activation_codes(
  code text primary key, used boolean not null default false,
  user_id uuid references auth.users, device_id text, used_at timestamptz);
create table if not exists devices(
  user_id uuid references auth.users on delete cascade, device_id text,
  created_at timestamptz default now(), primary key(user_id, device_id));
create table if not exists notes(
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references auth.users on delete cascade,
  title text not null default '', body text not null default '',
  color int not null default 0, remind boolean not null default false,
  remind_at timestamptz, updated_at timestamptz not null default now());

alter table activation_codes enable row level security;  -- nessuna policy: solo tu dal pannello
alter table devices enable row level security;
alter table notes enable row level security;

-- l'app manda l'ID del telefono nell'header x-device-id
create or replace function device_ok() returns boolean language sql stable security definer set search_path=public as $$
  select exists(select 1 from devices where user_id=auth.uid()
    and device_id = (current_setting('request.headers',true)::json ->> 'x-device-id')) $$;

drop policy if exists dev_sel on devices;
create policy dev_sel on devices for select using (user_id=auth.uid());
drop policy if exists notes_all on notes;
create policy notes_all on notes for all
  using (user_id=auth.uid() and device_ok()) with check (user_id=auth.uid() and device_ok());

create or replace function activate_device(p_code text, p_device text) returns boolean
language plpgsql security definer set search_path=public as $$
begin
  if auth.uid() is null then return false; end if;
  update activation_codes set used=true, user_id=auth.uid(), device_id=p_device, used_at=now()
    where code=p_code and used=false;
  if not found then return false; end if;
  insert into devices(user_id,device_id) values(auth.uid(),p_device) on conflict do nothing;
  return true;
end $$;

-- ESEMPIO: crea codici da dare alle persone
insert into activation_codes(code) values ('AHT-2026-0001'),('AHT-2026-0002'),('AHT-2026-0003') on conflict do nothing;
-- Per liberare un telefono perso: delete from devices where device_id='...';  poi crea un nuovo codice.
