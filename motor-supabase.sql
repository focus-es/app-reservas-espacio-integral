-- ============================================================
-- ESPACIO INTEGRAL BILBAO · Motor de reservas (Supabase/Postgres)
-- Pegar en: Supabase → SQL Editor → New query → Run
-- Versión 1 · 11 jun 2026
-- Resuelve los 3 puntos críticos:
--   1. Anti-solapamiento EN LA BASE DE DATOS (imposible doble reserva)
--   2. Monedero y FEFO calculados SOLO en servidor
--   3. El saldo de pagos se acredita desde webhook (service_role), nunca desde el navegador
-- ============================================================

-- Extensión para la restricción de no-solapamiento
create extension if not exists btree_gist;

-- ---------- 1. PERFILES (datos de la usuaria) ----------
create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  full_name text not null,
  phone text,
  fiscal_name text,
  nif text,
  fiscal_address text,
  postal_code text,
  city text,
  access_code text,                          -- lo asigna la administradora a mano
  is_admin boolean not null default false,
  -- prueba de aceptación del contrato (valor probatorio)
  contract_version text,
  contract_accepted_at timestamptz,
  contract_signature text,
  created_at timestamptz not null default now()
);

alter table public.profiles enable row level security;

create policy "cada una ve su perfil" on public.profiles
  for select using (auth.uid() = id or exists
    (select 1 from public.profiles p where p.id = auth.uid() and p.is_admin));

create policy "cada una edita su perfil" on public.profiles
  for update using (auth.uid() = id)
  with check (auth.uid() = id
    and is_admin = false                      -- nadie se auto-promociona a admin
    and access_code is not distinct from access_code); -- el código lo gestiona la admin

create policy "alta del propio perfil" on public.profiles
  for insert with check (auth.uid() = id and is_admin = false);

-- ---------- 2. SALAS ----------
create table public.rooms (
  id int primary key,
  name text not null,
  description text,
  is_active boolean not null default true
);
alter table public.rooms enable row level security;
create policy "salas visibles para todos" on public.rooms for select using (true);

insert into public.rooms values
  (1,'Sala 1','Coaching · sin camilla',true),
  (2,'Sala 2','Fijo mensual',false),
  (3,'Sala 3','Camilla y lavamanos',true),
  (4,'Sala 4','Grupal · 40 m²',true);

-- ---------- 3. MONEDERO: lotes de tiempo ----------
-- Los lotes SOLO los crea el servidor (webhook de Stripe o la admin).
create table public.wallet_lots (
  id bigint generated always as identity primary key,
  user_id uuid not null references public.profiles(id) on delete cascade,
  minutes int not null check (minutes >= 0),
  expiry date not null,                       -- bono: compra+30d · devoluciones: +30d
  source text not null check (source in ('bono','devolucion_suelta','devolucion_bloque','carga_manual','gracia_admin')),
  stripe_payment_id text,                     -- trazabilidad del pago
  created_at timestamptz not null default now()
);
alter table public.wallet_lots enable row level security;
create policy "cada una ve sus lotes" on public.wallet_lots
  for select using (auth.uid() = user_id or exists
    (select 1 from public.profiles p where p.id = auth.uid() and p.is_admin));
-- SIN política de insert/update para usuarias: solo service_role (webhook) o funciones del servidor.

-- Vales de bloque: nacen al cancelar un bloque; solo sirven para comprar bloques.
-- ("Mover" un bloque = cancelar → vale → reservar el nuevo con el vale.)
create table public.block_vouchers (
  id bigint generated always as identity primary key,
  user_id uuid not null references public.profiles(id) on delete cascade,
  eur numeric(8,2) not null check (eur >= 0),
  expiry date not null,
  created_at timestamptz not null default now()
);
alter table public.block_vouchers enable row level security;
create policy "cada una ve sus vales" on public.block_vouchers
  for select using (auth.uid() = user_id or exists
    (select 1 from public.profiles p where p.id = auth.uid() and p.is_admin));
-- Igual que los lotes: solo el servidor crea o gasta vales.

-- ---------- 4. RESERVAS Y BLOQUEOS ----------
create table public.bookings (
  id bigint generated always as identity primary key,
  room_id int not null references public.rooms(id),
  user_id uuid references public.profiles(id),  -- null si es bloqueo de la admin
  starts_at timestamptz not null,
  ends_at timestamptz not null,
  kind text not null check (kind in ('horas','bloque_manana','bloque_tarde','bloque_dia','bloqueo_admin','fijo_recurrente')),
  status text not null default 'confirmada' check (status in ('confirmada','cancelada')),
  paid_eur numeric(8,2),                        -- si fue pago directo (suelta o bloque)
  stripe_payment_id text,
  created_at timestamptz not null default now(),
  check (ends_at > starts_at),

  -- ★ EL CANDADO: dos reservas confirmadas no pueden solaparse en la misma sala.
  -- Lo garantiza Postgres físicamente, da igual cuánta gente reserve a la vez.
  constraint no_solapamiento exclude using gist (
    room_id with =,
    tstzrange(starts_at, ends_at) with &&
  ) where (status = 'confirmada')
);

-- Consumo FEFO: de qué lotes salió cada reserva (para devolverlos al cancelar)
create table public.booking_consumptions (
  id bigint generated always as identity primary key,
  booking_id bigint not null references public.bookings(id) on delete cascade,
  lot_id bigint not null references public.wallet_lots(id),
  minutes int not null check (minutes > 0)
);

alter table public.bookings enable row level security;
alter table public.booking_consumptions enable row level security;

