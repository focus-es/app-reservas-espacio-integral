-- ============================================================
-- APP DE RESERVAS — ESPACIO INTEGRAL BILBAO
-- Esquema de base de datos para Supabase
-- Cómo usarlo: SQL Editor → New query → pegar TODO → Run
-- ============================================================

-- Extensión necesaria para impedir reservas solapadas
create extension if not exists btree_gist;

-- ============================================================
-- 1. PERFILES — datos de cada usuario registrado
--    (se crea automáticamente al registrarse, ver trigger abajo)
-- ============================================================
create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  email text,
  nombre text,
  nif text,
  direccion_fiscal text,
  telefono text,
  codigo_acceso text,                 -- lo asigna Luz a mano (puerta)
  es_admin boolean not null default false,
  contrato_aceptado_at timestamptz,   -- NULL = aún no ha firmado, no puede reservar
  created_at timestamptz not null default now()
);

-- Trigger: al registrarse un usuario, se crea su perfil
create or replace function public.handle_new_user()
returns trigger
language plpgsql security definer set search_path = public
as $$
begin
  insert into public.profiles (id, email) values (new.id, new.email);
  return new;
end;
$$;

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- ============================================================
-- 2. SALAS
-- ============================================================
create table public.salas (
  id serial primary key,
  nombre text not null,
  descripcion text,
  reservable boolean not null default true
);

insert into public.salas (nombre, descripcion, reservable) values
  ('Sala 1', 'Coaching / psicología, sin camilla', true),
  ('Sala 2', 'Ocupada por fijo mensual', false),
  ('Sala 3', 'Camilla y lavamanos', true),
  ('Sala 4', 'Grupal, 40 m²', true);

-- ============================================================
-- 3. MONEDERO — lotes de tiempo (consumo FEFO)
-- ============================================================
create table public.lotes (
  id bigint generated always as identity primary key,
  user_id uuid not null references public.profiles(id) on delete cascade,
  minutos_iniciales int not null check (minutos_iniciales > 0),
  minutos_restantes int not null check (minutos_restantes >= 0),
  origen text not null check (origen in ('bono', 'devolucion', 'carga_manual', 'gracia')),
  caduca_el timestamptz not null,     -- bono: 30 días desde la compra
  created_at timestamptz not null default now()
);

create index lotes_user_caducidad on public.lotes (user_id, caduca_el);

-- ============================================================
-- 4. RESERVAS Y BLOQUEOS — misma tabla, así el control de
--    solapamientos cubre también los bloqueos de Luz
-- ============================================================
create table public.reservas (
  id bigint generated always as identity primary key,
  user_id uuid references public.profiles(id) on delete set null,  -- NULL en bloqueos del centro
  sala_id int not null references public.salas(id),
  inicio timestamptz not null,
  fin timestamptz not null,
  tipo text not null check (tipo in
    ('horas', 'bloque_manana', 'bloque_tarde', 'bloque_dia', 'fija', 'bloqueo')),
  metodo_pago text check (metodo_pago in ('monedero', 'stripe', 'vale', 'admin')),
  importe_centimos int,               -- lo pagado (con IVA), en céntimos
  estado text not null default 'confirmada' check (estado in ('confirmada', 'cancelada')),
  created_at timestamptz not null default now(),
  check (fin > inicio),
  -- ANTI-SOLAPAMIENTO: imposible que dos reservas confirmadas
  -- coincidan en la misma sala, ni por un minuto
  constraint sin_solapes exclude using gist (
    sala_id with =,
    tstzrange(inicio, fin) with &&
  ) where (estado = 'confirmada')
);

create index reservas_user on public.reservas (user_id, inicio);
create index reservas_sala_inicio on public.reservas (sala_id, inicio);

-- ============================================================
-- 5. CONSUMOS — qué lote(s) pagó cada reserva
--    (una reserva puede repartirse entre varios lotes: FEFO)
-- ============================================================
create table public.consumos_lote (
  id bigint generated always as identity primary key,
  reserva_id bigint not null references public.reservas(id) on delete cascade,
  lote_id bigint not null references public.lotes(id),
  minutos int not null check (minutos > 0)
);

-- ============================================================
-- 6. VALES — bloques cancelados con +24h: importe válido
--    SOLO para comprar otros bloques, caduca a 30 días
-- ============================================================
create table public.vales (
  id bigint generated always as identity primary key,
  user_id uuid not null references public.profiles(id) on delete cascade,
  importe_centimos int not null check (importe_centimos >= 0),
  caduca_el timestamptz not null,
  created_at timestamptz not null default now()
);

