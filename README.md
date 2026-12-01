# Redline ECU: free FiveM ECU tuning laptop

A realistic ECU remap tool for FiveM. Plug a laptop into any car, edit boost, ignition timing and fuelling on a real-style map table, then flash it. Set up pops & bangs, launch control and anti-lag. Get the map wrong and the engine smokes, then blows.

**Free and open source (MIT).** Works **standalone**, on **QBCore** or on **ESX**. The framework is detected automatically. No database needed.

![Live data](docs/live.png)

## Features

**Laptop UI**
- Sharp at any resolution, from 1080p to 4K (scales to fit)
- Live data: RPM and boost gauges, wideband AFR, ignition timing, knock retard, coolant temp, engine health, live trace graph
- Map editor with a WinOLS-style 12 × 8 heat-map table (boost, ignition and lambda maps by RPM × load)
- Fuel types: 95 RON, 98 RON and E85, each with its own knock limit and fuelling needs
- Power, peak boost, AFR and knock-risk prediction before you flash, with plain-English warnings
- Datalog of the last 30 seconds, plus a dyno chart of stock vs. your map

**Real tuning model**
- Boost builds with RPM and throttle (turbo spool)
- Knock model: too much timing or a lean mixture causes detonation and the ECU pulls timing
- Power changes are real in-game (more boost and timing = faster car)
- Bad maps hurt the engine:
  - Running **lean on boost** wears it down fast
  - **Too much timing** causes heavy knock, and each knock does damage
  - **Overboosting** past the turbo limit does constant damage, and the turbo can let go
  - **Overheating** above 115°C does damage too
- Below 40% health the engine **smokes** and loses power. Near zero it **blows** and won't run until repaired.

![Map editor](docs/map.png)

**Launch & Pops**
- **Pops & bangs**: Off, Mild (GTA's own pops) or Aggressive (your own settings)
  - Pops from RPM, crackle length, pop amount
  - Loudness (up to 200%), bass, crack (gunshot snap), pitch, bang length, echo
  - Sound is generated live, so there are no audio files, and **other players hear your car's sound**
- **Exhaust flames**: on/off, flame size, flame length. Synced to everyone.
- **Launch control**: hold handbrake + throttle at a standstill, pick your launch RPM, release for a launch with a short power kick
- **Anti-lag**: boost stays up when you lift, so it's instant when you get back on. Loud, hot, and can kill the turbo.

![Launch & Pops](docs/feat.png)

**Saved per car**
- Tunes are saved by number plate (`data/tunes.json`) and also stored on the car itself, so a tune follows the car even when other players drive it
- Server checks and clamps every value, so players can't flash values outside your limits

![Datalog & dyno](docs/log.png)

## Install

1. Download and put the `redline_ecu` folder in your server's `resources` folder.
2. Add this to your `server.cfg`:
   ```
   ensure redline_ecu
   ```
3. Restart the server.

That's it. No SQL and no dependencies. On QBCore / ESX, make sure `ensure redline_ecu` comes **after** `qb-core` / `es_extended` in `server.cfg`.

## Usage

1. Sit in the **driver's seat** of a car.
2. Type **`/ecu`** to open the laptop.
3. Change the map or the Launch & Pops settings.
4. Stop the car and press **Flash ECU**.

**Restore stock** in the Map Editor puts the car back to factory settings.

## Framework setup (QBCore / ESX)

`Config.Framework = 'auto'` picks up `qb-core` or `es_extended` by itself (QBox works through its qb-core bridge). With a framework you also get:

| Option | What it does |
|---|---|
| `Config.Jobs = { mechanic = 0 }` | Only these jobs (at or above that grade) can use the laptop. Empty `{}` = everyone. |
| `Config.RequireOnDuty = true` | QBCore: must be on duty |
| `Config.RequireItem = true` | Must have the `ecu_laptop` item. Using the item from the inventory opens the laptop. |
| `Config.FlashPrice = 500` | Takes this from the player's bank on every flash |

Notifications use the framework's own (QBCore:Notify / esx:showNotification).

### Adding the laptop item

Only needed if you use `Config.RequireItem` or want a usable item.

**QBCore** (`qb-core/shared/items.lua`):
```lua
ecu_laptop = { name = 'ecu_laptop', label = 'ECU Laptop', weight = 2000, type = 'item', image = 'laptop.png', unique = true, useable = true, shouldClose = true, description = 'Plug into a car to remap the ECU' },
```

**ESX** (run in your database):
```sql
INSERT INTO items (name, label, weight) VALUES ('ecu_laptop', 'ECU Laptop', 2);
```

**ox_inventory** (`ox_inventory/data/items.lua`):
```lua
['ecu_laptop'] = {
    label = 'ECU Laptop', weight = 2000, stack = false, close = true,
    client = { export = 'redline_ecu.useLaptop' },
},
```

## Permissions (any framework)

To limit `/ecu` with ace permissions instead of jobs, set `Config.RequireAce = true` and add this to `server.cfg`:

```
add_ace group.mechanic redline_ecu.use allow
```

## Config

Everything is in [`config.lua`](config.lua) and every setting is commented. The main ones:

| Setting | What it does | Default |
|---|---|---|
| `Config.Command` | Command that opens the laptop | `ecu` |
| `Config.Framework` | `auto`, `qb`, `esx` or `standalone` | `auto` |
| `Config.PowerPerBar` | Extra power per bar of boost | `0.30` (+30%) |
| `Config.PowerPerDegree` | Extra power per degree of timing | `0.012` |
| `Config.SafeBoost` | Total boost before the turbo is overstressed | `1.6` bar |
| `Config.Limits` | Min / max / step for boost, timing and fuel | |
| `Config.Fuels` | Fuel types, knock limits and power bonus | 95, 98, E85 |
| `Config.Damage` | How fast bad maps damage the engine, and when it smokes / blows | |
| `Config.Launch` | Launch control RPM range | 3000–6500 |
| `Config.PopTune` | Range and default of every pop and flame slider | |
| `Config.PopsHearDistance` | How far away other players hear pops | `60.0` |
| `Config.AntiLag*` | Anti-lag hold time, heat and turbo wear | |

## Notes

- Needs recent FiveM server artifacts (uses state bags and `EnableVehicleExhaustPops`).
- Pops & bangs sound plays through the game's UI audio, so players need game audio on to hear it.
- Engine damage uses GTA's own engine health, so any repair (mechanic script, repair kit, `/fix`) repairs it.

## Need custom work?

This script is free. If you want something built for your server, like a custom script, a framework conversion (ESX ⇄ QBCore), a fix, or a full server build, I take commissions:

**Fiverr: [Redline Dev](https://www.fiverr.com/YOUR_FIVERR_USERNAME)**

## License

[MIT](LICENSE). Use it, edit it and ship it on your server. Credit is appreciated, not required.
