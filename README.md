# Sveney Super Friends Together Time 5000

Far Far West mods built in-house, plus one installer bundle so every player runs identical files.
The pack was called FFWModpack up to 1.5.0; the installer upgrades that install in place.

## What it does

- **More players**: up to 8 in a lobby instead of 4. Enemies keep getting tougher past 4 players, the objectives that break with 5 or more players work, players 5 to 8 get their own name colours, and the end-of-mission leaderboard shows a score card for every player (it shrinks the row to fit).
- **Damage meter**: live damage per second, total damage, kills and a graph on the left of the screen. F7 shows or hides it, F8 resets it.
- **Stats panel**: your stats, your weapon's stats (including Damage %: what your always-on Jokers multiply each hit by) and what each Joker adds, with a count of your Jokers (total copies and unique kinds). F6 shows or hides it.
- **Joker counts when picking**: on the screen where you choose a Joker, each card says how many of it you already have ("YOU HAVE x2"), or NEW.
- **Speedometer**: how fast you are moving, and your top speed.
- **Auto dash**: hold the dash button and you dash again every time you land, keeping the speed you landed with, so a chain keeps getting faster up to a top speed you set.
- **Jetpack keeps speed**: fly in fast and the jetpack no longer drags you back down to its own speed, however long you fly. Steering with the camera keeps the speed; a crash, a scrape along the ground or a turn harder than 60 degrees still costs it, and it never adds speed.
- **Muzzle flash off**: your own gun's flash no longer blocks your aim.
- **Kill streaks**: call-outs at 10, 25, 50, 100 and 200 kills in a row.
- **Clear zone at the crosshair**: objective markers, pings, icons and name tags fade inside an adjustable circle around the crosshair, so they stop covering what you aim at.
- **Teammate rockets**: a teammate who is off your screen and more than 50 m away (adjustable) gets a bright little rocket in their colour at the screen's edge, nose pointing to them, with the distance under it. (Round nose, two round thrusters, a porthole and a flickering flame. It is a rocket.) The big map shows every player as the same rocket in their colour, pointing the way they face, instead of the game's arrow. A circle of dots fills in around it, one dot per 10 m, and from half full the rocket beats like a heart, harder the further they are, up to 1000 m.
- **Teammate hit warning**: a teammate your shot lands on flashes in a colour you pick, your hit marker turns that colour and an error buzz plays.
- **Minigun spin sound**: a volume slider and a mute box for the barrel whine of every minigun you hear.
- **Hat spam**: open the emote wheel (T) and spin the mouse wheel: every click is a real battlecry that throws your pick at once, as fast as you spin, with no wait, and the whole lobby sees every throw (players need this version; without it they see one throw when you stop). Your weapon comes back when you stop spinning. On/off in F9 OPTIONS.
- **More enemies after the train**: once the extraction train has pulled in and waits for the team, enemies spawn 25% faster every step, up to 4x. The step is 30 s to 3 min, picked from a dropdown in F9 OPTIONS, and the host's switch and step are the ones that count. Each step flashes up on everyone's screen as a big red 1x, 1.25x, 1.6x ... that fades away. Then big enemies only (its own switch): 2 min after 4x the small enemies (grunts, ravens, revolvers) stop, and the rest keep speeding up for 5 more steps, to 12.2x.
- **Leaderboard**: a live panel with every player's kills, plus who holds the team's records on this map: highest DPS, fastest movement, biggest single hit and most shots per second. Everyone's numbers come from the game's own stats, which the pack shares every second. A new biggest hit is the one thing the game can't share quietly: when someone beats the team's best by 10% or more, their game posts "BIGGEST HIT 12,345" to team chat (never in the first minute, at most once every 30 s). Shown or hidden from F9 OPTIONS; each row can be ticked off in F9.
- **End-game performance mode**: once the extraction train pulls in, the game gets lighter on your own machine until the map ends: no damage numbers, no new dead bodies, effects on Low (lowered, not removed, so enemy attack warnings stay), and, on its own switch, enemies more than 35 m away animate 20 times a second instead of every frame. On by default; switching it off in F9 OPTIONS puts everything back at once. To try it without waiting for the train, tick "Performance mode always on" (off to start with): it then runs from the start of every map. The damage meter still counts every hit.
- **F9 edit mode**: move and resize the panels, switch any of the extras on or off.
- **One installer**: everyone gets exactly the same files. Verify.bat shows a fingerprint that must match the host's. Update.bat gets the newest pack.

