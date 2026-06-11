# Revisión de la app y plan de puesta en marcha
### Espacio Integral Bilbao · 11 de junio de 2026

---

## 1. Estado actual: qué tenemos y qué es de verdad

El prototipo (registro + reservas) está muy bien resuelto a nivel de producto: la lógica FEFO del monedero, el selector de hora en dos pasos, la separación bonos/bloques y la regla de 24 h funcionan y la interfaz es clara y móvil-first.

Pero es importante tener claro que **hoy es una maqueta clicable, no una app**: todos los datos viven en la memoria del navegador (se pierden al recargar), la fecha "actual" está fijada al 10 de junio de 2026 en el código, no hay login real, los pagos son simulados y el registro no guarda nada. Esto es lo esperado en esta fase — el siguiente paso es conectar el "motor".

*Nota (11 jun 2026, versión del repositorio): los datos del modo demo ya persisten en el navegador (localStorage) y la fecha es la real del dispositivo. Lo demás sigue pendiente de la fase motor.*

## 2. Puntos críticos detectados (revisión técnica)

Por orden de importancia. Ninguno es grave en un prototipo; **todos deben resolverse antes de producción**.

**Críticos (seguridad / dinero):**

1. **Doble reserva (race condition).** La comprobación de solapamientos se hace en el navegador. Con dos usuarias reservando a la vez, ambas verían el hueco libre y las dos reservas entrarían. Solución: restricción de exclusión en la base de datos (Postgres `EXCLUDE` sobre rango horario por sala) — la base de datos rechaza físicamente la segunda reserva. Es la pieza más importante del motor.
2. **El monedero debe vivir en el servidor.** Ahora el saldo y el descuento FEFO se calculan en el navegador: en producción cualquiera con conocimientos podría manipular su saldo. Toda la lógica de saldo, FEFO, cobros y devoluciones debe ejecutarse en el servidor (función de base de datos), y el navegador solo mostrar el resultado.
3. **Verificación de pagos por webhook.** Nunca dar saldo o confirmar reserva porque "el navegador dice que pagó": Stripe debe notificar al servidor (webhook firmado) y solo entonces se acredita.
4. **Saneado de textos.** El código inserta textos con `innerHTML`; con datos reales de usuarios habría riesgo XSS. Fácil de corregir al conectar el motor.

**Reglas de negocio con cabos sueltos:**

5. **Bono comprado a fin de mes.** Resuelto (11 jun 2026): el bono caduca a los 30 días de la compra.
6. **Devolución de hora suelta cancelada.** Resuelto (11 jun 2026): caduca a los 30 días de la cancelación.
7. **Reembolso de bloques.** Resuelto (11 jun 2026): vale por el importe, válido solo para bloques, 30 días.
8. **Aceptación del contrato con valor probatorio.** El "scroll para firmar" está bien como UX, pero en el servidor hay que guardar qué versión del contrato aceptó, cuándo y desde qué cuenta (sello de tiempo). Y el NIF necesita validación de formato real.

**Menores:** zona horaria explícita (Europe/Madrid, cambios de hora), accesibilidad de los chips clicables (teclado/lector de pantalla), y alinear el horario 8:00–21:00 con la tarifa impresa (8:30–21:30) — confirmado: se mantiene 8:00–21:00 y se corrige la hoja impresa.

## 3. Arquitectura de producción (la prevista es la correcta)

La elección Netlify + Supabase + Stripe es muy adecuada para este tamaño y responde directamente a tu preocupación de que "no se caiga":

- **Netlify** sirve la parte visual como archivos estáticos en CDN global: prácticamente imposible de tumbar, sin servidor que mantener.
- **Supabase** (Postgres gestionado, servidores UE → RGPD) lleva login, base de datos y las funciones de servidor. Con el plan Pro: copias de seguridad diarias con 7 días de retención.
- **Stripe** maneja los pagos: los datos de tarjeta nunca tocan nuestra app (cumplimiento PCI delegado).
- **Email transaccional** (Resend o Brevo): confirmaciones, recordatorios, avisos de caducidad.

No hay servidores propios que parchear ni que se queden sin disco: el mantenimiento se reduce a casi cero y la disponibilidad la garantizan proveedores con SLA. Las claves de seguridad: RLS (seguridad por filas) activada en todas las tablas, toda la lógica de dinero en servidor, webhooks firmados y backups del plan Pro.

