# Multiplayer Mod - Resident Evil 4 (RE4 Coop)

Two-player online co-op for Resident Evil 4 (2023, Steam), made with REFramework Lua scripts
and a small Windows console program (`RE4Coop.exe`) that installs the scripts and sends the
game data between the two PCs.

Author: Kovacs. This is the source code of version 1.0 on Nexus Mods (`RE4Coop-v71.exe`).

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

4. The exe is written to `dist/RE4Coop-v71.exe`.

Built this way, the exe has the same code and the same embedded files as the 1.0 release, except
`coop_som.lua`, where one code comment was edited.

`build.ps1` only calls `csc.exe` with the two C# files and embeds the 16 Lua scripts and
`dinput8.dll` as resources. The same command by hand:

```
csc /nologo /optimize+ /out:dist\RE4Coop-v71.exe /r:System.Windows.Forms.dll src\RE4Coop.cs src\Receptor.cs ^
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