-- ============================================================
-- 7. COLA DE ESPERA
-- ============================================================
create table public.cola_espera (
  id bigint generated always as identity primary key,
  user_id uuid not null references public.profiles(id) on delete cascade,
  sala_id int not null references public.salas(id),
  inicio timestamptz not null,
  fin timestamptz not null,
  estado text not null default 'esperando' check (estado in
    ('esperando', 'avisado', 'expirado', 'completado', 'cancelado')),
  avisado_at timestamptz,             -- cuándo se le avisó (ventana de 2 h)
  created_at timestamptz not null default now()
);

-- ============================================================
-- 8. SEGURIDAD (RLS) — cada usuario solo ve lo suyo;
--    Luz (admin) lo ve y gestiona todo
-- ============================================================
alter table public.profiles     enable row level security;
alter table public.salas        enable row level security;
alter table public.lotes        enable row level security;
alter table public.reservas     enable row level security;
alter table public.consumos_lote enable row level security;
alter table public.vales        enable row level security;
alter table public.cola_espera  enable row level security;

-- Función auxiliar: ¿el usuario conectado es admin?
create or replace function public.is_admin()
returns boolean
language sql stable security definer set search_path = public
as $$
  select coalesce((select es_admin from public.profiles where id = auth.uid()), false);
$$;

-- PERFILES: cada uno ve y edita el suyo; admin todos
create policy "perfil propio o admin (ver)" on public.profiles
  for select using (auth.uid() = id or public.is_admin());
create policy "perfil propio o admin (editar)" on public.profiles
  for update using (auth.uid() = id or public.is_admin());

-- SALAS: cualquier usuario logueado puede verlas; solo admin las cambia
create policy "ver salas" on public.salas
  for select using (auth.role() = 'authenticated');
create policy "admin gestiona salas" on public.salas
  for all using (public.is_admin()) with check (public.is_admin());

-- LOTES: cada uno ve los suyos; solo admin los crea/modifica a mano
create policy "ver mis lotes" on public.lotes
  for select using (auth.uid() = user_id or public.is_admin());
create policy "admin gestiona lotes" on public.lotes
  for all using (public.is_admin()) with check (public.is_admin());

-- RESERVAS: cada uno ve las suyas; admin todas
create policy "ver mis reservas" on public.reservas
  for select using (auth.uid() = user_id or public.is_admin());
create policy "admin gestiona reservas" on public.reservas
  for all using (public.is_admin()) with check (public.is_admin());
-- Nota: crear/cancelar reservas de usuarios irá por funciones del
-- servidor (siguiente paso), que aplican monedero FEFO y regla de 24 h.

-- CONSUMOS: visibles si la reserva es tuya; admin todo
create policy "ver mis consumos" on public.consumos_lote
  for select using (
    public.is_admin() or exists (
      select 1 from public.reservas r
      where r.id = reserva_id and r.user_id = auth.uid()
    )
  );
create policy "admin gestiona consumos" on public.consumos_lote
  for all using (public.is_admin()) with check (public.is_admin());

-- VALES: cada uno ve los suyos; admin gestiona
create policy "ver mis vales" on public.vales
  for select using (auth.uid() = user_id or public.is_admin());
create policy "admin gestiona vales" on public.vales
  for all using (public.is_admin()) with check (public.is_admin());

-- COLA: cada uno ve y apunta lo suyo; admin todo
create policy "ver mi cola" on public.cola_espera
  for select using (auth.uid() = user_id or public.is_admin());
create policy "apuntarme a la cola" on public.cola_espera
  for insert with check (auth.uid() = user_id);
create policy "salir de mi cola" on public.cola_espera
  for update using (auth.uid() = user_id or public.is_admin());
create policy "admin gestiona cola" on public.cola_espera
  for all using (public.is_admin()) with check (public.is_admin());

-- ============================================================
-- 9. OCUPACIÓN — calendario de disponibilidad SIN nombres
--    (los usuarios ven "ocupado", nunca de quién es la reserva)
-- ============================================================
create view public.ocupacion as
  select sala_id, inicio, fin
  from public.reservas
  where estado = 'confirmada';

revoke all on public.ocupacion from anon;
grant select on public.ocupacion to authenticated;

-- ============================================================
-- LISTO. Comprueba en Table Editor que aparecen las 7 tablas.
-- ============================================================
