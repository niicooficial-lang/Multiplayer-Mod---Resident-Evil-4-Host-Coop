# Multiplayer Mod - Resident Evil 4 (RE4 Coop)

Two-player online co-op for Resident Evil 4 (2023, Steam), made with REFramework Lua scripts
and a small Windows console program (`RE4Coop.exe`) that installs the scripts and sends the
game data between the two PCs.

Author: Kovacs. This is the source code of `RE4Coop-v80.exe` (version 1.0.9). Version 1.0 on
Nexus Mods is `RE4Coop-v73.exe`; see "Changes" below for what is different.

## Changes

- v80 (1.0.9): bosses are fully synced again (position and attacks follow the host), tuned so they
  do not shake or teleport: the host always controls a big boss (20000+ HP, not a common enemy), no teleport,
  smooth slide up to 12 m/s with height, longer animation blends. Del Lago (player on the boat) only shares
  health and death. Automatic reset: when a save is loaded, the co-op scripts clear their state by themselves
  (like REFramework's Reset scripts); the co-op door list still resets only on a new game.

- v79 (1.0.8): smoother enemies and bosses, lighter per frame. The bridge now replaces remote.json in one
  step (the game used to read it half written several times per second) and writes a small counter file, so the
  game parses the partner packet only when a new one arrives. local.json is written without indentation and the
  outfit list goes in 1 of 5 packets. Logs are written at most every 2 s. Enemies: damage from both players is
  added up (dd), animation speed is measured, prediction up to 14 m/s (dogs), height follows flying enemies,
  calmer owner switching, faster return to the partner animation, a real hit on enemies killed by the partner
  that kept acting (RPG soldiers), and big bosses (20000+ HP, not common enemies) only share health and death.

- v78 (1.0.7): character swap: the support (left) hand now reaches the weapon on two-handed weapons. The
  left arm is bent with a two-bone IK (and the shoulder moves forward up to 20 degrees when the arm is too
  short), so the hand sits where Leon's hand is relative to the weapon. Option in F10 to turn it off.

- v77 (1.0.6): character swap: arms and hands now copy Leon's pose directly, so weapons sit in the hand
  of Ashley, Ada and the others; "Open the arms" slider per character (Krauser starts at 8 degrees);
  weapon-in-hand X/Y/Z sliders per character; looking through a scope the weapon stays exactly where the
  game puts it, so the scope is no longer off-center.

- v76 (1.0.5): the co-op door list now clears by itself only when you start a new game (loading a
  save keeps it, so doors your partner opened stay open). The "Clear list" button in F10 is still there.

- v75 (1.0.4): a weapon you don't have now plays its own exact sound on the partner: the program
  sends the weapon's sound file name and the other PC loads that file (falls back to a similar
  weapon of yours if the file doesn't exist in that game). With the character look swap on,
  aiming with a scope no longer makes the view sink a little every time. Enemies follow the
  partner's game faster (stronger pull, prediction counts half the ping) and a dead enemy is no
  longer forced into the fall animation over and over (it spun on the ground). Partner's keys can
  be received automatically when Leon stands still for 1 s (F10 > Options). The co-op door list
  clears itself when you load a save or start a new game. The character look swap no longer
  turns you invisible while the new character loads, and a first failed load can be retried by
  clicking again (no Reset scripts needed).

- v74 (1.0.3): less delay on the partner's character: the partner packet is read every frame
  (it was every second frame), smoothing is time based and faster, and the partner's position is
  predicted from their speed (at most 0.1 s ahead; it can be turned off in F10 > Players). The
  program now sends each packet within about 1 ms (Windows timer set to 1 ms). Weapons you don't
  have (including DLC weapons) now make sound and muzzle flash on the partner, using the matching
  trigger of one of your weapons with the partner's sound event, or your weapon's sound when that
  event is not loaded in your game. With the character look swap on, Leon's voice is muted and,
  when that character's voice is loaded in the area, their own grunts play (options in
  F10 > Players). Thrown grenades now use the thrower's aim arc on the other PC too. The program
  also removes the leftover 4-8 player scripts (`coop_clone_j*.lua`).