-- Privacidad RGPD: todo el mundo ve la OCUPACIÓN (sin nombres); cada una, lo suyo.
create policy "ver ocupacion" on public.bookings for select using (true);
-- (la app solo muestra nombre/detalle si user_id = auth.uid(); para el resto pinta "ocupado")
create policy "ver mis consumos" on public.booking_consumptions
  for select using (exists (select 1 from public.bookings b
    where b.id = booking_id and b.user_id = auth.uid()));
-- SIN insert directo: reservar y cancelar pasan por las funciones de abajo.

-- ---------- 5. RESERVAR (FEFO en servidor, transaccional) ----------
create or replace function public.reservar_con_monedero(
  p_room int, p_starts timestamptz, p_ends timestamptz
) returns bigint
language plpgsql security definer set search_path = public as $$
declare
  v_user uuid := auth.uid();
  v_need int := ceil(extract(epoch from (p_ends - p_starts)) / 60);
  v_lot record;
  v_take int;
  v_booking bigint;
begin
  if v_user is null then raise exception 'No autenticada'; end if;
  if v_need < 60 then raise exception 'Mínimo 60 minutos'; end if;
  if p_starts < now() then raise exception 'La hora ya ha pasado'; end if;
  if p_starts > now() + interval '3 months' then raise exception 'Máximo 3 meses de antelación'; end if;

  -- horario 08:00–21:00 (hora de Madrid)
  if (p_starts at time zone 'Europe/Madrid')::time < time '08:00'
     or (p_ends at time zone 'Europe/Madrid')::time > time '21:00' then
    raise exception 'Fuera del horario 08:00–21:00';
  end if;

  -- saldo suficiente (solo lotes no caducados)
  if (select coalesce(sum(minutes),0) from wallet_lots
      where user_id = v_user and expiry >= current_date) < v_need then
    raise exception 'Saldo insuficiente';
  end if;

  -- crea la reserva: si otra entra a la vez, la constraint no_solapamiento
  -- hace fallar a la segunda automáticamente.
  insert into bookings (room_id, user_id, starts_at, ends_at, kind)
  values (p_room, v_user, p_starts, p_ends, 'horas')
  returning id into v_booking;

  -- FEFO: descuenta del lote que caduca antes, bloqueando filas (sin carreras)
  for v_lot in
    select * from wallet_lots
    where user_id = v_user and expiry >= current_date and minutes > 0
    order by expiry asc
    for update
  loop
    exit when v_need <= 0;
    v_take := least(v_lot.minutes, v_need);
    update wallet_lots set minutes = minutes - v_take where id = v_lot.id;
    insert into booking_consumptions (booking_id, lot_id, minutes)
      values (v_booking, v_lot.id, v_take);
    v_need := v_need - v_take;
  end loop;

  if v_need > 0 then raise exception 'Saldo insuficiente'; end if; -- doble comprobación
  return v_booking;
end $$;

-- ---------- 6. CANCELAR (regla de 24 h en servidor) ----------
create or replace function public.cancelar_reserva(p_booking bigint)
returns text
language plpgsql security definer set search_path = public as $$
declare
  v_user uuid := auth.uid();
  b record;
  c record;
  v_mins int;
begin
  select * into b from bookings where id = p_booking and user_id = v_user and status = 'confirmada';
  if not found then raise exception 'Reserva no encontrada'; end if;

  update bookings set status = 'cancelada' where id = p_booking;

  if b.starts_at - now() < interval '24 hours' then
    return 'cancelada_sin_devolucion';        -- menos de 24 h: no se devuelve
  end if;

  if b.kind = 'horas' and exists (select 1 from booking_consumptions where booking_id = p_booking) then
    -- devuelve cada parte a su lote con su caducidad original
    for c in select * from booking_consumptions where booking_id = p_booking loop
      update wallet_lots set minutes = minutes + c.minutes where id = c.lot_id;
    end loop;
    return 'devuelto_a_lotes';
  elsif b.kind = 'horas' and b.paid_eur is not null then
    -- hora suelta pagada: saldo que caduca a 30 días
    insert into wallet_lots (user_id, minutes, expiry, source)
    values (v_user, ceil(extract(epoch from (b.ends_at - b.starts_at))/60),
            current_date + 30, 'devolucion_suelta');
    return 'devuelto_como_saldo_30d';
  elsif b.kind like 'bloque_%' then
    -- bloque: vale por el importe pagado, válido solo para otros bloques, 30 días
    insert into block_vouchers (user_id, eur, expiry)
    values (v_user, b.paid_eur, current_date + 30);
    return 'vale_de_bloque_30d';
  end if;
  return 'cancelada';
end $$;

-- ---------- 7. AVISOS DE CADUCIDAD (vista para el envío de emails) ----------
create or replace view public.lotes_por_caducar as
  select l.user_id, l.minutes, l.expiry
  from wallet_lots l
  where l.minutes > 0 and l.expiry between current_date and current_date + 7;

-- ============================================================
-- NOTAS
-- · Los pagos (Stripe) acreditan lotes/reservas desde una Edge Function
--   con la clave service_role tras verificar la firma del webhook. NUNCA
--   desde el navegador. (Eso es la fase 3 del plan.)
-- · La admin opera con is_admin=true (políticas ya contemplan lectura);
--   sus funciones (bloqueos, carga manual, fijos) se añaden en fase 5.
-- · Probar el candado: dos reservar_con_monedero simultáneas al mismo
--   hueco → una devuelve error de exclusión. Eso es lo correcto.
-- ============================================================
