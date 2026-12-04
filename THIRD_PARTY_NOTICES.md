# Third-party notices

Original code and design by Oasis Addons. The four public projects list GPL-2.0.

- https://www.curseforge.com/wow/addons/oasis
- https://www.curseforge.com/wow/addons/oasis-groups-raids
- https://www.curseforge.com/wow/addons/oasis-trade
- https://www.curseforge.com/wow/addons/oasis-convenience

CREDITS.txt retains the original project notices, including resources removed
from this fork. Media subfolders retain their attribution files. These cover
game-icons.net (CC BY 3.0), Twemoji (CC BY 4.0), flag-icons (MIT), Google Fonts
(SIL OFL 1.1), ambientCG (CC0), and Kenney Interface Sounds (CC0). The dungeon
data and map credits for Forever Atlas / AtlasLootClassic (GPL-2.0) and
SimpleDungeonMap (MIT) are in Media/CREDITS_MAPS.txt and the source headers.

VPS branding replaces the OASIS wordmarks and launcher graphics. The OASIS
faction banners, Midas advertising image and removed-module artwork and sounds
are excluded. Client assets are accessed by game paths where applicable.

## Distribution audit — 2026-11-30

OASIS source and project license: https://github.com/oasisaddons/oasis
The upstream README identifies its rank crests, profile frames, level badges,
logos and artwork as original work, within its GPL-2.0 project notice and
subject to separately identified third-party materials. The original media
notices also identify procedural FX as CC0. This is the published scope;
it is not evidence of separate permission for material borrowed from others.
The packaged sounds under Media/sounds/ke_* are Kenney Interface Sounds
(CC0). The client sounds referenced by game ID are not bundled.

HallOfThanes.tga and RuinsOfLordaeron.tga were excluded. The upstream
map notice reports permission for OASIS and only tentatively identifies
the template author. The Atlas project license does not independently
establish rights in those two exact third-party images.

LICENSE-MIT.txt carries the current upstream copyright notices for both
flag-icons and SimpleDungeonMap and the full MIT terms. All retained
Game-icons.net, Twemoji, ambientCG and Kenney subfolder notices are unchanged.
For font copyright, OFL 1.1 and internal names, see Media/fonts.

### Source availability

On 30 November 2026 the original OASIS developer confirmed that the
release textures are the files they edit and expressly permitted
redistribution of their original graphical assets under GPL-2.0 with
the credits in CREDITS.txt. See UPSTREAM-PERMISSION.md. The included
original OASIS textures are their editable source. Third-party inputs
retain their own notices and terms.

Editable Lua, XML, TOC and data text are included. The original data
generators and pinned input revisions for dungeon drop rates and rare
NPC names remain unverified. See SOURCE-AUDIT.md for those items and
the separately tracked dungeon and talent data provenance.
OFL does not itself require publishing font build scripts when distributing
binary fonts. Upstream font notices and available upstream source links
are listed in Media/fonts.

### Asset differences from the supplied OASIS base

2026-11-30 comparison. Entries below replace or differ from the upstream path. Editable inputs for VPS custom artwork were not supplied with this audit.

- Media/logo256.tga (36dde8df34ccbe54107ba5079df852372c937ae78ce645a7c32c82b902a37cad)
- Media/logo64.tga (710b34dee9459c55612c3203a9bd7ebc8a5983a65d1259b25120002182f08c70)
- Media/wordmark.tga (92c95117d0465ddbbc758d6a0669dc83460a0dcb46aa3e6b85d90ef4337d7871)
- Media/wordmark_base.tga (92c95117d0465ddbbc758d6a0669dc83460a0dcb46aa3e6b85d90ef4337d7871)
- Media/wordmark_i.tga (cc9ef19c75c8c73234e45b159b64179397b132551e9caf97a1f019677d613678)
- Media/art/toast_logo_base.tga (c70eaa126013d958fd99f5f92e220edc9288fbca905159c97575c22c5f87a172)
- Media/art/toast_logo_tint.tga (2998169376b3cdc52026da14ec0bac183482e235595f31fcc7e614a09ab4c847)

### Public repository follow-up

See SOURCE-AUDIT.md for the inspected public revisions, the exact asset
manifest, the source gaps and appearance-preserving alternatives.

### Talent leveling routes

The earlier VPS Hub talent data, generated on 2026-11-27, credits
[Talents Forever](https://talentsforever.com/) for the leveling orders.
Chris Baldwin publishes the [raw data JSON](https://talentsforever.com/data.json)
under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). The
exact licensed snapshot containing the imported orders remains unverified.
The fork
retains the leveling order and converts the original path codes to node
IDs from WoW Forever client build 1.60.1.71139 (via https://wago.tools/).
See `Modules/GroupsRaids/Talents/LevelingData.lua`.

## Libs/PIF

Item scoring engine used with the author's permission. Not to be redistributed separately.


Upgrade Broker 0.1.15 (Copyright (c) 2026 muffe, MIT). See Libs/LICENSE-UPGRADEBROKER.txt. CheapUpgrades.lua adapts the variant link fields and the time-sliced replicate and delayed item loading approach from Scanner.lua. The VPS Hub interface, PIF scoring and legacy guild protocol remain in use.
