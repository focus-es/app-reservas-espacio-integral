# Espacio Integral Bilbao — App de Reservas
### Documento de especificación · guion vivo del proyecto

*Última actualización: 11 de junio de 2026*

Este documento recoge todo lo decidido hasta ahora. Sirve como guion de construcción y como "contrato" de lo que vamos a montar. Se irá actualizando a medida que cerremos puntos.

---

## 1. Qué es

App de reservas a medida para **Espacio Integral Bilbao**, un coworking de terapeutas con 4 salas de alquiler. Sustituye a **TIMP** (demasiado complejo, pensado para gimnasios). El motivo principal del cambio es el **monedero de tiempo**: poder vender bonos de horas que se descuentan por la duración real de cada reserva, en vez de sesiones fijas.

## 2. Arquitectura técnica

- **Frontend** (lo que ve el usuario): alojado en Netlify, con logo y estética propios, enlazado o incrustado desde la web actual.
- **Motor** (base de datos + login): Supabase (servidores en Europa → RGPD).
- **Pagos**: Stripe (ya en uso). Bizum, posible añadido posterior; mientras tanto, recarga manual de saldo.
- **Acceso físico al local**: sistema **aparte, no integrable**. Los códigos se gestionan a mano (ver punto 11).

## 3. Salas y horario

- **4 salas**, todas con la misma lógica de reserva:
  - **Sala 1** — Coaching / psicología, sin camilla.
  - **Sala 2** — Ocupada con un fijo mensual → marcada como no disponible en el sistema.
  - **Sala 3** — Camilla y lavamanos.
  - **Sala 4** — Grupal, 40 m².
- **Horario de apertura:** 08:00 – 21:00 (13 h al día). **Confirmado (11 jun 2026):** se mantiene 8:00–21:00; corregir la hoja de tarifas impresa (que indica 8:30–21:30).

## 4. Duraciones y bloques

- **Bloques sueltos:** desde **60 min** mínimo, en saltos de **10 min**, hasta un máximo de **5 h**.
- **Hora de inicio:** seleccionable cada **5 minutos** (08:00, 08:05, 08:10…), mediante un selector en dos pasos (primero la hora, luego los minutos) para que no sature la pantalla.
- **Bloques grandes:**
  - Mañana entera: 08:00 – 14:30 = **6,5 h**
  - Tarde entera: 14:30 – 21:00 = **6,5 h**
  - Día entero: 08:00 – 21:00 = **13 h**
- **Sin margen automático.** Las reservas pueden ir pegadas; cada usuario incluye su propio tiempo de preparación dentro de su reserva. Se cobra exactamente lo reservado.
- **Solo sesiones individuales o de pareja.** Toda reserva self-service de la app es para uso individual o de dos personas. Las **modalidades fijas** y los **grupos** van por contacto (ver punto 21).

## 5. Monedero de tiempo (el corazón)

- El usuario compra **bonos = saldo de tiempo** que se descuenta por la duración real de cada reserva.
- Varios bonos = **"lotes"**, cada uno con sus horas y su **fecha de caducidad**. **Regla (11 jun 2026): el bono de 10 h caduca a los 30 días de la compra** (ya no a fin de mes; así comprar el día 28 no penaliza).
- **Consumo FEFO** (*first expired, first out*): al reservar se gasta primero el lote que **caduca antes**; si no llega, continúa automáticamente con el siguiente. Una misma reserva puede repartirse entre varios lotes.
- *Ejemplo:* reservas 120 min y tienes 50 min en el lote que vence pronto → coge esos 50 y los 70 restantes del siguiente. Nada se desperdicia.
- El monedero muestra el **saldo total** + **desglose por lote** + **avisos de caducidad**.

## 6. Precios — Tarifa 2025 (dos lógicas de cobro)

El negocio cobra de **dos formas distintas** y la app las trata por separado:

**A) Por horas (monedero / hora suelta).** Reservas de duración libre (60 min mín., saltos de 10 min). Se paga por tiempo exacto.

| Producto | Precio +IVA | €/hora |
|---|---|---|
| Hora suelta | 13,50 €/h | 13,50 |
| Bono 10 h (caduca a 30 días) | 112,50 € | 11,25 |

**B) Por bloques (productos a precio cerrado).** Mañana, tarde y día son **productos con precio fijo**, ya con su descuento metido. **No se descuentan del monedero**: se pagan a su precio.

| Bloque | Precio +IVA | €/hora implícito |
|---|---|---|
| Mañana (6,5 h) | 47,25 € | 7,27 |
| Tarde (6,5 h) | 50,00 € | 7,69 |
| Día (13 h) | 81,00 € | 6,23 |

> **Por qué separadas:** los bloques cuestan mucho menos por hora que el bono. Si salieran del monedero (a 11,25 €/h), una mañana costaría 73 € en vez de 47,25 €. Por eso el monedero es solo para el mundo "por horas" y los bloques son producto.

**Caducidad del bono:** el bono de 10 h **caduca a los 30 días de la compra**; lo no usado se pierde, con aviso ~1 semana antes.

