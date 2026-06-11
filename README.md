# App de Reservas · Espacio Integral Bilbao

App de reservas a medida para **Espacio Integral Bilbao**, un coworking de terapeutas con 4 salas de alquiler. Sustituye a TIMP. Su pieza central es el **monedero de tiempo**: bonos de horas que se descuentan por la duración real de cada reserva (consumo FEFO: se gasta antes el lote que caduca primero).

## Probar la app

La app está publicada con GitHub Pages:

- **Reservas:** `index.html` — monedero, salas, selector de hora en dos pasos, bloques mañana/tarde/día, cancelación con regla de 24 h y panel de gestora.
- **Registro:** `registro.html` — alta en 4 pasos con datos fiscales, contrato con scroll obligatorio y firma.

**Modo demo:** todavía no hay servidor. Los datos (saldo, reservas, vales) se guardan en el navegador (`localStorage`), así que no se pierden al recargar, pero solo existen en tu dispositivo. El botón «Restablecer demo» del banner los borra. Los pagos son simulados.

## Estructura

| Archivo | Qué es |
|---|---|
| `index.html` | App de reservas (prototipo funcional, modo demo) |
| `registro.html` | Registro y firma de condiciones |
| `supabase-esquema.sql` | Esquema de base de datos para Supabase (fase motor) |
| `motor-supabase.sql` | Lógica de servidor: anti-solapamiento, FEFO, RLS (fase motor) |
| `especificacion.md` | Especificación funcional completa (documento vivo) |
| `plan-lanzamiento.md` | Revisión técnica y plan de puesta en marcha |

## Arquitectura prevista (producción)

- **Frontend:** estático (Netlify o GitHub Pages), PWA instalable en el móvil.
- **Motor:** Supabase (Postgres + Auth, servidores UE → RGPD). Anti-solapamiento con restricción `EXCLUDE` en la base de datos y monedero calculado solo en servidor.
- **Pagos:** Stripe con verificación por webhook. Bizum/transferencia con carga manual de saldo.
- **Email transaccional:** confirmaciones, recordatorios y avisos de caducidad.

Los tres «no negociables» antes de salir a producción: anti-solapamiento en la base de datos, monedero calculado solo en servidor y pagos acreditados solo por webhook.

## Tarifa 2025 (+IVA)

| Producto | Precio |
|---|---|
| Hora suelta | 13,50 €/h |
| Bono 10 h (caduca a 30 días) | 112,50 € |
| Mañana (08:00–14:30) | 47,25 € |
| Tarde (14:30–21:00) | 50,00 € |
| Día entero (08:00–21:00) | 81,00 € |

---

Espacio Integral Bilbao · Colón de Larreategui 26, 5D-G · Horario 08:00–21:00