## 4. Costes

| Concepto | Coste |
|---|---|
| Supabase Pro (necesario en producción: backups, sin pausas) | ~25 $/mes (~23 €) |
| Netlify | 0 € (plan gratuito sobra para este uso) |
| Email transaccional (Resend/Brevo, capa gratuita ~3.000/mes) | 0 € |
| Dominio propio (ej. reservas.espaciointegralbilbao.com) | 0 € si ya hay dominio; si no, ~12 €/año |
| Stripe | Sin cuota fija. ~1,5 % + 0,25 € por cobro con tarjeta europea estándar |
| **Total fijo** | **~25–30 €/mes** |

Ejemplo Stripe: un bono de 112,50 € deja ~1,94 € de comisión. **Importante:** el plan gratuito de Supabase no vale para producción — pausa el proyecto tras una semana sin actividad y no tiene backups; eso sería exactamente la app "caída".

## 5. Cómo se la instala la gente en el móvil: PWA

No hace falta (ni conviene) pasar por App Store / Google Play. La app será una **PWA** (aplicación web progresiva):

- La usuaria abre el enlace, y el navegador ofrece **"Añadir a pantalla de inicio"**: queda el icono con el logo (ya los tenemos en la carpeta) como una app normal, a pantalla completa, sin barra del navegador.
- En Android aparece aviso de instalación automático; en iPhone es Compartir → "Añadir a pantalla de inicio" (pondremos una mini-guía con capturas dentro de la app).
- Ventajas frente a las tiendas: cero coste (Apple cobra 99 $/año, Google 25 $), sin esperar revisiones, y cada mejora llega a todo el mundo al instante sin que nadie actualice nada.
- Técnicamente: añadir `manifest.json` + service worker + iconos a partir de los logos. Medio día de trabajo.

Para 20–50 terapeutas de un centro, una PWA es la opción estándar y correcta. Si algún día se quisiera estar en las tiendas, la misma PWA se puede empaquetar (PWABuilder/TWA) sin rehacer nada.

## 6. Plan de puesta en marcha

| Fase | Qué se hace | Criterio de "hecho" |
|---|---|---|
| 1. Motor | Supabase: tablas, login, RLS, **anti-solapamiento en BD**, FEFO en servidor | Dos reservas simultáneas al mismo hueco → una falla |
| 2. Conexión | La interfaz actual lee/escribe datos reales | Recargar la página no pierde nada |
| 3. Pagos | Stripe Checkout + webhooks; carga manual de saldo (Bizum/transferencia) | El saldo solo aparece tras webhook confirmado |
| 4. Emails | Confirmaciones, recordatorios, avisos de caducidad, alta de usuaria | Llegan y no van a spam |
| 5. Panel admin | Calendario 4 salas, socias, bloqueos, fijos, códigos de acceso | La dueña opera sin ayuda |
| 6. PWA + dominio | Manifest, iconos, dominio propio, HTTPS | Instalable en Android e iPhone |
| 7. Piloto | 2–3 semanas con la dueña + 2 terapeutas de confianza, dinero real | Un ciclo completo: bono → reservas → cancelación → caducidad |
| 8. Lanzamiento | Migración de socias desde TIMP (saldos pendientes incluidos), convivencia 1 mes | TIMP dado de baja |

Consejo para el piloto: probar a propósito los casos feos — cancelar a 23 h, bono que caduca con reserva futura, dos personas al mismo hueco, pago que falla a medias.

## 7. Resumen ejecutivo

La app está bien diseñada y la arquitectura elegida es sólida, barata (~25–30 €/mes) y muy difícil de tumbar. Los tres "no negociables" antes de salir: anti-solapamiento en la base de datos, monedero calculado solo en servidor y pagos acreditados solo por webhook. Distribución por PWA, sin tiendas. Quedan por cerrar los detalles de la fase 3 (pagos) con la dueña.

---

*Fuentes de precios: [Supabase Pricing](https://supabase.com/pricing) · [Stripe Tarifas](https://stripe.com/pricing) · [Comisiones Stripe España](https://getquipu.com/blog/comisiones-stripe/)*