**IVA y facturación:** los precios se muestran **+IVA (21 %)** como en la tarifa; Stripe cobra el total con IVA. La **factura la emite la dueña** desde su propio sistema (no automáticas desde Stripe).

## 7. Hora suelta y pago de bloques

- **Hora suelta:** para quien no tiene bono. **13,50 €/h** +IVA, cobro por tiempo exacto (ej. 80 min = 18,00 € +IVA). Se paga con Stripe; no deja saldo.
- Al reservar **por horas**, el usuario elige método: **Monedero** (si tiene saldo) u **Hora suelta**. Si no le llega el saldo, salta a hora suelta.
- Al reservar un **bloque** (mañana/tarde/día), se paga su **precio cerrado** con Stripe (sin opción de monedero).
- Mínimo 60 min en el modo por horas.

## 8. Cancelaciones (regla de 24 h)

- Se puede cancelar una reserva propia.
- **Con 24 h o más de antelación:** se devuelve el **tiempo al monedero** (no dinero).
  - Si era de bono → vuelve a su lote con su caducidad original.
  - Si era sesión suelta → se abona como saldo que **caduca a los 30 días** de la cancelación.
  - Si era un **bloque** (mañana/tarde/día) → genera un **vale por el importe pagado** (ej. 47,25 €), **válido solo para comprar otros bloques**, caducidad 30 días. Si el nuevo bloque cuesta más, se paga la diferencia; si cuesta menos, el resto queda en el vale. **"Mover" un bloque de fecha** = cancelar (sale el vale) + reservar el nuevo con el vale (0 €): un solo mecanismo. *Al ser válido solo para bloques, no hay forma de llenar el monedero barato.* **(Decidido 11 jun 2026.)**
- **Con menos de 24 h:** no se devuelve el tiempo. El sistema avisa de ello antes de confirmar la cancelación.

**Modificar una reserva (sin cancelar):** se permite con **24 h o más** de antelación. El usuario puede ajustar la duración o la hora; si reduce el tiempo (ej. tenía 3 h y solo necesita 2 h), la diferencia vuelve al monedero con la misma lógica de la regla de 24 h. Con menos de 24 h no se puede modificar.

## 9. Cola de espera *(fase motor)*

- Si una franja está ocupada, el usuario puede **ponerse en cola**.
- Cuando alguien cancela y se libera, el sistema avisa por email al **primero de la cola** y le da una **ventana corta (ej. 2 h)** para cogerla antes de pasar al siguiente.
- Requiere el motor real (varios usuarios simultáneos); no es del prototipo.

## 10. Registro y onboarding

Al registrarse, el usuario:

1. Crea su cuenta (email + contraseña, con verificación de email).
2. Firma un **contrato con las condiciones generales**.
3. Introduce sus **datos de facturación**: nombre/razón social, **NIF**, dirección fiscal, teléfono.
4. Acepta (casillas obligatorias): **condiciones de uso**, **política de cancelación (24 h)**, **normas de la casa**, **liberación de responsabilidad** (profesional independiente; el centro solo alquila la sala — añadida 11 jun 2026, pendiente de revisión por abogado) y **política de privacidad (RGPD)**.

Sin completar esto, no puede reservar.

- **Modelo:** registro **abierto pero sin saldo**. Cualquiera puede crear cuenta, pero no reserva hasta comprar un bono/suelta o hasta que la administradora le cargue saldo (pagos por Bizum/transferencia).

## 11. Código de acceso (manual)

- Cada usuario tiene un **código personal e intransferible** para entrar al local.
- El sistema de entrada va **aparte** y no es integrable, así que el código se asigna **a mano**: cuando alguien se registra, la administradora recibe el aviso y le entrega su código.
- La app **guarda y muestra** ese código en el perfil de cada usuario (campo gestionado por la administradora).

## 12. Vistas del usuario

- **Mis reservas:** sus próximas sesiones (lista o calendario) para controlar lo que tiene cogido, con opción de cancelar.
- **Calendario de disponibilidad:** vista de las salas con huecos libres/ocupados para mirar semanas adelante antes de reservar, **sin ver nombres ajenos**.
- **Monedero:** saldo total, lotes y caducidades.
- **Perfil:** datos de factura y su código de acceso.

*(Ambas versiones del calendario quedan incluidas.)*

## 13. Incidencias

- Botón **"Reportar incidencia"** que envía un **email** a la administradora o abre un **enlace a WhatsApp**.
- Sin chat en vivo (poco aporte / mucho mantenimiento para un centro pequeño).

## 14. Avisos por email

- Confirmación de reserva.
- Recordatorio antes de la sesión.
- Aviso de caducidad próxima de un bono (**~1 semana antes**, recordando los minutos que quedan, ya que al caducar se pierden).
- Confirmación de cancelación.
- Aviso a la administradora cuando alguien se registra (para entregar el código).
- Aviso al primero de la cola de espera cuando se libera una franja.

## 15. Privacidad y RGPD

- Reservas ajenas se muestran **sin nombre** ("ocupado").
- Datos alojados en Supabase (UE).
- Política de privacidad aceptada en el registro; derecho de acceso y borrado.

