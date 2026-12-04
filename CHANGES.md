# VPS Raid 0.1.9-alpha

- Nombres oficiales de Blizzard para las bandas de Forever en esES.
- Nombres de jefes revisados en la biblioteca de tácticas de Núcleo de Magma y Guarida Alanegra.
- Official Forever raid names in esES and localized boss names in the Classic tactics library.

# VPS Raid 0.1.8-alpha

- Menús emergentes opacos y selectores de banda y rol ajustados al espacio de Preparación.
- Revisadas las traducciones de navegación y acciones.
- Opaque popup menus and compact raid and role selectors in Preparation.
- Reviewed navigation and action translations.

# VPS Raid 0.1.7-alpha

- Permisos muestra una ficha traducida por cargo y un acceso a Personal.
- Permissions now displays a localized role card and a shortcut to Staff.

# VPS Raid 0.1.6-alpha

- Corregido el botón de administración. La corona se dibuja como icono y su nombre aparece al pasar el ratón.
- Fixed the administration button. The crown renders as an icon and its label appears on hover.

# VPS Raid 0.1.4-alpha

- Nuevo emblema en la barra lateral, el minimapa y la lista de addons.
- Added the new crest to the sidebar, minimap and addon list.

# VPS Raid 0.1.3-alpha

- Recuperados la paleta Glass, los marcos, el arte, la cabecera, la barra lateral y los controles originales de VPS Hub para la ventana de VPS Raid.
- Restored the original VPS Hub Glass palette, frames, artwork, header, sidebar and controls for the VPS Raid window.

# VPS Raid 0.1.2-alpha

- El historial de adjudicaciones y las estadísticas de reparto usan el equipo seleccionado. El botín personal sin equipo sigue disponible en Mi botín.
- Ajustes ofrece tres frecuencias de comprobación de sincronización (5, 15 y 30 min más un pequeño desfase). El perfil se aplica al programar el siguiente ciclo.
- La captura automática de botín personal solo se activa en raid. La adjudicación heredada vuelve a comprobar al líder y al destinatario.

- Award history and distribution statistics are scoped to the current team. Personal drops without a team remain available in My Loot.
- Settings now offers three synchronization check intervals (5, 15 and 30 min plus jitter). The new setting applies when the next cycle is scheduled.
- Automatic personal loot tracking is raid-only. Legacy awards recheck leadership and recipient membership.

# VPS Raid 0.1.1-alpha

- Corregido el error repetido del tooltip al abrir la ventana.
- Fixed the recurring tooltip error when opening the window.

# VPS Raid 0.1.0-alpha

## Instalación y uso

1. Extrae la carpeta `VPSRaid` del ZIP en `_forever_/Interface/AddOns`.
2. Activa VPS Raid en la lista de addons del cliente y abre `/vpsraid`.
3. Usa **Eventos** para inscribirte en una banda o **Equipos → Equipos de banda** para crear y seleccionar un equipo. Al crear un evento se asocia al equipo seleccionado.
4. Usa **Preparación** para consultar consumibles, beneficios, comprobación y bloqueos. **Estrategias** reúne tácticas y mapa. **Botín** incluye reservas, reglas y DKP. **Informes** abre el registro de combates.
5. Con el botón del minimapa puedes abrir la ventana con clic izquierdo y Ajustes con clic derecho. Arrástralo para moverlo.

Comandos principales: `/vpsraid`, `/vpsraid help`, `/vpsraid settings`, `/vpsraid perf 60`, `/vpsraid perf 300`, `/vpsraid perf report`, `/vpsraid perf stop` y `/vpsraid sync`.

## Changelog en español

- Extraídas las 15 herramientas de banda de VPS Hub 2.4.0-beta.20 y organizadas en Inicio, Eventos, Equipos, Preparación, Estrategias, Botín, Informes y Ajustes.
- Portada con próxima banda, inscripción, ocupación, composición por rol, DKP, asistencia registrada y durabilidad.
- Núcleo independiente con presencia ligera, botón de minimapa, español e inglés, replicación de datos de banda y perfilador.
- Equipos con identificador estable, selección local y asociación con eventos nuevos. Libros de EPGP y DKP separados por equipo.
- Subastas DKP con puja por chat, comprobación de saldo, extensión limitada y cargo al confirmar la entrega.

## English changelog

- Extracted the 15 raid tools from VPS Hub 2.4.0-beta.20 and organized them into Home, Events, Teams, Preparation, Strategies, Loot, Reports and Settings.
- Added a dashboard with the next raid, signup status, capacity, role counts, DKP, recorded attendance and durability.
- Added standalone startup, a lightweight guild roster, a minimap button, English and Spanish UI, raid data replication and profiling.
- Added stable team IDs, selection and new event association, with separate EPGP and DKP ledgers per team.
- Added DKP auctions with raid-chat bidding, balance checks, bounded overtime and charging after delivery confirmation.

## Auditoría de dependencias