![Saloon: stats panel and damage meter top left, More Players panel and speedometer on the right](docs/screenshots/saloon.jpg)

![On a mission: the same panels over the game HUD](docs/screenshots/mission.jpg)

Both shots are from a one-player test, so the numbers sit at zero and x1.00; they fill in with a team.

## Download and install

Newest pack: https://github.com/xuuxij/Sveney-Super-Friends-Together-Time-5000/releases/latest (the `SveneySuperFriendsTogetherTime5000-v*.zip` file under Assets).

1. Close Far Far West.
2. Extract the zip anywhere (Desktop is fine).
3. Double-click `Install.bat`. It finds the game through Steam. If Windows shows "Windows protected your PC", click More info, then Run anyway.
4. Double-click `Verify.bat`. It must say OK and show the same fingerprint as everyone else in the lobby.

Later: `Update.bat` checks this page for a newer pack and installs it. `Uninstall.bat` removes the pack and puts back whatever the install moved aside.
The host ticks "Allow mods" when creating the room. Made for Far Far West Steam build 27296792 (CL 4994); after a game update, wait for a new pack.

## What is in the repo

- `src/Mods/DamageMeter` – DPS / total / peak / 30 s graph (F7 toggle, F8 reset)
- `src/Mods/StatsPanel` – base vs current stats, weapon stats, active Jokers and what they add to this build (F6, Ctrl+F6 dumps raw values to UE4SS.log)
- `src/Mods/Extras` – More Players panel (reads the MorePlayers mod's shared variables), speedometer, auto dash (with speed kept through landings), jetpack speed kept in flight, muzzle flash switch, kill-streak call-outs, clear zone at the crosshair, teammate rockets, teammate-hit warning (glow, hit marker colour, sound), minigun spin sound volume, hat spam on the emote wheel, and the OPTIONS list in F9 edit mode (Ctrl+F5 dumps every part's state to UE4SS.log); one file per part
- `src/Mods/MorePlayers` – lobbies of up to 8: lobby cap on the host, player-count scaling continued past 4 (one hook on `F_GetCurveByNumberOfPlayers`), gold magnet table fix, name colours for players 5..8, leaderboard score cards for players 5..8, status for the panel; `settings.txt` next to Scripts
- `tools/morepak/` – builds `ZZZ_SveneySuperFriendsTogetherTime5000_P` (14 vanilla Blueprints with 18 byte patches: player-count Selects fall back to the 4-player value, 8 lobby rows) from the installed game with retoc; `patches.json` is the spec, `kismet.py` the bytecode disassembler used to derive and re-derive it, `uasset_json.py` the header reader that gives `kismet.py` its JSON (no UAssetGUI needed)
- `src/Mods/shared/FFWUi` – shared UMG-in-code helpers (panels, tick boxes, a draggable slider, saved layout and settings); `asset()` must not be called from inside a `RegisterHook` callback, loading there freezes the game
- `config/` – pack definition (name, title, version, game build lock, UE4SS asset + hash, pak name, update repository), UE4SS settings, AOB signatures
- `installer/` – Install/Verify/Update/Uninstall scripts shipped inside the zip
- `tools/Build-Pack.ps1` – builds `dist/SveneySuperFriendsTogetherTime5000-v<version>.zip`
- `tools/list_utoc.py` – lists asset paths from the game's IoStore index
- `dev/FFWProbe` – discovery mod, never shipped

`vendor/` is not tracked: `vendor/ue4ss/<asset from config/pack.json>` (official UE4SS-RE release,
hash-checked by the build) and `vendor/retoc/<retocAsset from config/pack.json>` (trumank/retoc release zip, hash-checked).
The pak is built from the game's own files on every pack build; nothing third-party ships in the pack any more.

After a game patch: check the exe hash in `config/pack.json`, re-test the signatures and hooks, re-derive
`tools/morepak/patches.json` (the build stops on any vanilla hash or byte mismatch; `build_morepak.py --keep` leaves the
legacy assets in `dist/_morepak_work`, then `uasset_json.py <uasset> <json>` and `kismet.py <json> <uexp> --at 0x..`
show the bytecode around an offset), bump the version, rebuild.
