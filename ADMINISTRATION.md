# VPS Raid 0.1.5-alpha

## ES

- Añadido el panel Administración de bandas con botón de corona y pestañas Personal, Equipos, Permisos, Configuración general y Auditoría.
- El Guild Master puede nombrar administradores de bandas. Los oficiales de Blizzard necesitan una asignación explícita.
- Los administradores pueden crear, editar y archivar equipos existentes y asignar líderes, asistentes, maestros de botín y consejeros.
- Añadidas comprobaciones por equipo para eventos, formación, botín y puntos. Los cargos se sincronizan y los revocados conservan su revisión.

## EN

- Added the crown and Raid Administration pages for staff, teams, permissions, general settings and audit.
- Guild Masters appoint Raid Administrators. Blizzard officer rank alone grants no raid administration access.
- Raid Administrators can manage existing teams and appoint leaders, assistants, loot masters and councillors.
- Added team-scoped checks for raid events, lineups, loot and points. Assignments synchronize and revocations retain their revisions.

## Uso

Abre VPS Raid con `/vpsraid` y pulsa la corona. En Personal, selecciona el personaje en el roster, el cargo y el equipo. Para Administrador de bandas, el alcance es la hermandad. El Guild Master obtiene acceso desde el rango 0 de Blizzard. En Equipos puedes seleccionar un equipo existente, editar su nombre y método de botín, o archivarlo. Archivar conserva los registros y el identificador original.

## Matriz de esta versión

| Cargo | Alcance | Capacidades implementadas |
| --- | --- | --- |
| Guild Master | Hermandad | Acceso completo, nombramiento y revocación de administradores. |
| Administrador de bandas | Hermandad | Panel, equipos, cargos de equipo, operaciones de raid, botín y puntos. |
| Líder de banda | Equipo | Crear, editar y cancelar eventos y gestionar formación, plantilla, asistencia, preparación y tácticas allí donde el registro identifica el equipo. |
| Asistente | Equipo | Edición de formaciones y capacidades operativas de preparación, comprobación e indicaciones. Las operaciones nativas conservan las comprobaciones del cliente. |
| Maestro de botín | Equipo | Iniciar, adjudicar y cancelar rondas y registrar cargos derivados de adjudicaciones. |
| Consejo de botín | Equipo | Votar en las rondas del equipo. |
| Raider | Hermandad | Participación y registros propios, incluido el acceso de lectura que ya tenía el addon. |

## Informe técnico

Se tomó como referencia `VPSHub/Core/Settings/Admin.lua` del ZIP beta.20, en particular la separación entre validación del roster, autorización local por capacidad y validación remota. VPS Raid conserva su propio roster, SavedVariables, prefijos y estilo visual. La propiedad administrativa de un equipo se comprueba por capacidades. El autor original del registro permanece como dato histórico.

`raidroles` reutiliza Store y Comm, por lo que las asignaciones llevan identidad del autor, hermandad, fecha y revisión. El ID identifica personaje, cargo y equipo. La revocación se transmite como una revisión más reciente. Los lotes empiezan por equipos y cargos. Se verifica el rol del autor con el roster actual y el ámbito real del registro. Un permiso puede retransmitirse por su autor o por el Guild Master actual bajo las verificaciones descritas en el código. Los roles del addon no conceden el puesto nativo necesario para distribuir botín ni reorganizar la banda. La auditoría conserva los últimos 300 cambios observados por ese cliente, con autor, fecha y valores disponibles.

Archivos modificados: `Admin.lua`, `Runtime.lua`, `Comm.lua`, `Core.lua`, `Teams.lua`, `Raid/Raid.lua`, `Raid/RaidPlanner.lua`, `Raid/LootMaster.lua`, `Raid/LootPoints.lua`, `UI/Main.lua`, `UI/Administration.lua`, `Locales/ES.lua`, `Media/icons/admin.tga`, `VPSRaid.toc` y `CHANGES.md`.

## Pruebas y limitaciones

Se compiló y cargó el TOC completo en Lua 5.1 en esES y enUS y se abrieron las páginas existentes y las cinco nuevas. La simulación comprobó rango 0, oficial de rango 1 sin permiso, concesión y revocación de administrador, alcance de líderes y asistentes, separación de maestro de botín y consejo, varios cargos simultáneos, rechazo de una autoasignación y rechazo de una revisión anterior a una revocación. Pasaron también las comprobaciones de eventos, inscripción, DKP, historial por equipo y cambio de hermandad de la prueba de regresión.

Quedan por probar la sincronización con varios clientes, la coexistencia en juego con VPS Hub, el relevo de Guild Master y las adjudicaciones nativas. La edición de capacidades adicionales, las opciones compartidas de Configuración general, el ámbito por equipo de todas las herramientas heredadas y un historial administrativo completo para altas nuevas siguen pendientes. Los cambios de autoridad se aplican cuando el cliente recibe la actualización. El addon carece de un servidor central que autentique historiales antiguos de autores desconectados o ya revocados.