| Origen | Decisión |
| --- | --- |
| Raid, RaidPlanner y RaidTime | Extraídos para eventos, estados de inscripción, calendario de creación, formación y disponibilidad. |
| Roster y asistencia de OfficerData | Plantillas, titulares, suplentes y ausencias extraídos. Registro ligero de asistencia al derrotar un jefe. |
| RaidPrep, RaidCheck, BuffMonitor, BuffPage y Lockouts | Extraídos para preparación, comprobaciones, beneficios y bloqueos. |
| RaidBoard, RaidCheck, BossPos, DungeonMaps y BossTactics | Extraídos para tácticas y mapa. La base general de mazmorras se redujo a nombres de mapas de respaldo. |
| LootMaster, LootRules, LootPoints y SoftRes | Extraídos para roll, prioridades, reservas, EPGP, consejo, GDKP y reglas. Las pruebas en cliente de estos flujos siguen pendientes. |
| WipeReport | Extraído para informes de encuentros, muertes y wipes. |
| Core y RaidSim | Extraídas funciones de identidad, eventos, temporizadores, diagnóstico y consultas reales del grupo. |
| Radar, Profile, Alts y Admin | Sustituidos por roster de Blizzard, consulta de rol, identidad de personaje y validación de rango. |
| UI Kit, Locale, Comm, Store y SyncRules | Reutilizados el kit, los textos que aparecen en las páginas extraídas y el transporte con cola, versiones y sincronización. Nueva ventana y servicios propios. |

El paquete omite los módulos de tablón, grupos de mazmorras, Crafting, mejoras, GearMatch, mercado y subastas de la casa de subastas, misiones, nivelación, reclutamiento, Gathering, posición de miembros, fogatas, crónica, Rank, insignias, recompensas, administración general, personalización global y utilidades sociales. El kit visual y el transporte reutilizados todavía contienen funciones y referencias históricas que requieren otra revisión.

## Identidad y sincronización

El addon carga desde `VPSRaid.toc`, usa `VPSRaidDB` y registra los prefijos `VPSRAID1`, `VPSRAID2` y `VPSRAID3`. Las colecciones replicadas se acotan a eventos, inscripciones, botín, requisitos, puntos, formación, asistencia, plantillas, ausencias, tácticas, reservas, interés en bandas, ajustes, equipos y DKP. Los registros llevan alcance de hermandad y reino. Se reutilizan las revisiones, la caché de digests y el intercambio por lotes UB2/SYNCDONE. La cola de envío se activa cuando tiene paquetes.

La primera versión usa rango 0 o 1 para administrar datos compartidos. Cada libro DKP tiene un responsable único, que es quien creó el equipo. La información compartida del equipo es visible para la hermandad. Si VPS Hub conserva activas sus herramientas de banda, ambos addons pueden generar avisos similares y cada uno usará sus propios datos.

## Equipos y DKP

Selecciona el equipo en **Equipos → Equipos de banda** antes de crear el evento o gestionar el botín. Los eventos, la asistencia registrada y los libros de puntos llevan el identificador de equipo. La plantilla heredada se configura en su propia pestaña. Los registros históricos heredados de botín y todas sus vistas todavía requieren aislamiento completo por equipo.

Para probar DKP, crea un equipo con el método DKP, selecciónalo y abre **Botín → DKP**. El responsable puede cargar saldos con **Ajustar puntos**. Para subastar, el responsable también debe ser el líder de la banda. Enlaza un objeto, configura el mínimo, incremento y duración, e inicia la ronda. Los participantes pueden escribir `!need`, `!offspec`, `!transmog` o `!pass`, seguido de `!bid 100`. Después del plazo, pulsa **Cerrar pujas**, entrega el objeto con el juego y pulsa **Confirmar entrega**. El cargo usa el identificador de la ronda, de modo que confirmar dos veces no vuelve a descontar puntos. Para corregir un cargo confirmado, registra un ajuste con su motivo. Limita la participación por chat a una sola ronda activa del responsable.

## API de integración

| Llamada | Resultado |
| --- | --- |
| `VPSRaidAPI.version` | Versión instalada. |
| `VPSRaidAPI.Open(page)` | Abre la página, por ejemplo `home`, `raid`, `loot` o `settings`. |
| `VPSRaidAPI.NextEvent()` | Copia del siguiente evento confirmado del personaje con `id`, `title`, `startsAt` y `team`. |
| `VPSRaidAPI.Signup(id)` | Estado y rol de la inscripción personal. |
| `VPSRaidAPI.DKP(teamId)` | Saldo DKP personal para el equipo indicado. |
| `VPSRaidAPI.Subscribe(handler)` | Observa cambios de eventos, inscripciones y puntos. Devuelve una función para cancelar la suscripción. |

## Validación y límites de la alpha

Se compiló cada Lua declarado en el TOC con Lua 5.1 y se simuló la carga independiente en esES y enUS. La simulación abrió las 19 páginas, creó dos equipos, creó un evento con equipo, registró una inscripción, rechazó una puja superior al saldo y otra duplicada, comprobó que la puja no descontaba puntos, confirmó un único cargo de 120 sobre 250 y verificó la separación entre equipos y hermandades.

Faltan pruebas dentro de WoW Forever, con ambos addons activos y con varios jugadores. Tampoco se han medido FPS, CPU, memoria ni sincronización en hermandades de 100 a 700 miembros. Sigue pendiente completar la migración, la delegación y privacidad de equipos, los alters vinculados, la configuración automática de premios DKP, la recuperación distribuida de subastas y la validación del calendario de Blizzard y de las adjudicaciones reales. La portada usa el arte de instancia que el cliente devuelve y el nombre de la hermandad activa.

VPS Raid deriva de VPS Hub, de Messihas y Momon, y de OASIS 0.6.715 de Oasis Addons. Consulta LICENSE, CREDITS.txt, THIRD_PARTY_NOTICES.md y UPSTREAM-PERMISSION.md.