## 16. Panel de administración (la dueña)

- **Calendario de las 4 salas** de un vistazo.
- **Socios** con su saldo y sus datos.
- **Carga de saldo manual** (cuando alguien paga por Bizum/transferencia).
- **Bloquear salas:** mañana, tarde, día entero, franja personalizada o cerrar todo el centro un día (visita, uso propio, festivo…). Por día concreto. Avisa si hay una reserva dentro.
- **Reservas/bloqueos sin límite de antelación:** la dueña puede reservar o bloquear con más de 3 meses de adelanto (los usuarios tienen tope de 3 meses; ella no).
- **Ficha de cada usuario:** ver su saldo y lotes, y poder **dar tiempo de gracia o ampliar una caducidad** de forma manual en casos extraordinarios (no es lo normal).
- Gestión del código de acceso de cada usuario.
- Gestión de la Sala 2 (fijo mensual).
- **Alta de reservas fijas/recurrentes:** dar de alta una sala fija un día y hora a la semana para un socio (modalidad mensual), una vez acordada por contacto (ver punto 21).

## 17. Reglas (ya decididas)

- **Antelación máxima** para reservar: **3 meses** para el usuario. La dueña, sin límite (ver punto 16).
- **Modificar** una reserva: **sí**, con 24 h o más de antelación, ajustando duración/hora; la diferencia vuelve al monedero (ver punto 8).
- **Minutos de un bono que caduca sin gastar:** **se pierden**, con **aviso ~1 semana antes**. La dueña puede dar gracia/ampliar caducidad a mano en casos extraordinarios (ver punto 16).
- **Caducidades (11 jun 2026):** bono → 30 días desde la compra · devolución de suelta → 30 días desde la cancelación · bloque cancelado → vale por el importe, válido solo para bloques, 30 días (sirve también para mover el bloque de fecha).
- **Idioma:** **solo castellano**.
- **Facturación con IVA:** Stripe cobra con **IVA incluido**; la **factura la emite la dueña** desde su propio sistema (ver punto 6).

## 18. Estado actual

- **Prototipo clicable** funcionando (HTML único): 4 salas, horario 08:00–21:00, bloques sueltos cada 5 min y bloques grandes, monedero con lotes FEFO, sesión suelta, cancelación 24 h, panel de gestora para bloquear salas. Estética y logo de marca (azul petróleo + turquesa).
- Precios y logo: de ejemplo, a falta de los definitivos.

## 19. Siguientes pasos

1. Cerrar **precios reales** (documento de tarifas) y **logo** definitivo.
2. Decidir las **reglas pendientes** del punto 17.
3. Conectar el **motor** (Supabase: login + base de datos + no-solapamientos).
4. Lógica **multi-bono** y **cola de espera** sobre datos reales.
5. **Registro** con contrato, datos fiscales y políticas.
6. **Stripe** (pagos y facturación) + carga manual de saldo.
7. **Avisos por email**.
8. **Panel de administración**.
9. **Pruebas** con la dueña y un par de terapeutas de confianza.
10. **Producción**.

## 20. Pendiente de la dueña

- Documento de **tarifas** (para fijar precios reales).
- Archivo del **logo** (PNG con fondo transparente, ideal).

*(Las reglas del punto 17 ya están decididas.)*

## 21. Modalidades especiales: reservas fijas y grupos

Ni las reservas fijas ni los grupos se reservan en la app: van por **contacto** (mismo canal que incidencias: email / WhatsApp), para que la dueña pueda negociar y dar (o no) una oferta.

**Reservas fijas / mensualidades** (mismo día y hora cada semana, durante semanas o meses):

- Botón **"Modalidades fijas / mensualidades"** con un texto tipo: *"¿Quieres una sala fija un día a la semana? Escríbenos y te hacemos una propuesta."* Abre el canal de contacto.
- La dueña negocia precio/oferta y, una vez acordado, **da de alta la reserva recurrente desde el panel de admin** (igual que el fijo de la Sala 2).
- **Precios de referencia (Tarifa 2025, +IVA):** Mañana fija/semana/mes 129 € · Tarde fija/semana/mes 140 € · Día fijo/semana/mes 215 € · Sala fija mañanas/mes 350 € · Sala fija tardes/mes 400 € · Sala fija jornada completa desde 600 €.

**Grupos:**

- Botón/aviso **"¿Sesiones grupales?"** que abre el mismo canal de contacto.
- **Reglas:** entre semana **no** se aceptan grupos, salvo **a última hora de la tarde** (algo más grande, tipo mindfulness). **Fines de semana sí** se aceptan grupos.
- La Sala 4 (40 m²) puede reservarse por la app para uso individual; el uso **grupal** se acuerda con el centro.
- **Precios de referencia (Tarifa 2025, +IVA):** Sala 4 grupos entre semana 16 €/h (última hora de la tarde) · Sala 4 mañana o tarde fin de semana 70 € · Sala 4 jornada completa fin de semana 120 €.

> Recordatorio general en la app: las reservas son para **sesiones individuales o de pareja**.