- v73 (1.0.2): with the character look swap on, the lantern (Leon's and Ashley's) stays visible
  and keeps its light. Before, the swap hid it together with Leon's worn accessories, so some
  places stayed dark. Only worn accessories (such as Leon's glasses) are hidden now.

- v72 (1.0.1): in the part where you play as Ashley, she no longer turns invisible. The character
  look swap (`coop_troca.lua`) now only acts on Leon; before, it hid Ashley's own body pieces
  because they use the same meshes as the "Ashley" look. Snakes are no longer synced between the
  two games (`coop_inimigos.lua`), because killing one in both games left its sound looping.

## What it does

- Shows your partner's Leon in your game, with their outfit, weapon, movement, sounds and grenades.
- Keeps enemies in sync between both games (position, animations, damage and deaths), plus a boss mode.
- Shares keys your partner picks up, doors they unlock, traps (bear traps, laser bombs) and animals.
- In-game menu (F10) with Host / Join, partner name tag, "Pull partner" (F5) when someone gets stuck,
  fly mode for the host (F3), character look swap (Ashley, Luis, Ada, Krauser, HUNK) and
  language selection (English / Portuguese).

Each player runs their own story; the mod syncs what happens around both players.

## How it works

- `scripts/*.lua` run inside the game through REFramework (`reframework/autorun`).
  `posicao.lua` writes the local player's state to `reframework/data/coop/local.json` and reads the
  partner's state from `remote.json`. The other `coop_*.lua` scripts add features (enemies, items,
  doors, sounds, menu and so on) and share data through the same packet.
- `src/RE4Coop.cs` is the program players run. It finds the game folder, installs REFramework
  (`dinput8.dll`) if missing, writes the Lua scripts to `reframework/autorun`, then works as a
  bridge: it sends `local.json` to the partner over UDP port 27400 and writes what it receives to
  `remote.json`. Host / Join is chosen in the F10 menu, by IP address (LAN or a VPN such as Radmin VPN).
- `src/Receptor.cs` receives the partner's packets on its own thread and measures ping.
- If the "Multiplayer RE4R" mod is installed, the program moves its files to
  `reframework/backup_multiplayer_re4r`, because the two mods conflict.

No data is sent anywhere except directly to the partner's IP that you choose.

## Building the exe

Requirements: Windows 10 or 11 with .NET Framework 4.x (it comes with Windows; the C# compiler
`csc.exe` is in `C:\Windows\Microsoft.NET\Framework64\v4.0.30319\`). No Visual Studio needed.

1. Download REFramework for RE4 from the official project:
   https://github.com/praydog/REFramework (releases, file `RE4.zip`).
2. Copy `dinput8.dll` from that zip into `third_party/REFramework/`.
   See `third_party/REFramework/README.md` for the exact build used in 1.0 and its SHA-256.
3. Open PowerShell in this folder and run:

   ```
   powershell -ExecutionPolicy Bypass -File .\build.ps1
   ```

4. The exe is written to `dist/RE4Coop-v80.exe`.

Compared with the 1.0 release (`RE4Coop-v71.exe`), the embedded files changed as listed in "Changes" above.

`build.ps1` only calls `csc.exe` with the two C# files and embeds the 16 Lua scripts and
`dinput8.dll` as resources. The same command by hand:

```
csc /nologo /optimize+ /out:dist\RE4Coop-v80.exe /r:System.Windows.Forms.dll src\RE4Coop.cs src\Receptor.cs ^
  /resource:third_party\REFramework\dinput8.dll,dinput8.dll /resource:scripts\posicao.lua,posicao.lua ^
  /resource:scripts\coop_clone3.lua,coop_clone3.lua ... (one /resource for each file in scripts\)
```

## Installing and playing

1. Both players: run `RE4Coop.exe` and keep its window open while playing.
   It finds the Steam game folder by itself (or asks for it) and installs everything.
2. Start the game. Both players should be at the same chapter and the same part of the level.
3. Press F10 to open the co-op menu. One player clicks Host and shares their IP (Connection tab).
4. The other player pastes that IP in Connection and clicks Join. Green at the top means connected.

Keys: F10 menu, F5 pull partner, F3 fly mode (host only).
Enemy options: REFramework menu (Insert) > "RE4 Coop - Enemies".

To uninstall, delete the `coop_*.lua` and `posicao.lua` files from `<game>\reframework\autorun`
(and `dinput8.dll` from the game folder if you don't use REFramework for anything else).

## Credits and licenses

- REFramework by praydog, MIT License. The license text is in `third_party/REFramework/LICENSE.txt`.
- Resident Evil 4 is a trademark of Capcom. This mod is not affiliated with Capcom.
- Mod code by Kovacs. Permissions: see the mod page on Nexus Mods.
