# eGmod: in-game menus show raw MSGID keys when the mod folder is not `legacy`

**Build checked:** `eGmod_2.86-dirty.pk3` (sha256 `fc5ed2c9efec9e4f…`), served by a server with the matching `qagame.mp.x86_64.so`.
**Found on:** 2026-12-03, on a test server running with `fs_game legacy_eg`, joined from an ET:Legacy 2.86.2 Windows client.

## What players see

The in-game menus show their translation keys instead of text. For example, the main in-game menu shows
`MSGID_MENU_INGAME_LIMBO_MENU` where it should show `LIMBO MENU`, and every other menu entry that uses a key does the same.
It happens from the first join, with nothing else installed on the server. Lua modules play no part in it.

## Why

eGmod's menu files don't hold the text themselves; they hold message keys, e.g. `ui/ingame_main.menu`:

```
BUTTONEXT( 6, 32, CUSTOM_WINDOW_WIDTH-12, 18, _("MSGID_MENU_INGAME_LIMBO_MENU"), ...
```

The English text is in the pk3's `locale/mod/en.po`:

```
msgid "MSGID_MENU_INGAME_LIMBO_MENU"
msgstr "^_LIMBO MENU"
```

That catalog is only loaded when the mod folder is empty or exactly `legacy`. See `src/qcommon/i18n.c`, `I18N_RefreshLanguage()` (line numbers from ET:Legacy tag `v2.86.2`):

```c
trap_Cvar_VariableStringBuffer("fs_game", gameDir, sizeof(gameDir));
i18nTranslateMod = !gameDir[0] || !Q_stricmp(gameDir, MODNAME);   /* MODNAME is "legacy" (q_shared.h:57) */
...
if (!i18nTranslateMod)
{
	I18N_ClearCatalog(&i18nModCatalog);
	I18N_ClearCatalog(&i18nModEnglishCatalog);
	i18nModCatalog.attempted = qtrue;
	return;
}
```

`I18N_TranslateMod()` then returns the key unchanged:

```c
if (!i18nTranslateMod)
{
	return msgid;
}
```

Under any other folder name (`legacy_eg`, `egmod`, …) the catalog is never loaded, so `_("MSGID_…")` comes back as the key itself.
English is affected too, because the menus use keys rather than English text (the code says so: "Mod translations are not identity even in English because menu assets use msgids").

The same code is built into the mod's own `cgame` and `ui` (the `#if MODLIB` branch in `i18n.c`, listed in `cmake/ETLSetupFeatures.cmake`). So eGmod can fix it in its own `cgame`/`ui` build; players don't need a different ET:Legacy client.

## Suggested fix (in eGmod's source)

Either of these works. **B** is the more robust choice.

**A.** Also accept eGmod's own folder name:

```c
i18nTranslateMod = !gameDir[0] || !Q_stricmp(gameDir, MODNAME) || !Q_stricmp(gameDir, "legacy_eg");
```

**B.** Load the mod catalog whenever the mod ships one, whatever the folder is called. Remove the `fs_game` test, or keep it only to skip the work when no `locale/mod/<lang>.po` / `locale/mod/en.po` is present in the search path:

```c
/* translate the mod's strings whenever it has a catalog, whatever fs_game is */
i18nTranslateMod = qtrue;
```

Make the same change in both the `MODLIB` and engine branches if eGmod also ships its own client. Then rebuild `cgame` and `ui` for every platform in the pk3: `cgame_mp_x86.dll`, `cgame_mp_x64.dll`, `cgame.mp.*.so`, `cgame_mac`, and the same for `ui`.

## How to check the fix

1. Start a server with `+set fs_game legacy_eg` (or any name other than `legacy`) and the rebuilt pk3.
2. Join with a stock ET:Legacy 2.86.2 client. Open the in-game menu (Esc) and the limbo menu.
3. Expect "LIMBO MENU", "VOTE", etc. instead of `MSGID_…` keys. Also try `/cl_lang de` (then restart the client); the menus should show German.

## Workaround (not recommended)

Running the server as `fs_game legacy` hides the problem. But then eGmod's pk3 shares a folder with players' stock ET:Legacy files (`legacy_v2.86.2.pk3`, `legacy/` configs and `etl.db` paths), which is likely to cause other conflicts.
