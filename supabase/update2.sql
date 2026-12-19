-- AGGIORNAMENTO 2 : incolla in Supabase > SQL Editor > Run
alter table notes add column if not exists sections jsonb;

create table if not exists app_settings(key text primary key, value text);
alter table app_settings enable row level security;
drop policy if exists settings_read on app_settings;
create policy settings_read on app_settings for select to anon, authenticated using (true);
grant select on app_settings to anon, authenticated;
insert into app_settings(key,value) values ('paypal_email','METTI-QUI-LA-TUA-EMAIL-PAYPAL') on conflict (key) do nothing;
-- Per cambiare la mail PayPal in futuro: Table Editor > app_settings > riga paypal_email > modifica "value".
-- Se vuoi nascondere la scritta Donate: lascia "value" vuoto.
